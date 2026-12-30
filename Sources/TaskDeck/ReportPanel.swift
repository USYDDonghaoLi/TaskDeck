import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ReportPanel: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @Binding var period: ReportPeriod
    @State private var copied = false
    @State private var pdfExported = false
    @State private var exportError: String?
    @State private var showingHistory = false

    private var snapshot: (ReportSnapshot, [FocusSession], ReportActivity, Date) {
        let reference = Date()
        let report = store.report(for: period, reference: reference)
        let activity = ReportActivity(tasks: store.activeTasks, sessions: focus.sessions, reference: reference)
        return (report, focus.sessions(in: report.interval), activity, reference)
    }

    var body: some View {
        let (report, focusSessions, activity, reference) = snapshot
        let streak = store.completionStreak(reference: reference)
        let focusSeconds = focusSessions.reduce(0) { $0 + $1.durationSeconds }
        VStack(alignment: .leading, spacing: 0) {
            header(report: report)
            Rectangle().fill(DeckTheme.border).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                        MetricCard(value: "\(report.completedCount)", label: language.text("已完成", "DONE"), color: DeckTheme.lime)
                        MetricCard(value: durationText(seconds: focusSeconds), label: language.text("本期专注", "PERIOD FOCUS"), color: DeckTheme.cyan)
                        MetricCard(
                            value: language.format("%d 天", streak == 1 ? "%d DAY" : "%d DAYS", streak),
                            label: language.text("连续完成", "STREAK"),
                            color: DeckTheme.warning
                        )
                        MetricCard(value: durationText(minutes: report.estimatedMinutes), label: language.text("已完成任务最新估时", "LATEST EST. · DONE"), color: DeckTheme.violet)
                    }

                    Text(language.text(
                        "本期专注包含未完成任务。已完成任务的累计专注包含此前投入。",
                        "Period focus includes unfinished work. Completed task totals include time from earlier periods."
                    ))
                    .font(.system(size: 9))
                    .foregroundStyle(DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                    if !report.completed.isEmpty {
                        EstimateReviewCard(review: EstimateReview(completed: report.completed, activity: activity))
                    }

                    ActivityHeatmap(activity: activity, reference: reference)
                    DirectionDistribution(tasks: report.completed)

                    if !focusSessions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            sectionHeader(title: language.text("专注记录", "Focus Sessions"), count: focusSessions.count, suffix: language.text("次", focusSessions.count == 1 ? "SESSION" : "SESSIONS"))
                            ForEach(focusSessions.prefix(6)) { session in
                                FocusLogRow(session: session)
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        sectionHeader(title: language.text("已完成记录", "Completed Tasks"), count: report.completedCount, suffix: language.text("项", report.completedCount == 1 ? "ITEM" : "ITEMS"))

                        if report.completed.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "waveform.path.ecg")
                                    .font(.system(size: 18, weight: .light))
                                    .foregroundStyle(DeckTheme.cyan.opacity(0.7))
                                Text(language.text("此周期暂无完成记录", "No completed tasks in this period"))
                                    .font(.system(size: 9))
                                    .foregroundStyle(DeckTheme.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                            .background(DeckTheme.panel.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        } else {
                            LazyVStack(spacing: 8) {
                                ForEach(report.completed) { task in
                                    CompletedLogRow(task: task, comparison: activity.comparison(for: task))
                                }
                            }
                        }
                    }
                }
                .padding(18)
            }
            .scrollIndicators(.never)
        }
        .background(DeckTheme.panel.opacity(0.42))
        .sheet(isPresented: $showingHistory) {
            FocusHistoryView()
                .environmentObject(store)
                .environmentObject(focus)
        }
        .alert(language.text("PDF 导出失败", "PDF Export Failed"), isPresented: Binding(
            get: { exportError != nil },
            set: { if !$0 { exportError = nil } }
        )) {
            Button(language.text("知道了", "OK"), role: .cancel) { exportError = nil }
        } message: {
            Text(exportError ?? language.text("未知错误", "Unknown error"))
        }
    }

    private func header(report: ReportSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("ACTIVITY LOG")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(DeckTheme.cyan)
                        .tracking(1.4)
                    Text(language.text("战绩报告", "Activity Report"))
                        .font(.system(size: 16, weight: .black))
                }
                Spacer()
                Button(action: exportPDF) {
                    Image(systemName: pdfExported ? "checkmark" : "arrow.down.doc")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(pdfExported ? DeckTheme.lime : DeckTheme.muted)
                        .frame(width: 30, height: 30)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("导出 PDF 报告", "Export PDF report"))
                .help(language.text("导出排版 PDF 报告", "Export a formatted PDF report"))

                Button(action: copyReport) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(copied ? DeckTheme.lime : DeckTheme.muted)
                        .frame(width: 30, height: 30)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("复制 Markdown 报告", "Copy Markdown report"))
                .help(language.text("复制 Markdown 报告", "Copy Markdown report"))
            }

            HStack(spacing: 3) {
                ForEach(ReportPeriod.allCases) { item in
                    Button(item.title(in: language.current)) { period = item }
                        .buttonStyle(.plain)
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(period == item ? DeckTheme.void : DeckTheme.muted)
                        .frame(maxWidth: .infinity)
                        .frame(height: 29)
                        .background(period == item ? DeckTheme.cyan : DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
            }

            HStack {
                Text(intervalText(for: report))
                    .font(.system(size: 8, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
                Spacer()
                Button {
                    showingHistory = true
                } label: {
                    Label("Focus history", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DeckTheme.cyan)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 8)
                        .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("View or correct focus records")
            }
        }
        .padding(20)
    }

    private func sectionHeader(title: String, count: Int, suffix: String) -> some View {
        HStack {
            Text(title).font(.system(size: 10, weight: .black))
            Spacer()
            Text("\(count) \(suffix)")
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(DeckTheme.muted)
        }
    }

    private func intervalText(for report: ReportSnapshot) -> String {
        let start = report.interval.start.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
        let inclusiveEnd = report.interval.end.addingTimeInterval(-1)
        if period == .day { return start }
        let end = inclusiveEnd.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))
        return "\(start) — \(end)"
    }

    private func durationText(minutes: Int) -> String {
        durationText(seconds: minutes * 60)
    }

    private func durationText(seconds: Int) -> String {
        ReportActivity.duration(seconds)
    }

    private func copyReport() {
        let (report, focusSessions, activity, reference) = snapshot
        let focusSeconds = focusSessions.reduce(0) { $0 + $1.durationSeconds }
        let formatter = DateFormatter()
        formatter.locale = language.current.locale
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let review = EstimateReview(completed: report.completed, activity: activity)
        let lines = report.completed.map { task in
            let comparison = activity.comparison(for: task).description(in: language.current)
            let date = formatter.string(from: task.completedAt ?? reference)
            if language.current == .simplifiedChinese {
                return "- [x] [\(task.displayDirection(in: language.current))] \(task.title)（\(comparison)，完成于 \(date)）"
            }
            return "- [x] [\(task.displayDirection(in: language.current))] \(task.title) (\(comparison), completed \(date))"
        }
        let title = "# TaskDeck \(period.reportTitle(in: language.current)) | \(intervalText(for: report))"
        let summary = language.current == .simplifiedChinese
            ? "完成 \(report.completedCount) 项｜已完成任务最新估时 \(durationText(minutes: report.estimatedMinutes))｜本期专注（含未完成任务）\(durationText(seconds: focusSeconds))｜连续 \(store.completionStreak(reference: reference)) 天｜覆盖 \(report.directionCount) 个方向"
            : "\(report.completedCount) completed | \(durationText(minutes: report.estimatedMinutes)) latest estimates for completed tasks | \(durationText(seconds: focusSeconds)) period focus including unfinished work | \(store.completionStreak(reference: reference))-day streak | \(report.directionCount) directions"
        let empty = language.text("本周期暂无完成记录。", "No completed tasks in this period.")
        let noteLines = focusSessions.compactMap { session -> String? in
            guard let note = session.note else { return nil }
            return "- \(formatter.string(from: session.endedAt)) · \(session.taskTitle)：\(note)"
        }
        let noteSection = noteLines.isEmpty
            ? []
            : ["", language.text("## 专注总结", "## Focus Notes"), ""] + noteLines
        let comparisonSection = lines.isEmpty ? [empty] : [
            language.text("## 估时复盘", "## Estimate Review"), "", review.summary(in: language.current), ""
        ] + lines
        let body = ([title, "", summary, ""] + comparisonSection + noteSection)
            .joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(body, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }

    private func exportPDF() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        let reportFileLabel = language.current == .simplifiedChinese ? "\(period.title(in: language.current))报告" : "\(period.title(in: language.current))-Report"
        panel.nameFieldStringValue = "TaskDeck-\(reportFileLabel)-\(Date.now.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits))).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let (report, focusSessions, activity, reference) = snapshot
            try PDFReportExporter.write(
                PDFReportPayload(
                    periodTitle: period.reportTitle(in: language.current),
                    interval: report.interval,
                    completedTasks: report.completed,
                    focusSessions: focusSessions,
                    streak: store.completionStreak(reference: reference),
                    generatedAt: reference,
                    language: language.current,
                    activity: activity
                ),
                to: url
            )
            pdfExported = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { pdfExported = false }
        } catch {
            exportError = error.localizedDescription
        }
    }
}

private struct MetricCard: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value)
                .font(.system(size: 16, weight: .black))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.system(size: 7, weight: .black))
                .foregroundStyle(DeckTheme.muted)
                .tracking(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(DeckTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(color.opacity(0.13)))
    }
}

private struct EstimateReviewCard: View {
    @EnvironmentObject private var language: LanguageStore
    let review: EstimateReview

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(language.text("估时复盘", "Estimate Review"))
                    .font(.system(size: 10, weight: .black))
                Spacer()
                Text(review.coverage(in: language.current))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
            }
            if let totals = review.totals, let difference = totals.difference {
                Text(difference)
                    .font(.system(size: 15, weight: .bold).monospacedDigit())
                    .foregroundStyle(DeckTheme.cyan)
                Text(totals.times(in: language.current))
                    .font(.system(size: 10, weight: .medium))
            }
            if review.trackedCount < review.completedCount {
                Text(language.text("未计时的任务不参与比较。", "Tasks without focus records are excluded."))
                    .font(.system(size: 9))
                    .foregroundStyle(DeckTheme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .deckPanel(radius: 11, padding: 13)
    }
}

private struct ActivityHeatmap: View {
    @EnvironmentObject private var language: LanguageStore

    let activity: ReportActivity
    let reference: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("近 12 周活跃度", "Activity · 12 Weeks"))
                    .font(.system(size: 10, weight: .black))
                Spacer()
                Text(language.text("少", "Less"))
                    .foregroundStyle(DeckTheme.muted)
                ForEach(0..<4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(color(level: level))
                        .frame(width: 8, height: 8)
                }
                Text(language.text("多", "More"))
                    .foregroundStyle(DeckTheme.muted)
            }
            .font(.system(size: 7, weight: .bold))

            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<ReportActivity.weeks, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { day in
                            let item = activity.days[week * 7 + day]
                            RoundedRectangle(cornerRadius: 2.5)
                                .fill(item.date > reference ? DeckTheme.panelRaised.opacity(0.35) : color(level: item.level))
                                .aspectRatio(1, contentMode: .fit)
                                .help(helpText(for: item))
                        }
                    }
                }
            }
        }
        .deckPanel(radius: 11, padding: 13)
    }

    private func color(level: Int) -> Color {
        switch level {
        case 0: return DeckTheme.panelRaised
        case 1: return DeckTheme.cyan.opacity(0.25)
        case 2: return DeckTheme.cyan.opacity(0.48)
        case 3: return DeckTheme.cyan.opacity(0.72)
        default: return DeckTheme.cyan
        }
    }

    private func helpText(for item: ReportActivity.Day) -> String {
        let date = item.date.formatted(.dateTime.year().month().day())
        let minutes = item.focusSeconds / 60
        return language.current == .simplifiedChinese
            ? "\(date)：完成 \(item.completed) 项，专注 \(minutes) 分钟"
            : "\(date): \(item.completed) completed, \(minutes) focus minutes"
    }
}

private struct DirectionDistribution: View {
    @EnvironmentObject private var language: LanguageStore
    let tasks: [TaskItem]

    private var rows: [(String, Int)] {
        Dictionary(grouping: tasks, by: \.normalizedDirection)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.1 > $1.1 }
            .prefix(4)
            .map { $0 }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text("方向完成分布", "Completion by Direction"))
                .font(.system(size: 10, weight: .black))

            if rows.isEmpty {
                Text(language.text("完成任务后自动生成", "Generated after you complete tasks"))
                    .font(.system(size: 8))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(rows, id: \.0) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(row.0 == "未分类" ? language.text("未分类", "Uncategorized") : row.0).lineLimit(1)
                            Spacer()
                            Text("\(row.1)")
                        }
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DeckTheme.muted)

                        GeometryReader { geometry in
                            ZStack(alignment: .leading) {
                                Capsule().fill(DeckTheme.panelRaised)
                                Capsule()
                                    .fill(DeckTheme.cyan)
                                    .frame(width: geometry.size.width * CGFloat(row.1) / CGFloat(max(1, rows.first?.1 ?? 1)))
                            }
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
        .deckPanel(radius: 11, padding: 13)
    }
}

private struct FocusLogRow: View {
    let session: FocusSession

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(DeckTheme.cyan)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.taskTitle)
                    .font(.system(size: 8, weight: .semibold))
                    .lineLimit(1)
                Text(session.endedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 7))
                    .foregroundStyle(DeckTheme.muted)
                if let note = session.note {
                    Text(note)
                        .font(.system(size: 7, weight: .medium))
                        .foregroundStyle(DeckTheme.text.opacity(0.82))
                        .lineLimit(2)
                }
            }
            Spacer()
            Text(ReportActivity.duration(session.durationSeconds))
                .font(.system(size: 9, weight: .black))
                .foregroundStyle(DeckTheme.cyan)
        }
        .padding(9)
        .background(DeckTheme.panel.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private struct CompletedLogRow: View {
    @EnvironmentObject private var language: LanguageStore
    let task: TaskItem
    let comparison: EstimateComparison

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(DeckTheme.lime)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(task.title)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(2)
                Text(comparison.description(in: language.current))
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(task.displayDirection(in: language.current).uppercased()).lineLimit(1)
                    Spacer()
                    Text(task.completedAt?.formatted(date: .omitted, time: .shortened) ?? "")
                }
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(DeckTheme.muted)
            }
        }
        .padding(10)
        .background(DeckTheme.panel.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private enum HistoryScope: String, CaseIterable {
    case all = "All", today = "Today", week = "Week", month = "Month"

    func records(
        _ sessions: [FocusSession], matching query: String, now: Date = Date(), timeZone: TimeZone = .current
    ) -> [FocusSession] {
        var calendar = DayStamp.gregorian(timeZone)
        calendar.firstWeekday = 2
        let interval: DateInterval?
        switch self {
        case .all: interval = nil
        case .today: interval = calendar.dateInterval(of: .day, for: now)
        case .week: interval = calendar.dateInterval(of: .weekOfYear, for: now)
        case .month: interval = calendar.dateInterval(of: .month, for: now)
        }
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // Periods select whole originals. Report slices can have different times and durations.
        return sessions.filter { record in
            if let interval {
                let point = record.startedAt == record.endedAt
                guard record.startedAt < interval.end,
                      point ? record.startedAt >= interval.start : record.endedAt > interval.start else { return false }
            }
            return search.isEmpty || record.taskTitle.localizedCaseInsensitiveContains(search)
                || record.direction.localizedCaseInsensitiveContains(search)
                || record.historyDirection.localizedCaseInsensitiveContains(search)
                || record.note?.localizedCaseInsensitiveContains(search) == true
        }.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
            if $0.endedAt != $1.endedAt { return $0.endedAt > $1.endedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

private extension FocusSession {
    var historyDirection: String {
        direction.isEmpty || direction == TaskItem.uncategorizedDirection ? "Uncategorized" : direction
    }
    var historyDuration: String {
        durationSeconds == 0 ? "0s" : ReportActivity.duration(durationSeconds, precise: true).lowercased()
    }

    var historyInterval: String {
        let calendar = DayStamp.gregorian(.current)
        func stamp(_ date: Date) -> String {
            "\(DayStamp.string(date, calendar: calendar)) \(LocalRecordTime.clock(date, in: calendar))"
        }
        return "Start \(stamp(startedAt))    End \(stamp(endedAt))"
    }
}

private struct FocusHistoryView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss
    @State private var scope = HistoryScope.all
    @State private var query = ""
    @State private var editor: FocusRecordDraft?
    @State private var deletion: FocusSession?
    @State private var status = ""
    @State private var failed = false

    var body: some View {
        Group {
            if let editor {
                FocusRecordEditor(draft: editor) { message in
                    self.editor = nil
                    failed = false
                    status = message
                }
            } else {
                history
            }
        }
        .padding(22)
        .frame(width: 640, height: min(600, max(420, (NSScreen.main?.visibleFrame.height ?? 700) - 100)))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .interactiveDismissDisabled(editor != nil)
        .alert("Delete focus record?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { record in
            Button("Delete record", role: .destructive) {
                perform("Record deleted.") { try focus.deleteRecord(expected: record) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text("\(record.taskTitle.prefix(160))\n\(record.historyInterval)\nRecorded \(record.historyDuration)")
        }
    }

    private var history: some View {
        let taskIDs = Set(store.activeTasks.map(\.id))
        let records = scope.records(focus.sessions, matching: query)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Focus history").font(.title2.bold())
                Spacer()
                Button {
                    editor = FocusRecordDraft(active: focus.active)
                } label: {
                    Label("Add record", systemImage: "plus")
                }
                .disabled(taskIDs.isEmpty)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker("Period", selection: $scope) {
                    ForEach(HistoryScope.allCases, id: \.self) { Text($0.rawValue) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 248)
                TextField("Search task, direction, or note", text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Text("\(records.count) of \(focus.sessions.count) records").bold()
                Spacer()
                Text("Full records in local time · Week starts Monday")
                    .foregroundStyle(DeckTheme.muted)
            }
            .font(.caption)
            if taskIDs.isEmpty {
                Text("Create a task before adding a record.").foregroundStyle(DeckTheme.warning)
            }
            if records.isEmpty {
                Text(focus.sessions.isEmpty ? "No focus records yet." : "No matching records.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .foregroundStyle(DeckTheme.muted)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(records) { record in
                            row(record, removed: !taskIDs.contains(record.taskID))
                        }
                    }
                    .padding(.trailing, 10)
                }
            }
            Divider()
            HStack {
                Text(status).font(.callout)
                    .foregroundStyle(failed ? DeckTheme.warning : DeckTheme.lime)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    perform("Last change undone.") { try focus.undoLastRecordChange() }
                } label: {
                    Label("Undo last change", systemImage: "arrow.uturn.backward")
                }
                .disabled(!focus.canUndoRecordChange)
            }
        }
    }

    private func row(_ record: FocusSession, removed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(record.taskTitle).bold().lineLimit(1).help(record.taskTitle)
                if removed { Text("Task removed").foregroundStyle(DeckTheme.warning).font(.caption) }
                Spacer()
                if record.isProtected(by: focus.active) {
                    Label("Timer locked", systemImage: "lock")
                        .foregroundStyle(DeckTheme.warning)
                        .help(FocusRecordError.protected.localizedDescription)
                } else {
                    Button("Edit") { editor = FocusRecordDraft(existing: record) }
                    Button { deletion = record } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("Delete record")
                    .help("Delete record")
                }
            }
            HStack {
                Text(record.historyDirection).lineLimit(1).help(record.historyDirection)
                Spacer()
                Text("Recorded \(record.historyDuration)").bold().foregroundStyle(DeckTheme.cyan)
            }
            Text(record.historyInterval).foregroundStyle(DeckTheme.muted).monospacedDigit()
            if let note = record.note { Text(note).lineLimit(2).help(note) }
        }
        .font(.callout)
        .deckPanel(radius: 10, padding: 12)
    }

    private func perform(_ success: String, operation: () throws -> Void) {
        do {
            try operation()
            failed = false
            status = success
        } catch {
            failed = true
            status = error.localizedDescription
        }
    }
}

private struct LocalRecordTime {
    private let original: Date
    var day: Date
    var time: String

    init(_ date: Date, calendar: Calendar) {
        original = date
        day = DayStamp.date(DayStamp.string(date, calendar: calendar), calendar: calendar) ?? date
        time = Self.clock(date, in: calendar)
    }

    static func clock(_ date: Date, in calendar: Calendar) -> String {
        let fields = calendar.dateComponents([.hour, .minute, .second], from: date)
        return String(format: "%02d:%02d:%02d", fields.hour ?? 0, fields.minute ?? 0, fields.second ?? 0)
    }

    func resolved(in calendar: Calendar) -> Date? {
        // An unchanged field can represent the second occurrence of a repeated local hour.
        if calendar.isDate(day, inSameDayAs: original), time == Self.clock(original, in: calendar) {
            return original
        }
        let fields = time.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.map(\.utf8.count) == [2, 2, 2],
              let hour = Int(fields[0]), let minute = Int(fields[1]), let second = Int(fields[2]) else { return nil }
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = hour
        components.minute = minute
        components.second = second
        guard let date = calendar.date(from: components), calendar.isDate(day, inSameDayAs: date),
              Self.clock(date, in: calendar) == time else { return nil }
        return date
    }
}

private struct FocusRecordDraft {
    let existing: FocusSession?
    let calendar: Calendar
    var taskID: UUID?
    var start: LocalRecordTime
    var end: LocalRecordTime
    var changeTime = false
    var note: String

    init(existing: FocusSession? = nil, active: ActiveFocus? = nil, now: Date = Date(), timeZone: TimeZone = .current) {
        self.existing = existing
        calendar = DayStamp.gregorian(timeZone)
        let latest = min(active?.initiatedAt ?? now, now)
        let suggestedEnd = Date(timeIntervalSince1970: floor(latest.timeIntervalSince1970))
        start = LocalRecordTime(existing?.startedAt ?? suggestedEnd.addingTimeInterval(-1_500), calendar: calendar)
        end = LocalRecordTime(existing?.endedAt ?? suggestedEnd, calendar: calendar)
        note = existing?.note ?? ""
    }

    private var keepsTimes: Bool {
        guard let existing else { return false }
        return !changeTime || (start.resolved(in: calendar) == existing.startedAt
            && end.resolved(in: calendar) == existing.endedAt)
    }

    var hasChanges: Bool {
        guard let existing else { return taskID != nil }
        return existing.withNote(note) != existing || !keepsTimes
    }

    var durationPreview: String? {
        if let existing, keepsTimes { return existing.historyDuration }
        guard let from = start.resolved(in: calendar), let to = end.resolved(in: calendar) else { return nil }
        let seconds = floor(to.timeIntervalSince1970) - floor(from.timeIntervalSince1970)
        guard (1...Double(Int32.max)).contains(seconds) else { return nil }
        return ReportActivity.duration(Int(seconds), precise: true).lowercased()
    }

    @MainActor
    func save(to focus: FocusStore) throws {
        if let existing, keepsTimes {
            try focus.editRecord(expected: existing, note: note)
            return
        }
        guard let from = start.resolved(in: calendar), let to = end.resolved(in: calendar) else {
            throw InvalidClockTime()
        }
        if let existing {
            try focus.editRecord(expected: existing, start: from, end: to, note: note)
        } else {
            guard let taskID else { throw FocusRecordError.missingTask }
            try focus.addRecord(taskID: taskID, start: from, end: to, note: note)
        }
    }

    private struct InvalidClockTime: LocalizedError {
        var errorDescription: String? { "Enter a valid local time in 24-hour HH:mm:ss format." }
    }
}

private struct FocusRecordEditor: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @State var draft: FocusRecordDraft
    let close: (String) -> Void
    @State private var issue: String?

    var body: some View {
        let locked = draft.existing?.isProtected(by: focus.active) == true
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.existing == nil ? "Add focus record" : "Edit focus record").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let record = draft.existing {
                        Text(record.taskTitle).bold().lineLimit(2).help(record.taskTitle)
                        Text(record.historyInterval).monospacedDigit()
                        Text("Recorded \(record.historyDuration) · \(record.historyDirection)")
                            .foregroundStyle(DeckTheme.cyan)
                            .lineLimit(2)
                            .help(record.historyDirection)
                        Toggle("Change start or end", isOn: $draft.changeTime)
                    } else {
                        HistoryTaskPicker(tasks: store.activeTasks, selection: $draft.taskID)
                    }
                    if draft.existing == nil || draft.changeTime {
                        Text("Local time · \(draft.calendar.timeZone.identifier) · 24-hour HH:mm:ss")
                            .foregroundStyle(DeckTheme.muted)
                        timeRow("Start", value: $draft.start)
                        timeRow("End", value: $draft.end)
                        if let duration = draft.durationPreview {
                            Text("Duration on save · \(duration)").bold().foregroundStyle(DeckTheme.cyan)
                        }
                        Text("New times recalculate duration. Avoid overlaps and future times.")
                            .font(.callout).foregroundStyle(DeckTheme.muted)
                    } else {
                        Text("Editing only the note keeps the original times and recorded duration.")
                            .font(.callout).foregroundStyle(DeckTheme.muted)
                    }
                    Text("Note").bold()
                    TextEditor(text: $draft.note)
                        .accessibilityLabel("Note")
                        .frame(height: 90)
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(DeckTheme.border))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            }
            if locked || issue != nil {
                Text(locked ? FocusRecordError.protected.localizedDescription : issue ?? "")
                    .foregroundStyle(DeckTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { close("") }.keyboardShortcut(.cancelAction)
                Button("Save record", action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(locked || !draft.hasChanges)
            }
        }
    }

    private func save() {
        do {
            try draft.save(to: focus)
            close(draft.existing == nil ? "Record added." : "Record saved.")
        } catch {
            issue = error.localizedDescription
        }
    }

    private func timeRow(_ label: String, value: Binding<LocalRecordTime>) -> some View {
        HStack(spacing: 12) {
            Text(label).frame(width: 42, alignment: .leading)
            DatePicker("\(label) date", selection: value.day, displayedComponents: .date)
                .datePickerStyle(.field)
                .labelsHidden()
                .environment(\.calendar, draft.calendar)
                .environment(\.timeZone, draft.calendar.timeZone)
            TextField("HH:mm:ss", text: value.time)
                .accessibilityLabel("\(label) time")
                .textFieldStyle(.roundedBorder)
                .monospacedDigit()
                .frame(width: 105)
            Text(DayStamp.string(value.wrappedValue.day, calendar: draft.calendar))
                .foregroundStyle(DeckTheme.muted)
                .monospacedDigit()
        }
    }
}

private struct HistoryTaskPicker: View {
    let tasks: [TaskItem]
    @Binding var selection: UUID?

    var body: some View {
        let labels = tasks.map(Self.label)
        let counts = Dictionary(grouping: labels, by: { $0 }).mapValues(\.count)
        return Picker("Task", selection: $selection) {
            Text("Choose a task").tag(UUID?.none)
            ForEach(Array(zip(tasks, labels)), id: \.0.id) { task, label in
                let suffix = counts[label] == 1 ? "" : " · \(task.id.uuidString.suffix(8))"
                Text(label + suffix).tag(Optional(task.id))
            }
        }
    }

    private static func label(_ task: TaskItem) -> String {
        let date = task.dueAt ?? task.completedAt ?? task.createdAt
        let kind = task.dueAt != nil ? "Plan" : task.isCompleted ? "Done" : "Created"
        let completed = task.isCompleted && task.dueAt != nil ? " · Done" : ""
        let clock = LocalRecordTime.clock(date, in: DayStamp.gregorian(.current)).prefix(5)
        return "\(task.title) · \(kind) \(DayStamp.string(date)) \(clock)\(completed) · \(task.displayDirection(in: .english))"
    }
}
