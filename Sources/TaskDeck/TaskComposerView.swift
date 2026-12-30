import SwiftUI
import UserNotifications

extension TaskRecurrence {
    func cadence(interval: Int, in language: AppLanguage) -> String {
        guard interval > 1 else { return title(in: language) }
        switch self {
        case .daily: return language == .simplifiedChinese ? "每 \(interval) 天" : "Every \(interval) days"
        case .weekly: return language == .simplifiedChinese ? "每 \(interval) 周" : "Every \(interval) weeks"
        case .monthly: return language == .simplifiedChinese ? "每 \(interval) 个月" : "Every \(interval) months"
        default: return title(in: language)
        }
    }
}

enum DeadlineWarning {
    case overdue, latePlan, overdueAndLate

    static func check(_ day: String, planned: Date?, completed: Bool, now: Date = Date()) -> Self? {
        guard !completed else { return nil }
        let late = planned.map { day < DayStamp.string($0) } ?? false
        if day < DayStamp.string(now) { return late ? .overdueAndLate : .overdue }
        return late ? .latePlan : nil
    }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .overdue: return language == .simplifiedChinese ? "已过截止日" : "Past deadline"
        case .latePlan: return language == .simplifiedChinese ? "计划晚于截止日" : "Planned after deadline"
        case .overdueAndLate: return Self.overdue.title(in: language) + " · " + Self.latePlan.title(in: language)
        }
    }
}

struct TaskComposerView: View {
    private enum ReminderMode { case off, planned, custom }

    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss

    private let editingTask: TaskItem?

    @State private var direction: String
    @State private var title: String
    @State private var notes: String
    @State private var estimatedMinutes: Int
    @State private var priority: TaskPriority
    @State private var hasDueDate: Bool
    @State private var dueAt: Date
    @State private var earliestStart: LocalTimeInput?
    @State private var deadlineEnabled: Bool
    @State private var deadlineDay: String?
    @State private var reminderMode: ReminderMode
    @State private var reminderCalendar: Calendar
    @State private var customReminder: LocalTimeInput?
    @State private var recurrence: TaskRecurrence
    @State private var recurrenceInterval: Int
    @State private var recurrenceFromCompletion: Bool
    @State private var onlyThis = true
    @State private var subtasks: [Subtask]
    @State private var newSubtaskTitle = ""
    @State private var saveFailed = false
    @State private var bookingReview: Planner.RepeatReview?

    init(editingTask: TaskItem? = nil, filter: TaskFilter = .today, selectedDirection: String? = nil) {
        self.editingTask = editingTask
        let defaultDirection = selectedDirection == "未分类" ? "" : (selectedDirection ?? "")
        _direction = State(initialValue: editingTask?.direction ?? defaultDirection)
        _title = State(initialValue: editingTask?.title ?? "")
        _notes = State(initialValue: editingTask?.notes ?? "")
        _estimatedMinutes = State(initialValue: editingTask?.estimatedMinutes ?? 25)
        _priority = State(initialValue: editingTask?.priority ?? .normal)
        let isScheduled = editingTask.map { $0.dueAt != nil } ?? (filter != .inbox)
        let defaultTime = filter == .tomorrow ? TaskSchedule.tomorrowMorning() : TaskSchedule.today()
        _hasDueDate = State(initialValue: isScheduled)
        _dueAt = State(initialValue: editingTask?.dueAt ?? defaultTime)
        _deadlineEnabled = State(initialValue: editingTask?.deadlineDay != nil)
        _deadlineDay = State(initialValue: editingTask?.deadlineDay)
        let calendar = DayStamp.gregorian(.current)
        _reminderCalendar = State(initialValue: calendar)
        _earliestStart = State(initialValue: editingTask?.availableAt.map { LocalTimeInput($0, calendar: calendar) })
        _customReminder = State(initialValue: editingTask?.reminderAt.map { LocalTimeInput($0, calendar: calendar) })
        let enabled = editingTask?.reminderEnabled == true
        _reminderMode = State(initialValue: !enabled ? .off : (editingTask?.reminderAt != nil ? .custom : .planned))
        _recurrence = State(initialValue: editingTask?.recurrence ?? .none)
        _recurrenceInterval = State(initialValue: editingTask?.recurrenceInterval ?? 1)
        _recurrenceFromCompletion = State(initialValue: editingTask?.recurrenceFromCompletion ?? false)
        _subtasks = State(initialValue: editingTask?.subtasks ?? [])
    }

    var body: some View {
        ZStack {
            DeckTheme.void.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                header

                Rectangle()
                    .fill(DeckTheme.border)
                    .frame(height: 1)
                    .padding(.vertical, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        directionSection
                        descriptionSection
                        schedulingSection
                        if let task = editingTask, !task.plannedBlocks.isEmpty {
                            Text(language.text("更改计划时间或估时会替换当前的分段计划。",
                                               "Editing the start or estimate replaces this block schedule."))
                                .foregroundStyle(DeckTheme.warning).font(.caption)
                        }
                        subtaskSection
                        prioritySection
                        durationSection
                    }
                    .padding(.trailing, 10)
                }

                if saveFailed {
                    TaskSaveFailureNotice()
                        .padding(.top, 12)
                }

                actionBar
                    .padding(.top, 18)
            }
            .padding(22)
        }
        .frame(width: 560, height: min(780, max(400, (NSScreen.main?.visibleFrame.height ?? 860) - 80)))
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, language.current.locale)
        .alert(language.text("核对计划", "Review plan"), isPresented: Binding(
            get: { bookingReview != nil }, set: { if !$0 { bookingReview = nil } }
        ), presenting: bookingReview) { review in
            Button(language.text("取消", "Cancel"), role: .cancel) {}
            Button(language.text("仍然保存", "Save anyway")) { saveTask(accepting: review) }
        } message: { review in
            Text(review.summary(language))
        }
        .onChange(of: recurrence) { value in
            if value != .none { hasDueDate = true }
            if !value.supportsInterval { recurrenceInterval = 1 }
            if value == .none { recurrenceFromCompletion = false }
        }
        .onChange(of: hasDueDate) { enabled in
            if !enabled {
                if reminderMode == .planned { reminderMode = .off }
                recurrence = .none
            }
        }
    }

    private var header: some View {
        HStack {
            Text(editingTask == nil ? language.text("添加任务", "Add task") : language.text("编辑任务", "Edit task"))
                .font(.system(size: 20, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("关闭任务编辑器", "Close task editor"))
        }
    }

    private var directionSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                FieldLabel(text: language.text("方向", "Direction"))
                Spacer()
                Text(language.text("选择已有方向或输入新方向", "Choose a direction or enter a new one"))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
            }
            DirectionInputField(direction: $direction, directions: store.directions)
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            FieldLabel(text: language.text("任务名称", "Task name"))
            ZStack(alignment: .topLeading) {
                if title.isEmpty {
                    Text(language.text("例如，整理本周的用户反馈", "e.g. Review this week’s feedback"))
                        .font(.system(size: 13))
                        .foregroundStyle(DeckTheme.muted)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 12)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $title)
                    .font(.system(size: 14, weight: .medium))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(height: 58)
                    .accessibilityLabel(language.text("任务名称", "Task name"))
            }
            .background(DeckTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(DeckTheme.border))

            TextField(language.text("备注（可选）", "Notes (optional)"), text: $notes)
                .deckTextField()
                .accessibilityLabel(language.text("任务备注", "Task notes"))
        }
    }

    private var prioritySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            FieldLabel(text: language.text("优先级", "Priority"))
            HStack(spacing: 7) {
                ForEach(TaskPriority.allCases) { item in
                    Button { priority = item } label: {
                        Label(item.title(in: language.current), systemImage: item.symbol)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(priority == item ? priorityColor(item) : DeckTheme.muted)
                            .frame(maxWidth: .infinity)
                            .frame(height: 32)
                            .background(priority == item ? priorityColor(item).opacity(0.10) : DeckTheme.panel)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay {
                                RoundedRectangle(cornerRadius: 7)
                                    .stroke(priority == item ? priorityColor(item).opacity(0.7) : DeckTheme.border)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("设置优先级", "Set priority") + " " + item.title(in: language.current))
                    .accessibilityAddTraits(priority == item ? .isSelected : [])
                    .accessibilityValue(priority == item
                        ? language.text("已选择", "Selected")
                        : language.text("未选择", "Not selected"))
                }
            }
        }
    }

    private var subtaskSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                FieldLabel(text: language.text("子任务", "Subtasks"))
                Spacer()
                if !subtasks.isEmpty {
                    Text("\(subtasks.filter(\.isCompleted).count)/\(subtasks.count)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DeckTheme.cyan)
                }
            }

            ForEach($subtasks) { $subtask in
                HStack(spacing: 9) {
                    Button {
                        subtask.completedAt = subtask.isCompleted ? nil : Date()
                    } label: {
                        Image(systemName: subtask.isCompleted ? "checkmark.square.fill" : "square")
                            .foregroundStyle(subtask.isCompleted ? DeckTheme.lime : DeckTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(subtask.isCompleted
                        ? language.text("将子任务恢复为未完成", "Mark subtask incomplete")
                        : language.text("完成子任务", "Complete subtask"))
                    .accessibilityValue(subtask.title)
                    TextField(language.text("子任务描述", "Subtask description"), text: $subtask.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .strikethrough(subtask.isCompleted)
                    Button {
                        subtasks.removeAll { $0.id == subtask.id }
                        normalizeSubtaskPositions()
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(DeckTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("移除子任务", "Remove subtask") + " " + subtask.title)
                }
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(DeckTheme.panelRaised)
                .clipShape(RoundedRectangle(cornerRadius: 7))
            }

            HStack(spacing: 8) {
                TextField(language.text("添加子任务", "Add a subtask"), text: $newSubtaskTitle)
                    .deckTextField()
                    .onSubmit(addSubtaskDraft)
                    .accessibilityLabel(language.text("新子任务", "New subtask"))
                Button(action: addSubtaskDraft) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DeckTheme.cyan)
                        .frame(width: 36, height: 36)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .disabled(newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(language.text("添加子任务", "Add subtask"))
            }
        }
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            FieldLabel(text: language.text("预计时间", "Estimated time"))
            DurationInputField(estimatedMinutes: $estimatedMinutes)
        }
    }

    private var availableAt: Date? { earliestStart?.resolved(in: reminderCalendar) }

    private var validAvailability: Bool {
        earliestStart == nil || (availableAt != nil && DayStamp.supportsReminder(availableAt))
    }

    @ViewBuilder
    private var earliestStartOptions: some View {
        Toggle(language.text("最早可开始", "Earliest start"), isOn: Binding(
            get: { earliestStart != nil },
            set: { enabled in
                earliestStart = enabled ? LocalTimeInput(hasDueDate ? dueAt : Date(), calendar: reminderCalendar) : nil
            }
        ))
        if let input = Binding($earliestStart) {
            HStack {
                DatePicker(language.text("开始日期", "Start date"), selection: input.day, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .environment(\.calendar, reminderCalendar)
                    .environment(\.timeZone, reminderCalendar.timeZone)
                TextField("HH:mm:ss", text: input.time)
                    .textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 90)
                    .accessibilityLabel(language.text("最早可开始时间", "Earliest start time"))
            }
            Text(language.text("在此之前不推荐空档或自动排期。手动计划和提醒保持不变。",
                               "Suggestions and automatic plans start here. Manual plans and reminders stay unchanged."))
                .font(.caption).foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            if !validAvailability {
                Text(language.text("请填写有效日期和 24 小时时间（HH:mm:ss）。", "Enter a valid date and 24-hour time (HH:mm:ss)."))
                    .foregroundStyle(DeckTheme.warning)
            } else if let availableAt {
                if deadlineEnabled, let deadlineDay, deadlineDay < DayStamp.string(availableAt, calendar: reminderCalendar) {
                    Label(language.text("截止日早于最早可开始时间。", "Deadline is before the earliest start."),
                          systemImage: "exclamationmark.triangle").foregroundStyle(DeckTheme.warning)
                }
                if hasDueDate, dueAt < availableAt {
                    Text(language.text("手动计划早于最早可开始时间。", "Manual plan is before the earliest start."))
                        .foregroundStyle(DeckTheme.warning)
                }
            }
        }
    }

    private var deadlineToggle: Binding<Bool> {
        Binding(
            get: { deadlineEnabled },
            set: { enabled in
                if enabled && deadlineDay == nil {
                    deadlineDay = DayStamp.string(hasDueDate ? dueAt : Date())
                }
                deadlineEnabled = enabled
            }
        )
    }

    // Use the same fixed calendar on both sides of the date-only picker.
    // Only choosing the initial day uses the local time zone of the plan.
    private var deadlineDate: Binding<Date> {
        let calendar = DayStamp.gregorian(.gmt)
        return Binding(
            get: { deadlineDay.flatMap { DayStamp.date($0, calendar: calendar) } ?? Date() },
            set: { deadlineDay = DayStamp.string($0, calendar: calendar) }
        )
    }

    private var draftDeadlineReference: Date? {
        guard hasDueDate else { return nil }
        if let task = editingTask, task.dueAt == dueAt, task.estimatedMinutes == estimatedMinutes {
            return task.deadlineReference
        }
        return ScheduledPart(startAt: dueAt, minutes: estimatedMinutes).lastOccupiedSecond
    }

    private var schedulingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldLabel(text: language.text("日程与提醒", "Schedule and reminders"))

            HStack {
                Toggle(language.text("计划日期", "Planned date"), isOn: $hasDueDate)
                    .toggleStyle(.switch)
                Spacer()
                if hasDueDate {
                    DatePicker(
                        language.text("计划日期与时间", "Planned date and time"),
                        selection: $dueAt,
                        displayedComponents: [.date, .hourAndMinute]
                    )
                    .labelsHidden()
                    .datePickerStyle(.field)
                } else {
                    Label(TaskFilter.inbox.title(in: language.current), systemImage: TaskFilter.inbox.symbol)
                        .foregroundStyle(DeckTheme.muted)
                }
            }

            HStack {
                Toggle(language.text("截止日期", "Deadline"), isOn: deadlineToggle)
                    .toggleStyle(.switch)
                Spacer()
                if deadlineEnabled {
                    DatePicker(language.text("截止日期", "Deadline"), selection: deadlineDate, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .environment(\.calendar, DayStamp.gregorian(.gmt))
                        .environment(\.timeZone, .gmt)
                }
            }

            if deadlineEnabled, let day = deadlineDay {
                if !DayStamp.isValid(day) {
                    Label(language.text("截止年份须在 1583 至 9999 年之间。", "Use a deadline year from 1583 to 9999."),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DeckTheme.warning)
                } else if let warning = DeadlineWarning.check(
                    day, planned: draftDeadlineReference, completed: editingTask?.isCompleted == true
                ) {
                    Label(warning.title(in: language.current), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(DeckTheme.warning)
                }
                Text(language.text(
                    "手动推迟计划不会更改截止日期。重复任务的下一次计划会相应移动截止日期。",
                    "Postponing keeps the deadline. A new or skipped occurrence shifts it with the plan."
                ))
                .font(.system(size: 11))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }

            earliestStartOptions
            if hasDueDate { repeatOptions }
            reminderOptions
        }
        .font(.system(size: 12))
        .padding(12)
        .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private var reminderSelection: Binding<ReminderMode> {
        Binding(
            get: { reminderMode == .planned && !hasDueDate ? .off : reminderMode },
            set: { mode in
                if mode == .custom, customReminder == nil {
                    let date = Self.suggestedReminder(for: hasDueDate ? dueAt : nil)
                    customReminder = LocalTimeInput(date, calendar: reminderCalendar)
                }
                reminderMode = mode
            }
        )
    }

    private static func suggestedReminder(for plan: Date?, now: Date = Date()) -> Date {
        if let plan {
            let before = Date(timeIntervalSince1970: floor(plan.timeIntervalSince1970 / 60) * 60 - 900)
            if before > now { return before }
        }
        return Date(timeIntervalSince1970: ceil(now.timeIntervalSince1970 / 60) * 60 + 900)
    }

    private var reminderTime: Date? {
        switch reminderMode {
        case .off: return nil
        case .planned: return hasDueDate ? dueAt : nil
        case .custom: return customReminder?.resolved(in: reminderCalendar)
        }
    }

    private var validReminder: Bool {
        guard reminderMode == .custom else { return true }
        guard let reminderTime else { return false }
        return DayStamp.supportsReminder(reminderTime)
    }

    @ViewBuilder
    private var reminderOptions: some View {
        Divider()
        Picker(language.text("提醒", "Reminder"), selection: reminderSelection) {
            Text(language.text("关闭", "Off")).tag(ReminderMode.off)
            if hasDueDate { Text(language.text("按计划时间", "At plan time")).tag(ReminderMode.planned) }
            Text(language.text("自定义时间", "Custom date & time")).tag(ReminderMode.custom)
        }
        .pickerStyle(.segmented)

        if reminderMode == .custom, let input = Binding($customReminder) {
            HStack {
                DatePicker(language.text("提醒日期", "Reminder date"), selection: input.day, displayedComponents: .date)
                    .datePickerStyle(.field)
                    .environment(\.calendar, reminderCalendar)
                    .environment(\.timeZone, reminderCalendar.timeZone)
                TextField("HH:mm:ss", text: input.time)
                    .textFieldStyle(.roundedBorder)
                    .monospacedDigit()
                    .frame(width: 90)
                    .accessibilityLabel(language.text("提醒时间", "Reminder time"))
                    .accessibilityHint(language.text("请用 24 小时制，如 14:30:00。", "Use 24-hour time, for example 14:30:00."))
                Text(language.text("24 小时制，如 14:30:00", "24-hour example 14:30:00"))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
            }
            Text(recurrence == .none
                 ? language.text("更改或取消计划后，提醒时间保持不变。", "Changing or removing the plan keeps this reminder.")
                 : language.text("更改计划后，提醒时间保持不变。重复或跳过时，提醒会随下次计划移动。", "Changing the plan keeps this reminder. Repeating or skipping shifts it with the next plan."))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }

        if !validReminder {
            let issue = reminderTime == nil
                ? language.text("请按 HH:mm:ss 输入有效的本地时间。", "Enter a valid local time in HH:mm:ss format.")
                : language.text("提醒时间的 UTC 年份须在 1583 到 9999 之间。", "Choose a reminder between 1583 and 9999 UTC.")
            Label(issue, systemImage: "exclamationmark.triangle")
                .foregroundStyle(DeckTheme.warning)
        } else if let date = reminderTime {
            let preview = TaskReminderLabel.timestamp(date, calendar: reminderCalendar)
            if editingTask?.isCompleted == true {
                Label(preview + language.text(" · 任务完成后暂停通知。", " · Notifications pause while completed."), systemImage: "bell.slash")
                    .foregroundStyle(DeckTheme.muted)
            } else {
                ReminderStatus(trigger: TaskReminderLabel.triggerDate(date)) { passed in
                    if passed {
                        Label(preview + language.text(" · 提醒时间已过，保存后不会发送通知。", " · Past time. Saving will not send a notification."), systemImage: "bell.slash")
                            .foregroundStyle(DeckTheme.warning)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            Label("\(preview) · \(reminderCalendar.timeZone.identifier)", systemImage: "bell.fill")
                                .foregroundStyle(DeckTheme.cyan)
                            if notifications.authorizationStatus == .denied {
                                Text(language.text("通知已关闭。请在“系统设置 → 通知”中允许 TaskDeck 发送通知。", "Notifications are disabled. Enable TaskDeck in System Settings → Notifications."))
                                    .foregroundStyle(DeckTheme.warning)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private var repeatKind: Binding<TaskRecurrence> {
        Binding(get: {
            if case .selectedDays = recurrence { return .selectedDays(31) }
            return recurrence
        }, set: { recurrence = $0 })
    }

    private var sameRule: Bool {
        guard let task = editingTask, recurrence != .none, task.recurrence == recurrence else { return false }
        return task.recurrenceInterval == (recurrence.supportsInterval ? recurrenceInterval : 1)
            && task.recurrenceFromCompletion == recurrenceFromCompletion
    }

    private var keepRule: Bool {
        sameRule && onlyThis
    }

    private var repeatPreview: String {
        var task = editingTask
        task?.moveOccurrence(to: dueAt, onlyThis: keepRule)
        return recurrence.previewDates(start: dueAt, interval: recurrenceInterval,
                                      fromCompletion: recurrenceFromCompletion, anchor: task?.recurrenceAnchorDay,
                                      origin: task?.recurrenceOriginAt)
            .map { $0.formatted(date: .numeric, time: .shortened) }.joined(separator: "  ·  ")
    }

    @ViewBuilder
    private var repeatOptions: some View {
        HStack {
            Picker(language.text("重复规则", "Repeat"), selection: repeatKind) {
                ForEach(TaskRecurrence.allCases) { item in
                    Text(item.title(in: language.current)).tag(item)
                }
            }
            .frame(width: 190)
            Spacer()
            if recurrence.supportsInterval {
                Stepper(value: $recurrenceInterval, in: 1...99) {
                    Text(language.format("间隔 %d", "Interval %d", recurrenceInterval))
                }
                .fixedSize()
                .accessibilityValue(recurrence.cadence(interval: recurrenceInterval, in: language.current))
            }
        }
        if case .selectedDays(let mask) = recurrence {
            HStack(spacing: 5) {
                ForEach(0..<7, id: \.self) { index in
                    let bit = 1 << index
                    let label = language.current == .simplifiedChinese
                        ? ["一","二","三","四","五","六","日"][index]
                        : ["Mo","Tu","We","Th","Fr","Sa","Su"][index]
                    Button(label) { if mask != bit { recurrence = .selectedDays(mask ^ bit) } }
                        .buttonStyle(.bordered)
                        .tint(mask & bit != 0 ? DeckTheme.cyan : DeckTheme.muted)
                        .accessibilityValue(mask & bit != 0 ? language.text("已选择", "Selected") : "")
                }
            }
        }
        if recurrence != .none {
            Picker(language.text("重复起点", "Repeat from"), selection: $recurrenceFromCompletion) {
                Text(language.text("计划日期", "Planned date")).tag(false)
                Text(language.text("完成日期", "Completion date")).tag(true)
            }
            .pickerStyle(.segmented)
            if sameRule {
                Picker(language.text("改期范围", "Move"), selection: $onlyThis) {
                    Text(language.text("仅这一次", "Only this occurrence")).tag(true)
                    Text(language.text("本次及以后", "This and future occurrences")).tag(false)
                }
                .pickerStyle(.segmented)
            }
            Text(language.text("后续三次（假定按时完成）", "Next three if completed on plan") + "  " + repeatPreview)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(DeckTheme.cyan)
                .fixedSize(horizontal: false, vertical: true)
            let cadence = recurrence.cadence(interval: recurrenceInterval, in: language.current)
            let hint = recurrence == .monthly
                ? language.text("保留计划时刻。短月没有对应日期时使用月底。", "Keeps the planned time. Shorter months use the last available day.")
                : language.text("保留计划时刻。", "Keeps the planned time of day.")
            Text("\(cadence) · \(hint)")
                .font(.system(size: 11))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actionBar: some View {
        let saveLabel = editingTask == nil ? language.text("添加任务", "Add task") : language.text("保存修改", "Save changes")
        return HStack(spacing: 10) {
            Text(language.text("⌘ ↩ 保存", "⌘ ↩ Save"))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
            Spacer()
            Button { dismiss() } label: {
                Text(language.text("取消", "Cancel"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DeckTheme.text)
                    .frame(minWidth: 72, minHeight: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)

            Button(action: { saveTask() }) {
                Label(saveLabel, systemImage: editingTask == nil ? "plus" : "checkmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(canSave ? DeckTheme.void : DeckTheme.muted)
                    .padding(.horizontal, 16)
                    .frame(minWidth: 110, minHeight: 34)
                    .background(canSave ? DeckTheme.cyan : DeckTheme.panelRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    private var canSave: Bool {
        TaskItem.hasTitle(title) && validReminder && validAvailability && (!deadlineEnabled || deadlineDay.map(DayStamp.isValid) == true)
    }

    private func priorityColor(_ item: TaskPriority) -> Color {
        switch item {
        case .normal: return DeckTheme.text
        case .important: return DeckTheme.cyan
        case .urgent: return DeckTheme.warning
        }
    }

    private func persistDraft() -> TaskItem? {
        guard canSave else { return nil }
        let reminder = reminderTime
        let customTime = reminderMode == .custom ? reminder : nil
        let deadline = deadlineEnabled ? deadlineDay : nil
        let rule: TaskRecurrence = hasDueDate ? recurrence : .none
        let interval = rule.supportsInterval ? recurrenceInterval : 1
        let fromCompletion = rule != .none && recurrenceFromCompletion
        if var task = editingTask {
            let originalPlan = task.planToken
            task.direction = direction
            task.title = title
            task.notes = notes
            task.estimatedMinutes = estimatedMinutes
            task.priority = priority
            task.moveOccurrence(to: hasDueDate ? dueAt : nil, onlyThis: keepRule)
            task.reminderEnabled = reminder != nil
            task.reminderAt = customTime
            task.deadlineDay = deadline
            task.availableAt = availableAt
            task.recurrence = rule
            task.recurrenceInterval = interval
            task.recurrenceFromCompletion = fromCompletion
            if let previous = editingTask { task.preserveTiming(of: previous, onlyThis: keepRule) }
            task.subtasks = subtasks
            return store.update(task, expectedPlan: originalPlan)
        }
        return store.add(
            direction: direction,
            title: title,
            notes: notes,
            estimatedMinutes: estimatedMinutes,
            priority: priority,
            dueAt: hasDueDate ? dueAt : nil,
            reminderEnabled: reminder != nil,
            recurrence: rule,
            subtasks: subtasks,
            deadlineDay: deadline,
            recurrenceInterval: interval,
            recurrenceFromCompletion: fromCompletion,
            reminderAt: customTime,
            availableAt: availableAt
        )
    }

    private func saveTask(accepting approved: Planner.RepeatReview? = nil) {
        guard canSave else { return }
        if hasDueDate, editingTask?.isCompleted != true, editingTask?.dueAt != dueAt
            || editingTask?.estimatedMinutes != estimatedMinutes || editingTask?.availableAt != availableAt {
            store.refreshFromDisk()
            let keepBlocks = editingTask?.dueAt == dueAt && editingTask?.estimatedMinutes == estimatedMinutes
            let minutes = keepBlocks ? editingTask?.plannedBlocks.first?.minutes ?? estimatedMinutes : estimatedMinutes
            let booking = TaskItem(id: editingTask?.id ?? UUID(), direction: direction, title: title,
                                   estimatedMinutes: minutes, dueAt: dueAt, availableAt: availableAt)
            let current = CalendarAvailability.shared.review(booking, at: dueAt, tasks: store.tasks, focus: focus)
            if let approved, approved != current {
                saveFailed = true
                return
            }
            if approved == nil && current.requiresApproval {
                bookingReview = current
                return
            }
        }
        guard let savedTask = persistDraft() else {
            saveFailed = true
            return
        }
        if let editingTask, editingTask.effectiveReminderAt != savedTask.effectiveReminderAt {
            notifications.cancel(for: editingTask)
        }
        if let date = savedTask.effectiveReminderAt, TaskReminderLabel.triggerDate(date) > Date(), !savedTask.isCompleted {
            if notifications.authorizationStatus == .notDetermined {
                if editingTask?.effectiveReminderAt != date { notifications.requestAuthorization() }
            } else if notifications.authorizationStatus != .denied {
                notifications.schedule(for: savedTask)
            }
        }
        focus.updateActiveTaskDetails(from: savedTask)
        dismiss()
    }

    private func addSubtaskDraft() {
        let cleanTitle = newSubtaskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return }
        subtasks.append(Subtask(title: cleanTitle, position: subtasks.count))
        newSubtaskTitle = ""
    }

    private func normalizeSubtaskPositions() {
        subtasks = subtasks.enumerated().map { position, value in
            var subtask = value
            subtask.position = position
            return subtask
        }
    }
}

struct TaskSaveFailureNotice: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore

    var body: some View {
        let message = "Task not saved. Your input is still here. Please try again."
        Label(language.text(store.persistenceError ?? "未保存任务。输入内容已保留，请重试。", message), systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 12))
            .foregroundStyle(DeckTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }
}

struct DirectionInputField: View {
    @EnvironmentObject private var language: LanguageStore
    @Binding var direction: String
    let directions: [String]
    var compact = false

    @State private var showingSuggestions = false
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: compact ? 7 : 9) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: compact ? 11 : 13, weight: .medium))
                .foregroundStyle(DeckTheme.cyan)

            TextField(
                language.text("搜索或输入方向", "Search or enter a direction"),
                text: $direction
            )
            .textFieldStyle(.plain)
            .font(.system(size: compact ? 12 : 13, weight: .medium))
            .focused($isFocused)
            .onSubmit {
                direction = trimmedDirection
                showingSuggestions = false
            }
            .accessibilityLabel(language.text("方向", "Direction"))
            .accessibilityHint(language.text(
                "输入时会显示匹配的已有方向，也可以创建新方向",
                "Typing shows matching existing directions and also allows a new direction"
            ))

            if !direction.isEmpty {
                Button {
                    direction = ""
                    showingSuggestions = true
                    isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(DeckTheme.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("清空方向", "Clear direction"))
            }

            Button {
                showingSuggestions.toggle()
                if showingSuggestions { isFocused = true }
            } label: {
                Image(systemName: showingSuggestions ? "chevron.up" : "chevron.down")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.cyan)
                    .frame(width: compact ? 22 : 26, height: compact ? 22 : 26)
                    .background(DeckTheme.cyan.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("显示匹配方向", "Show matching directions"))
        }
        .padding(.horizontal, compact ? 10 : 12)
        .frame(height: compact ? 34 : 36)
        .background(compact ? DeckTheme.panelRaised : DeckTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: compact ? 7 : 9))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 7 : 9)
                .stroke(showingSuggestions || isFocused ? DeckTheme.cyan : DeckTheme.border, lineWidth: 1)
        )
        .popover(isPresented: $showingSuggestions, arrowEdge: .top) {
            directionSuggestions
        }
        .onChange(of: isFocused) { focused in
            if focused { showingSuggestions = true }
        }
        .onChange(of: direction) { _ in
            if isFocused { showingSuggestions = true }
        }
    }

    private var directionSuggestions: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.text("匹配方向", "Matching directions"))
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(matchingDirections.count)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(DeckTheme.muted)
            }

            if matchingDirections.isEmpty {
                Text(trimmedDirection.isEmpty
                    ? language.text("输入名称即可新建方向。", "Type a name to create a direction.")
                    : language.text("没有匹配的已有方向。", "No existing direction matches."))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(matchingDirections, id: \.self) { item in
                            directionButton(item)
                        }
                    }
                }
                .frame(maxHeight: 190)
                .scrollIndicators(.never)
            }

            if canCreateDirection {
                Divider().overlay(DeckTheme.border)
                Button {
                    selectDirection(trimmedDirection)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(DeckTheme.void)
                            .frame(width: 24, height: 24)
                            .background(DeckTheme.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text(language.format(
                            "创建新方向“%@”",
                            "Create new direction “%@”",
                            trimmedDirection
                        ))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.format(
                    "创建新方向 %@",
                    "Create new direction %@",
                    trimmedDirection
                ))
            }
        }
        .padding(14)
        .frame(width: compact ? 292 : 360)
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
    }

    private func directionButton(_ item: String) -> some View {
        Button {
            selectDirection(item)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: item.caseInsensitiveCompare(trimmedDirection) == .orderedSame
                    ? "checkmark.circle.fill"
                    : "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.cyan)
                    .frame(width: 24, height: 24)
                    .background(DeckTheme.cyan.opacity(0.09))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(item)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer()
                Image(systemName: "arrow.turn.down.left")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(DeckTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("选择方向", "Select direction") + " " + item)
    }

    private var trimmedDirection: String {
        direction.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var availableDirections: [String] {
        directions.filter { !$0.isEmpty && $0 != "未分类" }
    }

    private var matchingDirections: [String] {
        let query = trimmedDirection
        guard !query.isEmpty else { return Array(availableDirections.prefix(8)) }
        return availableDirections
            .filter { $0.localizedCaseInsensitiveContains(query) }
            .sorted { left, right in
                let normalizedQuery = query.lowercased()
                let leftPrefix = left.lowercased().hasPrefix(normalizedQuery)
                let rightPrefix = right.lowercased().hasPrefix(normalizedQuery)
                if leftPrefix != rightPrefix { return leftPrefix }
                return left.localizedCaseInsensitiveCompare(right) == .orderedAscending
            }
            .prefix(8)
            .map { $0 }
    }

    private var canCreateDirection: Bool {
        !trimmedDirection.isEmpty
            && !availableDirections.contains { $0.caseInsensitiveCompare(trimmedDirection) == .orderedSame }
    }

    private func selectDirection(_ value: String) {
        direction = value
        showingSuggestions = false
        isFocused = false
    }
}

enum DurationInputUnit: String, CaseIterable, Identifiable {
    case minutes
    case hours

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .minutes: return language == .simplifiedChinese ? "分钟" : "Minutes"
        case .hours: return language == .simplifiedChinese ? "小时" : "Hours"
        }
    }
}

struct DurationInputField: View {
    @EnvironmentObject private var language: LanguageStore
    @Binding var estimatedMinutes: Int
    @State private var unit: DurationInputUnit
    private let showsHint: Bool

    init(estimatedMinutes: Binding<Int>, showsHint: Bool = true) {
        _estimatedMinutes = estimatedMinutes
        self.showsHint = showsHint
        let value = estimatedMinutes.wrappedValue
        _unit = State(initialValue: value >= 60 && value.isMultiple(of: 60) ? .hours : .minutes)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField(language.text("输入时长", "Enter duration"), value: amount, format: .number)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 11)
                    .frame(height: 34)
                    .background(DeckTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(DeckTheme.border))
                    .accessibilityLabel(language.text("自定义预计时长", "Custom estimated duration"))

                Picker(language.text("时长单位", "Duration unit"), selection: $unit) {
                    ForEach(DurationInputUnit.allCases) { item in
                        Text(item.title(in: language.current)).tag(item)
                    }
                }
                .labelsHidden()
                .frame(width: 112)
                .accessibilityLabel(language.text("时长单位", "Duration unit"))
            }

            if showsHint {
                Text(language.text(
                    "最长 60 小时。",
                    "Up to 60 hours."
                ))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
            }
        }
        .onChange(of: unit) { newUnit in
            let normalizedAmount: Int
            switch newUnit {
            case .minutes:
                normalizedAmount = min(TaskItem.maximumEstimatedMinutes, max(1, estimatedMinutes))
                estimatedMinutes = normalizedAmount
            case .hours:
                normalizedAmount = min(60, max(1, Int((Double(estimatedMinutes) / 60).rounded())))
                estimatedMinutes = normalizedAmount * 60
            }
        }
    }

    private var amount: Binding<Int> {
        Binding(
            get: {
                switch unit {
                case .minutes: return estimatedMinutes
                case .hours: return min(60, max(1, Int((Double(estimatedMinutes) / 60).rounded())))
                }
            },
            set: { newValue in
                switch unit {
                case .minutes:
                    estimatedMinutes = TaskItem.normalizedEstimatedMinutes(newValue)
                case .hours:
                    estimatedMinutes = min(60, max(1, newValue)) * 60
                }
            }
        )
    }
}

private struct FieldLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(DeckTheme.text)
            .accessibilityAddTraits(.isHeader)
    }
}

private extension View {
    func deckTextField() -> some View {
        self
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(DeckTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(DeckTheme.border))
    }
}
