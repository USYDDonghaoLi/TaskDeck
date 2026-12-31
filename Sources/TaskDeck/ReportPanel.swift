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
    @State private var showingWeek = false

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
                    Button { showingWeek = true } label: {
                        HStack {
                            Label(language.text("周目标与复盘", "Weekly goals & review"), systemImage: "target")
                            Spacer()
                            Image(systemName: "chevron.right")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DeckTheme.cyan)
                        .frame(minHeight: 26)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    metrics(report: report, focusSeconds: focusSeconds, streak: streak)
                    if !report.completed.isEmpty {
                        divider
                        EstimateReviewSection(review: EstimateReview(completed: report.completed, activity: activity))
                    }
                    divider
                    ActivityHeatmap(activity: activity, reference: reference)
                    if !report.completed.isEmpty {
                        divider
                        DirectionDistribution(tasks: report.completed)
                    }
                    if !focusSessions.isEmpty {
                        divider
                        VStack(alignment: .leading, spacing: 12) {
                            sectionHeader(title: language.text("专注记录", "Focus sessions"), count: focusSessions.count)
                            ForEach(focusSessions.prefix(6)) { session in
                                FocusLogRow(session: session)
                            }
                        }
                    }
                    divider
                    VStack(alignment: .leading, spacing: 12) {
                        sectionHeader(title: language.text("已完成记录", "Completed tasks"), count: report.completedCount)
                        if report.completed.isEmpty {
                            Text(language.text("此周期暂无完成记录", "No completed tasks in this period"))
                                .font(.system(size: 12))
                                .foregroundStyle(DeckTheme.muted)
                        } else {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(report.completed) { task in
                                    CompletedLogRow(task: task, comparison: activity.comparison(for: task))
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
            }
        }
        .fontDesign(.default)
        .background(DeckTheme.panel)
        .sheet(isPresented: $showingWeek) { WeeklyReviewView() }
        .sheet(isPresented: $showingHistory) {
            FocusHistoryView()
                .environmentObject(store)
                .environmentObject(focus)
                .environmentObject(language)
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

    private var divider: some View {
        Rectangle().fill(DeckTheme.border).frame(height: 1)
    }

    private func metrics(report: ReportSnapshot, focusSeconds: Int, streak: Int) -> some View {
        let note = language.text(
            "本期专注包含未完成任务。已完成任务的累计专注包含此前投入。",
            "Period focus includes unfinished work. Completed task totals include time from earlier periods."
        )
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())],
                      alignment: .leading, spacing: 16) {
                ReportMetric(
                    value: "\(report.completedCount)", label: language.text("已完成", "Completed"),
                    color: report.completedCount > 0 ? DeckTheme.lime : DeckTheme.muted
                )
                ReportMetric(
                    value: durationText(seconds: focusSeconds).lowercased(), label: language.text("本期专注", "Period focus"),
                    color: focusSeconds > 0 ? DeckTheme.cyan : DeckTheme.muted
                )
                ReportMetric(
                    value: language.format("%d 天", streak == 1 ? "%d day" : "%d days", streak),
                    label: language.text("连续完成", "Streak"),
                    color: streak > 0 ? DeckTheme.text : DeckTheme.muted
                )
                ReportMetric(
                    value: durationText(minutes: report.estimatedMinutes).lowercased(),
                    label: language.text("已完成任务最新估时", "Latest est. · done"),
                    color: report.estimatedMinutes > 0 ? DeckTheme.text : DeckTheme.muted
                )
            }
            if focusSeconds > 0 || report.completedCount > 0 {
                Text(note)
                    .font(.system(size: 11))
                    .lineSpacing(2)
                    .foregroundStyle(DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(note)
    }

    private func header(report: ReportSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                Text(language.text("活动报告", "Activity report"))
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button(action: exportPDF) {
                    Image(systemName: pdfExported ? "checkmark" : "arrow.down.doc")
                        .foregroundStyle(pdfExported ? DeckTheme.lime : DeckTheme.muted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(language.text("导出 PDF 报告", "Export PDF report"))
                .help(language.text("导出排版 PDF 报告", "Export a formatted PDF report"))

                Button(action: copyReport) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copied ? DeckTheme.lime : DeckTheme.muted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(language.text("复制 Markdown 报告", "Copy Markdown report"))
                .help(language.text("复制 Markdown 报告", "Copy Markdown report"))
            }
            .font(.system(size: 13, weight: .medium))

            HStack(spacing: 0) {
                ForEach(ReportPeriod.allCases) { item in
                    Button { period = item } label: {
                        Text(item.title(in: language.current))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(period == item ? DeckTheme.cyan : DeckTheme.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(period == item ? DeckTheme.cyan : DeckTheme.border)
                                    .frame(height: period == item ? 2 : 1)
                            }
                    }
                    .accessibilityAddTraits(period == item ? .isSelected : [])
                }
            }

            HStack(spacing: 6) {
                Text(intervalText(for: report))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DeckTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Button { showingHistory = true } label: {
                    let title = language.text("专注记录", "Focus history")
                    ViewThatFits(in: .horizontal) {
                        Label(title, systemImage: "clock.arrow.circlepath").fixedSize()
                        Image(systemName: "clock.arrow.circlepath")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.text)
                    .frame(minWidth: 26, minHeight: 26)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(language.text("专注记录", "Focus history"))
                .help(language.text("查看或更正专注记录", "View or correct focus records"))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text("\(count)")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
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

private struct ReportMetric: View {
    let value: String
    let label: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
            Text(value)
                .font(.system(size: 19, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct EstimateReviewSection: View {
    @EnvironmentObject private var language: LanguageStore
    let review: EstimateReview

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(language.text("估时复盘", "Estimate review"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(review.coverage(in: language.current))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(DeckTheme.muted)
            }
            if let totals = review.totals, let difference = totals.difference {
                Text(difference)
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                Text(totals.times(in: language.current))
                    .font(.system(size: 11).monospacedDigit())
            }
            if review.trackedCount < review.completedCount {
                Text(language.text("未计时的任务不参与比较。", "Tasks without focus records are excluded."))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ActivityHeatmap: View {
    @EnvironmentObject private var language: LanguageStore

    let activity: ReportActivity
    let reference: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                Text(language.text("近 12 周活跃度", "Activity · 12 weeks"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DeckTheme.text)
                Spacer(minLength: 2)
                Text(language.text("少", "Less"))
                ForEach(0...4, id: \.self) { level in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(color(level: level))
                        .frame(width: 8, height: 8)
                }
                Text(language.text("多", "More"))
            }
            .font(.system(size: 11))
            .foregroundStyle(DeckTheme.muted)

            HStack(alignment: .top, spacing: 4) {
                ForEach(0..<ReportActivity.weeks, id: \.self) { week in
                    VStack(spacing: 4) {
                        ForEach(0..<7, id: \.self) { day in
                            let item = activity.days[week * 7 + day]
                            let tile = RoundedRectangle(cornerRadius: 3)
                            tile.fill(item.date > reference ? DeckTheme.panelRaised.opacity(0.35) : color(level: item.level))
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    if Calendar.current.isDate(item.date, inSameDayAs: reference) {
                                        tile.strokeBorder(DeckTheme.text, lineWidth: 1)
                                    }
                                }
                                .help(helpText(for: item))
                                .accessibilityLabel(helpText(for: item))
                        }
                    }
                }
            }
        }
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
        let groups = Dictionary(grouping: tasks, by: \.normalizedDirection)
        var counts: [(String, Int)] = groups.map { ($0.key, $0.value.count) }
        counts.sort { left, right in
            if left.1 != right.1 { return left.1 > right.1 }
            return left.0 < right.0
        }
        return Array(counts.prefix(4))
    }

    var body: some View {
        let ranked = rows
        let maximum = max(1, ranked.first?.1 ?? 1)
        VStack(alignment: .leading, spacing: 10) {
            Text(language.text("方向完成分布", "Completed by direction"))
                .font(.system(size: 13, weight: .semibold))
            ForEach(ranked, id: \.0) { row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(row.0 == TaskItem.uncategorizedDirection ? language.text("未分类", "Uncategorized") : row.0)
                            .lineLimit(1)
                        Spacer()
                        Text("\(row.1)").monospacedDigit()
                    }
                    .font(.system(size: 12))
                    GeometryReader { geometry in
                        Capsule().fill(DeckTheme.panelRaised)
                            .overlay(alignment: .leading) {
                                Capsule()
                                    .fill(DeckTheme.cyan)
                                    .frame(width: geometry.size.width * CGFloat(row.1) / CGFloat(maximum))
                            }
                    }
                    .frame(height: 3)
                }
            }
        }
    }
}

private struct FocusLogRow: View {
    let session: FocusSession

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
                .frame(width: 14, height: 16)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(session.taskTitle)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .help(session.taskTitle)
                    Spacer(minLength: 0)
                    Text(ReportActivity.duration(session.durationSeconds).lowercased())
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .fixedSize()
                }
                Text(session.endedAt.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(DeckTheme.muted)
                if let note = session.note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(DeckTheme.muted)
                        .lineLimit(2)
                        .help(note)
                }
            }
        }
    }
}

private struct CompletedLogRow: View {
    @EnvironmentObject private var language: LanguageStore
    let task: TaskItem
    let comparison: EstimateComparison

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DeckTheme.lime)
                .frame(width: 14, height: 16)
            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(2)
                    .help(task.title)
                HStack {
                    Text(task.displayDirection(in: language.current)).lineLimit(1)
                    Spacer()
                    Text(task.completedAt?.formatted(date: .omitted, time: .shortened) ?? "")
                        .fontDesign(.monospaced)
                        .fixedSize()
                }
                Text(comparison.description(in: language.current))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(DeckTheme.muted)
            }
            .font(.system(size: 11))
        }
    }
}

private enum HistoryScope: String, CaseIterable {
    case all = "All", today = "Today", week = "Week", month = "Month"

    func title(in language: AppLanguage) -> String {
        guard language == .simplifiedChinese else { return rawValue }
        switch self {
        case .all: return "全部"
        case .today: return "今日"
        case .week: return "本周"
        case .month: return "本月"
        }
    }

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
                || record.historyDirection(in: .english).localizedCaseInsensitiveContains(search)
                || record.historyDirection(in: .simplifiedChinese).localizedCaseInsensitiveContains(search)
                || record.note?.localizedCaseInsensitiveContains(search) == true
        }.sorted {
            if $0.startedAt != $1.startedAt { return $0.startedAt > $1.startedAt }
            if $0.endedAt != $1.endedAt { return $0.endedAt > $1.endedAt }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

private extension FocusSession {
    func historyDirection(in language: AppLanguage) -> String {
        if direction.isEmpty || direction == TaskItem.uncategorizedDirection {
            return language == .simplifiedChinese ? TaskItem.uncategorizedDirection : "Uncategorized"
        }
        return direction
    }
    var historyDuration: String {
        durationSeconds == 0 ? "0s" : ReportActivity.duration(durationSeconds, precise: true).lowercased()
    }

    var historyInterval: String {
        let calendar = DayStamp.gregorian(.current)
        func stamp(_ date: Date) -> String {
            "\(DayStamp.string(date, calendar: calendar)) \(LocalTimeInput.clock(date, in: calendar))"
        }
        return "\(stamp(startedAt)) → \(stamp(endedAt))"
    }
}

private struct FocusHistoryView: View {
    @EnvironmentObject private var language: LanguageStore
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
        .alert(language.text("删除这条专注记录？", "Delete focus record?"), isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { record in
            Button(language.text("删除记录", "Delete record"), role: .destructive) {
                perform(language.text("已删除记录。", "Record deleted.")) { try focus.deleteRecord(expected: record) }
            }
            Button(language.text("取消", "Cancel"), role: .cancel) {}
        } message: { record in
            Text("\(record.taskTitle.prefix(160))\n\(record.historyInterval)\n\(record.historyDuration)")
        }
    }

    private var history: some View {
        let taskIDs = Set(store.activeTasks.map(\.id))
        let records = scope.records(focus.sessions, matching: query)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(language.text("专注记录", "Focus history")).font(.title2.bold())
                Spacer()
                Button {
                    editor = FocusRecordDraft(active: focus.active)
                } label: {
                    Label(language.text("添加记录", "Add record"), systemImage: "plus")
                }
                .disabled(taskIDs.isEmpty)
                Button(language.text("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack {
                Picker(language.text("时间范围", "Period"), selection: $scope) {
                    ForEach(HistoryScope.allCases, id: \.self) { Text($0.title(in: language.current)) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 248)
                TextField(language.text("搜索任务、方向或备注", "Search task, direction, or note"), text: $query)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Text(language.format("%d / %d 条记录", "%d of %d records", records.count, focus.sessions.count))
                    .monospacedDigit().bold()
                Spacer()
                Text(language.text("完整记录按本地时间显示 · 每周从周一开始", "Full records in local time · Week starts Monday"))
                    .foregroundStyle(DeckTheme.muted)
            }
            .font(.caption)
            if taskIDs.isEmpty {
                Text(language.text("请先创建任务，再添加专注记录。", "Create a task before adding a record.")).foregroundStyle(DeckTheme.muted)
            }
            if records.isEmpty {
                Text(focus.sessions.isEmpty
                    ? language.text("还没有专注记录。", "No focus records yet.")
                    : language.text("没有匹配的记录。", "No matching records."))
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
                    perform(language.text("已撤销上一次修改。", "Last change undone.")) { try focus.undoLastRecordChange() }
                } label: {
                    Label(language.text("撤销上一次修改", "Undo last change"), systemImage: "arrow.uturn.backward")
                }
                .disabled(!focus.canUndoRecordChange)
            }
        }
    }

    private func row(_ record: FocusSession, removed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(record.taskTitle).bold().lineLimit(1).help(record.taskTitle)
                if removed { Text(language.text("任务已移除", "Task removed")).foregroundStyle(DeckTheme.warning).font(.caption) }
                Spacer()
                if record.isProtected(by: focus.active) {
                    Label(language.text("计时中", "Timer locked"), systemImage: "lock")
                        .foregroundStyle(DeckTheme.warning)
                        .help(FocusRecordError.protected.localizedDescription)
                } else {
                    Button(language.text("编辑", "Edit")) { editor = FocusRecordDraft(existing: record) }
                    Button { deletion = record } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel(language.text("删除记录", "Delete record"))
                    .help(language.text("删除记录", "Delete record"))
                }
            }
            HStack {
                Text(record.historyDirection(in: language.current)).lineLimit(1).help(record.historyDirection(in: language.current))
                Spacer()
                Text(record.historyDuration).fontDesign(.monospaced).bold().foregroundStyle(DeckTheme.cyan)
            }
            Text(record.historyInterval).foregroundStyle(DeckTheme.muted).monospacedDigit()
            if let note = record.note { Text(note).lineLimit(2).help(note) }
        }
        .font(.callout)
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(DeckTheme.border).frame(height: 1) }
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

struct LocalTimeInput {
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
    var start: LocalTimeInput
    var end: LocalTimeInput
    var changeTime = false
    var note: String

    init(existing: FocusSession? = nil, active: ActiveFocus? = nil, now: Date = Date(), timeZone: TimeZone = .current) {
        self.existing = existing
        calendar = DayStamp.gregorian(timeZone)
        let latest = min(active?.initiatedAt ?? now, now)
        let suggestedEnd = Date(timeIntervalSince1970: floor(latest.timeIntervalSince1970))
        start = LocalTimeInput(existing?.startedAt ?? suggestedEnd.addingTimeInterval(-1_500), calendar: calendar)
        end = LocalTimeInput(existing?.endedAt ?? suggestedEnd, calendar: calendar)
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
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @State var draft: FocusRecordDraft
    let close: (String) -> Void
    @State private var issue: String?

    var body: some View {
        let locked = draft.existing?.isProtected(by: focus.active) == true
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.existing == nil
                ? language.text("添加专注记录", "Add focus record")
                : language.text("编辑专注记录", "Edit focus record"))
                .font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let record = draft.existing {
                        Text(record.taskTitle).bold().lineLimit(2).help(record.taskTitle)
                        Text(record.historyInterval).monospacedDigit()
                        Text("\(record.historyDuration) · \(record.historyDirection(in: language.current))")
                            .foregroundStyle(DeckTheme.cyan)
                            .lineLimit(2)
                            .help(record.historyDirection(in: language.current))
                        Toggle(language.text("修改开始或结束时间", "Change start or end"), isOn: $draft.changeTime)
                    } else {
                        HistoryTaskPicker(tasks: store.activeTasks, selection: $draft.taskID)
                    }
                    if draft.existing == nil || draft.changeTime {
                        Text("\(draft.calendar.timeZone.identifier) · HH:mm:ss")
                            .foregroundStyle(DeckTheme.muted)
                        timeRow(language.text("开始", "Start"), value: $draft.start)
                        timeRow(language.text("结束", "End"), value: $draft.end)
                        if let duration = draft.durationPreview {
                            Text(language.text("保存后时长", "Duration on save") + " · " + duration).bold().foregroundStyle(DeckTheme.cyan)
                        }
                        Text(language.text("修改时间后会重新计算时长。时间不能重叠或晚于当前时间。", "New times recalculate duration. Avoid overlaps and future times."))
                            .font(.callout).foregroundStyle(DeckTheme.muted)
                    } else {
                        Text(language.text("仅修改备注会保留原始起止时间和时长。", "Editing only the note keeps the original times and recorded duration."))
                            .font(.callout).foregroundStyle(DeckTheme.muted)
                    }
                    Text(language.text("备注", "Note")).bold()
                    TextEditor(text: $draft.note)
                        .accessibilityLabel(language.text("备注", "Note"))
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
                Button(language.text("取消", "Cancel")) { close("") }.keyboardShortcut(.cancelAction)
                Button(language.text("保存记录", "Save record"), action: save)
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(locked || !draft.hasChanges)
            }
        }
    }

    private func save() {
        do {
            try draft.save(to: focus)
            close(draft.existing == nil ? language.text("已添加记录。", "Record added.") : language.text("已保存记录。", "Record saved."))
        } catch {
            issue = error.localizedDescription
        }
    }

    private func timeRow(_ label: String, value: Binding<LocalTimeInput>) -> some View {
        HStack(spacing: 12) {
            Text(label).frame(width: 42, alignment: .leading)
            DatePicker(language.text("\(label)日期", "\(label) date"), selection: value.day, displayedComponents: .date)
                .datePickerStyle(.field)
                .labelsHidden()
                .environment(\.calendar, draft.calendar)
                .environment(\.timeZone, draft.calendar.timeZone)
            TextField("HH:mm:ss", text: value.time)
                .accessibilityLabel(language.text("\(label)时间", "\(label) time"))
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
    @EnvironmentObject private var language: LanguageStore
    let tasks: [TaskItem]
    @Binding var selection: UUID?

    var body: some View {
        let labels = tasks.map { label($0) }
        let counts = Dictionary(grouping: labels, by: { $0 }).mapValues(\.count)
        return Picker(language.text("任务", "Task"), selection: $selection) {
            Text(language.text("请选择任务", "Choose a task")).tag(UUID?.none)
            ForEach(Array(zip(tasks, labels)), id: \.0.id) { task, label in
                let suffix = counts[label] == 1 ? "" : " · \(task.id.uuidString.suffix(8))"
                Text(label + suffix).tag(Optional(task.id))
            }
        }
    }

    private func label(_ task: TaskItem) -> String {
        let date = task.dueAt ?? task.completedAt ?? task.createdAt
        let kind = task.dueAt != nil
            ? language.text("计划", "Plan")
            : task.isCompleted ? language.text("完成", "Done") : language.text("创建", "Created")
        let completed = task.isCompleted && task.dueAt != nil ? language.text(" · 已完成", " · Done") : ""
        let clock = LocalTimeInput.clock(date, in: DayStamp.gregorian(.current)).prefix(5)
        return "\(task.title) · \(kind) \(DayStamp.string(date)) \(clock)\(completed) · \(task.displayDirection(in: language.current))"
    }
}

private struct WeeklyReviewView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss
    @State private var goals: WeeklyGoals?
    @State private var query = ""
    @State private var error = false
    @State private var editing: TaskItem?

    var body: some View {
        let report = WeeklyReview(tasks: store.tasks, sessions: focus.sessions, activeID: focus.active?.taskID, now: Date())
        let size = NSScreen.main?.visibleFrame.size ?? CGSize(width: 980, height: 760)
        VStack(spacing: 0) {
            HStack {
                Text(language.text("周目标与复盘", "Weekly goals & review")).font(.headline)
                Text(language.text("周一 ", "Mon ") + report.week).foregroundStyle(DeckTheme.muted).monospacedDigit()
                Spacer()
                Button(language.text("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(18)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if error {
                            Text(language.text("目标发生变化，请刷新后重试。", "Goals changed. Refresh and try again."))
                                .foregroundStyle(DeckTheme.warning)
                            Button(language.text("刷新", "Refresh")) { reload() }
                        }
                        if let goals, goals.week == report.week { goalList(goals) }
                        Divider()
                        staleTasks(report.stale)
                    }
                    .padding(18)
                }
                .frame(width: 332).background(DeckTheme.panel)
                Divider()
                ScrollView {
                    analysis(report)
                        .padding(18)
                }
            }
        }
        .frame(width: min(820, size.width - 60), height: min(580, size.height - 99))
        .font(.system(size: 13))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .sheet(item: $editing) { item in
            TaskComposerView(editingTask: item, filter: .allTasks, selectedDirection: nil)
        }
        .onReceive(store.$tasks) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: WeeklyGoals.didChange)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reload() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reload() }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold))
    }

    private func note(_ zh: String, _ en: String) -> some View {
        Text(language.text(zh, en)).font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func goalList(_ goals: WeeklyGoals) -> some View {
        let current = goals.current.compactMap { id in store.activeTasks.first { $0.id == id } }
        let prior = goals.unfinished.compactMap { id in store.pendingTasks.first { $0.id == id } }
        let choices = store.pendingTasks.filter {
            !goals.current.contains($0.id) && !goals.unfinished.contains($0.id) &&
                (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
                 || $0.direction.localizedCaseInsensitiveContains(query))
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                heading(language.text("本周目标", "This week's goals"))
                Spacer()
                Text(language.format("已完成 %d/%d", "%d/%d done", current.filter(\.isCompleted).count, current.count))
                    .monospacedDigit().foregroundStyle(DeckTheme.cyan)
            }
            note("从待办选三项以内。箭头可顺延到下周，移除会同时取消顺延，原计划不变。",
                 "Choose up to three tasks. The arrow carries a goal to next week. Removing it cancels carryover. Plans stay fixed.")
            ForEach(current) { task in
                HStack(spacing: 7) {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "target")
                        .foregroundStyle(task.isCompleted ? DeckTheme.lime : DeckTheme.cyan)
                    Text(task.title).lineLimit(2).help(task.title)
                    Spacer(minLength: 0)
                    if !task.isCompleted {
                        let carried = goals.upcoming.contains(task.id)
                        let label = carried ? language.text("取消顺延", "Cancel carryover") : language.text("顺延到下周", "Carry to next week")
                        Button { update(task.id, carry: true) } label: {
                            Image(systemName: carried ? "checkmark.circle.fill" : "arrow.right.circle")
                                .frame(width: 26, height: 28)
                        }
                        .foregroundStyle(carried ? DeckTheme.lime : DeckTheme.cyan)
                        .accessibilityLabel(label + " " + task.title).help(label)
                    }
                    Button { update(task.id) } label: {
                        Image(systemName: "xmark").frame(width: 22, height: 28)
                    }
                    .accessibilityLabel(language.text("移除目标 ", "Remove goal ") + task.title)
                }
                .buttonStyle(.plain)
            }
            if current.count < WeeklyGoals.limit {
                if !prior.isEmpty {
                    heading(language.text("上周未完成", "Unfinished last week"))
                    ForEach(prior) { candidate($0) }
                }
                TextField(language.text("搜索待办或方向", "Search tasks or directions"), text: $query)
                    .textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(choices) { candidate($0) }
                        if choices.isEmpty { note("暂无可选任务", "No matches") }
                    }
                }
                .frame(height: 116)
            }
        }
    }

    private func candidate(_ task: TaskItem) -> some View {
        Button { update(task.id) } label: {
            HStack {
                Image(systemName: "plus").foregroundStyle(DeckTheme.cyan)
                Text(task.title).lineLimit(1).help(task.title)
                Spacer(minLength: 0)
                Text(DailyPlan.duration(task.estimatedMinutes)).monospacedDigit().foregroundStyle(DeckTheme.muted)
            }
            .frame(minHeight: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("加入本周目标 ", "Add weekly goal ") + task.title)
    }

    private func staleTasks(_ tasks: [TaskItem]) -> some View {
        LazyVStack(alignment: .leading, spacing: 9) {
            heading(language.format("搁置任务 · %d", "Stalled tasks · %d", tasks.count))
            note("至少 14 天未计时的待办，排除未来计划和当前计时任务。点击可编辑。",
                 "Open for 14+ days without recent focus. Excludes future plans and the active timer. Select a task to edit.")
            ForEach(tasks) { item in
                Button { editing = item } label: {
                    HStack {
                        Text(item.title).lineLimit(2)
                        Spacer()
                        Image(systemName: "pencil").foregroundStyle(DeckTheme.cyan)
                    }.frame(minHeight: 26).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private func analysis(_ report: WeeklyReview) -> some View {
        let peak = max(1, report.periods.max() ?? 0)
        return VStack(alignment: .leading, spacing: 12) {
            WeeklyCommitmentPanel { editing = $0 }
            Divider()
            heading(language.text("本周方向分布", "By direction this week"))
            note("计划按本周排期的当前估时统计，实际按计时记录中的方向统计，只含已保存的片段。",
                 "Plan uses current estimates for this week's scheduled work. Actual uses saved focus segments and their recorded directions.")
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 9) {
                GridRow {
                    Text(language.text("方向", "Direction"))
                    Text(language.text("计划", "Planned"))
                    Text(language.text("实际", "Actual"))
                }.foregroundStyle(DeckTheme.muted)
                ForEach(report.directions) { row in
                    GridRow {
                        Text(row.id == TaskItem.uncategorizedDirection ? language.text("未分类", "Uncategorized") : row.id)
                            .lineLimit(2).help(row.id).frame(maxWidth: .infinity, alignment: .leading)
                        Text(DailyPlan.duration(row.plannedMinutes))
                        Text(ReportActivity.duration(row.focusSeconds, precise: true).lowercased()).foregroundStyle(DeckTheme.cyan)
                    }
                }
            }.monospacedDigit()
            if report.directions.isEmpty { note("暂无计划和计时记录。", "No plans or saved focus yet.") }
            Divider()
            heading(language.text("本周专注时段", "Recorded focus by time of day"))
            ForEach(0..<4, id: \.self) { index in
                HStack {
                    Text(String(format: "%02d–%02d", index * 6, index * 6 + 6))
                    ProgressView(value: Double(report.periods[index]), total: Double(peak)).tint(DeckTheme.cyan)
                    Text(ReportActivity.duration(report.periods[index], precise: true).lowercased())
                        .frame(minWidth: 68, alignment: .trailing)
                }.monospacedDigit()
            }
            Divider()
            heading(language.text("近四周完成情况", "Completions over four weeks"))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                GridRow {
                    Text(language.text("周一", "Monday"))
                    Text(language.text("已计时", "Tracked"))
                    Text(language.text("估时偏差", "Variance"))
                    Text(language.text("延期 / 有日期", "Late / Dated"))
                }.foregroundStyle(DeckTheme.muted)
                ForEach(report.trends) { row in
                    GridRow {
                        Text(row.id)
                        Text(String(row.tracked))
                        Text(row.delta.map { String(format: "%+d%%", $0) } ?? "—")
                        Text(row.dated == 0 ? "—" : "\(row.late)/\(row.dated)")
                    }
                }
            }.monospacedDigit().font(.system(size: 12))
            note("按完成周统计，偏差为有计时任务的累计用时相对初始估时的差值比例。延期指完成日晚于当前截止日，未设截止日时用计划日。破折号表示无样本。",
                 "Grouped by completion week. Variance compares lifetime focus with original estimates for tracked tasks. Late means finished after the current deadline, or plan day if no deadline. A dash means no sample.")
        }
    }

    private func read() throws -> (WeeklyGoals, [TaskItem]) {
        let state = try TaskDatabase(url: store.databaseURL, readOnly: true).loadScheduleState()
        return (WeeklyGoals(now: Date(), workspace: state.workspace, tasks: state.tasks), state.tasks)
    }

    private func reload() {
        do { goals = try read().0; error = false } catch { goals = nil; self.error = true }
    }

    private func update(_ id: UUID, carry: Bool = false) {
        do {
            var (latest, tasks) = try read()
            guard latest == goals, let task = tasks.first(where: { $0.id == id }), latest.toggle(task, carry: carry) else {
                goals = latest
                error = true
                return
            }
            goals = latest
            error = false
        } catch { self.error = true }
    }
}

private struct WeeklyCommitmentPanel: View {
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    var edit: (TaskItem) -> Void

    private struct Proposal: Identifiable {
        let id = UUID()
        let plan: WeeklyCommitment
        let workspace: String?
    }
    @State private var proposed: Proposal?
    @State private var history: [WeeklyCommitment] = []
    @State private var copiedWeek: String?
    @State private var includeRoutines = true
    @State private var offset = 0
    @State private var error = false
    @State private var scheduling: TaskItem?

    var body: some View {
        let weeks = WeeklyCommitment.weeks(at: Date())
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("周计划对照", "Weekly plan comparison"))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Picker(language.text("对照周", "Comparison week"), selection: $offset) {
                    ForEach(weeks.indices, id: \.self) { i in
                        Text((i == 0 ? language.text("本周 · ", "This week · ") : "") + DayStamp.string(weeks[i])).tag(i)
                    }
                }
                .labelsHidden().frame(width: 192)
            }
            if error {
                Text(language.text("计划已变更或无法读取，请刷新后重试。", "The plan changed or is unavailable. Refresh and try again."))
                    .foregroundStyle(DeckTheme.warning)
                Button(language.text("刷新", "Refresh")) { load() }
            } else if weeks.indices.contains(offset) {
                let comparison = WeeklyComparison(weekStart: weeks[offset], history: history,
                                                  tasks: store.tasks, sessions: focus.sessions)
                summary(comparison)
                if !comparison.projects.isEmpty { projectDetails(comparison.projects) }
                if let breakdown = comparison.breakdown {
                    effortDetails(breakdown, report: comparison)
                }
                if comparison.saved == nil && offset == 0 {
                    let forecast = WeeklyCommitment(tasks: store.tasks, now: Date())
                    if let count = forecast.routines?.count, count > 0 {
                        Toggle(language.format("将 %d 次预计例行纳入承诺 · %@", "Include %d projected repeats · %@",
                                               count, DailyPlan.duration(forecast.routineMinutes)), isOn: $includeRoutines)
                            .toggleStyle(.checkbox)
                        Text(language.text("仅含固定重复。按完成日重复的任务不计入预计。",
                                           "Fixed repeats only. Completion-based repeats are excluded."))
                            .font(.caption).foregroundStyle(DeckTheme.muted)
                    }
                    if let count = forecast.projects?.count {
                        Text(language.format("同时保存 %d 个项目的成员编号与交付时间。", "Includes membership IDs and deadlines for %d projects.", count))
                            .font(.caption).foregroundStyle(DeckTheme.muted)
                    }
                    Button {
                        let plan = includeRoutines ? forecast : WeeklyCommitment(tasks: store.tasks, now: Date(), includeRoutines: false)
                        proposed = Proposal(plan: plan, workspace: store.dailyWorkspace)
                    } label: {
                        Label(language.text("保存本周承诺", "Save this week's plan"), systemImage: "bookmark")
                    }
                    .buttonStyle(.bordered).tint(DeckTheme.cyan)
                }
                if !comparison.changes.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(comparison.changes) { changeRow($0) }
                        }
                    }.frame(height: min(148, CGFloat(comparison.changes.count * 54)))
                }
            }
        }
        .alert(item: $proposed) { proposal in
            Alert(title: Text(language.text("保存本周承诺？", "Save this week's plan?")),
                  message: Text(language.format("%d 个任务 + %d 次预计例行 · 共 %@。本周仅保存一次，之后改期不会改写承诺。仅存于本机，替换导入 JSON 时会重置。",
                                                "%d tasks + %d projected repeats · %@ total. Save once on this Mac. Rescheduling keeps this plan. Replacing the workspace with JSON resets it.",
                                                proposal.plan.items.count, proposal.plan.routines?.count ?? 0, DailyPlan.duration(proposal.plan.minutes))),
                  primaryButton: .default(Text(language.text("确认保存", "Confirm"))) { save(proposal) },
                  secondaryButton: .cancel(Text(language.text("取消", "Cancel"))))
        }
        .sheet(item: $scheduling) { task in
            SmartScheduleView(preselected: [task.id]) { _ in }
        }
        .onReceive(store.$tasks) { _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: WeeklyCommitment.didChange)) { _ in load() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in offset = 0; load() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in offset = 0; load() }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(DeckTheme.muted)
            Text(value).font(.system(size: 14, weight: .semibold, design: .monospaced))
                .foregroundStyle(DeckTheme.cyan).lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func summary(_ report: WeeklyComparison) -> some View {
        HStack(spacing: 8) {
            metric(language.text("已承诺", "Committed"),
                   report.saved.map { DailyPlan.duration($0.minutes) } ?? language.text("未记录", "Not saved"))
            metric(language.text("最新安排", "Latest"), DailyPlan.duration(report.latest))
            metric(language.text("实际专注", "Actual"), WeeklyComparison.duration(report.actual, in: language.current))
        }.padding(10).background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 7))
        if let saved = report.saved {
            if saved.routineMinutes > 0 {
                Text(language.format("承诺含预计例行 %@。最新安排只含已生成的任务。",
                                     "Commitment includes %@ of projected repeats. Latest counts existing tasks only.",
                                     DailyPlan.duration(saved.routineMinutes)))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
            }
            let removed = report.changes.filter { $0.current == 0 && $0.task != nil }.count
            let missing = report.changes.filter { $0.task == nil }.count
            Text(saved.savedDay + language.format(" 已确认 · 移出 %d · 新增 %d · 不可用 %d",
                                                  " saved · %d moved out · %d added · %d unavailable", removed, report.added, missing))
                .font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
        }
        Text(language.text("按时段开始日统计，实际只含已保存的计时。多周标记表示多次承诺且仍未完成。",
                           "Blocks count by start date. Actual includes saved sessions. Repeat flags mark open tasks committed in multiple weeks."))
            .font(.caption).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func projectDetails(_ projects: [ProjectWeek]) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 6) {
                Text(language.text("统计时间 ", "As of ") + Date().formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
                Text(language.text("承诺与专注按保存时的项目归类。预测与剩余未排按当前时段和已存计时计算，未核对外部日历。未记录的承诺不回填。",
                                   "Saved membership groups commitments and focus. Live forecasts and unbooked work use existing bookings and saved timers, without external calendars. Missing baselines stay unknown."))
                    .font(.caption).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(projects) { row in
                            let labels = row.labels(in: language.current)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(labels.title).lineLimit(2).help(labels.title)
                                Text(labels.effort).font(.caption.monospacedDigit())
                                Text(labels.outlook).font(.caption.monospacedDigit())
                                    .foregroundStyle(row.attention ? DeckTheme.warning : DeckTheme.muted)
                            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                            Divider()
                        }
                    }
                }.frame(height: min(230, CGFloat(projects.count * 106)))
            }.padding(.vertical, 5)
        } label: {
            Text(language.format("项目周复盘 · %d 项待核对", "Project review · %d to check", projects.filter(\.attention).count))
                .font(.system(size: 13, weight: .medium))
        }
    }

    private func effortDetails(_ breakdown: WeeklyComparison.Breakdown, report: WeeklyComparison) -> some View {
        let hasRoutines = (report.saved?.routineMinutes ?? 0) > 0
        return DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    metric(hasRoutines ? language.text("原任务已记录", "Original tasks") : language.text("承诺内已记录", "Recorded on commitments"),
                           WeeklyComparison.duration(breakdown.committedSeconds, in: language.current))
                    if hasRoutines {
                        metric(language.text("例行已记录", "Routines"),
                               WeeklyComparison.duration(breakdown.routineSeconds, in: language.current))
                    }
                    metric(language.text("临时投入", "Incidental"),
                           WeeklyComparison.duration(breakdown.incidentalSeconds, in: language.current))
                }
                Text(language.text("按保存时的任务归类，显示当前完成状态。",
                                   "Grouped by the saved plan. Status is current."))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
                if !breakdown.rows.isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(breakdown.rows) { row in
                                let label = row.label(in: language.current)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(label.title).lineLimit(1).help(label.title)
                                    Text(label.detail).font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }.frame(height: min(160, CGFloat(breakdown.rows.count * 48)))
                }
                Button {
                    guard let text = report.markdown(in: language.current) else { return }
                    NSPasteboard.general.clearContents()
                    if NSPasteboard.general.setString(text, forType: .string) {
                        copiedWeek = report.saved?.week
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedWeek = nil }
                    }
                } label: {
                    Text(copiedWeek == report.saved?.week ? language.text("已复制", "Copied")
                         : language.text("复制周对照 Markdown", "Copy comparison as Markdown"))
                }.buttonStyle(.bordered).controlSize(.small)
            }.padding(.vertical, 6)
        } label: {
            Text(hasRoutines ? language.text("原任务、例行与临时投入", "Original, routine and incidental focus")
                             : language.text("承诺内与临时投入", "Committed and incidental focus"))
                .font(.system(size: 13, weight: .medium))
        }
    }

    private func changeRow(_ change: WeeklyComparison.Change) -> some View {
        let open = change.task?.isCompleted == false
        let flag = open && change.weeks > 1 ? language.format(" · 已承诺 %d 周", " · %d saved weeks", change.weeks) : ""
        let detail = DailyPlan.duration(change.original) + " → " + DailyPlan.duration(change.current) + flag
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text(change.task?.title ?? language.text("任务已删除或不可用", "Deleted or unavailable task")).lineLimit(1)
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
            }
            Spacer(minLength: 0)
            if let task = change.task, open, focus.active?.taskID != task.id {
                Button(language.text("编辑", "Edit")) { edit(task) }
                if !task.scheduleLocked {
                    Button(language.text("重排", "Replan")) { scheduling = task }
                }
            }
        }.frame(minHeight: 40).buttonStyle(.bordered).controlSize(.small)
    }

    private func load() {
        do {
            let db = try TaskDatabase(url: store.databaseURL, readOnly: true)
            history = try WeeklyCommitment.decode(db.weeklyCommitmentData())
            error = false
        } catch { history = []; self.error = true }
    }

    private func save(_ proposal: Proposal) {
        do {
            try proposal.plan.save(to: TaskDatabase(url: store.databaseURL), workspace: proposal.workspace, now: Date())
        } catch { self.error = true }
    }
}
