import AppKit
import SwiftUI
import EventKit
import UniformTypeIdentifiers

private enum PlannerText {
    static func clock(_ date: Date, calendar: Calendar) -> String {
        let value = LocalTimeInput.clock(date, in: calendar)
        return value.hasSuffix(":00") ? String(value.prefix(5)) : value
    }

    static func stamp(_ date: Date, calendar: Calendar) -> String {
        "\(DayStamp.string(date, calendar: calendar)) \(localTime(date, calendar: calendar))"
    }

    static func localTime(_ date: Date, calendar: Calendar) -> String {
        let time = clock(date, calendar: calendar)
        guard calendar.dateInterval(of: .day, for: date)?.duration != 86_400,
              let zone = calendar.timeZone.abbreviation(for: date) else { return time }
        return "\(time) \(zone)"
    }

    static func span(_ task: TaskItem, calendar: Calendar, language: AppLanguage) -> String {
        guard let start = task.dueAt else { return TaskFilter.inbox.title(in: language) }
        if !task.plannedBlocks.isEmpty {
            return task.plannedBlocks.map { part in
                let finish = calendar.isDate(part.startAt, inSameDayAs: part.end)
                    ? localTime(part.end, calendar: calendar) : stamp(part.end, calendar: calendar)
                return "\(stamp(part.startAt, calendar: calendar)) – \(finish)"
            }.joined(separator: "\n")
        }
        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
        let finish = calendar.isDate(start, inSameDayAs: end)
            ? localTime(end, calendar: calendar) : stamp(end, calendar: calendar)
        return "\(stamp(start, calendar: calendar)) – \(finish)"
    }

    static func color(_ task: TaskItem) -> Color {
        switch task.priority {
        case .urgent: return DeckTheme.warning
        case .important: return DeckTheme.cyan
        case .normal: return DeckTheme.muted
        }
    }
}

extension RepeatReservation {
    @MainActor func summary(_ language: LanguageStore, calendar: Calendar = .current) -> String {
        let label = task.recurrenceFromCompletion ? language.text("可能重复", "Possible repeat")
            : language.text("预计重复", "Projected repeat")
        return label + " · " + task.title + " · " + PlannerText.stamp(start, calendar: calendar)
    }
}

private struct PlannerDay: Identifiable {
    let date: Date
    let end: Date
    let blocks: [PlanBlock]
    let repeats: [RepeatReservation]
    var id: Date { date }
    var minutes: Int { Int(end.timeIntervalSince(date) / 60) }

    // Drawing follows elapsed minutes. Repeated local hours have separate rows.
    func offset(_ instant: Date) -> CGFloat {
        CGFloat(instant.timeIntervalSince(date) / 60)
    }

    func slot(at offset: CGFloat, calendar: Calendar) -> Date? {
        guard offset.isFinite, offset >= 0, offset < CGFloat(minutes) else { return nil }
        let elapsed = min(Int((offset / 15).rounded()) * 15, minutes - 15)
        let instant = date.addingTimeInterval(Double(elapsed) * 60)
        let wallMinute = calendar.component(.hour, from: instant) * 60 + calendar.component(.minute, from: instant)
        return Planner.slot(on: date, minute: wallMinute, calendar: calendar)
    }
}

private struct PlannerRange {
    let days: [PlannerDay]
    let planned: [TaskItem]
    let overlaps: Set<UUID>
    let hasInbox: Bool

    init(containing date: Date, week: Bool, tasks: [TaskItem], calendar: Calendar) {
        days = Planner.days(containing: date, week: week, calendar: calendar).compactMap { day in
            guard let interval = calendar.dateInterval(of: .day, for: day) else { return nil }
            return PlannerDay(
                date: interval.start, end: interval.end,
                blocks: Planner.blocks(tasks: tasks, on: day, calendar: calendar),
                repeats: Planner.repeats(tasks, in: interval, now: Date(), calendar: calendar)
            )
        }
        var seen: Set<UUID> = []
        let blocks = days.flatMap(\.blocks)
        planned = blocks.compactMap { seen.insert($0.task.id).inserted ? $0.task : nil }
        overlaps = Set(blocks.filter(\.hasConflicts).map(\.task.id))
        hasInbox = tasks.contains { $0.dueAt == nil }
    }
}

private struct PlannerDraft {
    let task: TaskItem
    var input: LocalTimeInput

    init(_ task: TaskItem, start: Date, calendar: Calendar) {
        self.task = task
        input = LocalTimeInput(start, calendar: calendar)
    }

    func resolved(in calendar: Calendar) -> Date? {
        var value = input
        if value.time.utf8.count == 5 { value.time += ":00" }
        return value.resolved(in: calendar)
    }
}

private struct PlannerPreview {
    let task: TaskItem
    let start: Date
    var end: Date { start.addingTimeInterval(Double(task.estimatedMinutes) * 60) }
}

// No calendar is read before the person opens the picker, grants access and
// selects a source. Keep only its ID and a short-lived cache of busy intervals.
@MainActor
final class CalendarAvailability: ObservableObject {
    static let shared = CalendarAvailability()
    @Published private(set) var selected = Set<String>()
    @Published private(set) var requesting = false
    @Published private(set) var denied = false
    @Published private(set) var revision = 0
    private var source: EKEventStore?
    private var cached: (bounds: DateInterval, busy: [DateInterval])?

    var connected: Bool {
        guard source != nil else { return false }
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14, *) { return status == .fullAccess }
        return status == .authorized
    }

    var calendars: [EKCalendar] {
        connected ? source?.calendars(for: .event) ?? [] : []
    }

    func request() {
        guard !requesting else { return }
        guard Bundle.main.object(forInfoDictionaryKey: "NSCalendarsUsageDescription") != nil,
              Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil else {
            denied = true
            return
        }
        let eventStore = source ?? EKEventStore()
        source = eventStore
        requesting = true
        let response: @Sendable (Bool, Error?) -> Void = { [weak self] granted, _ in
            Task { @MainActor in
                guard let self else { return }
                self.requesting = false
                self.denied = !granted
                self.refresh()
            }
        }
        if #available(macOS 14, *) {
            eventStore.requestFullAccessToEvents(completion: response)
        } else {
            eventStore.requestAccess(to: .event, completion: response)
        }
    }

    func set(_ id: String, enabled: Bool) {
        if enabled { selected.insert(id) } else { selected.remove(id) }
        refresh()
    }

    func clear() {
        selected.removeAll()
        source = nil
        denied = false
        refresh()
    }

    func refresh() {
        cached = nil
        revision &+= 1
    }

    func intervals(in bounds: DateInterval, fresh: Bool = false) -> [DateInterval]? {
        guard !selected.isEmpty else { return [] }
        guard let source, connected else { return nil }
        if !fresh, let cached, cached.bounds == bounds { return cached.busy }
        let sources = calendars.filter { selected.contains($0.calendarIdentifier) }
        guard sources.count == selected.count else { return nil }
        let predicate = source.predicateForEvents(withStart: bounds.start, end: bounds.end, calendars: sources)
        let events = source.events(matching: predicate)
        let spans = events.compactMap { event -> DateInterval? in
            guard event.availability != .free, event.status != .canceled,
                  let start = event.startDate, let end = event.endDate, start < end else { return nil }
            return DateInterval(start: start, end: end)
        }
        let busy = CalendarExchange.busy(spans, within: bounds)
        cached = (bounds, busy)
        return busy
    }
}

extension CalendarAvailability {
    func review(_ task: TaskItem, at start: Date, tasks: [TaskItem], focus: FocusStore,
                calendar: Calendar = .current, fresh: Bool = true) -> Planner.RepeatReview {
        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
        let dayEnd = calendar.dateInterval(of: .day, for: start)?.end ?? end
        let spans = intervals(in: DateInterval(start: start, end: max(end, dayEnd)), fresh: fresh)
        var result = Planner.repeatReview(for: task, at: start, tasks: tasks, busy: spans ?? [], calendar: calendar,
                                          activeID: focus.active?.taskID, focusUntil: focus.runningGoalEnd)
        if spans == nil {
            result.calendarUnavailable = true
            result.alternative = nil
        }
        return result
    }

    func scope(_ language: LanguageStore) -> String {
        selected.isEmpty ? language.text("未选择日历，仅检查 TaskDeck。", "No calendars selected. Checking TaskDeck only.")
            : language.text("检查 TaskDeck 和所选日历。", "Checking TaskDeck and selected calendars.")
    }
}

extension Planner.RepeatReview {
    @MainActor func summary(_ language: LanguageStore, calendar: Calendar = .current,
                            showScope: Bool = true, showAlternative: Bool = true) -> String {
        var lines = [String]()
        if calendarUnavailable {
            lines.append(language.text("无法核对所选日历，仅检查了 TaskDeck。", "Selected calendars unavailable. Checked TaskDeck only."))
        } else if showScope {
            lines.append(CalendarAvailability.shared.scope(language))
        }
        if let risk = deliveryRisk {
            lines.append(risk.name + language.text(" · 晚于交付时间 ", " · Past delivery ") + PlannerText.stamp(risk.deadlineAt, calendar: calendar))
        }
        if violatesOrder {
            lines.append(language.text("请核对项目顺序，或先安排前置任务。", "Check project order or schedule the prerequisite first."))
        }
        if waiting {
            lines.append(language.text("计划早于最早可开始时间。", "Plan is before the earliest start."))
        }
        for item in details {
            let name: String
            switch item.source {
            case let .task(_, title): name = title
            case .calendar: name = language.text("日历忙时", "Calendar busy time")
            case .focus: name = language.text("运行中计时", "Running timer")
            }
            lines.append(name + language.format(" · 重叠 %d 分钟", " · %d min overlap", item.minutes))
        }
        for hit in hits {
            lines.append(hit.summary(language, calendar: calendar) +
                         language.format(" · 重叠 %d 分钟", " · %d min overlap", minutes(for: hit)))
        }
        if showAlternative, let alternative {
            lines.append(language.text("下个空档 · ", "Next open time · ") + PlannerText.localTime(alternative, calendar: calendar))
        }
        return lines.joined(separator: "\n")
    }
}

private struct CalendarSettings: View {
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var store: TaskStore
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var titles = false
    @State private var message = ""
    let bounds: DateInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(language.text("日历忙时", "Calendar availability"), systemImage: "calendar")
                .font(.headline)
            Text(language.text("系统读取权限名称为“完全访问”。仅查询所选日历的忙时，不写入日历。选择仅保留到退出应用。",
                               "macOS calls read access Full Access. TaskDeck uses busy times only and never writes to calendars. Selections last until you quit."))
                .font(.callout).foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if availability.connected {
                let calendars = availability.calendars
                if calendars.isEmpty {
                    Text(language.text("没有可用的日历", "No calendars available"))
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(calendars, id: \.calendarIdentifier) { calendar in
                                let id = calendar.calendarIdentifier
                                Toggle(calendar.title, isOn: Binding(
                                    get: { availability.selected.contains(id) },
                                    set: { availability.set(id, enabled: $0) }
                                )).toggleStyle(.checkbox)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: min(135, CGFloat(calendars.count * 30)))
                }
            } else {
                Button(language.text("选择系统日历…", "Choose calendars…")) { availability.request() }
                    .disabled(availability.requesting)
                if availability.denied || !availability.selected.isEmpty {
                    Text(language.text("请在系统设置的隐私与安全性中检查日历权限，或清除选择。",
                                       "Check Calendar access in Privacy & Security or clear the selection."))
                        .foregroundStyle(DeckTheme.warning)
                }
            }
            if availability.connected || !availability.selected.isEmpty {
                Button(language.text("清除选择并停止读取", "Clear selection and stop reading")) { availability.clear() }
                    .disabled(availability.requesting)
            }
            Divider()
            Text(language.text("导出当前视图内未完成的任务时段。跨天时段会完整导出，不含外部事件。",
                               "Export open task blocks in this view. Overnight blocks stay whole. External events are excluded."))
                .font(.callout).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
            Toggle(language.text("包含任务标题", "Include task titles"), isOn: $titles)
            Button(language.text("导出计划为 .ics…", "Export plan as .ics…")) { exportPlan() }
            if !message.isEmpty { Text(message).foregroundStyle(DeckTheme.warning) }
        }
        .padding(16).frame(width: 330)
    }

    private func exportPlan() {
        message = ""
        guard let text = CalendarExchange.export(tasks: store.pendingTasks, within: bounds, titles: titles) else {
            message = language.text("当前视图没有可导出的时段。", "No blocks to export in this view.")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "ics") ?? .data]
        panel.nameFieldStringValue = "TaskDeck-\(DayStamp.string(bounds.start, calendar: .current)).ics"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try text.write(to: url, atomically: true, encoding: .utf8) }
        catch { message = language.text("日历文件保存失败。", "Could not save the calendar file.") }
    }
}

struct PlannerView: View {
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss

    @State private var calendar = DayStamp.gregorian(.current)
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var showCalendars = false
    @State private var anchor = Date()
    @State private var week = false
    @State private var inbox = false
    @State private var query = ""
    @State private var draft: PlannerDraft?
    @State private var onlyThis = true
    @State private var feedback = ""
    @State private var failed = false

    var body: some View {
        let tasks = store.pendingTasks
        let range = PlannerRange(containing: anchor, week: week, tasks: tasks, calendar: calendar)
        let bounds = DateInterval(start: range.days.first?.date ?? anchor, end: range.days.last?.end ?? anchor)
        let busy = availability.intervals(in: bounds)
        let unscheduled = tasks.filter { $0.dueAt == nil }
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1_020, height: 710)
        VStack(spacing: 0) {
            toolbar(bounds)
            if busy == nil {
                Text(language.text("无法读取所选日历，请检查权限或清除选择。",
                                   "Selected calendars unavailable. Check access or clear your selection."))
                    .foregroundStyle(DeckTheme.warning)
            }
            Rectangle().fill(DeckTheme.border).frame(height: 1)
            HStack(spacing: 0) {
                PlannerTimeline(
                    range: range, anchor: anchor, calendar: calendar, busy: busy ?? [], selection: draft?.task,
                    preview: preview, showDay: { anchor = $0; week = false },
                    select: { select($0) }, propose: propose, startFocus: startFocus
                )
                Rectangle().fill(DeckTheme.border).frame(width: 1)
                VStack(alignment: .leading, spacing: 12) {
                    if let draft {
                        editor(binding(for: draft), tasks: tasks)
                            .id(draft.task.id)
                    } else {
                        chooser(range: range, unscheduled: unscheduled)
                    }
                    if !feedback.isEmpty {
                        Text(feedback)
                            .font(.callout)
                            .foregroundStyle(failed ? DeckTheme.warning : DeckTheme.lime)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(width: 284)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(DeckTheme.panel)
            }
        }
        .frame(width: min(900, max(760, screen.width - 80)), height: min(610, max(470, screen.height - 90)))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .fontDesign(.default)
        .environment(\.locale, language.current.locale)
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in availability.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in availability.refresh() }
        .onAppear { availability.refresh() }
    }

    private func toolbar(_ bounds: DateInterval) -> some View {
        HStack(spacing: 10) {
            Label(language.text("日程", "Planner"), systemImage: "calendar")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(DeckTheme.text)
            Spacer()
            Picker(language.text("时间范围", "Time span"), selection: $week) {
                Text(ReportPeriod.day.title(in: language.current)).tag(false)
                Text(ReportPeriod.week.title(in: language.current)).tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 128)
            Button(language.text("今天", "Today")) { anchor = Date() }
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(week ? language.text("上一周", "Previous week") : language.text("前一天", "Previous day"))
            DatePicker(language.text("所选日期", "Selected day"), selection: $anchor, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.field)
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel(week ? language.text("下一周", "Next week") : language.text("后一天", "Next day"))
            Spacer()
            Button { showCalendars = true } label: {
                Image(systemName: availability.selected.isEmpty ? "calendar.badge.plus" : "calendar.badge.checkmark")
            }
            .help(language.text("日历忙时与导出", "Calendar availability and export"))
            .accessibilityLabel(language.text("日历忙时与导出", "Calendar availability and export"))
            .popover(isPresented: $showCalendars) { CalendarSettings(bounds: bounds) }
            SmartScheduleButton { day in
                anchor = day
                draft = nil
                query = ""
                inbox = false
                feedback = ""
            }
            Button(language.text("完成", "Done")) { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .background(DeckTheme.panel)
    }

    private func step(_ delta: Int) {
        guard let date = calendar.date(byAdding: .day, value: delta * (week ? 7 : 1), to: anchor),
              DayStamp.isValid(DayStamp.string(date, calendar: calendar)) else { return }
        anchor = date
    }

    private var preview: PlannerPreview? {
        guard let draft, let start = draft.resolved(in: calendar), start != draft.task.dueAt,
              Planner.canPlace(draft.task, at: start, calendar: calendar) else { return nil }
        return PlannerPreview(task: draft.task, start: start)
    }

    // A date field can read its binding while AppKit is removing the editor.
    private func binding(for current: PlannerDraft) -> Binding<PlannerDraft> {
        Binding(
            get: { draft.flatMap { $0.task.id == current.task.id ? $0 : nil } ?? current },
            set: { if draft?.task.id == current.task.id { draft = $0 } }
        )
    }

    private func select(_ task: TaskItem, start: Date? = nil) {
        let now = Date()
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let suggested = calendar.isDate(now, inSameDayAs: anchor) ? min(1_425, (minute / 15 + 1) * 15) : 540
        let suggestedSlot = Planner.slot(on: anchor, minute: suggested, calendar: calendar) ?? anchor
        let target = start ?? task.dueAt ?? max(suggestedSlot, task.availableAt ?? .distantPast)
        onlyThis = true
        draft = PlannerDraft(task, start: target, calendar: calendar)
        feedback = ""
        failed = false
    }

    private func propose(_ task: TaskItem, start: Date?) {
        guard let start else {
            failed = true
            feedback = language.text("请拖到当天的时间范围内，或在右侧输入时间。", "Drop inside a day or enter a time in the editor.")
            return
        }
        select(task, start: start)
    }

    private func chooser(range: PlannerRange, unscheduled: [TaskItem]) -> some View {
        let entries = inbox ? unscheduled : range.planned
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = entries.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                || $0.displayDirection(in: .english).localizedCaseInsensitiveContains(search)
                || $0.displayDirection(in: language.current).localizedCaseInsensitiveContains(search)
        }
        return VStack(alignment: .leading, spacing: 12) {
            Picker(language.text("任务", "Tasks"), selection: $inbox) {
                Text(language.format("已计划 %d", "Planned %d", range.planned.count)).tag(false)
                Text(language.format("收件箱 %d", "Inbox %d", unscheduled.count)).tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField(language.text("搜索任务或方向", "Search tasks or directions"), text: $query)
                .textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: inbox ? "tray" : "calendar")
                        .font(.title)
                    Text(!search.isEmpty
                        ? language.text("找不到匹配的任务。", "No matching tasks.")
                        : inbox ? language.text("收件箱为空。", "Inbox is empty.")
                        : language.text("此时段没有安排任务。", "No planned tasks here."))
                    if !inbox && !unscheduled.isEmpty {
                        Button(language.text("从收件箱安排任务", "Schedule from Inbox")) { inbox = true; query = "" }
                    }
                }
                .font(.callout)
                .foregroundStyle(DeckTheme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(matches) { task in
                            taskRow(task, conflict: range.overlaps.contains(task.id))
                        }
                    }
                    .padding(.trailing, 5)
                }
            }
            Text(language.text("选择任一方向的待办任务，预览新的计划时间。", "Select any open task to preview a new time. All directions are included."))
                .font(.caption)
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func taskRow(_ task: TaskItem, conflict: Bool) -> some View {
        let late = task.lastPlanStart.map { $0 < Date() } ?? false
        return Button { select(task) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(task.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if late {
                        Text(language.text("已逾期", "Late"))
                            .foregroundStyle(DeckTheme.warning)
                            .fixedSize()
                    }
                    if conflict {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityLabel(language.text("与其他任务重叠", "Overlaps another task"))
                            .foregroundStyle(DeckTheme.warning)
                    }
                }
                if task.dueAt != nil {
                    Text(PlannerText.span(task, calendar: calendar, language: language.current))
                        .fontDesign(.monospaced)
                        .foregroundStyle(DeckTheme.muted)
                }
                HStack(spacing: 8) {
                    Text(task.displayDirection(in: language.current)).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(task.priority.title(in: language.current))
                        .foregroundStyle(PlannerText.color(task))
                        .fixedSize()
                    Text("\(task.estimatedMinutes)m").fontDesign(.monospaced).fixedSize()
                }
                .foregroundStyle(DeckTheme.muted)
            }
            .font(.system(size: 11))
            .padding(.vertical, 9)
            .overlay(alignment: .bottom) { Rectangle().fill(DeckTheme.border).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(task.title)
    }

    private func startFocus(_ task: TaskItem, part: ScheduledPart) {
        guard focus.startBlock(task, part: part) else {
            failed = true
            feedback = language.text("请先结束计时并确认当前计划未变。", "Finish the current timer and check that the plan is unchanged.")
            return
        }
        dismiss()
    }

    @ViewBuilder
    private func blockActions(_ task: TaskItem, stale: Bool) -> some View {
        if task.dueAt != nil {
            if focus.active != nil {
                Text(language.text("请先结束当前计时再专注新时段。", "Finish the current timer before starting a block."))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
            } else {
                let parts = task.scheduleParts
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    let remaining = focus.remainingBlockSeconds(task, part: part)
                    Button {
                        startFocus(task, part: part)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label((remaining == nil ? language.text("专注这一段", "Focus this block")
                                                   : language.text("继续这一段", "Resume block"))
                                   + "  \(index + 1)/\(parts.count)", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(DeckTheme.cyan)
                            Text(PlannerText.stamp(part.startAt, calendar: calendar) + " · "
                                 + (remaining.map(FocusConsoleView.formatDuration) ?? "\(part.minutes)m"))
                                .font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                        .background(DeckTheme.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain).disabled(stale)
                }
            }
        }
    }

    private func projection(_ task: TaskItem, at start: Date?, tasks: [TaskItem]) -> Planner.RepeatReview {
        guard let start, Planner.canPlace(task, at: start, calendar: calendar) else {
            return Planner.RepeatReview(hits: [], alternative: nil)
        }
        return availability.review(task, at: start, tasks: tasks, focus: focus, calendar: calendar, fresh: false)
    }

    private func repeatMove(_ task: TaskItem, to start: Date) -> some View {
        var proposed = task
        proposed.moveOccurrence(to: start, onlyThis: onlyThis, calendar: calendar)
        let dates = task.recurrence.previewDates(
            start: start, interval: task.recurrenceInterval, fromCompletion: task.recurrenceFromCompletion,
            anchor: proposed.recurrenceAnchorDay, origin: proposed.recurrenceOriginAt, calendar: calendar
        )
        return VStack(alignment: .leading, spacing: 5) {
            Picker(language.text("改期范围", "Move"), selection: $onlyThis) {
                Text(language.text("仅这一次", "Only this occurrence")).tag(true)
                Text(language.text("本次及以后", "This and future occurrences")).tag(false)
            }
            Text(language.text("后续三次（假定按时完成）", "Next three if completed on plan"))
            Text(dates.map { PlannerText.stamp($0, calendar: calendar) }.joined(separator: "  ·  "))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(DeckTheme.cyan)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func editor(_ binding: Binding<PlannerDraft>, tasks: [TaskItem]) -> some View {
        let task = binding.wrappedValue.task
        let start = binding.wrappedValue.resolved(in: calendar)
        let stale = !tasks.contains { $0.id == task.id && TaskStore.matchesBlock($0, task) }
        let conflicts = start.map { Planner.conflicts(for: task, at: $0, tasks: tasks) } ?? []
        let valid = start.map { $0 == task.dueAt || Planner.canPlace(task, at: $0, calendar: calendar) } ?? false
        let forecast = projection(task, at: start, tasks: tasks)
        let clear = conflicts.isEmpty && !forecast.requiresApproval
        let canApply = valid && !stale && start != task.dueAt
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(task.title).font(.headline).lineLimit(3).help(task.title)
                    Text("\(task.displayDirection(in: language.current)) · \(task.priority.title(in: language.current)) · \(task.estimatedMinutes)m")
                        .foregroundStyle(PlannerText.color(task))
                        .lineLimit(2)
                    Text(PlannerText.span(task, calendar: calendar, language: language.current))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DeckTheme.muted)
                    blockActions(task, stale: stale)
                    Divider()
                    Text(language.text("拟定开始时间", "Proposed start")).font(.callout.bold())
                    HStack(spacing: 8) {
                        DatePicker(language.text("开始日期", "Start date"), selection: binding.input.day, displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.field)
                        TextField("HH:mm:ss", text: binding.input.time)
                            .fontDesign(.monospaced)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(language.text("开始时间", "Start time"))
                            .accessibilityHint(language.text("请用 24 小时制，如 09:15:00。", "Use 24-hour time, for example 09:15:00."))
                            .frame(width: 94)
                    }
                    .disabled(task.scheduleLocked || !task.plannedBlocks.isEmpty)
                    Text(language.text("24 小时制 · HH:mm 或 HH:mm:ss", "24-hour · HH:mm or HH:mm:ss"))
                        .foregroundStyle(DeckTheme.muted)
                    if task.scheduleLocked || !task.plannedBlocks.isEmpty {
                        notice(language.text("请在智能排期中解锁或调整分段计划。", "Use Smart schedule to unlock or reschedule blocks."))
                    } else if stale {
                        notice(language.text("任务已变更或结束，请重新选择。", "This task changed or closed. Select it again."))
                    } else if let start, valid {
                        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(language.text("开始  ", "Start  ") + PlannerText.stamp(start, calendar: calendar))
                            Text(language.text("结束  ", "End    ") + PlannerText.stamp(end, calendar: calendar))
                        }
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(DeckTheme.cyan)
                        if let interval = calendar.dateInterval(of: .day, for: start), interval.duration > 86_400 {
                            Text(language.text("遇到重复的本地时间时，采用第一次出现的时间。", "New times use the first occurrence of a repeated hour."))
                                .foregroundStyle(DeckTheme.muted)
                        }
                        if forecast.requiresApproval || !forecast.hits.isEmpty {
                            notice(forecast.summary(language, calendar: calendar, showAlternative: false))
                        } else {
                            Text(availability.scope(language)).foregroundStyle(DeckTheme.muted)
                        }
                        if let slot = forecast.alternative {
                            Button(language.text("下个空档 · ", "Next open time · ") + PlannerText.localTime(slot, calendar: calendar)) {
                                binding.wrappedValue.input = LocalTimeInput(slot, calendar: calendar)
                            }
                        }
                        if start == task.dueAt {
                            Text(language.text("请选择其他时间。", "Choose a different time.")).foregroundStyle(DeckTheme.muted)
                        }
                        if let available = task.availableAt, start < available {
                            let stamp = PlannerText.stamp(available, calendar: calendar)
                            notice(language.text("手动计划早于最早可开始时间 \(stamp)。", "Manual plan is before the earliest start \(stamp)."))
                        }
                        if task.recurrence != .none && start != task.dueAt { repeatMove(task, to: start) }
                        if let deadline = task.deadlineDay {
                            if task.runsPastDeadline(startingAt: start, calendar: calendar) {
                                notice(language.text("晚于截止日期 \(deadline)。", "Extends beyond deadline \(deadline)."))
                            } else {
                                Text(language.text("截止日期 \(deadline)", "Deadline \(deadline)"))
                            }
                        }
                        if start < Date() { notice(language.text("开始时间已过。", "This start is in the past.")) }
                        if !conflicts.isEmpty {
                            notice(language.format(
                                "与其他 %d 项任务重叠",
                                conflicts.count == 1 ? "Overlaps %d other task" : "Overlaps %d other tasks",
                                conflicts.count
                            ))
                            ForEach(conflicts) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).bold()
                                    Text(PlannerText.span(item, calendar: calendar, language: language.current))
                                        .font(.caption).foregroundStyle(DeckTheme.muted)
                                }
                            }
                        }
                        if let reminder = task.reminderAt {
                            let reminderTime = PlannerText.stamp(reminder, calendar: calendar)
                            Text(language.text("提醒时间保持为 \(reminderTime)。", "Reminder stays at \(reminderTime)."))
                        } else if task.reminderEnabled {
                            Text(language.text("提醒将跟随新计划。", "Reminder follows the new plan."))
                        }
                        if focus.active?.taskID == task.id {
                            Text(language.text("当前计时不变。", "The current timer will stay unchanged."))
                        }
                    } else {
                        notice(language.text("请输入有效本地时间，年份在 1583 到 9999 之间。", "Use an existing local time and dates from 1583 to 9999."))
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            }
            HStack {
                Button(language.text("取消", "Cancel")) { draft = nil; feedback = "" }
                Spacer()
                Button {
                    guard let start else { return }
                    apply(task, start: start, conflicts: conflicts, forecast: forecast)
                } label: {
                    Text(clear || !canApply
                         ? language.text("应用", "Apply")
                         : language.text("仍然移动", "Move anyway"))
                        .font(.callout.bold())
                        .foregroundStyle(DeckTheme.void)
                        .frame(width: 130, height: 30)
                        .background(
                            canApply ? (clear ? DeckTheme.cyan : DeckTheme.warning) : DeckTheme.muted,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canApply)
            }
        }
        .onChange(of: binding.wrappedValue.input.day) { date in
            if !calendar.isDate(date, inSameDayAs: anchor) { anchor = date }
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(DeckTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func apply(_ task: TaskItem, start: Date, conflicts: [TaskItem], forecast: Planner.RepeatReview) {
        guard forecast == availability.review(task, at: start, tasks: store.tasks, focus: focus, calendar: calendar),
              let updated = store.moveBlock(task, to: start, accepting: conflicts, repeats: forecast.firm, onlyThis: onlyThis) else {
            store.refreshFromDisk()
            failed = true
            feedback = language.text("计划已变更，请重新核对任务和冲突后再试。", "The plan changed. Review current tasks and overlaps, then try again.")
            return
        }
        notifications.cancel(for: task)
        notifications.schedule(for: updated)
        draft = nil
        query = ""
        inbox = false
        failed = false
        anchor = start
        let stamp = PlannerText.stamp(start, calendar: calendar)
        feedback = language.text("已安排到 \(stamp)。", "Planned for \(stamp).")
    }
}

struct DailyReviewView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage(DailyPlan.budgetKey) private var budget = DailyPlan.defaultBudget
    @State private var evening = Calendar.current.component(.hour, from: Date()) >= 17
    @State private var picks: DailyTopPicks?
    @State private var query = ""
    @State private var tomorrow: TomorrowSelection?
    @State private var selectionError = false

    private struct TomorrowSelection: Identifiable {
        let id = UUID()
        let ids: Set<UUID>
    }

    private var calendar: Calendar { DayStamp.gregorian(.current) }

    var body: some View {
        let size = NSScreen.main?.visibleFrame.size ?? CGSize(width: 960, height: 740)
        TimelineView(.periodic(from: .now, by: 15)) { context in
            content(now: context.date)
        }
        .frame(width: min(732, max(640, size.width - 110)), height: min(508, max(390, size.height - 130)))
        .font(.system(size: 13))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, language.current.locale)
        .onReceive(store.$tasks) { _ in refreshPicks() }
        .onReceive(NotificationCenter.default.publisher(for: DailyTopPicks.didChange)) { _ in refreshPicks() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshPicks() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in refreshPicks() }
        .sheet(item: $tomorrow) { selected in
            SmartScheduleView(preselected: selected.ids, didApply: { _ in })
        }
    }

    private func content(now: Date) -> some View {
        let today = DayStamp.string(now, calendar: calendar)
        let topIDs = picks?.day == today ? picks?.ids ?? [] : []
        let review = DailyReview(tasks: store.tasks, sessions: focus.sessions, active: focus.active, now: now,
                                 calendar: calendar, topIDs: topIDs, budgetMinutes: budget)
        return VStack(spacing: 0) {
            HStack {
                Text(today).monospacedDigit().foregroundStyle(DeckTheme.muted)
                Spacer()
                Picker(language.text("每日回顾", "Daily review"), selection: $evening) {
                    Text(language.text("早间规划", "Morning plan")).tag(false)
                    Text(language.text("晚间复盘", "Evening review")).tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 250)
                Spacer()
                Button(language.text("完成", "Done")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .frame(height: 54)
            Divider()
            HStack(spacing: 0) {
                priorities(review)
                    .frame(width: 290)
                    .frame(maxHeight: .infinity, alignment: .topLeading)
                    .background(DeckTheme.panel)
                Divider()
                if evening {
                    recap(review)
                } else {
                    overview(review)
                }
            }
        }
    }

    private func priorities(_ review: DailyReview) -> some View {
        let eligible = review.open.filter { task in
            !review.top.contains(where: { $0.id == task.id }) &&
            (query.isEmpty || task.title.localizedCaseInsensitiveContains(query)
                || task.direction.localizedCaseInsensitiveContains(query))
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("今日重点", "Today's top 3")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(language.format("已完成 %d/%d", "%d/%d done", review.topCompleted, review.top.count))
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(review.topCompleted > 0 ? DeckTheme.lime : DeckTheme.muted)
            }
            if selectionError {
                Text(language.text("无法更新今日重点，请重新打开每日回顾。", "Reopen Daily review to refresh your picks."))
                    .foregroundStyle(DeckTheme.warning)
            }
            if review.top.isEmpty {
                Text(language.text("从待办中选择最多 3 项。", "Choose up to three open tasks."))
                    .foregroundStyle(DeckTheme.muted)
            }
            ForEach(review.top) { task in
                HStack(spacing: 8) {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "star.fill")
                        .foregroundStyle(task.isCompleted ? DeckTheme.lime : DeckTheme.cyan)
                        .accessibilityLabel(task.isCompleted ? language.text("已完成", "Completed") : language.text("待办", "Open"))
                    Text(task.title).lineLimit(1).help(task.title)
                    Spacer(minLength: 0)
                    if evening && !task.isCompleted {
                        let carried = picks?.tomorrow?.ids.contains(task.id) == true
                        Button { toggle(task, carry: true) } label: {
                            Image(systemName: carried ? "checkmark.circle.fill" : "arrow.right.circle")
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(carried ? DeckTheme.lime : DeckTheme.cyan)
                        .help(carried ? language.text("取消带到明天", "Remove from tomorrow")
                              : language.text("带到明天，计划不变", "Carry to tomorrow without rescheduling"))
                        .accessibilityLabel((carried ? language.text("取消带到明天 ", "Remove from tomorrow ")
                                             : language.text("带到明天 ", "Carry to tomorrow ")) + task.title)
                    } else if !evening {
                    Button { toggle(task) } label: {
                        Image(systemName: "xmark").frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(DeckTheme.muted)
                    .accessibilityLabel(language.text("移出今日重点 ", "Remove from top 3 ") + task.title)
                    }
                }
            }
            Divider()
            if evening {
                Text(language.text("点箭头把重点带到明天，计划不变。", "Use the arrow to keep a pick tomorrow without changing its plan."))
                    .font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
                ScrollView { pending(review).frame(maxWidth: .infinity, alignment: .leading) }
            } else if review.top.count < DailyTopPicks.limit {
                TextField(language.text("搜索待办或方向", "Search tasks or directions"), text: $query)
                    .textFieldStyle(.roundedBorder)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if eligible.isEmpty { emptyLabel }
                        ForEach(eligible) { task in
                            Button { toggle(task) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "plus").foregroundStyle(DeckTheme.cyan)
                                    Text(task.title).lineLimit(1).help(task.title)
                                    Spacer(minLength: 0)
                                    Text(DailyPlan.duration(task.estimatedMinutes))
                                        .monospacedDigit().foregroundStyle(DeckTheme.muted)
                                }
                                .frame(minHeight: 32)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(language.text("加入今日重点 ", "Add to top 3 ") + task.title)
                            Divider()
                        }
                    }
                }
            } else {
                Text(language.text("移出一项后可重新选择，也会取消带到明天。",
                                   "Removing a pick also removes it from tomorrow."))
                    .font(.system(size: 12))
                    .foregroundStyle(DeckTheme.muted)
            }
        }
        .padding(16)
    }

    private func overview(_ review: DailyReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(language.text("今日安排", "Planned today"), count: review.plan.tasks.count)
            Text(language.text("已安排 ", "Planned ") + DailyPlan.duration(review.plan.plannedMinutes)
                 + language.text("  /  预算 ", "  /  Budget ") + DailyPlan.duration(review.plan.budgetMinutes))
                .monospacedDigit()
                .foregroundStyle(review.plan.excessMinutes > 0 ? DeckTheme.warning : DeckTheme.muted)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    taskGroup(language.text("昨日及此前遗留", "Carried over"), tasks: review.carryover)
                    taskGroup(language.text("已过截止日", "Past deadline"), tasks: review.pastDeadline)
                    taskGroup(language.text("今日截止", "Due today"), tasks: review.dueToday)
                    taskGroup(language.text("今日待办", "Today's open tasks"), tasks: review.plan.pending)
                }
            }
        }
        .padding(16)
    }

    private func taskGroup(_ title: String, tasks: [TaskItem]) -> some View {
        Group {
            heading(title, count: tasks.count)
            if tasks.isEmpty { emptyLabel }
            ForEach(tasks) { task in
                HStack(spacing: 8) {
                    Text(task.title).lineLimit(1).help(task.title)
                    Spacer(minLength: 4)
                    Text(task.visibleStart(on: Date(), calendar: calendar).map { PlannerText.stamp($0, calendar: calendar) }
                         ?? TaskFilter.inbox.title(in: language.current))
                        .font(.system(size: 12)).monospacedDigit().foregroundStyle(DeckTheme.muted)
                }
            }
            Divider()
        }
    }

    private func pending(_ review: DailyReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(language.text("待安排", "Carry forward"), count: review.tomorrowIDs.count)
            Text(language.text("含逾期和今天未完成的计划，排除正在专注或暂停的任务。先预览，确认后再移动。",
                               "Includes overdue and unfinished plans for today, except the running or paused task. Preview before moving."))
                .font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
            Button {
                tomorrow = TomorrowSelection(ids: review.tomorrowIDs)
            } label: {
                Label(language.text("未完成移至明天", "Plan unfinished tasks for tomorrow"), systemImage: "calendar.badge.clock")
                    .font(.system(size: 12, weight: .medium))
                    .frame(minHeight: 28)
            }
            .buttonStyle(.plain)
            .foregroundStyle(review.tomorrowIDs.isEmpty ? DeckTheme.muted : DeckTheme.cyan)
            .disabled(review.tomorrowIDs.isEmpty)
        }
    }

    private func recap(_ review: DailyReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("今日专注", "Focused today")).font(.system(size: 15, weight: .semibold))
                Spacer()
                Text(duration(review.focusSeconds)).monospacedDigit().foregroundStyle(DeckTheme.cyan)
            }
            Text(language.text("今日实际专注 / 当前估时", "Focus today / Current estimate"))
                .font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    heading(language.text("今日完成", "Completed today"), count: review.completedRows.count)
                    if review.completedRows.isEmpty { emptyLabel }
                    ForEach(review.completedRows) { focusRow($0) }
                    Divider()
                    heading(language.text("其他专注", "Other focus"), count: review.otherFocus.count)
                    if review.otherFocus.isEmpty { emptyLabel }
                    ForEach(review.otherFocus) { focusRow($0) }
                }
            }
        }
        .padding(16)
    }

    private func focusRow(_ row: DailyReview.FocusRow) -> some View {
        let actual = row.seconds.map(duration) ?? language.text("未计时", "Untracked")
        let estimate = row.estimatedMinutes.map(DailyPlan.duration) ?? "—"
        return HStack(spacing: 6) {
            Text(row.title).lineLimit(1).help(row.title)
            Spacer(minLength: 0)
            Text(actual + " / " + estimate)
                .font(.system(size: 12)).monospacedDigit().foregroundStyle(DeckTheme.muted)
                .fixedSize()
        }
    }

    private func duration(_ seconds: Int) -> String {
        seconds == 0 ? "0s" : ReportActivity.duration(seconds, precise: true).lowercased()
    }

    private func heading(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).font(.system(size: 13, weight: .semibold))
            Spacer()
            Text(String(count)).monospacedDigit().foregroundStyle(DeckTheme.muted)
        }
    }

    private var emptyLabel: some View {
        Text(language.text("暂无任务", "No tasks")).font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
    }

    private func currentPicks() throws -> (DailyTopPicks, [TaskItem]) {
        let state = try TaskDatabase(url: store.databaseURL, readOnly: true).loadScheduleState()
        let day = DayStamp.string(Date(), calendar: calendar)
        return (DailyTopPicks(day: day, workspace: state.workspace, tasks: state.tasks), state.tasks)
    }

    private func refreshPicks() {
        do {
            let (current, _) = try currentPicks()
            if current != picks { picks = current }
            selectionError = false
        } catch {
            picks = nil
            selectionError = true
        }
    }

    private func toggle(_ task: TaskItem, carry: Bool = false) {
        do {
            var (current, tasks) = try currentPicks()
            guard current == picks, let latest = tasks.first(where: { $0.id == task.id }),
                  (carry ? current.toggleCarry(latest, calendar: calendar) : current.toggle(latest)) else {
                picks = current
                selectionError = true
                return
            }
            picks = current
            selectionError = false
        } catch {
            selectionError = true
        }
    }
}

struct SmartScheduleButton: View {
    @EnvironmentObject private var language: LanguageStore
    @State private var showing = false
    var didApply: (Date) -> Void = { _ in }

    var body: some View {
        Button { showing = true } label: {
            Label(language.text("智能排期", "Smart schedule"), systemImage: "calendar.badge.clock")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DeckTheme.cyan)
                .lineLimit(1)
                .frame(height: 26)
        }
        .buttonStyle(.plain)
        .help(language.text("按优先级为多个任务寻找空档", "Find open slots for several tasks in priority order"))
        .sheet(isPresented: $showing) { SmartScheduleView(didApply: didApply) }
    }
}

private struct WorkHoursEditor: View {
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss
    @State var draft: WorkHours
    let directions: [String]
    let save: (Data) -> Void

    private func field(_ label: String, _ text: Binding<String>, closed: Bool) -> some View {
        HStack {
            Text(label).lineLimit(1).help(label).frame(width: 114, alignment: .leading)
            TextField("09:00-12:00, 14:00-18:00", text: text)
                .font(.system(size: 12, design: .monospaced))
                .accessibilityLabel(label)
            if WorkHours.parse(text.wrappedValue, allowClosed: closed) == nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DeckTheme.warning)
                    .accessibilityLabel(language.text("时段无效", "Invalid hours"))
            }
        }
    }

    var body: some View {
        let weekdays = language.text("周一 周二 周三 周四 周五 周六 周日", "Mon Tue Wed Thu Fri Sat Sun").split(separator: " ")
        VStack(alignment: .leading, spacing: 14) {
            Label(language.text("每周工作时段", "Weekly work hours"), systemImage: "calendar")
                .font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text(language.text("留空沿用默认时间和工作日，填 - 表示休息。自定义时段仍会避开午休。",
                                       "Leave blank for default hours and weekdays. Use - for a day off. Lunch always applies."))
                        .foregroundStyle(DeckTheme.muted)
                    ForEach(0..<7, id: \.self) { index in
                        field(String(weekdays[index]), $draft.days[index], closed: true)
                    }
                    Divider()
                    HStack {
                        Stepper(language.format("日历忙时后留 %d 分钟", "After calendar events · %d min", draft.buffer),
                                value: $draft.buffer, in: 0...60, step: 5)
                    }
                    if !directions.isEmpty {
                        Divider()
                        Text(language.text("方向偏好", "Direction preferences")).fontWeight(.medium)
                        Text(language.text("优先选用这些时段，排不下时仍可用其他工作时间。仅保存在这台 Mac 上。",
                                           "Prefer these hours when they fit. Other work hours remain available. Saved on this Mac only."))
                            .foregroundStyle(DeckTheme.muted)
                        ForEach(directions, id: \.self) { name in
                            field(name, Binding(get: { draft.preferred[name] ?? "" }, set: { value in
                                draft.preferred[name] = value.isEmpty ? nil : value
                            }), closed: false)
                        }
                    }
                }.padding(.trailing, 12)
            }
            Text(language.text("按先后顺序输入时段，以逗号分隔。时间须为整 15 分钟，时段不可重叠。",
                               "Separate ranges with commas. Use 15-minute steps, in order, with no overlaps."))
                .foregroundStyle(draft.valid ? DeckTheme.muted : DeckTheme.warning)
            HStack {
                Button(language.text("重置", "Reset")) { draft = WorkHours() }
                Spacer()
                Button(language.text("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(language.text("保存时段", "Save hours")) {
                    guard draft.valid, let data = try? JSONEncoder().encode(draft) else { return }
                    save(data)
                    dismiss()
                }.disabled(!draft.valid).keyboardShortcut(.defaultAction)
            }
        }
        .font(.system(size: 13))
        .padding(20)
        .frame(width: 504, height: min(600, max(380, (NSScreen.main?.visibleFrame.height ?? 720) - 130)))
        .background(DeckTheme.void)
    }
}

struct SmartScheduleView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var previewBusy = [DateInterval]()
    @AppStorage(WorkHours.key) private var hoursData = Data()
    @State private var editingHours = false
    @AppStorage(SmartSchedule.startKey) private var start = SmartSchedule.defaultStart
    @AppStorage(SmartSchedule.endKey) private var end = SmartSchedule.defaultEnd
    @AppStorage("TaskDeck.scheduleDays") private var days = 1
    @AppStorage("TaskDeck.weekdaysOnly") private var weekdaysOnly = false
    @AppStorage("TaskDeck.lunch") private var lunch = false
    @AppStorage("TaskDeck.lunchStart") private var lunchStart = 720
    @AppStorage("TaskDeck.lunchEnd") private var lunchEnd = 780
    @AppStorage("TaskDeck.reserveRepeats") private var reserveRepeats = true
    @State private var protectDeadlines = false
    @State private var reviewedOptions: ScheduleOptions?
    @AppStorage("TaskDeck.remaining") private var remaining = false
    @AppStorage("TaskDeck.split") private var split = false
    @AppStorage("TaskDeck.minimum") private var minimum = 15
    @AppStorage("TaskDeck.maximum") private var maximum = 120
    private var options: ScheduleOptions {
        ScheduleOptions(days: days, weekdaysOnly: weekdaysOnly, lunch: lunch, lunchStart: lunchStart, lunchEnd: lunchEnd,
                        remaining: remaining || protectDeadlines, split: split, minimum: minimum, maximum: maximum,
                        reserveRepeats: reserveRepeats || protectDeadlines, protectDeadlines: protectDeadlines,
                        workHours: WorkHours.load(hoursData))
    }
    @AppStorage(DailyPlan.budgetKey) private var budget = DailyPlan.defaultBudget
    @State private var day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var ids = Set<UUID>()
    @State private var query = ""
    @State private var preview: SmartSchedulePreview?
    @State private var message = ""
    @State private var failed = false
    let didApply: (Date) -> Void

    init(preselected: Set<UUID> = [], didApply: @escaping (Date) -> Void) {
        _ids = State(initialValue: preselected)
        self.didApply = didApply
    }

    private var calendar: Calendar { DayStamp.gregorian(.current) }
    private var candidates: [TaskItem] {
        store.tasks.filter { !$0.isDeleted && !$0.isCompleted && $0.id != focus.active?.taskID }
            .sorted(by: SmartSchedule.ordered)
    }

    var body: some View {
        let size = NSScreen.main?.visibleFrame.size ?? CGSize(width: 930, height: 740)
        VStack(alignment: .leading, spacing: 0) {
            controls
            Divider()
            HStack(spacing: 0) {
                selection
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                results
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(DeckTheme.panel)
            }
            Divider()
            footer
        }
        .frame(width: min(790, max(685, size.width - 100)), height: min(640, max(468, size.height - 120)))
        .font(.system(size: 13))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, language.current.locale)
        .environment(\.calendar, calendar)
        .sheet(isPresented: $editingHours) {
            let hours = WorkHours.load(hoursData)
            let names = Set(candidates.map(\.direction).filter { !$0.isEmpty }).union(hours.preferred.keys).sorted()
            WorkHoursEditor(draft: hours, directions: names) { hoursData = $0 }
        }
        .onAppear { if !ids.isEmpty { review() } }
        .onChange(of: availability.selected) { _ in invalidate() }
        .onChange(of: options) { value in if reviewedOptions != value { invalidate() } }
        .onChange(of: start) { _ in invalidate() }
        .onChange(of: end) { _ in invalidate() }
        .onChange(of: day) { _ in invalidate() }
        .onChange(of: budget) { _ in invalidate() }
        .onChange(of: focus.active) { _ in
            if let active = focus.active { ids.remove(active.taskID) }
            invalidate()
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Label(language.text("智能排期", "Smart schedule"), systemImage: "calendar.badge.clock")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                if !availability.selected.isEmpty {
                    Label(language.text("避开日历忙时", "Avoid calendar events"), systemImage: "calendar")
                        .font(.caption).foregroundStyle(DeckTheme.cyan)
                }
                Button { editingHours = true } label: {
                    Label(language.text("每周时段与缓冲", "Hours and buffers"), systemImage: "slider.horizontal.3")
                        .font(.system(size: 12))
                        .foregroundStyle(options.workHours == WorkHours() ? DeckTheme.text : DeckTheme.cyan)
                }
                .help(language.text("自定义每天的可用时段和方向偏好，仅保存在本机。",
                                    "Customize daily hours and direction preferences on this Mac."))
            }
            HStack(spacing: 10) {
                DatePicker(language.text("目标日", "Schedule for"), selection: $day,
                           in: calendar.startOfDay(for: Date())..., displayedComponents: .date)
                    .datePickerStyle(.field)
                    .fixedSize()
                Spacer()
                Text(language.text("工作时间", "Work hours"))
                hourPicker($start, label: language.text("开始时间", "Start time"), lower: 0)
                Text("–").foregroundStyle(DeckTheme.muted)
                hourPicker($end, label: language.text("结束时间", "End time"), lower: 15)
            }
            preferences
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 15)
    }

    private var preferences: some View {
        VStack(spacing: 10) {
            HStack(spacing: 14) {
                Picker(language.text("范围", "Range"), selection: $days) {
                    ForEach(1...14, id: \.self) { n in
                        Text(language.format("%d 天", n == 1 ? "%d day" : "%d days", n)).tag(n)
                    }
                }
                .fixedSize()
                Toggle(language.text("仅周一至周五", "Mon–Fri"), isOn: $weekdaysOnly)
                Spacer()
                Toggle(language.text("午休", "Lunch"), isOn: $lunch)
                hourPicker($lunchStart, label: language.text("午休开始", "Lunch start"), lower: 0).disabled(!lunch)
                Text("–").foregroundStyle(DeckTheme.muted)
                hourPicker($lunchEnd, label: language.text("午休结束", "Lunch end"), lower: 15).disabled(!lunch)
            }
            HStack {
                Toggle(language.text("预留未来重复时段", "Reserve future repeats"),
                       isOn: protectDeadlines ? .constant(true) : $reserveRepeats).disabled(protectDeadlines)
                Toggle(language.text("尽量守住截止日", "Protect deadlines"), isOn: $protectDeadlines)
                    .help(language.text("用剩余工时比较方案，尽量减少超期和移动。", "Compare remaining work to reduce late finishes and moves."))
                Spacer()
                Button(language.text("预览受影响的安排", "Preview affected tasks"), action: reviewAffected)
                    .disabled(!options.valid || !SmartSchedule.validHours(start: start, end: end))
                    .help(language.text("选择范围内与已知忙时、重复时段或其他任务冲突，以及预计会超期的未来安排。",
                                        "Select future bookings in range with a conflict, repeat hold or late finish."))
            }
            HStack(spacing: 14) {
                Toggle(language.text("仅排剩余工时", "Remaining time only"),
                       isOn: protectDeadlines ? .constant(true) : $remaining).disabled(protectDeadlines)
                    .help(language.text("从估时中扣除已记录的专注时间，向上取整到分钟。",
                                        "Subtract recorded focus from the estimate, rounding up to whole minutes."))
                Spacer()
                Toggle(language.text("允许分段", "Split tasks"), isOn: $split)
                lengthPicker($minimum, label: language.text("最短", "Min"))
                lengthPicker($maximum, label: language.text("最长", "Max"))
            }
        }
        .font(.system(size: 12))
        .toggleStyle(.checkbox)
    }

    private func lengthPicker(_ value: Binding<Int>, label: String) -> some View {
        Picker(label, selection: value) {
            ForEach(1...96, id: \.self) { n in
                Text(DailyPlan.duration(n * 15)).tag(n * 15)
            }
        }
        .frame(width: 130)
        .disabled(!split)
    }

    private func hourPicker(_ value: Binding<Int>, label: String, lower: Int) -> some View {
        Picker(label, selection: value) {
            ForEach(0..<96, id: \.self) { index in
                let minute = lower + index * 15
                Text(String(format: "%02d:%02d", minute / 60, minute % 60)).tag(minute)
            }
        }
        .labelsHidden()
        .accessibilityLabel(label)
        .frame(width: 90)
        .monospacedDigit()
    }

    private var selection: some View {
        let all = candidates
        let matches = all.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)
            || $0.direction.localizedCaseInsensitiveContains(query) }
        let visible = Set(matches.filter { !$0.scheduleLocked }.map(\.id))
        let allSelected = visible.isSubset(of: ids)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.format("已选 %d 项", "%d selected", ids.count))
                    .fontWeight(.semibold)
                Spacer()
                Button(allSelected && !visible.isEmpty ? language.text("取消全选", "Deselect all")
                       : language.text("全选", "Select all")) {
                    if allSelected { ids.subtract(visible) } else { ids.formUnion(visible) }
                    invalidate()
                }
                .disabled(visible.isEmpty)
                .buttonStyle(.plain)
                .foregroundStyle(DeckTheme.cyan)
            }
            TextField(language.text("搜索任务或方向", "Search tasks or directions"), text: $query)
                .textFieldStyle(.roundedBorder)
            if focus.active != nil {
                Text(language.text("已排除正在专注或暂停的任务。", "The running or paused task is excluded."))
                    .font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if matches.isEmpty {
                        Text(language.text("没有符合条件的待办。", "No matching open tasks."))
                            .foregroundStyle(DeckTheme.muted).padding(.vertical, 12)
                    }
                    ForEach(matches) { task in
                        HStack {
                            Toggle(isOn: Binding(get: { ids.contains(task.id) }, set: { selected in
                                if selected { ids.insert(task.id) } else { ids.remove(task.id) }
                                invalidate()
                            })) {
                                taskLabel(task)
                            }
                            .toggleStyle(.checkbox)
                            .tint(DeckTheme.cyan)
                            .disabled(task.scheduleLocked)
                            if task.dueAt != nil { lockButton(task) }
                        }
                        .padding(.vertical, 9)
                        Divider()
                    }
                }
            }
        }
        .padding(16)
    }

    private func lockButton(_ task: TaskItem) -> some View {
        let label = task.scheduleLocked ? language.text("解锁时间", "Unlock schedule") : language.text("锁定时间", "Lock schedule")
        return Button {
            do {
                try store.toggleScheduleLock(task)
                ids.remove(task.id)
                invalidate()
            } catch { showError(error) }
        } label: {
            Image(systemName: task.scheduleLocked ? "lock.fill" : "lock.open")
                .foregroundStyle(task.scheduleLocked ? DeckTheme.cyan : DeckTheme.muted)
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label + language.text(" · 立即保存", " · Saved immediately"))
    }

    private func taskLabel(_ task: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(task.title).fontWeight(.medium).lineLimit(1).help(task.title)
                Spacer(minLength: 2)
                Text(DailyPlan.duration(task.estimatedMinutes)).monospacedDigit().foregroundStyle(DeckTheme.muted)
            }
            HStack(spacing: 8) {
                Text(task.priority.title(in: language.current)).foregroundStyle(PlannerText.color(task))
                Text(task.visibleStart(on: Date(), calendar: calendar).map { PlannerText.stamp($0, calendar: calendar) }
                     ?? TaskFilter.inbox.title(in: language.current))
                    .monospacedDigit().foregroundStyle(DeckTheme.muted)
            }
            .font(.system(size: 12))
        }
    }

    @ViewBuilder
    private var results: some View {
        if let preview {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.format("可移动 %d 项", "%d to move", preview.moves.count)).fontWeight(.semibold)
                Divider()
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if protectDeadlines { protectionNote }
                        budgetDay(preview.day, plan: preview.budget)
                        ForEach(preview.otherDays, id: \.date) { other in
                            budgetDay(other.date, plan: other.plan)
                        }
                        ForEach(preview.placements) { placement in
                            placementRow(placement)
                            Divider()
                        }
                    }
                }
            }
            .padding(16)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("排期预览", "Schedule preview")).fontWeight(.semibold)
                budgetSummary(store.dailyPlan(on: day, budgetMinutes: budget))
                Divider()
                if protectDeadlines { protectionNote } else {
                    Text(language.text(
                        "优先安排高优先级、截止日近的任务。每 15 分钟一个起点。锁定时间立即保存，排期会避开锁定的任务。",
                        "Higher priorities and earlier deadlines go first. Blocks start on quarter hours. Locks save immediately and protect existing bookings."
                    ))
                }
                Text(language.text("没有合适空档的任务保留原计划。确认前不会改动任务。",
                                   "Tasks without a slot stay in place. Nothing moves until you confirm."))
            }
            .font(.system(size: 13))
            .foregroundStyle(DeckTheme.muted)
            .padding(16)
        }
    }

    private var protectionNote: some View {
        Text(language.text("比较剩余工时，尽量减少超期和移动。保留已开始的安排和固定重复时段。",
                           "Compare remaining work to reduce late finishes and moves. Started bookings and fixed repeats stay in place.")
             + (availability.selected.isEmpty ? language.text(" 未选择日历，仅检查任务。", " No calendar selected. Checking tasks only.") : ""))
            .font(.caption).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 6)
    }

    private func budgetDay(_ day: Date, plan: DailyPlan) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DayStamp.string(day, calendar: calendar)).font(.caption.monospacedDigit())
                .foregroundStyle(DeckTheme.muted)
            budgetSummary(plan)
            Divider()
        }.padding(.top, 6)
    }

    private func budgetSummary(_ plan: DailyPlan) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(language.text("已安排 ", "Planned ") + DailyPlan.duration(plan.plannedMinutes)
                 + language.text("  /  预算 ", "  /  Budget ") + DailyPlan.duration(plan.budgetMinutes))
            if plan.excessMinutes > 0 {
                Text(language.text("超出预算 ", "Over budget by ") + DailyPlan.duration(plan.excessMinutes))
                    .foregroundStyle(DeckTheme.warning)
            }
        }
        .font(.system(size: 12, weight: .medium)).monospacedDigit()
    }

    private func placementRow(_ placement: SmartPlacement) -> some View {
        let task = placement.task
        let proposed = placement.projected
        return VStack(alignment: .leading, spacing: 5) {
            Text(task.title).fontWeight(.medium).lineLimit(1).help(task.title)
            if !placement.affectedParts.isEmpty {
                Text(language.text("受影响时段", "Affected blocks") + " · " + placement.affectedParts.map { part in
                    PlannerText.stamp(part.startAt, calendar: calendar) + " – " + PlannerText.localTime(part.end, calendar: calendar)
                }.joined(separator: "\n"))
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true).foregroundStyle(DeckTheme.warning)
            } else if placement.moves {
                Text((task.dueAt == nil ? TaskFilter.inbox.title(in: language.current)
                       : PlannerText.span(task, calendar: calendar, language: language.current)) + " →")
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true).foregroundStyle(DeckTheme.muted)
            }
            if placement.start != nil {
                Text(PlannerText.span(proposed, calendar: calendar, language: language.current))
                    .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(placement.moves ? DeckTheme.cyan : DeckTheme.muted)
                if !placement.moves { Text(language.text("不变", "Unchanged")) }
            } else if task.project != nil && !placement.held && !placement.fullyTracked {
                Text(language.text("请核对前置任务、项目顺序和空档，原计划不变。", "Check project order, prerequisites and open time. Kept in place."))
                    .foregroundStyle(DeckTheme.warning)
            } else if !placement.affectedParts.isEmpty && !placement.fullyTracked {
                Text(language.text("没有足够的连续空档保留各段时长和顺序，原计划不变。",
                                   "No continuous gap preserves block lengths and order. Kept the original plan."))
                    .foregroundStyle(DeckTheme.muted)
            } else if placement.held {
                Text(language.text("已开始或属于固定重复计划，保留原时段。", "Started booking or fixed repeat. Kept in place."))
                    .foregroundStyle(DeckTheme.muted)
            } else {
                Text(placement.fullyTracked
                     ? language.text("已达到估时，保留原计划", "Estimate reached. Kept in place.")
                     : split ? language.text("分段时长或空档不足，保留原计划。", "No room for all parts within block limits. Unchanged.")
                     : language.text("工作时间内缺少连续空档，保留原计划。", "No continuous slot in work hours. Unchanged."))
                    .foregroundStyle(DeckTheme.muted)
            }
            if let available = task.availableAt {
                Text(language.text("最早可开始 ", "Earliest start ") + PlannerText.stamp(available, calendar: calendar))
                    .foregroundStyle(DeckTheme.muted)
                if task.deadlineBeforeAvailability(calendar: calendar) {
                    Text(language.text("截止日早于最早可开始时间。", "Deadline is before the earliest start."))
                        .foregroundStyle(DeckTheme.warning)
                }
            }
            if let project = task.project {
                let end = proposed.scheduleParts.last?.end
                let delay = end.map { Int(ceil($0.timeIntervalSince(project.deadlineAt) / 60)) } ?? 0
                let status = end == nil ? language.text(" · 尚未安排", " · Unscheduled")
                    : delay > 0 ? language.format(" · 晚交 %d 分钟", " · Late by %d min", delay) : ""
                Text(project.name + language.text(" · 交付 ", " · Deliver by ")
                     + PlannerText.stamp(project.deadlineAt, calendar: calendar) + status)
                    .foregroundStyle(delay > 0 || end == nil ? DeckTheme.warning : DeckTheme.muted)
            }
            if let deadline = task.deadlineDay {
                let last = proposed.deadlineReference
                let late = last.map { DayStamp.string($0, calendar: calendar) > deadline } ?? false
                Text((late ? language.text("晚于截止日 ", "After deadline ") : language.text("截止 ", "Due ")) + deadline)
                    .foregroundStyle(late ? DeckTheme.warning : DeckTheme.muted)
            }
        }
        .font(.system(size: 12))
        .padding(.vertical, 9)
    }

    private var footer: some View {
        let validHours = SmartSchedule.validHours(start: start, end: end) && options.valid
        return VStack(alignment: .leading, spacing: 9) {
            if !validHours {
                Text(language.text("请检查工作时间、午休时间和分段时长。", "Check work hours, lunch and block limits."))
                    .foregroundStyle(DeckTheme.warning)
            } else if !message.isEmpty {
                Text(message).foregroundStyle(failed ? DeckTheme.warning : DeckTheme.lime)
            }
            HStack(spacing: 12) {
                if store.canUndoSchedule {
                    Button(action: undo) {
                        Label(language.text("撤销上次排期", "Undo last schedule"), systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(language.text("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
                if let preview {
                    let late = preview.moves.contains { row in
                        guard let project = row.task.project, let end = row.projected.scheduleParts.last?.end else { return false }
                        return end > project.deadlineAt
                    }
                    Button(late ? language.text("确认晚交并应用", "Accept late finish and apply")
                           : language.format("确认移动 %d 项", "Move %d tasks", preview.moves.count)) { apply(preview) }
                        .disabled(preview.moves.isEmpty)
                        .buttonStyle(.borderedProminent)
                        .tint(DeckTheme.cyan)
                        .foregroundStyle(DeckTheme.void)
                } else {
                    Button(language.text("预览排期", "Preview schedule"), action: review)
                        .disabled(ids.isEmpty || !validHours)
                        .buttonStyle(.borderedProminent)
                        .tint(DeckTheme.cyan)
                        .foregroundStyle(DeckTheme.void)
                }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private func invalidate() {
        preview = nil
        message = ""
    }

    private func calendarBusy() throws -> [DateInterval] {
        let from = calendar.startOfDay(for: day)
        guard let to = calendar.date(byAdding: .day, value: days, to: from), to > from,
              let busy = availability.intervals(in: DateInterval(start: from.addingTimeInterval(-Double(options.workHours.buffer) * 60),
                                                                  end: to), fresh: true) else {
            throw CalendarError.unavailable
        }
        return busy
    }

    private enum CalendarError: Error { case unavailable }

    private func reviewAffected() {
        do {
            protectDeadlines = true
            reviewedOptions = options
            let state = try store.batchState()
            var candidateOptions = options
            candidateOptions.busy = try calendarBusy()
            candidateOptions.focusUntil = focus.runningGoalEnd
            let affected = SmartSchedule.affected(tasks: state.tasks, activeID: state.active?.taskID, day: day,
                                                   now: Date(), calendar: calendar, options: candidateOptions)
            query = ""
            ids = affected
            if affected.isEmpty {
                preview = nil
                failed = false
                message = language.text("范围内没有可移动且冲突或超期的未来安排。", "No movable future bookings with conflicts or late finishes in range.")
                return
            }
            review()
        } catch { showError(error) }
    }

    private func review() {
        do {
            reviewedOptions = options
            previewBusy = try calendarBusy()
            var applied = options
            applied.busy = previewBusy
            applied.focusUntil = focus.runningGoalEnd
            preview = try store.previewSchedule(ids: ids, day: day, startMinute: start, endMinute: end, budgetMinutes: budget, options: applied)
            message = ""
        } catch { showError(error) }
    }

    private func apply(_ plan: SmartSchedulePreview) {
        do {
            guard reviewedOptions == options, try calendarBusy() == previewBusy else { throw SmartScheduleError.stale }
            try store.applySchedule(plan, currentBusy: previewBusy, focusUntil: focus.runningGoalEnd)
            didApply(plan.day)
            finish(language.format("已移动 %d 项任务。", "Moved %d tasks.", plan.moves.count))
        } catch { showError(error) }
    }

    private func undo() {
        do {
            var busy = [DateInterval]()
            if let range = store.scheduleUndoRange {
                guard let current = availability.intervals(in: range, fresh: true) else { throw CalendarError.unavailable }
                busy = current
            }
            try store.undoSchedule(currentBusy: busy, focusUntil: focus.runningGoalEnd)
            finish(language.text("已恢复上次排期前的时间。", "Restored the previous schedule."))
        } catch { showError(error) }
    }

    private func finish(_ text: String) {
        notifications.reconcileTaskReminders()
        ids.removeAll()
        preview = nil
        failed = false
        message = text
    }

    private func showError(_ error: Error) {
        store.refreshFromDisk()
        focus.refreshFromDatabase()
        ids.formIntersection(candidates.map(\.id))
        preview = nil
        failed = true
        if error is CalendarError {
            message = language.text("日历忙时不可用，请在日程中检查权限或清除选择。",
                                    "Calendar unavailable. Check access or clear the selection in Planner.")
            return
        }
        switch error as? SmartScheduleError {
        case .cannotUndo:
            message = language.text("任务、日历或计时已变化，或时段已开始，无法撤销。",
                                    "Cannot undo. Check changes to tasks, calendars, timers or started bookings.")
        case .stale, .invalidSelection, .noMoves:
            message = language.text("任务、计时或可用时间已变化，请重新预览。", "The plan or timer changed. Preview again.")
        default:
            message = language.text("未能读取或保存排期，请检查本机数据和备份目录。",
                                    "Could not load or save the plan. Check the local data and backup folders.")
        }
    }
}

private struct PlannerTimeline: View {
    @EnvironmentObject private var language: LanguageStore

    private struct Position: Equatable {
        let date: Date?
        let compact: Bool
        let taskID: UUID?
        let hour: Int
    }

    let range: PlannerRange
    let anchor: Date
    let calendar: Calendar
    let busy: [DateInterval]
    let selection: TaskItem?
    let preview: PlannerPreview?
    let showDay: (Date) -> Void
    let select: (TaskItem) -> Void
    let propose: (TaskItem, Date?) -> Void
    let startFocus: (TaskItem, ScheduledPart) -> Void

    @GestureState private var drag: PlannerPreview?
    private let axis: CGFloat = 48
    private var height: CGFloat { CGFloat(range.days.map(\.minutes).max() ?? 1_440) }
    private var compact: Bool { range.days.count > 1 }
    private var proposed: PlannerPreview? { drag ?? preview }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            GeometryReader { geometry in
                let width = max(1, (geometry.size.width - axis - 12) / CGFloat(max(range.days.count, 1)))
                VStack(spacing: 0) {
                    headings(width: width).frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            grid(width: width)
                                .padding(.vertical, 14)
                        }
                        .task(id: position) {
                            await Task.yield()
                            if !Task.isCancelled {
                                proxy.scrollTo("planner-hour-\(position.hour)", anchor: .top)
                            }
                        }
                        .overlay { emptyState }
                    }
                }
            }
            Divider()
            footer
        }
    }

    private var summary: some View {
        let date = DayStamp.string(range.days.first?.date ?? anchor, calendar: calendar)
        return HStack(spacing: 10) {
            Text(compact ? language.text("\(date) 起的一周", "Week of \(date)") : date)
                .fontWeight(.semibold)
                .monospacedDigit()
            Text(language.format("%d 项待办", "%d open", range.planned.count))
                .foregroundStyle(DeckTheme.muted)
            Spacer(minLength: 4)
            if !range.overlaps.isEmpty {
                Label(language.format("%d 项重叠", "%d overlapping", range.overlaps.count),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(DeckTheme.warning)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.9)
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private func headings(width: CGFloat) -> some View {
        var localCalendar = calendar
        localCalendar.locale = language.current.locale
        let weekdays = localCalendar.shortWeekdaySymbols
        return HStack(spacing: 0) {
            Text(language.text("本地", "Local"))
                .font(.caption2).foregroundStyle(DeckTheme.muted)
                .frame(width: axis)
            ForEach(range.days) { day in
                let active = calendar.isDate(day.date, inSameDayAs: anchor)
                let name = weekdays[calendar.component(.weekday, from: day.date) - 1]
                let date = DayStamp.string(day.date, calendar: calendar)
                Button { showDay(day.date) } label: {
                    HStack(spacing: 3) {
                        Text(name)
                        Text("\(calendar.component(.day, from: day.date))").bold().monospacedDigit()
                        if calendar.isDateInToday(day.date) {
                            Circle().fill(DeckTheme.cyan).frame(width: 5, height: 5)
                        }
                    }
                    .font(.system(size: 11))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: width, height: 32)
                    .foregroundStyle(active ? DeckTheme.cyan : DeckTheme.text)
                    .background(active ? DeckTheme.cyan.opacity(0.09) : DeckTheme.panelRaised)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("打开 \(date) 的日视图", "Open \(date) in day view"))
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if range.planned.isEmpty && range.days.allSatisfy({ $0.repeats.isEmpty }) && busy.isEmpty && selection == nil {
            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.plus")
                    .font(.title2).foregroundStyle(DeckTheme.cyan)
                Text(compact
                     ? language.text("这周还没有安排", "This week is open")
                     : language.text("当天还没有安排", "This day is open"))
                    .font(.system(size: 14, weight: .semibold))
                Text(range.hasInbox
                     ? language.text("从收件箱选择任务并安排时间。", "Select an Inbox task to plan time here.")
                     : language.text("换个日期，或在任务列表添加任务。", "Try another date or add a task on the board."))
                    .font(.callout).foregroundStyle(DeckTheme.muted)
            }
            .deckPanel()
            .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        HStack {
            if let drag {
                Text(language.text("松开以预览 ", "Release to preview ") + PlannerText.stamp(drag.start, calendar: calendar))
                    .monospacedDigit()
                    .foregroundStyle(DeckTheme.cyan)
            } else {
                Text(selection == nil
                     ? language.text("拖动起始块可按 15 分钟调整，点选任务可输入精确时间。", "Drag in 15-minute steps or select a task to set the time.")
                     : language.text("点空白处设置起点。跨夜任务可在列表中编辑。", "Click a new start. Edit overnight tasks in the list."))
                Spacer(minLength: 4)
                Text(calendar.timeZone.identifier).lineLimit(1).help(calendar.timeZone.identifier)
            }
        }
        .foregroundStyle(DeckTheme.muted)
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var position: Position {
        let starts = range.days.flatMap { day in
            day.blocks.compactMap { block -> Int? in
                if let selection, selection.id != block.id { return nil }
                guard block.start == block.task.dueAt else { return nil }
                return Int(day.offset(block.start))
            }
        }
        let proposedMinute = preview.flatMap { candidate in
            range.days.first { $0.date <= candidate.start && candidate.start < $0.end }
                .map { Int($0.offset(candidate.start)) }
        }
        let minute = proposedMinute ?? starts.min() ?? (range.planned.isEmpty ? 540 : 0)
        return Position(date: range.days.first?.date, compact: compact, taskID: selection?.id,
                        hour: max(0, minute / 60 - 1))
    }

    private func grid(width: CGFloat) -> some View {
        let gridWidth = CGFloat(range.days.count) * width
        return ZStack(alignment: .topLeading) {
            ForEach(Array(range.days.enumerated()), id: \.element.date) { index, day in
                dayBackground(day, width: width)
                    .offset(x: axis + CGFloat(index) * width)
            }
            VStack(spacing: 0) {
                ForEach(0...Int(height / 60), id: \.self) { hour in
                    HStack(spacing: 6) {
                        Text(tick(hour: hour))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(DeckTheme.muted)
                            .frame(width: axis - 6, alignment: .trailing)
                            .offset(y: 6)
                            .overlay(alignment: .trailing) {
                                if !compact, let day = range.days.first,
                                   day.minutes != 1_440, hour * 60 < day.minutes {
                                    let date = day.date.addingTimeInterval(Double(hour * 3_600))
                                    Text(calendar.timeZone.abbreviation(for: date) ?? "")
                                        .font(.system(size: 8))
                                        .foregroundStyle(DeckTheme.warning)
                                        .offset(y: 18)
                                }
                            }
                        Rectangle().fill(DeckTheme.border).frame(width: gridWidth, height: 1)
                    }
                    .offset(y: -5)
                    .frame(height: CGFloat(hour * 60) < height ? 60 : 1, alignment: .top)
                    .id("planner-hour-\(hour)")
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            ForEach(Array(range.days.enumerated()), id: \.element.date) { index, day in
                let left = axis + CGFloat(index) * width
                dayContent(day, width: width)
                    .offset(x: left)
            }
        }
        .frame(width: axis + gridWidth, height: height, alignment: .topLeading)
        .coordinateSpace(name: "planner-grid")
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tick(hour: Int) -> String {
        if !compact, let day = range.days.first {
            guard hour * 60 < day.minutes else { return "24:00" }
            let instant = day.date.addingTimeInterval(Double(hour * 3_600))
            return PlannerText.clock(instant, calendar: calendar)
        }
        return hour <= 24 ? String(format: "%02d:00", hour) : ""
    }

    private func dayBackground(_ day: PlannerDay, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(calendar.isDateInToday(day.date) ? DeckTheme.cyan.opacity(0.035) : DeckTheme.panel.opacity(0.4))
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { gesture in
                    if let selection { propose(selection, day.slot(at: gesture.location.y, calendar: calendar)) }
                })
            Rectangle().fill(DeckTheme.border).frame(width: 1)
            ForEach(0..<max(1, day.minutes / 60), id: \.self) { hour in
                Rectangle().fill(DeckTheme.border.opacity(0.44))
                    .frame(width: width, height: 1)
                    .offset(y: CGFloat(hour * 60 + 30))
                    .allowsHitTesting(false)
                if compact && day.minutes != 1_440 {
                    let time = day.date.addingTimeInterval(Double(hour * 3_600))
                    Text(PlannerText.clock(time, calendar: calendar))
                        .font(.system(size: 9, design: .monospaced)).foregroundStyle(DeckTheme.warning)
                        .offset(x: 3, y: CGFloat(hour * 60) + 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: width, height: CGFloat(day.minutes))
        .accessibilityHidden(true)
    }

    private func dayContent(_ day: PlannerDay, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            busyBackground(day, width: width)
            repeatBackground(day, width: width)
            ForEach(day.blocks, id: \.renderID) { block in
                let lane = width / CGFloat(max(1, block.columnCount))
                let blockWidth = max(1, lane - 3)
                let top = day.offset(block.start)
                let length = max(1, day.offset(block.end) - top - 1)
                let continued = block.start > (block.task.dueAt ?? block.start)
                blockView(block, width: blockWidth, height: length, continued: continued)
                    .contentShape(Rectangle())
                    .onTapGesture { select(block.task) }
                    .contextMenu {
                        if let part = block.task.scheduleParts.first(where: { $0.startAt <= block.start && block.start < $0.end }) {
                            Button { startFocus(block.task, part) } label: {
                                Label(language.text("专注这一段", "Focus this block"), systemImage: "play.fill")
                            }
                        }
                    }
                    .gesture(continued || block.task.scheduleLocked || !block.task.plannedBlocks.isEmpty
                             ? nil : blockDrag(block, from: day, width: width))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { select(block.task) }
                    .offset(x: CGFloat(block.column) * lane + 1.5, y: top)
            }
            if let proposed, proposed.start < day.end && proposed.end > day.date {
                let top = day.offset(max(day.date, proposed.start))
                let bottom = day.offset(min(day.end, proposed.end))
                RoundedRectangle(cornerRadius: 5)
                    .fill(DeckTheme.cyan.opacity(0.15))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(
                        DeckTheme.cyan, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    ))
                    .frame(width: max(1, width - 4), height: max(2, bottom - top))
                    .offset(x: 2, y: top)
                    .allowsHitTesting(false)
            }
            if calendar.isDateInToday(day.date) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Rectangle().fill(DeckTheme.cyan)
                        .frame(width: width, height: 1)
                        .overlay(alignment: .leading) { Circle().fill(DeckTheme.cyan).frame(width: 5, height: 5) }
                        .offset(y: day.offset(context.date))
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: CGFloat(day.minutes), alignment: .topLeading)
    }

    private func repeatBackground(_ day: PlannerDay, width: CGFloat) -> some View {
        ForEach(day.repeats) { hold in
            let start = max(day.date,hold.start)
            let end = min(hold.end,day.end)
            let group = day.repeats.filter { $0.start < end && $0.end > start }
            let lane = width / CGFloat(max(1,group.count))
            let left = lane * CGFloat(group.firstIndex { $0.id == hold.id } ?? 0)
            let tag = hold.task.recurrenceFromCompletion ? language.text("预估", "Estimate") : language.text("重复", "Repeat")
            let label = tag + " · " + PlannerText.clock(start, calendar: calendar) + " " + hold.task.title
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(DeckTheme.cyan.opacity(0.65),style: StrokeStyle(lineWidth: 1,dash: [4,3]))
                .overlay(alignment: .topLeading) {
                    Text(label).font(.caption2).foregroundStyle(DeckTheme.cyan).lineLimit(1).padding(3)
                }
                .frame(width: max(1,lane-2),height: max(2,day.offset(end)-day.offset(start)))
                .clipped().offset(x:left,y:day.offset(start)).allowsHitTesting(false)
                .accessibilityLabel(label)
        }
    }

    private func busyBackground(_ day: PlannerDay, width: CGFloat) -> some View {
        let spans = CalendarExchange.busy(busy, within: DateInterval(start: day.date, end: day.end))
        return ForEach(spans, id: \.start) { span in
            let label = language.text("忙碌", "Busy") + " · " + PlannerText.clock(span.start, calendar: calendar)
                + " – " + PlannerText.clock(span.end, calendar: calendar)
            Rectangle().fill(DeckTheme.muted.opacity(0.18))
                .overlay(alignment: .topLeading) {
                    Text(label).font(.caption2).foregroundStyle(DeckTheme.muted).lineLimit(1).padding(3)
                }
                .overlay(alignment: .leading) { Rectangle().fill(DeckTheme.muted).frame(width: 2) }
                .frame(width: width, height: max(2, day.offset(span.end) - day.offset(span.start)))
                .clipped().accessibilityLabel(label).allowsHitTesting(false)
                .offset(y: day.offset(span.start))
        }
    }

    private func blockView(_ block: PlanBlock, width: CGFloat, height: CGFloat, continued: Bool) -> some View {
        let task = block.task
        let tint = PlannerText.color(task)
        let selected = selection?.id == task.id
        let conflict = block.hasConflicts
        let late = block.start < Date()
        let title = (continued ? "↳ " : "") + task.title
        let span = PlannerText.span(task, calendar: calendar, language: language.current)
        let clock = width > 260 ? PlannerText.localTime : PlannerText.clock
        let start = clock(block.start, calendar)
        let finish = clock(block.end, calendar)
        let detail = "\(span) · \(task.priority.title(in: language.current))"
            + (conflict ? language.text(" · 时间重叠", " · Overlap") : "")
            + (late ? language.text(" · 已逾期", " · Late") : "")
        let small = compact || width < 95
        return ZStack(alignment: height > 90 ? .topLeading : .leading) {
            tint.opacity(selected ? 0.32 : 0.15)
            Rectangle().fill(tint).frame(width: min(3, width))
            if width > 20 && width < 48 && height > 10 {
                VStack(alignment: .leading, spacing: 3) {
                    if conflict && height > 35 {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DeckTheme.warning)
                    }
                    Text(title).bold().lineLimit(height > 50 ? 2 : 1)
                    if height > 21 {
                        Text(start.prefix(5)).font(.system(size: 8, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.system(size: 9))
                .padding(.leading, 5)
                .padding(.top, height > 90 ? 5 : 0)
            } else if width >= 48 && height > 10 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        if conflict { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DeckTheme.warning) }
                        if late && width > 55 { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(DeckTheme.warning) }
                        Text(title).bold().lineLimit(height > 65 ? 2 : 1)
                        if width > 180 && height < 30 {
                            Spacer(minLength: 3)
                            Text("\(start) – \(finish)").fontDesign(.monospaced).foregroundStyle(tint).fixedSize()
                        }
                    }
                    if height >= (small ? 23 : 30) {
                        Text(width >= 94 ? "\(start) – \(finish)" : start).fontDesign(.monospaced).lineLimit(1)
                            .foregroundStyle(tint)
                    }
                    if height >= 46 && width > 53 {
                        Text(task.priority.title(in: language.current))
                            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .font(.system(size: small ? 10 : 12))
                .padding(.leading, min(7, width * 0.2))
                .padding(.trailing, 2)
                .padding(.top, height > 90 ? 7 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(DeckTheme.void)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selected ? DeckTheme.cyan : tint.opacity(0.38)))
        .help("\(title)\n\(detail)" + (continued
            ? language.text("\n点选以修改原始开始时间。", "\nSelect to change the original start.") : ""))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
    }

    private func blockDrag(_ block: PlanBlock, from day: PlannerDay, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("planner-grid"))
            .updating($drag) { value, stage, _ in
                stage = destination(block, day: day, width: width, location: value.location, translation: value.translation)
                    .map { PlannerPreview(task: block.task, start: $0) }
            }
            .onEnded { value in
                propose(block.task, destination(
                    block, day: day, width: width, location: value.location, translation: value.translation
                ))
            }
    }

    private func destination(
        _ block: PlanBlock, day: PlannerDay, width: CGFloat, location: CGPoint, translation: CGSize
    ) -> Date? {
        guard block.start == block.task.dueAt, width > 0, location.x >= axis,
              location.x < axis + CGFloat(range.days.count) * width else { return nil }
        let index = Int((location.x - axis) / width)
        guard location.y >= 0, location.y < CGFloat(range.days[index].minutes) else { return nil }
        return range.days[index].slot(at: day.offset(block.start) + translation.height, calendar: calendar)
    }
}

private struct ProjectLoadSheet: View {
    let projects: [DeliveryProject]
    let review: (Set<UUID>, UUID?) -> [ProjectLoad]
    @State private var priority: UUID?
    let reason: (String) -> String
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var store: TaskStore
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var selected = Set<UUID>()
    @State private var options: [ProjectLoad]?
    @State private var comparedAt = Date()
    private var calendar: Calendar { DayStamp.gregorian(.current) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(language.text("多项目负荷", "Project capacity"), systemImage: "square.stack.3d.up").font(.headline)
                Spacer()
                Button(language.text("完成", "Done")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(language.text("勾选本次一起试排的承诺。只重排所选项目的未来可移动时段，保留其他占用。试排不会改动日程。",
                               "Select commitments to compare. Only their movable future blocks are reconsidered. Other bookings stay reserved. Previews keep your calendar unchanged."))
                .font(.callout).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(projects, id: \.id) { p in
                        Toggle(isOn: Binding(get: { selected.contains(p.id) }, set: { checked in
                            if checked { selected.insert(p.id) } else {
                                selected.remove(p.id)
                                if priority == p.id { priority = nil }
                            }
                            options = nil
                        })) {
                            HStack {
                                Text(p.name).lineLimit(2)
                                Spacer()
                                Text(PlannerText.stamp(p.deadlineAt, calendar: calendar))
                                    .monospacedDigit().foregroundStyle(DeckTheme.muted)
                            }
                        }
                    }
                }.padding(.trailing, 8)
            }.frame(maxHeight: 134)
            HStack {
                Picker(language.text("优先", "First"), selection: $priority) {
                    Text(language.text("自动", "Automatic")).tag(nil as UUID?)
                    ForEach(projects.filter { selected.contains($0.id) }, id: \.id) { p in
                        Text(p.name).tag(Optional(p.id))
                    }
                }.frame(maxWidth: 230).onChange(of: priority) { _ in options = nil }
                Text(language.text("至少选择两个项目", "Select at least two projects"))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
                Spacer()
                Button(language.text("比较顺序", "Compare orders")) { comparedAt = Date(); options = review(selected, priority) }
                    .buttonStyle(.borderedProminent).tint(DeckTheme.cyan).foregroundStyle(DeckTheme.void)
                    .disabled(selected.count < 2)
            }
            Divider()
            ScrollView {
                if let options {
                    Text(language.text("比较时间 ", "Compared at ") + PlannerText.stamp(comparedAt, calendar: calendar))
                        .font(.caption).foregroundStyle(DeckTheme.muted)
                    if let count = options.first?.attempts {
                        Text(language.text("已试 \(count) 种顺序 · 按交期对照所试备选中缺口最小的一种",
                                           "Tried \(count) orders · deadline order and best alternative found"))
                            .font(.caption)
                    }
                    if options.isEmpty {
                        Text(language.text("任务或日历已变更，请返回并检查后重试。", "Check tasks and calendar access before trying again."))
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            ForEach(options.indices, id: \.self) { i in
                                card(options[i], first: i == 0)
                            }
                        }
                    }
                } else {
                    Text(language.text("先按交付时间试排，再尝试其他顺序。缺口为各项目到期时未排完的工时之和。",
                                       "Compare deadline order with alternative orders. The gap totals the work remaining at each deadline."))
                        .foregroundStyle(DeckTheme.muted)
                }
            }.frame(maxHeight: .infinity)
        }
        .padding(18)
        .frame(width: min(710, max(560, (NSScreen.main?.visibleFrame.width ?? 820) - 100)),
               height: min(600, max(420, (NSScreen.main?.visibleFrame.height ?? 720) - 100)))
        .background(DeckTheme.void).foregroundStyle(DeckTheme.text)
        .onAppear { selected = Set(projects.map(\.id)) }
        .onChange(of: store.tasks) { _ in options = nil }
        .onChange(of: focus.sessions) { _ in options = nil }
        .onChange(of: focus.active) { _ in options = nil }
        .onChange(of: availability.revision) { _ in options = nil }
    }

    private func card(_ result: ProjectLoad, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(first ? language.text("A · 按交付时间", "A · Deadline order") :
                    language.text("B · 调整先后", "B · Alternative order")).fontWeight(.semibold)
            if let failed = result.failed {
                Text(failed.name).foregroundStyle(DeckTheme.warning)
                Text(reason(result.reason ?? "capacity")).font(.callout)
            } else if let gap = result.shortage {
                Text(gap == 0 ? language.text("全部按时", "All on time") :
                     language.text("合计缺 ", "Total gap ") + DailyPlan.duration(gap))
                    .font(.headline).foregroundStyle(gap > 0 ? DeckTheme.warning : DeckTheme.cyan)
                ForEach(result.rows) { row in
                    Divider()
                    Text(row.project.name).fontWeight(.medium)
                    Text(language.text("交付 ", "Due ") + PlannerText.stamp(row.project.deadlineAt, calendar: calendar))
                        .font(.caption).foregroundStyle(DeckTheme.muted)
                    Text(language.text("预计 ", "Finish ") + PlannerText.stamp(row.finish, calendar: calendar)).font(.caption)
                    if row.shortage > 0 {
                        Text(language.text("到期还差 ", "Gap ") + DailyPlan.duration(row.shortage))
                            .foregroundStyle(DeckTheme.warning).font(.callout)
                    }
                }
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
            .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 8))
    }
}

// Project definitions and proposed bookings stay separate. Changing a draft
// never writes task dates, and the previous preview cannot be applied to it.
private struct DeliveryDraft: Equatable {
    var id = UUID()
    var name = ""
    var deadline = Calendar.current.date(bySettingHour: 17, minute: 0, second: 0,
                                         of: TaskSchedule.tomorrowMorning()) ?? TaskSchedule.tomorrowMorning()
    var members = [UUID: [UUID]]()

    var unresolved: Bool { members.values.contains { ids in ids.contains { members[$0] == nil } } }

    var cyclic: Bool {
        var pending = Set(members.keys)
        while !pending.isEmpty {
            let ready = pending.filter { pending.isDisjoint(with: members[$0] ?? []) }
            if ready.isEmpty { return true }
            pending.subtract(ready)
        }
        return false
    }

    var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
}

private struct ProjectCopySheet: View {
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss
    let source: String
    let count: Int
    let missing: Bool
    let create: (String, Date, Bool) -> Bool
    @State private var name = ""
    @State private var deadline = DeliveryDraft().deadline
    @State private var omitMissing = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(language.text("以此项目新建", "Use as template"), systemImage: "square.on.square")
                .font(.headline)
            Text(source + " · " + language.format("%d 项任务", "%d tasks", count)).lineLimit(2)
            Text(language.text("复制任务、清单、估时和项目内依赖，按新交付日期平移各任务截止日。排期、提醒、最早开始时间和历史记录不复制。",
                               "Copy tasks, checklists, estimates and internal links. Task deadlines shift with the delivery date. Bookings, reminders, earliest starts and history stay behind."))
                .foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
            TextField(language.text("新项目名称", "New project name"), text: $name).textFieldStyle(.roundedBorder)
            DatePicker(language.text("交付时间", "Deliver by"), selection: $deadline,
                       displayedComponents: [.date, .hourAndMinute]).datePickerStyle(.field)
            if missing {
                Toggle(language.text("我同意省略项目外或已缺失的前置任务", "I agree to omit missing or external prerequisites"),
                       isOn: $omitMissing)
            }
            if failed || name.utf16.count > 120 {
                Text(name.utf16.count > 120
                     ? language.text("项目名称过长，最多 120 个字符。", "Use a shorter name (120 UTF-16 units).")
                     : language.text("未创建副本。请检查截止日或重新载入项目。", "Copy failed. Check deadlines or reload the project."))
                    .foregroundStyle(DeckTheme.warning)
            }
            HStack {
                Spacer()
                Button(language.text("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(language.text("新建项目", "Create project")) {
                    if create(name, deadline, omitMissing) { dismiss() } else { failed = true }
                }.keyboardShortcut(.defaultAction)
                    .disabled(!TaskItem.hasTitle(name) || name.utf16.count > 120 || (missing && !omitMissing))
            }
        }.padding(20).frame(width: 420)
    }
}

struct DeliveryProjectsView: View {
    private enum Decision: Identifiable, Hashable {
        case close, change(UUID?), dissolve, apply(Int), chain
        var id: Self { self }
    }
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var snapshot = [TaskItem]()
    @State private var original = DeliveryDraft()
    @State private var draft = DeliveryDraft()
    @State private var loaded = false
    @State private var showingCopy = false
    @State private var decision: Decision?
    @State private var query = ""
    @AppStorage(WorkHours.key) private var weekData = Data()
    @AppStorage(SmartSchedule.startKey) private var workStart = SmartSchedule.defaultStart
    @AppStorage(SmartSchedule.endKey) private var workEnd = SmartSchedule.defaultEnd
    @AppStorage("TaskDeck.weekdaysOnly") private var weekdays = false
    @AppStorage("TaskDeck.lunch") private var lunch = false
    @AppStorage("TaskDeck.lunchStart") private var lunchStart = 720
    @AppStorage("TaskDeck.lunchEnd") private var lunchEnd = 780
    @State private var start = SmartSchedule.defaultStart
    @State private var end = SmartSchedule.defaultEnd
    @State private var useWorkHours = true
    @State private var blockMinimum = 15
    @State private var preview: DeliveryPreview?
    @State private var checkingLoad = false
    private var openCommitments: [DeliveryProject] {
        let ids = Set(snapshot.filter { !$0.isDeleted && !$0.isCompleted }.compactMap { $0.project?.id })
        return projects.filter { ids.contains($0.id) }
    }
    @State private var rollback: DeliveryUndo?
    @State private var message = ""
    @State private var failed = false
    @State private var showCalendar = false

    private var calendar: Calendar { DayStamp.gregorian(.current) }
    private var dirty: Bool { loaded && draft != original }
    private var existing: Bool { !original.members.isEmpty }
    private var stale: Bool { loaded && (snapshot != store.tasks || store.persistenceError != nil) }
    private var members: [TaskItem] { snapshot.filter { !$0.isDeleted && draft.members[$0.id] != nil } }
    private var projects: [DeliveryProject] {
        var ids = Set<UUID>()
        return snapshot.compactMap { task -> DeliveryProject? in
            guard !task.isDeleted, let project = task.project, ids.insert(project.id).inserted else { return nil }
            return project
        }.sorted { $0.deadlineAt < $1.deadlineAt }
    }

    private var issue: String? {
        if draft.cleanName.utf16.count > 120 { return language.text("项目名称过长，最多 120 个字符。", "Use a shorter name (120 UTF-16 units).") }
        if draft.members.count > 128 { return language.text("项目最多包含 128 项任务。", "A project can include up to 128 tasks.") }
        if draft.unresolved { return language.text("请重新加入缺失的前置任务，或明确移除对应依赖。", "Re-add missing prerequisites or remove their links.") }
        if draft.cyclic { return language.text("存在循环依赖，请调整前置任务。", "Break the dependency cycle before saving.") }
        return nil
    }

    var body: some View {
        let size = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1000, height: 780)
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                editor.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Divider()
                forecast.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(DeckTheme.panel)
            }
            Divider()
            footer
        }
        .frame(width: min(930, max(720, size.width - 80)), height: min(720, max(450, size.height - 100)))
        .font(.system(size: 13))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .environment(\.calendar, calendar)
        .environment(\.locale, language.current.locale)
        .interactiveDismissDisabled(dirty)
        .onAppear {
            guard !loaded else { return }
            store.refreshFromDisk()
            snapshot = store.tasks
            start = workStart
            end = workEnd
            load(projects.first?.id)
        }
        .onChange(of: draft) { _ in preview = nil }
        .onChange(of: deliveryRules) { _ in preview = nil }
        .onChange(of: useWorkHours) { enabled in
            if enabled { start = workStart; end = workEnd }
            preview = nil
        }
        .onChange(of: workStart) { if useWorkHours { start = $0 } }
        .onChange(of: workEnd) { if useWorkHours { end = $0 } }
        .onChange(of: start) { _ in preview = nil }
        .onChange(of: end) { _ in preview = nil }
        .onChange(of: availability.revision) { _ in preview = nil }
        .onChange(of: focus.active) { _ in preview = nil }
        .onChange(of: store.tasks) { _ in preview = nil }
        .sheet(isPresented: $showingCopy) {
            ProjectCopySheet(source: original.name, count: original.members.count,
                             missing: original.unresolved, create: createCopy)
        }
        .alert(item: $decision, content: confirmation)
    }

    private var header: some View {
        HStack {
            Label(language.text("项目试排", "Projects"), systemImage: "rectangle.3.group")
                .font(.system(size: 16, weight: .semibold))
            if !projects.isEmpty {
                Menu {
                    ForEach(projects, id: \.id) { project in
                        Button(project.name + " · " + PlannerText.stamp(project.deadlineAt, calendar: calendar)) {
                            if draft.id != project.id { request(.change(project.id)) }
                        }
                    }
                } label: {
                    Text(existing ? original.name : language.text("选择项目", "Choose project")).lineLimit(1)
                }.frame(maxWidth: 300)
            }
            Spacer()
            if existing {
                Button(language.text("以此项目新建", "Use as template")) { showingCopy = true }
                    .disabled(stale || dirty)
            }
            Button { request(.change(nil)) } label: {
                Label(language.text("新建项目", "New project"), systemImage: "plus")
            }
            Button(language.text("完成", "Done")) { request(.close) }.keyboardShortcut(.cancelAction)
        }.padding(16)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(language.text("项目名称", "Project name"), text: $draft.name)
                .textFieldStyle(.roundedBorder)
            DatePicker(language.text("交付时间", "Deliver by"), selection: $draft.deadline,
                       displayedComponents: [.date, .hourAndMinute]).datePickerStyle(.field)
            if let issue {
                Text(issue).foregroundStyle(DeckTheme.warning).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(language.format("项目任务 · %d", "Project tasks · %d", draft.members.count)).fontWeight(.semibold)
                        Spacer()
                        if members.count > 1 {
                            Button(language.text("按列表串联", "Link in order")) { decision = .chain }.disabled(stale)
                        }
                    }
                    if members.isEmpty {
                        Text(language.text("从下方选择已有的单次任务，再为每项指定前置任务。",
                                           "Choose existing one-off tasks below, then set their prerequisites."))
                            .foregroundStyle(DeckTheme.muted)
                    }
                    ForEach(members) { task in memberRow(task) }
                    Divider()
                    TextField(language.text("筛选可加入的任务", "Find tasks to add"), text: $query)
                        .textFieldStyle(.roundedBorder)
                    let choices = candidates
                    if choices.isEmpty {
                        Text(language.text("没有符合条件的任务。可先在主窗口添加单次任务。",
                                           "No matching tasks. Add one-off tasks in the main window."))
                            .foregroundStyle(DeckTheme.muted)
                    }
                    ForEach(choices) { task in
                        Button {
                            draft.members[task.id] = task.project?.requires ?? []
                            query = ""
                        } label: {
                            HStack {
                                Image(systemName: "plus.circle").foregroundStyle(DeckTheme.cyan)
                                Text(task.title).lineLimit(2)
                                Spacer()
                                Text(task.direction).lineLimit(1).foregroundStyle(DeckTheme.muted)
                                Text(DailyPlan.duration(task.estimatedMinutes)).monospacedDigit()
                            }
                            .frame(minHeight: 26).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(task.title)
                    }
                }.padding(.trailing, 8)
            }
            HStack {
                if existing {
                    Button(language.text("解散项目", "Dissolve project"), role: .destructive) { decision = .dissolve }
                        .disabled(stale)
                }
                Spacer()
                Button(language.text("保存项目", "Save project")) { save(dissolve: false) }
                    .disabled(stale || !dirty || !TaskItem.hasTitle(draft.cleanName) || draft.members.isEmpty || issue != nil)
            }
        }.padding(16)
    }

    private var candidates: [TaskItem] {
        snapshot.filter { task in
            !task.isDeleted && task.recurrence == .none && draft.members[task.id] == nil
                && (task.project == nil || task.project?.id == draft.id) && (!task.isCompleted || task.project?.id == draft.id)
                && (query.isEmpty || task.title.localizedCaseInsensitiveContains(query) || task.direction.localizedCaseInsensitiveContains(query))
        }.sorted(by: SmartSchedule.ordered)
    }

    private func memberRow(_ task: TaskItem) -> some View {
        let requires = draft.members[task.id] ?? []
        let blocked = dirty ? requires.contains { id in !members.contains { $0.id == id && $0.isCompleted } }
            : task.isBlocked(in: snapshot)
        let waiting = task.isWaiting(at: Date())
        let status = task.isCompleted ? language.text("已完成", "Done") : blocked ? language.text("等待前置", "Blocked")
            : waiting ? language.text("未到时间", "Waiting") : language.text("可开始", "Ready")
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(task.title).fontWeight(.medium).lineLimit(2).help(task.title)
                if task.scheduleLocked { Image(systemName: "lock.fill").foregroundStyle(DeckTheme.muted) }
                Spacer()
                Button { draft.members.removeValue(forKey: task.id) } label: {
                    Image(systemName: "minus.circle")
                }.buttonStyle(.plain).help(language.text("移出项目，保留任务", "Remove from project and keep task"))
            }
            HStack(spacing: 8) {
                Text(status).foregroundStyle(task.isCompleted ? DeckTheme.muted : blocked || waiting ? DeckTheme.warning : DeckTheme.lime)
                Text(DailyPlan.duration(task.estimatedMinutes)).monospacedDigit()
                if !task.direction.isEmpty { Text(task.direction).foregroundStyle(DeckTheme.muted).lineLimit(1) }
            }.font(.caption)
            ForEach(requires.filter { draft.members[$0] == nil }, id: \.self) { missing in
                HStack {
                    let title = snapshot.first(where: { $0.id == missing && !$0.isDeleted })?.title ?? String(missing.uuidString.prefix(8))
                    Text(language.text("缺少前置 · ", "Missing · ") + title).lineLimit(2).foregroundStyle(DeckTheme.warning)
                    Spacer()
                    Button(language.text("移除依赖", "Remove link")) { draft.members[task.id]?.removeAll { $0 == missing } }
                }
            }
            if draft.members.count > 1 {
                DisclosureGroup(language.format("前置任务 · %d", "Prerequisites · %d", requires.count)) {
                    ForEach(members.filter { $0.id != task.id }) { other in
                        Toggle(isOn: Binding(get: { draft.members[task.id]?.contains(other.id) == true }, set: { required in
                            draft.members[task.id]?.removeAll { $0 == other.id }
                            if required { draft.members[task.id]?.append(other.id) }
                        })) {
                            Text(other.title).lineLimit(2).help(other.title)
                        }.toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.font(.system(size: 12))
            }
        }.deckPanel(padding: 10)
    }

    private var deliveryRules: ScheduleOptions {
        var hours = WorkHours.load(weekData)
        if !useWorkHours { hours.days = WorkHours().days }
        return ScheduleOptions(weekdaysOnly: useWorkHours && weekdays, lunch: useWorkHours && lunch,
                               lunchStart: lunchStart, lunchEnd: lunchEnd, split: blockMinimum > 0,
                               minimum: max(15, blockMinimum), workHours: hours)
    }

    private var deliverySummary: String {
        let rules = deliveryRules
        var labels = [String]()
        if useWorkHours {
            labels.append(language.text("本机默认时段，按星期设置优先", "This Mac’s hours, with weekday overrides"))
            if weekdays { labels.append(language.text("默认周末休息", "Weekends off by default")) }
            if lunch {
                labels.append(language.text("午休 ", "Lunch ") + String(format: "%02d:%02d–%02d:%02d",
                    lunchStart / 60, lunchStart % 60, lunchEnd / 60, lunchEnd % 60))
            }
        } else {
            labels.append(language.text("仅本次使用每日时段，含周末，无午休", "This preview uses daily hours, including weekends and lunch"))
        }
        labels.append(language.format("会后缓冲 %d 分钟", "%d min after events", rules.workHours.buffer))
        return labels.joined(separator: " · ")
    }

    private var forecast: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("未来 14 天", "Next 14 days")).fontWeight(.semibold)
                Spacer()
                Button { showCalendar = true } label: {
                    Label(language.text("日历", "Calendars"), systemImage: "calendar")
                }.popover(isPresented: $showCalendar) { CalendarSettings(bounds: horizon) }
            }
            HStack {
                Toggle(language.text("沿用智能排期", "Use work hours"), isOn: $useWorkHours)
                Spacer()
                hour($start, first: 0, label: language.text("开始", "Start")).disabled(useWorkHours)
                Text("–")
                hour($end, first: 15, label: language.text("结束", "End")).disabled(useWorkHours)
            }
            HStack {
                Picker(language.text("分段", "Split"), selection: $blockMinimum) {
                    Text(language.text("每项连续完成", "Keep each task together")).tag(0)
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { value in
                        Text(language.format("每段至少 %d 分钟", "At least %d min per block", value)).tag(value)
                    }
                }
            }
            Text(deliverySummary)
                .foregroundStyle(DeckTheme.muted).font(.caption).fixedSize(horizontal: false, vertical: true)
            Text(availability.selected.isEmpty ? language.text("未选择日历，仅检查 TaskDeck。", "No calendars selected. Checking TaskDeck only.")
                : language.text("避开所选日历的忙时。", "Avoid selected calendar events."))
                .font(.caption).foregroundStyle(DeckTheme.muted)
            if let until = focus.runningGoalEnd, until > Date() {
                Text(language.text("计时占用至 ", "Running timer until ") + PlannerText.stamp(until, calendar: calendar))
                    .font(.caption).foregroundStyle(DeckTheme.violet)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if !existing || dirty {
                        hint(language.text("先保存项目和依赖，再比较可行的安排。", "Save the project and prerequisites to compare plans."))
                    } else if members.allSatisfy(\.isCompleted) {
                        hint(language.text("所有项目任务均已完成。", "All project tasks are complete."))
                    } else if start >= end {
                        hint(language.text("结束时间必须晚于开始时间。", "End must be after start."))
                    } else if let preview, !preview.options.isEmpty {
                        ForEach(preview.options.indices, id: \.self) { index in
                            optionCard(preview.options[index], index: index)
                        }
                    } else {
                        hint(language.text("先看保留其他安排时预计何时交付。若能挪动一项腾出时间，再比较调整的代价。",
                                           "Check when the project could finish. If moving another booking helps, compare both plans."))
                    }
                }.padding(.trailing, 6).frame(maxWidth: .infinity, alignment: .leading)
            }
            if openCommitments.count >= 2 {
                Button(language.text("检查多项目负荷", "Check project capacity")) { checkingLoad = true }
                    .disabled(stale || dirty || start >= end)
                    .sheet(isPresented: $checkingLoad) {
                        ProjectLoadSheet(projects: openCommitments, review: { ids, first in
                            guard !stale, let spans = busy() else { return [] }
                            return ProjectLoad.compare(tasks: snapshot, sessions: focus.sessions, active: focus.active,
                                                       ids: ids, now: Date(), startMinute: start, endMinute: end,
                                                       busy: spans, calendar: calendar, rules: deliveryRules,
                                                       focusUntil: focus.runningGoalEnd, first: first)
                        }, reason: reason)
                    }
            }
            Button { predict() } label: {
                Text(language.text("试排项目", "Preview delivery")).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(DeckTheme.cyan).foregroundStyle(DeckTheme.void)
            .disabled(stale || !existing || dirty || start >= end || members.allSatisfy(\.isCompleted) || issue != nil)
        }.padding(16)
    }

    private func hint(_ text: String) -> some View {
        Text(text).foregroundStyle(DeckTheme.muted).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
    }

    private func hour(_ minute: Binding<Int>, first: Int, label: String) -> some View {
        Picker(label, selection: minute) {
            ForEach(0..<96, id: \.self) { index in
                let value = first + index * 15
                Text(String(format: "%02d:%02d", value / 60, value % 60)).tag(value)
            }
        }.labelsHidden().frame(width: 90).monospacedDigit().accessibilityLabel(label)
    }

    private func reason(_ code: String) -> String {
        switch code {
        case "blocked": return language.text("请补齐前置任务并检查依赖。", "Check missing or blocked prerequisites.")
        case "estimate": return language.text("有任务估时已用完，请补充剩余工时。", "Update remaining work on tasks that have used their estimate.")
        case "active": return language.text("请先结束项目任务的计时再试排。", "Finish the active project timer before planning.")
        case "review": return language.text("请核对已排时段、专注记录和前置任务。漏计或未做的时段不会自动算作完成。",
                                            "Review earlier blocks, tracked time and prerequisites. Missed or untracked time is never counted as done.")
        case "bounds": return language.text("请检查交付时间和 14 天试排范围。", "Check the delivery time and 14-day horizon.")
        case "locked": return language.text("请在智能排期中检查锁定时段。", "Review locks in Smart schedule.")
        default: return language.text("当前时段内未找到完整方案。可扩大每日时段或调整交付时间。",
                                      "No complete plan found. Try longer hours or a different deadline.")
        }
    }

    private func timing(_ finish: Date) -> String {
        let delta = draft.deadline.timeIntervalSince(finish)
        let minutes = Int(floor(delta / 60))
        if minutes < 0 { return language.format("预计晚 %d 分钟", "%d min late", -minutes) }
        if minutes == 0 { return language.text("没有缓冲", "No buffer") }
        return language.format("余量 %d 分钟", "%d min to spare", minutes)
    }

    private func hasMoves(_ option: DeliveryOption) -> Bool {
        snapshot.contains { task in
            guard let parts = option.parts[task.id], !parts.isEmpty else { return false }
            return task.scheduleParts != parts
        }
    }

    private func optionCard(_ option: DeliveryOption, index: Int) -> some View {
        let moved = option.moved.flatMap { id in snapshot.first { $0.id == id } }
        let heading = moved == nil ? language.text("保留其他安排", "Keep other bookings") : language.text("移动一项", "Move one booking")
        let parts = option.parts.keys.sorted { a, b in
            (option.parts[a]?.first?.startAt ?? .distantFuture) < (option.parts[b]?.first?.startAt ?? .distantFuture)
        }
        return VStack(alignment: .leading, spacing: 8) {
            Text((index == 0 ? "A  " : "B  ") + heading).fontWeight(.semibold)
            if let moved {
                Text(language.text("调整 · ", "Move · ") + moved.title).foregroundStyle(DeckTheme.violet)
                Text(language.text("原计划 · ", "Before · ") + PlannerText.span(moved, calendar: calendar, language: language.current))
                    .font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
            }
            if option.shortage > 0 {
                Text(language.format("交付前还缺 %d 分钟", "%d min short before delivery", option.shortage))
                    .foregroundStyle(DeckTheme.warning)
            }
            if let note = option.reason {
                Text(reason(note)).foregroundStyle(DeckTheme.warning)
            } else if let finish = option.finish {
                Text(language.text("预计交付 · ", "Finish · ") + PlannerText.stamp(finish, calendar: calendar))
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                Text(timing(finish)).foregroundStyle(finish >= draft.deadline ? DeckTheme.warning : DeckTheme.lime)
                if let latest = option.latestStart {
                    Text(language.text("最晚开始 · ", "Latest start · ") + PlannerText.stamp(latest, calendar: calendar))
                        .font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.violet)
                }
                if let asOf = preview?.asOf, option.parts.values.contains(where: { ($0.first?.startAt ?? asOf) < asOf }) {
                    Text(language.text("按专注记录计算剩余工时。保留已开始时段，只调整后续安排。",
                                       "Remaining work uses recorded focus. Started blocks stay in place. Only future bookings change."))
                        .font(.caption).foregroundStyle(DeckTheme.cyan)
                }
                Divider()
                ForEach(parts, id: \.self) { id in
                    if let task = snapshot.first(where: { $0.id == id }) {
                        Text(task.title).fontWeight(.medium)
                            .foregroundStyle(id == option.moved ? DeckTheme.violet : DeckTheme.text)
                        ForEach(option.parts[id] ?? [], id: \.self) { part in
                            let finish = calendar.isDate(part.startAt, inSameDayAs: part.end)
                                ? PlannerText.localTime(part.end, calendar: calendar) : PlannerText.stamp(part.end, calendar: calendar)
                            let kept = part.startAt < (preview?.asOf ?? .distantPast)
                            Text(PlannerText.stamp(part.startAt, calendar: calendar) + " – " + finish
                                 + (kept ? language.text(" · 保留", " · Kept") : ""))
                                .font(.caption.monospacedDigit()).foregroundStyle(DeckTheme.muted)
                        }
                    }
                }
                if hasMoves(option) {
                    Button(language.text("应用此方案", "Apply this plan")) { decision = .apply(index) }
                        .disabled(stale || dirty)
                } else {
                    Text(language.text("计划已一致，无需调整。", "Already scheduled. No changes needed."))
                        .foregroundStyle(DeckTheme.muted)
                }
            } else {
                Text(reason("capacity")).foregroundStyle(DeckTheme.warning)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 8))
    }

    private var footer: some View {
        HStack {
            if stale {
                Text(language.text("任务已更改，请重新载入。", "Tasks changed. Reload before continuing."))
                    .foregroundStyle(DeckTheme.warning)
                Button(language.text("重新载入", "Reload")) { request(.change(draft.id)) }
            } else {
                Text(message).foregroundStyle(failed ? DeckTheme.warning : DeckTheme.lime)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if rollback?.projectID == draft.id {
                Button(language.text("撤销上次试排", "Undo last plan")) { undo() }.disabled(stale || dirty)
            }
        }.font(.system(size: 12)).frame(minHeight: 22).padding(12)
    }

    private var horizon: DateInterval {
        let day = calendar.startOfDay(for: Date())
        var limit = day
        for _ in 0..<14 { limit = calendar.dateInterval(of: .day, for: limit)?.end ?? limit }
        // Include carry-over buffers even when a meeting ended just before midnight.
        return DateInterval(start: day.addingTimeInterval(-3600), end: limit)
    }

    private func request(_ action: Decision) {
        if dirty { decision = action } else { perform(action) }
    }

    private func perform(_ action: Decision) {
        switch action {
        case .chain: draft.members = DeliveryProject.chain(members.map(\.id))
        case .close: dismiss()
        case .change(let id): load(id)
        case .dissolve: save(dissolve: true)
        case .apply(let index): apply(index)
        }
    }

    private func confirmation(_ action: Decision) -> Alert {
        let title: String, detail: String, accept: Alert.Button
        switch action {
        case .chain:
            title = language.text("按列表顺序串联？", "Link in list order?")
            detail = members.prefix(4).map(\.title).joined(separator: " → ") + (members.count > 4 ? " …" : "") + "\n"
                + language.text("每项等待上一项完成，替换当前草稿中的所有前置关系。保存项目后生效。",
                                "Each task will wait for the previous one. Replaces all draft links when you save.")
            accept = .default(Text(language.text("串联", "Link tasks"))) { perform(action) }
        case .dissolve:
            title = language.text("解散项目？", "Dissolve project?")
            detail = language.text("仅移除项目和任务依赖，保留任务、计划与计时。", "Tasks, bookings and focus records stay. Project links are removed.")
            accept = .destructive(Text(language.text("解散项目", "Dissolve project"))) { perform(action) }
        case .apply(let index):
            guard let options = preview?.options, options.indices.contains(index), let finish = options[index].finish else {
                return Alert(title: Text(language.text("请重新试排。", "Preview again.")))
            }
            title = language.text("确认应用方案？", "Apply this plan?")
            detail = PlannerText.stamp(finish, calendar: calendar) + " · " + timing(finish) + "\n"
                + language.text("将更新以上任务的计划和相关提醒。可在此窗口撤销上次排期。",
                                "Updates the listed tasks and related reminders. Undo is available in this window.")
            accept = .default(Text(language.text("确认应用", "Apply"))) { perform(action) }
        case .close, .change:
            title = language.text("放弃未保存的修改？", "Discard unsaved changes?")
            detail = language.text("已保存的项目和任务不会改变。", "Saved projects and tasks stay unchanged.")
            accept = .destructive(Text(language.text("放弃修改", "Discard"))) { perform(action) }
        }
        return Alert(title: Text(title), message: Text(detail), primaryButton: accept, secondaryButton: .cancel(Text(language.text("取消", "Cancel"))))
    }

    private func load(_ id: UUID?) {
        store.refreshFromDisk()
        snapshot = store.tasks
        var next = DeliveryDraft()
        if let id, let project = projects.first(where: { $0.id == id }) {
            next.id = id
            next.name = project.name
            next.deadline = project.deadlineAt
            for task in snapshot where !task.isDeleted && task.project?.id == id {
                next.members[task.id] = task.project?.requires ?? []
            }
        }
        original = next
        draft = next
        loaded = true
        query = ""
        preview = nil
        message = ""
        failed = false
    }

    private func createCopy(name: String, deadline: Date, omitMissing: Bool) -> Bool {
        guard !stale, !dirty, existing else { return false }
        do {
            let id = try store.copyProject(source: original.id, name: name, deadlineAt: deadline,
                                           expected: snapshot, omitMissing: omitMissing)
            rollback = nil
            load(id)
            message = language.text("新项目已创建，可开始试排。", "Project created. Ready to preview.")
            return true
        } catch { return false }
    }

    private func save(dissolve: Bool) {
        guard !stale, dissolve || (!draft.members.isEmpty && issue == nil && TaskItem.hasTitle(draft.cleanName)) else { return }
        do {
            let project = dissolve ? original : draft
            try store.saveProject(id: project.id, name: project.cleanName, deadlineAt: project.deadline,
                                  members: dissolve ? [:] : project.members, expected: snapshot)
            rollback = nil
            load(dissolve ? nil : project.id)
            notifications.reconcileTaskReminders()
            message = dissolve ? language.text("项目已解散，任务已保留。", "Project dissolved. Tasks kept.")
                : language.text("项目已保存，可开始试排。", "Project saved. Ready to preview.")
        } catch {
            reject(language.text("项目未保存，请检查成员和依赖并重新载入。", "Project not saved. Check members and links, then reload."))
        }
    }

    private func busy() -> [DateInterval]? {
        guard let spans = availability.intervals(in: horizon, fresh: true) else {
            reject(language.text("无法读取所选日历，请检查权限或清除日历选择。", "Check calendar access or clear selected calendars."))
            return nil
        }
        return spans
    }

    private func predict() {
        guard !stale, !dirty, existing, let spans = busy() else { return }
        do {
            preview = try store.previewDelivery(id: draft.id, startMinute: start, endMinute: end,
                                                busy: spans, focusUntil: focus.runningGoalEnd, rules: deliveryRules)
            failed = false
            message = preview?.options.isEmpty == true ? reason("capacity") : ""
        } catch {
            reject(language.text("试排未完成，请核对项目、时段和计时。", "Check the project, hours and timer, then preview again."))
        }
    }

    private func apply(_ index: Int) {
        guard let preview, preview.rules == deliveryRules, preview.options.indices.contains(index),
              !dirty, !stale, let spans = busy() else { return }
        do {
            rollback = try store.applyDelivery(preview, index: index, busy: spans, focusUntil: focus.runningGoalEnd)
            load(draft.id)
            notifications.reconcileTaskReminders()
            message = language.text("已应用。可在此窗口撤销上次排期。", "Applied. Undo is available in this window.")
        } catch {
            reject(language.text("未应用，任务、计时或日历可能已更改，请重新试排。", "Not applied. Check tasks, timer and calendars, then preview again."))
        }
    }

    private func undo() {
        guard !stale, !dirty, let rollback, let spans = busy() else { return }
        do {
            try store.undoDelivery(rollback, busy: spans, focusUntil: focus.runningGoalEnd)
            self.rollback = nil
            load(draft.id)
            notifications.reconcileTaskReminders()
            message = language.text("已恢复原计划。", "Previous schedule restored.")
        } catch {
            reject(language.text("任务、计时或日历已变化，无法撤销。", "Tasks, timer or calendar changed. Could not undo."))
        }
    }

    private func reject(_ text: String) {
        store.refreshFromDisk()
        focus.refreshFromDatabase()
        preview = nil
        failed = true
        message = text
    }
}
