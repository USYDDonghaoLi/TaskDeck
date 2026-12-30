import SwiftUI

struct TaskBoardView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter
    let direction: String?
    let searchText: String
    let limitToList: Bool
    let priorityFilter: TaskPriorityFilter
    let dateFilter: TaskDateFilter
    @Binding var slotMinutes: Int?
    let highlightedTaskID: UUID?
    let onEdit: (TaskItem) -> Void

    private var tasks: [TaskItem] {
        store.tasks(
            for: filter,
            direction: direction,
            searchText: searchText,
            limitToList: limitToList,
            priorityFilter: priorityFilter,
            dateFilter: dateFilter
        )
    }

    private var groupedTasks: [(String, [TaskItem])] {
        if filter == .nextSevenDays && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let calendar = Calendar.current
            let today = Date()
            let days = Dictionary(grouping: tasks) { calendar.startOfDay(for: $0.visibleStart(on: today) ?? .distantFuture) }
            return days.sorted { $0.key < $1.key }.map { date, items in
                let title = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().locale(language.current.locale))
                return (title, items.sorted { ($0.visibleStart(on: today) ?? .distantFuture) < ($1.visibleStart(on: today) ?? .distantFuture) })
            }
        }
        return Dictionary(grouping: tasks, by: \.normalizedDirection)
            .map { ($0.key, $0.value) }
            .sorted { $0.0.localizedCompare($1.0) == .orderedAscending }
    }

    var body: some View {
        let starts = store.pendingTasks.compactMap(\.availableAt).sorted()
        TimelineView(.explicit([Date.distantPast] + starts)) { context in
            board(reference: context.date)
        }
    }

    private func board(reference: Date) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                let groups = groupedTasks
                LazyVStack(alignment: .leading, spacing: 12) {
                    if filter == .today || filter == .inbox || filter == .overdue {
                        TodayPulse()
                    }
                    let showPicks = filter == .today && priorityFilter == .all && dateFilter == .all &&
                        searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let global = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !limitToList
                    let scope = global ? language.text("全局", "Everywhere") : (direction ?? filter.title(in: language.current))
                    DailyActions(showPicks: showPicks, scope: scope, visible: groups.flatMap { $0.1 }.filter { !$0.isDeleted && !$0.isCompleted })
                    if slotMinutes != nil && (filter == .today || (filter == .allTasks && direction != nil))
                        && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        TimeSlotSuggestions(minutes: $slotMinutes, direction: direction,
                                            priorityFilter: priorityFilter, dateFilter: dateFilter, reference: reference)
                    }

                    if groups.isEmpty {
                        EmptyTasksView(filter: filter, filtered: priorityFilter != .all || dateFilter != .all ||
                                       !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                    } else {
                        ForEach(groups, id: \.0) { group in
                            let title = group.0 == "未分类" ? language.text("未分类", "Uncategorized") : group.0
                            VStack(alignment: .leading, spacing: 0) {
                                HStack(spacing: 8) {
                                    Text(title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(DeckTheme.muted)
                                        .lineLimit(1)
                                        .help(title)
                                    Text("\(group.1.count)")
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(DeckTheme.muted)
                                        .fixedSize()
                                    Rectangle()
                                        .fill(DeckTheme.border)
                                        .frame(height: 1)
                                        .layoutPriority(-1)
                                }
                                .frame(height: 24)

                                ForEach(group.1) { task in
                                    TaskRow(
                                        task: task,
                                        showTomorrow: filter == .tomorrow,
                                        isHighlighted: task.id == highlightedTaskID,
                                        onEdit: onEdit
                                    )
                                    .id(task.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.never)
            .onChange(of: highlightedTaskID) { target in
                guard let target else { return }
                withAnimation(.easeInOut(duration: 0.3)) {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
        }
    }
}

private struct DailyActions: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore
    let showPicks: Bool
    let scope: String
    let visible: [TaskItem]
    @State private var reviewing = false
    @State private var editing = false
    @State private var failed = false

    var body: some View {
        let picks = showPicks ? store.dailyTop : []
        if showPicks || !visible.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    if showPicks {
                        Button { reviewing = true } label: {
                            Label(language.text("今日重点", "Today's top 3"), systemImage: "star.fill")
                        }
                        .foregroundStyle(DeckTheme.cyan)
                        Text(language.format("已完成 %d/%d", "%d/%d done", picks.filter(\.isCompleted).count, picks.count))
                            .monospacedDigit().foregroundStyle(DeckTheme.muted)
                            .opacity(picks.isEmpty ? 0 : 1)
                    }
                    Spacer()
                    if !visible.isEmpty {
                        Button { editing = true } label: {
                            Label(language.text("批量编辑", "Batch edit"), systemImage: "checklist")
                                .frame(minHeight: 24)
                        }
                        .foregroundStyle(DeckTheme.muted)
                    }
                }
                if showPicks, focus.active == nil,
                   let task = TaskItem.nextProjectStep(in: store.tasks), let project = task.project,
                   !picks.contains(where: { $0.id == task.id }) {
                    HStack(spacing: 8) {
                        Label(language.text("项目下一步", "Project next step"), systemImage: "arrow.right")
                            .foregroundStyle(DeckTheme.cyan)
                        Text(task.title).lineLimit(1).help(task.title)
                        Spacer(minLength: 0)
                        Text(project.name).foregroundStyle(DeckTheme.muted).lineLimit(1)
                        Button { start(task.id) } label: {
                            Label(language.text("开始", "Start"), systemImage: "play.fill").frame(minHeight: 26)
                        }
                        .accessibilityLabel(language.text("开始 ", "Start ") + task.title)
                        .foregroundStyle(DeckTheme.cyan)
                    }
                }
                ForEach(picks) { task in
                    HStack(spacing: 8) {
                        Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(task.isCompleted ? DeckTheme.lime : DeckTheme.cyan)
                        Text(task.title).lineLimit(1).help(task.title).strikethrough(task.isCompleted)
                        Spacer(minLength: 0)
                        if !task.isCompleted {
                            let active = focus.active?.taskID == task.id
                            let running = active && focus.active?.isPaused == false
                            let blocked = !active && !task.readyForFocus(in: store.tasks)
                            let reason = task.isWaiting(at: Date()) ? language.text("等待开始", "Waiting") : language.text("等待前置", "Blocked")
                            let title = blocked ? reason : active ? (running ? language.text("专注中", "Running") : language.text("继续", "Resume"))
                                : (focus.active == nil ? language.text("开始", "Start") : language.text("切换", "Switch"))
                            Button { start(task.id) } label: {
                                Label(title, systemImage: blocked ? "lock" : running ? "waveform" : "play.fill")
                                    .frame(minWidth: 68, minHeight: 26)
                            }
                            .foregroundStyle(DeckTheme.cyan)
                            .disabled(running || blocked)
                            .accessibilityLabel(title + " " + task.title)
                        }
                    }
                    .frame(minHeight: 26)
                }
                if failed {
                    Text(language.text("无法开始，请检查专注计时和休息状态。", "Check the timer and break status before starting."))
                        .foregroundStyle(DeckTheme.warning)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.plain)
            .sheet(isPresented: $reviewing) { DailyReviewView() }
            .sheet(isPresented: $editing) { BatchEditor(visible: visible, scope: scope) }
        }
    }

    private func start(_ id: UUID) {
        let previous = focus.active
        store.refreshFromDisk()
        focus.refreshFromDatabase()
        guard experience.pendingIdleReview == nil, experience.pomodoroBreak == nil, focus.active == previous,
              store.persistenceError == nil, focus.persistenceError == nil,
              let task = store.pendingTasks.first(where: { $0.id == id }),
              previous?.taskID == id || task.readyForFocus(in: store.tasks),
              store.dailyTop.contains(where: { $0.id == id }) || TaskItem.nextProjectStep(in: store.tasks)?.id == id,
              (previous?.taskID == id ? previous?.isPaused == true && focus.beginOrToggle(task) : focus.switchTo(task))
        else { failed = true; return }
        experience.recordRecentTask(id)
        failed = false
    }
}

private struct BatchEditor: View {
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss
    let visible: [TaskItem]
    let scope: String
    @State private var snapshot: TaskDatabase.ScheduleState?
    @State private var choices: [TaskItem] = []
    @State private var selected = Set<UUID>()
    @State private var field = 0
    @State private var day = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var direction = ""
    @State private var priority = TaskPriority.important
    @State private var preview: BatchEdit?
    @State private var previewBusy: [DateInterval]?
    @State private var issue = ""

    private func calendarCheck(_ edit: BatchEdit) throws -> [DateInterval]? {
        guard let bounds = edit.calendarBounds, !CalendarAvailability.shared.selected.isEmpty else { return nil }
        guard let busy = CalendarAvailability.shared.intervals(in: bounds, fresh: true) else {
            throw SmartScheduleError.unavailable
        }
        return busy
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(language.text("批量编辑", "Batch edit")).font(.headline)
                Text(scope).foregroundStyle(DeckTheme.muted).lineLimit(1).help(scope)
                Spacer()
                Text(language.format("已选 %d 项", "%d selected", selected.count)).monospacedDigit()
            }
            if let preview {
                confirmation(preview)
            } else {
                controls
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(DeckTheme.warning) }
            HStack {
                Button(language.text("取消", "Cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let preview {
                    Button(language.text("返回", "Back")) { self.preview = nil; issue = "" }
                    Button(language.format("确认修改 %d 项", "Apply to %d tasks", preview.changed.count)) {
                        do {
                            guard try calendarCheck(preview) == previewBusy else {
                                issue = language.text("日历忙时已变化，请返回重新预览。", "Calendar changed. Go back and preview again.")
                                return
                            }
                            try store.applyBatch(preview, focusUntil: focus.runningGoalEnd)
                            notifications.reconcileTaskReminders()
                            dismiss()
                        } catch { issue = language.text("无法确认日历或任务已更改，未保存。请重新检查。", "Calendar unavailable, task changed or save failed. Review again.") }
                    }
                    .disabled(!issue.isEmpty)
                } else {
                    Button(language.text("预览修改", "Preview changes")) { review() }
                        .disabled(selected.isEmpty || (field == 1 && !TaskItem.hasTitle(direction)))
                }
            }
        }
        .font(.system(size: 13))
        .padding(20)
        .frame(width: 568, height: min(514, (NSScreen.main?.visibleFrame.height ?? 650) - 105))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .onAppear {
            do {
                let state = try store.batchState()
                snapshot = state
                let tasks = Dictionary(uniqueKeysWithValues: state.tasks.map { ($0.id, $0) })
                // Do not silently substitute a newer task that no longer matches
                // the list, direction, keyword or date filters shown on the board.
                choices = visible.compactMap { shown in
                    guard let item = tasks[shown.id], item.id != state.active?.taskID,
                          !item.isDeleted, !item.isCompleted, item.direction == shown.direction,
                          item.title == shown.title, item.notes == shown.notes, item.priority == shown.priority,
                          item.subtasks.map(\.title) == shown.subtasks.map(\.title),
                          item.deadlineDay == shown.deadlineDay, item.dueAt == shown.dueAt,
                          item.availableAt == shown.availableAt, item.recurrenceOriginAt == shown.recurrenceOriginAt,
                          item.plannedBlocks == shown.plannedBlocks else { return nil }
                    return item
                }
            } catch { issue = language.text("无法加载任务。", "Could not load tasks.") }
        }
    }

    private var controls: some View {
        Group {
            Picker(language.text("修改字段", "Edit field"), selection: $field) {
                Text(language.text("改期", "Reschedule")).tag(0)
                Text(language.text("方向", "Direction")).tag(1)
                Text(language.text("优先级", "Priority")).tag(2)
            }
            .pickerStyle(.segmented).labelsHidden()
            if field == 0 {
                DatePicker(language.text("计划日期", "Plan date"), selection: $day, displayedComponents: .date)
                Text(language.text("保留原计划时间，无计划设为 09:00。截止日期和自定义提醒不变。",
                                   "Keep times, or use 09:00 for Inbox. Deadlines and custom reminders stay fixed."))
            } else if field == 1 {
                DirectionInputField(direction: $direction, directions: store.directions, compact: true)
            } else {
                Picker(language.text("优先级", "Priority"), selection: $priority) {
                    ForEach(TaskPriority.allCases) { value in Text(value.title(in: language.current)).tag(value) }
                }
            }
            HStack {
                Text(language.text("只显示列表内待办，排除专注中或暂停的任务。", "Listed open tasks only, excluding running or paused tasks."))
                    .foregroundStyle(DeckTheme.muted)
                Spacer()
                Button(selected.count == choices.count ? language.text("清空", "Clear") : language.text("全选", "Select all")) {
                    selected = selected.count == choices.count ? [] : Set(choices.map(\.id))
                }.disabled(choices.isEmpty)
            }
            ScrollView {
                LazyVStack(alignment: .leading) {
                    ForEach(choices) { task in
                        Toggle(isOn: Binding(get: { selected.contains(task.id) }, set: { on in
                            if on { selected.insert(task.id) } else { selected.remove(task.id) }
                        })) {
                            HStack {
                                Text(task.title).lineLimit(1).help(task.title)
                                Spacer()
                                Text(value(task)).foregroundStyle(DeckTheme.muted).lineLimit(1)
                            }
                        }
                        .toggleStyle(.checkbox).frame(minHeight: 26)
                    }
                }
            }
        }
    }

    private func value(_ task: TaskItem) -> String {
        if field == 1 { return task.displayDirection(in: language.current) }
        if field == 2 { return task.priority.title(in: language.current) }
        return task.dueAt.map { $0.formatted(.dateTime.year().month().day().hour().minute().locale(language.current.locale)) } ?? TaskFilter.inbox.title(in: language.current)
    }

    private func confirmation(_ edit: BatchEdit) -> some View {
        let originals = Dictionary(uniqueKeysWithValues: edit.original.tasks.map { ($0.id, $0) })
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 9) {
                if edit.calendarBounds != nil {
                    Text(previewBusy == nil
                        ? language.text("仅检查了 TaskDeck 任务。", "Checked TaskDeck tasks only.")
                        : language.text("已检查 TaskDeck 任务和所选日历忙时。", "Checked tasks and selected calendars."))
                        .foregroundStyle(DeckTheme.muted)
                }
                ForEach(edit.changed) { updated in
                    Text(updated.title).fontWeight(.medium)
                    Text((originals[updated.id].map(value) ?? "") + " → " + value(updated))
                        .foregroundStyle(DeckTheme.muted)
                    if let review = edit.reviews[updated.id], review.requiresApproval || !review.hits.isEmpty {
                        Text(review.summary(language, showScope: false)).foregroundStyle(DeckTheme.warning)
                    }
                    if edit.afterDeadline.contains(updated.id) {
                        Text(language.text("计划晚于截止日期", "Planned after deadline")).foregroundStyle(DeckTheme.warning)
                    }
                    Divider()
                }
            }
        }
    }

    private func review() {
        guard let snapshot else { return }
        let action: BatchEdit.Action = field == 0 ? .reschedule(day) : field == 1 ? .direction(direction) : .priority(priority)
        do {
            var edit = try BatchEdit(state: snapshot, ids: selected, action: action, focusUntil: focus.runningGoalEnd)
            guard !edit.changed.isEmpty else { issue = language.text("没有需要修改的任务。", "No changes to apply."); return }
            do { previewBusy = try calendarCheck(edit) }
            catch {
                issue = language.text("无法读取所选日历，请检查权限或取消选择后重试。", "Cannot read selected calendars. Check access or deselect them and retry.")
                return
            }
            if let busy = previewBusy, !busy.isEmpty {
                edit = try BatchEdit(state: snapshot, ids: selected, action: action, busy: busy, focusUntil: focus.runningGoalEnd)
            }
            preview = edit
            issue = ""
        } catch {
            issue = language.text("无法应用本次选择，请检查任务和计划时间。", "Check your selection and plan times.")
        }
    }
}

private struct TimeSlotSuggestions: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore
    @Binding var minutes: Int?
    @State private var couldNotStart = false

    let direction: String?
    let priorityFilter: TaskPriorityFilter
    let dateFilter: TaskDateFilter
    let reference: Date

    private var focusBlocked: Bool {
        experience.pendingIdleReview != nil || experience.pomodoroBreak != nil
    }

    private func matches(for minutes: Int, now: Date) -> [SlotSuggestion] {
        let candidates = store.tasks(for: .allTasks, direction: direction, priorityFilter: priorityFilter,
                                     dateFilter: dateFilter, reference: now)
        return SlotSuggestion.matches(tasks: candidates, sessions: focus.sessions, activeID: focus.active?.taskID,
                                      minutes: minutes, now: now, workspace: store.tasks)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let minutes {
                HStack(spacing: 6) {
                    Text(language.format("%d 分钟内可完成", "Fits within %d minutes", minutes))
                        .font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Button { self.minutes = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DeckTheme.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("收起推荐", "Hide suggestions"))
                }
                if focusBlocked {
                    Text(experience.pendingIdleReview == nil
                         ? language.text("请先结束休息。", "Finish your break before starting another task.")
                         : language.text("请先确认离开时长。", "Review your idle time before switching tasks."))
                        .foregroundStyle(DeckTheme.warning)
                } else {
                    let suggestions = matches(for: minutes, now: max(reference, Date()))
                    Text(suggestions.isEmpty
                         ? language.text("没有合适的任务，请调整时长或筛选条件。", "Nothing fits. Try a different duration or filter.")
                         : language.text("剩余时间按最新估时和已记录的专注时长计算。", "Time left is based on your latest estimate and recorded focus."))
                        .foregroundStyle(DeckTheme.muted)
                    ForEach(suggestions.prefix(3), id: \.task.id) { suggestion in
                        row(suggestion)
                    }
                    if couldNotStart {
                        Label(language.text("无法开始专注，请检查任务和计时器后重试。", "Could not start focus. Check the task and timer, then try again."),
                              systemImage: "exclamationmark.triangle")
                            .foregroundStyle(DeckTheme.warning)
                    }
                }
            }
        }
        .font(.system(size: 11))
        .fixedSize(horizontal: false, vertical: true)
        .deckPanel(radius: 8, padding: 12)
        .onChange(of: minutes) { _ in couldNotStart = false }
    }

    private func row(_ suggestion: SlotSuggestion) -> some View {
        let task = suggestion.task
        let remaining = (suggestion.remainingSeconds + 59) / 60
        let action = focus.active == nil ? language.text("开始", "Start") : language.text("切换", "Switch")
        let list: TaskFilter = task.visibleStart(on: Date()).map { Calendar.current.isDateInToday($0) ? .today : .overdue } ?? .inbox
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(task.title)
                Text("\(list.title(in: language.current)) · \(task.priority.title(in: language.current)) · \(task.displayDirection(in: language.current))")
                    .font(.system(size: 10))
                    .foregroundStyle(DeckTheme.muted)
                    .lineLimit(1)
                TaskDeadlineLabel(task: task)
            }
            Spacer(minLength: 0)
            Text(language.format("剩余 %d 分钟", "%dm left", remaining))
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(DeckTheme.text)
                .fixedSize()
            Button { start(task.id) } label: {
                Label(action, systemImage: "play.fill")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 72, height: 28)
                    .foregroundStyle(DeckTheme.cyan)
                    .background(DeckTheme.cyan.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(language.text("\(action)专注，\(task.title)，剩余 \(remaining) 分钟",
                                              "\(action) focus on \(task.title), \(remaining) minutes left"))
            .help(focus.active == nil ? language.text("开始专注", "Start focus")
                  : language.text("保存当前专注并切换任务", "Save the current session and switch to this task"))
        }
    }

    private func start(_ id: UUID) {
        guard let minutes, !focusBlocked else { return }
        let previous = focus.active
        store.refreshFromDisk()
        focus.refreshFromDatabase()
        let now = Date()
        guard !focusBlocked, store.persistenceError == nil, focus.persistenceError == nil, focus.active == previous,
              let choice = matches(for: minutes, now: now).first(where: { $0.task.id == id }),
              focus.switchTo(choice, now: now) else {
            couldNotStart = true
            return
        }
        experience.recordRecentTask(id)
        self.minutes = nil
        couldNotStart = false
    }
}

private struct TodayPulse: View {
    private struct BudgetMove {
        let task: TaskItem
        let start: Date
        let conflicts: [TaskItem]
        let repeats: Planner.RepeatReview
        let busy: [DateInterval]
        let late: Bool
    }
    @State private var proposal: BudgetMove?
    @State private var moveFailed = false
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var notifications: NotificationManager
    @AppStorage(DailyPlan.budgetKey) private var budget = DailyPlan.defaultBudget
    @State private var editingBudget = false
    @State private var expanded = false
    @State private var reviewingDay = false

    var body: some View {
        let plan = store.dailyPlan(budgetMinutes: budget)
        let overloaded = plan.excessMinutes > 0
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button { expanded.toggle() } label: {
                    HStack(spacing: 10) {
                        metric(language.text("今日完成", "Done today"), "\(plan.completedCount)/\(plan.tasks.count)",
                               plan.completedCount == 0 ? DeckTheme.text : DeckTheme.lime)
                        separator
                        metric(language.text("已安排", "Planned"), DailyPlan.duration(plan.plannedMinutes), DeckTheme.text)
                        separator
                        metric(overloaded ? language.text("超出预算", "Over budget") : language.text("剩余", "Free"),
                               DailyPlan.duration(overloaded ? plan.excessMinutes : plan.availableMinutes),
                               overloaded ? DeckTheme.warning : DeckTheme.text)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DeckTheme.muted)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 42)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(expanded ? language.text("已展开", "Expanded") : language.text("已收起", "Collapsed"))
                .help(expanded ? language.text("收起今日计划", "Collapse today's plan")
                               : language.text("查看今日计划和时间预算", "Show today's plan and time budget"))
                separator
                Button { reviewingDay = true } label: {
                    Label(language.text("每日回顾", "Daily review"), systemImage: "sun.horizon")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DeckTheme.cyan)
                        .fixedSize()
                        .frame(height: 30)
                }
                .buttonStyle(.plain)
                .help(language.text("早间规划与晚间复盘", "Morning plan and evening review"))
                .sheet(isPresented: $reviewingDay) { DailyReviewView() }
            }

            if expanded {
                details(plan)
                    .padding(.bottom, 10)
            }
        }
        .padding(.horizontal, 12)
        .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))
        .alert(language.text("确认改期", "Review move"), isPresented: Binding(
            get: { proposal != nil }, set: { if !$0 { proposal = nil } }
        ), presenting: proposal) { item in
            Button(language.text("取消", "Cancel"), role: .cancel) {}
            Button(language.text("仍然移动", "Move anyway")) { apply(item) }
        } message: { item in
            Text([item.task.title + " · " + item.start.formatted(date: .abbreviated, time: .shortened),
                  item.repeats.summary(language),
                  item.late ? language.text("计划晚于截止日", "Planned after deadline") : ""]
                .filter { !$0.isEmpty }.joined(separator: "\n"))
        }
        .alert(language.text("改期未保存，请重新检查日程。", "Move not saved. Review the schedule again."),
               isPresented: $moveFailed) { Button("OK") {} }
    }

    private func calendarCheck(_ task: TaskItem, startingAt start: Date) -> [DateInterval]? {
        let end = ScheduledPart(startAt: start, minutes: task.estimatedMinutes).end
        return CalendarAvailability.shared.intervals(in: DateInterval(start: start, end: end), fresh: true)
    }

    private func propose(_ task: TaskItem) {
        let start = TaskSchedule.tomorrowMorning()
        let late = task.runsPastDeadline(startingAt: start, calendar: .current)
        guard let busy = calendarCheck(task, startingAt: start) else { moveFailed = true; return }
        let conflicts = Planner.conflicts(for: task, at: start, tasks: store.tasks)
        let repeats = CalendarAvailability.shared.review(task, at: start, tasks: store.tasks, focus: focus)
        let item = BudgetMove(task: task, start: start, conflicts: conflicts, repeats: repeats, busy: busy, late: late)
        if !repeats.requiresApproval && repeats.hits.isEmpty && !late { apply(item) } else { proposal = item }
    }

    private func apply(_ item: BudgetMove) {
        guard calendarCheck(item.task, startingAt: item.start) == item.busy,
              item.repeats == CalendarAvailability.shared.review(item.task, at: item.start, tasks: store.tasks, focus: focus),
              let moved = store.moveBlock(item.task, to: item.start, accepting: item.conflicts, repeats: item.repeats.firm) else {
            moveFailed = true
            return
        }
        notifications.cancel(for: item.task)
        notifications.schedule(for: moved)
    }

    private var separator: some View {
        Rectangle().fill(DeckTheme.border).frame(width: 1, height: 15).accessibilityHidden(true)
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        let title = Text(label)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(DeckTheme.muted)
        let number = Text(value)
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                title
                number
            }
            VStack(alignment: .leading, spacing: 1) {
                title
                number
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.85)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func details(_ plan: DailyPlan) -> some View {
        let overloaded = plan.excessMinutes > 0
        let percent = Int((100 * plan.load).rounded(overloaded ? .up : .down))
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { proxy in
                Capsule().fill(DeckTheme.border)
                    .overlay(alignment: .leading) {
                        Capsule().fill(overloaded ? DeckTheme.warning : DeckTheme.cyan)
                            .frame(width: proxy.size.width * min(1, plan.load))
                    }
            }
            .frame(height: 3)
            .accessibilityHidden(true)
            HStack(spacing: 12) {
                Text(language.format("完成 %d%%", "%d%% done", plan.completionPercent))
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    let time = DailyPlan.duration(focus.focusedToday(at: context.date) / 60)
                    Text(language.text("专注 \(time)", "Focused \(time)"))
                }
                .help(language.text("今日所有任务的专注时间，含正在计时的任务。",
                                    "Time focused today across all tasks, including the running timer."))
                Spacer(minLength: 0)
                Button { editingBudget.toggle() } label: {
                    Label(language.text("预算 ", "Budget ") + DailyPlan.duration(plan.budgetMinutes),
                          systemImage: "slider.horizontal.3")
                        .foregroundStyle(DeckTheme.text)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(language.text("调整每日时间预算", "Adjust your daily time budget"))
                .popover(isPresented: $editingBudget) {
                    DailyBudgetEditor()
                        .environmentObject(language)
                        .padding(16)
                        .frame(width: 300)
                        .background(DeckTheme.panel)
                        .foregroundStyle(DeckTheme.text)
                }
            }
            HStack(spacing: 8) {
                Label(language.format("已安排预算的 %d%%", "%d%% of budget planned", percent),
                      systemImage: overloaded ? "exclamationmark.triangle.fill" : "clock")
                    .foregroundStyle(overloaded ? DeckTheme.warning : DeckTheme.muted)
                Spacer(minLength: 3)
                SmartScheduleButton()
                if overloaded && plan.pending.contains(where: { !$0.scheduleLocked && $0.plannedBlocks.isEmpty }) {
                    Menu {
                        ForEach(plan.pending.filter { !$0.scheduleLocked && $0.plannedBlocks.isEmpty }) { task in
                            Button("\(DailyPlan.duration(task.estimatedMinutes))  ·  \(task.title)") {
                                propose(task)
                            }
                        }
                    } label: {
                        Label(language.text("移至明天", "Move to tomorrow"), systemImage: "calendar.badge.clock")
                            .foregroundStyle(DeckTheme.text)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help(language.text("选择移至明天 09:00 的任务", "Choose a task to move to tomorrow at 09:00"))
                }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(DeckTheme.muted)
    }
}

struct DailyBudgetEditor: View {
    @EnvironmentObject private var language: LanguageStore
    @AppStorage(DailyPlan.budgetKey) private var minutes = DailyPlan.defaultBudget

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper(value: $minutes, in: DailyPlan.budgetRange, step: 15) {
                Text(language.text("每日预算 ", "Daily budget ") + DailyPlan.duration(minutes))
                    .font(.system(size: 11, weight: .bold))
            }
            .accessibilityValue(DailyPlan.duration(minutes))
            HStack(spacing: 6) {
                ForEach([2, 4, 6, 8], id: \.self) { hours in
                    let selected = minutes == hours * 60
                    Button { minutes = hours * 60 } label: {
                        Text("\(hours)h")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 46, height: 26)
                            .foregroundStyle(selected ? DeckTheme.void : DeckTheme.text)
                            .background(selected ? DeckTheme.cyan : DeckTheme.panelRaised,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            Text(language.text("在此 Mac 上每天生效。已完成任务仍占用计划时间，专注时长单独统计。",
                               "Applies every day on this Mac. Completed tasks keep their planned time. Focus time is tracked separately."))
                .font(.system(size: 11))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.colorScheme, .dark)
    }
}

/// Keep each date, duration and icon together on narrow task cards.
struct TaskMetadataLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ items: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGSize {
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var top: CGFloat = 0
        var used: CGFloat = 0
        for item in items {
            let ideal = item.sizeThatFits(.unspecified)
            let size = ideal.width > width && width > 0
                ? item.sizeThatFits(ProposedViewSize(width: width, height: nil)) : ideal
            if rowWidth > 0 && rowWidth + 9 + size.width > width {
                top += rowHeight + 5
                rowHeight = 0
                rowWidth = 0
            }
            if rowWidth > 0 { rowWidth += 9 }
            if let origin {
                item.place(at: CGPoint(x: origin.x + rowWidth, y: origin.y + top), proposal: ProposedViewSize(size))
            }
            rowWidth += size.width
            rowHeight = max(rowHeight, size.height)
            used = max(used, rowWidth)
        }
        return CGSize(width: min(width, used), height: top + rowHeight)
    }
}

struct TaskDeadlineLabel: View {
    @EnvironmentObject private var language: LanguageStore
    let task: TaskItem

    var body: some View {
        if let available = task.availableAt, !task.isCompleted, !task.isDeleted {
            ReminderStatus(trigger: available) { ready in
                let risk = task.deadlineBeforeAvailability()
                let early = task.dueAt.map { $0 < available } == true
                TaskMetadataLayout {
                    Label((ready ? language.text("最早可开始 ", "Earliest start ") : language.text("等待至 ", "Waiting until "))
                          + TaskReminderLabel.timestamp(available), systemImage: ready ? "clock" : "hourglass")
                    if risk { Text(language.text("截止日早于最早可开始时间", "Deadline is before the earliest start")) }
                    if early { Text(language.text("计划早于最早可开始时间", "Plan is before the earliest start")) }
                }
                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                .foregroundStyle(risk || early ? DeckTheme.warning : ready ? DeckTheme.muted : DeckTheme.cyan)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        if let day = task.deadlineDay {
            let warning = DeadlineWarning.check(day, planned: task.deadlineReference, completed: task.isCompleted)
            let label = language.text("截止 \(day)", "Deadline \(day)")
            TaskMetadataLayout {
                Label(label, systemImage: warning == nil ? "flag" : "exclamationmark.triangle.fill")
                if let warning { Text(warning.title(in: language.current)) }
            }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(warning == nil ? DeckTheme.muted : DeckTheme.warning)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Refresh once at the notification boundary even if the user keeps the editor open.
struct ReminderStatus<Content: View>: View {
    let trigger: Date
    @ViewBuilder let content: (Bool) -> Content
    @State private var elapsed: Date?

    var body: some View {
        let passed = trigger <= Date() || elapsed == trigger
        return content(passed)
            .task(id: trigger) {
                guard !passed else { return }
                while trigger > Date() {
                    // Bound individual sleeps for dates many years away.
                    let delay = min(86_400, max(0, trigger.timeIntervalSinceNow))
                    do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                }
                elapsed = trigger
            }
    }
}

struct TaskReminderLabel: View {
    @EnvironmentObject private var language: LanguageStore
    let task: TaskItem

    var body: some View {
        if task.reminderAt != nil, let date = task.effectiveReminderAt {
            ReminderStatus(trigger: Self.triggerDate(date)) { passed in
                let past = !task.isCompleted && passed
                let title = past ? language.text("提醒已过", "Past reminder") : language.text("提醒", "Reminder")
                Label("\(title) \(Self.timestamp(date))", systemImage: past ? "bell.slash" : "bell.fill")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(past ? DeckTheme.warning : DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // Notification requests use whole-second calendar components.
    static func triggerDate(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    static func timestamp(_ date: Date, calendar: Calendar = .current) -> String {
        let time = LocalTimeInput.clock(date, in: calendar)
        let display = time.hasSuffix(":00") ? String(time.prefix(5)) : time
        return "\(DayStamp.string(date, calendar: calendar)) \(display)"
    }
}

private struct TaskRow: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @State private var skipFailed = false
    @State private var bookingReview: Planner.RepeatReview?
    @State private var moveFailed = false
    @State private var remainingState: TaskDatabase.ScheduleState?
    @State private var remainingText = ""
    @State private var remainingFailed = false
    @State private var showingRemaining = false
    let task: TaskItem
    let showTomorrow: Bool
    private var displayedStart: Date? {
        task.visibleStart(on: showTomorrow ? TaskSchedule.tomorrowMorning() : Date())
    }
    let isHighlighted: Bool
    let onEdit: (TaskItem) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                Image(systemName: task.isCompleted ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(task.isCompleted ? DeckTheme.lime : DeckTheme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted
                ? language.text("将任务恢复为未完成", "Restore task as incomplete")
                : language.text("完成任务", "Complete task"))
            .accessibilityValue(task.title)
            .help(task.isCompleted
                ? language.text("恢复为未完成", "Restore as incomplete")
                : language.text("标记完成", "Mark as completed"))

            VStack(alignment: .leading, spacing: 5) {
                Text(task.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(task.isCompleted ? DeckTheme.muted : DeckTheme.text)
                    .strikethrough(task.isCompleted, color: DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if !task.notes.isEmpty {
                    Text(task.notes)
                        .font(.system(size: 12))
                        .foregroundStyle(DeckTheme.muted)
                        .lineLimit(2)
                }

                if !task.subtasks.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(task.subtasks) { subtask in
                            HStack(spacing: 5) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.toggleSubtask(taskID: task.id, subtaskID: subtask.id)
                                    }
                                } label: {
                                    Image(systemName: subtask.isCompleted ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(subtask.isCompleted ? DeckTheme.lime : DeckTheme.muted)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(subtask.isCompleted
                                    ? language.text("将子任务恢复为未完成", "Restore subtask as incomplete")
                                    : language.text("完成子任务", "Complete subtask"))
                                .accessibilityValue(subtask.title)
                                Text(subtask.title)
                                    .font(.system(size: 12))
                                    .foregroundStyle(subtask.isCompleted ? DeckTheme.muted : DeckTheme.text)
                                    .strikethrough(subtask.isCompleted)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button {
                                    store.deleteSubtask(taskID: task.id, subtaskID: subtask.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(DeckTheme.muted)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(language.text("删除子任务", "Delete subtask") + " " + subtask.title)
                            }
                        }
                    }
                    .padding(.leading, 2)
                    .padding(.vertical, 2)
                }

                TaskMetadataLayout {
                    Label(DailyPlan.duration(task.displayMinutes(on: displayedStart ?? Date())), systemImage: "timer")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .frame(minWidth: 60, alignment: .leading)
                    planDetails
                    taskStats
                }
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(DeckTheme.muted)
                if let project = task.project, !task.isCompleted, !task.isDeleted {
                    let blocked = task.isBlocked(in: store.tasks)
                    let waiting = task.isWaiting(at: Date())
                    let status = blocked ? language.text("等待前置任务", "Waiting on prerequisites")
                        : waiting ? language.text("等待开始", "Waiting to start") : language.text("可开始", "Ready")
                    Label(project.name + " · " + status, systemImage: blocked ? "lock" : waiting ? "hourglass" : "arrow.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(blocked || waiting ? DeckTheme.muted : DeckTheme.cyan)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TaskReminderLabel(task: task)
                TaskDeadlineLabel(task: task)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !task.isCompleted && !task.scheduleLocked && task.plannedBlocks.isEmpty
                && (task.dueAt ?? .distantPast) < Calendar.current.startOfDay(for: Date()) {
                Button {
                    reschedule(to: TaskSchedule.today())
                } label: {
                    Image(systemName: "calendar.badge.plus")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(DeckTheme.muted)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(language.text("加入今日计划", "Add to today's plan"))
                .accessibilityLabel(language.text("将 \(task.title) 加入今日计划", "Add \(task.title) to today's plan"))
            }

            Button {
                onEdit(task)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("编辑任务", "Edit task") + " " + task.title)
            .help(language.text("编辑任务、计划与截止日期", "Edit task, planned date, and deadline"))

            Button {
                if task.isCompleted {
                    toggle()
                } else {
                    _ = focus.beginOrToggle(task)
                }
            } label: {
                Image(systemName: task.isCompleted ? "arrow.uturn.backward" : focusSymbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isFocused && !task.isCompleted ? DeckTheme.void : DeckTheme.muted)
                    .frame(width: 28, height: 28)
                    .background(isFocused && !task.isCompleted ? DeckTheme.cyan : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel((task.isCompleted ? restoreActionTitle : focusActionTitle) + " " + task.title)
            .disabled(!task.isCompleted && anotherTaskIsRunning)
            .opacity(!task.isCompleted && anotherTaskIsRunning ? 0.35 : 1)
            .help(task.isCompleted ? restoreActionTitle : focusActionTitle)

            Menu {
                Button(language.text("编辑任务", "Edit Task")) { onEdit(task) }
                if !task.isCompleted && !isFocused {
                    Button(language.text("更新剩余工时…", "Update work left…")) {
                        remainingState = try? store.batchState()
                        remainingFailed = remainingState == nil
                        remainingText = ""
                        showingRemaining = true
                    }
                }
                Button(task.isCompleted
                    ? language.text("恢复任务", "Restore Task")
                    : language.text("标记完成", "Mark Completed"), action: toggle)
                if !task.isCompleted && !anotherTaskIsRunning {
                    Button(focusActionTitle) {
                        _ = focus.beginOrToggle(task)
                    }
                }
                if !task.isCompleted {
                    if !task.scheduleLocked && task.plannedBlocks.isEmpty && task.dueAt != nil && task.recurrence == .none && (!task.reminderEnabled || task.reminderAt != nil) {
                        Button(language.text("移到收件箱", "Move to Inbox")) { reschedule(to: nil) }
                    }
                    if canOfferSkip {
                        Button(language.text("跳过本次", "Skip once"), action: skipOccurrence)
                            .disabled(isFocused)
                            .help(isFocused
                                  ? language.text("请先结束专注", "Finish focus before skipping")
                                  : language.text("将计划和截止日一起顺延到下一次", "Move the plan and deadline to the next occurrence"))
                    }
                    Menu(language.text("推迟任务", "Postpone Task")) {
                        Button(language.text("一小时后", "In One Hour")) { reschedule(to: Date().addingTimeInterval(3_600)) }
                        Button(language.text("明天 09:00", "Tomorrow 09:00")) { reschedule(to: TaskSchedule.tomorrowMorning()) }
                        Button(language.text("下周一 09:00", "Next Monday 09:00")) { reschedule(to: TaskSchedule.nextMondayMorning(after: Date())) }
                    }
                    .disabled(task.scheduleLocked || !task.plannedBlocks.isEmpty)
                }
                Divider()
                Button(language.text("移到回收站", "Move to Trash"), role: .destructive) {
                    notifications.cancel(for: task)
                    withAnimation(.easeOut(duration: 0.18)) { store.delete(task) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(width: 28, height: 28)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(language.text("更多任务操作", "More task actions") + " " + task.title)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 11)
        .background(isFocused || isHighlighted ? DeckTheme.cyan.opacity(0.06) : .clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DeckTheme.border).frame(height: 1)
        }
        .overlay(alignment: .leading) {
            if isFocused || isHighlighted {
                Rectangle().fill(DeckTheme.cyan).frame(width: 2).padding(.vertical, 6)
            }
        }
        .alert(language.text("确认改期", "Review move"), isPresented: Binding(
            get: { bookingReview != nil }, set: { if !$0 { bookingReview = nil } }
        ), presenting: bookingReview) { review in
            Button(language.text("取消", "Cancel"), role: .cancel) {}
            Button(language.text("仍然移动", "Move anyway")) {
                if let start = review.proposed?.start { reschedule(to: start, accepting: review) }
            }
        } message: { review in
            Text(review.summary(language))
        }
        .alert(language.text("改期未保存，请重新检查日程。", "Move not saved. Review the schedule again."),
               isPresented: $moveFailed) { Button("OK") {} }
        .popover(isPresented: $showingRemaining) {
            VStack(alignment: .leading, spacing: 12) {
                Text(task.title).lineLimit(2).font(.headline)
                RemainingMinutesField(value: $remainingText, task: task, seconds: focus.seconds(for: task.id))
                if remainingFailed {
                    Text(language.text("未保存。请检查估时和计划是否已变动。", "Not saved. Check the estimate and review the latest plan."))
                        .foregroundStyle(DeckTheme.warning).font(.caption)
                }
                HStack {
                    Button(language.text("取消", "Cancel")) { showingRemaining = false }
                    Spacer()
                    Button(language.text("更新估时", "Update estimate")) {
                        guard let state = remainingState, let minutes = Int(remainingText) else {
                            remainingFailed = true
                            return
                        }
                        do {
                            let edit = try BatchEdit(state: state, ids: [task.id], action: .remaining(minutes))
                            if !edit.changed.isEmpty { try store.applyBatch(edit) }
                            showingRemaining = false
                        } catch { remainingFailed = true }
                    }
                    .disabled(remainingText.isEmpty)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(16).frame(width: 360)
        }
        .alert(language.text("未能跳过本次", "Could not skip this occurrence"), isPresented: $skipFailed) {
            Button(language.text("知道了", "OK"), role: .cancel) {}
        } message: {
            Text(language.text("请检查任务日期、重复规则和专注计时后重试。", "Check the dates, repeat rule, and focus timer, then try again."))
        }
    }

    @ViewBuilder
    private var taskStats: some View {
        if task.priority != .normal {
            Label(task.priority.title(in: language.current), systemImage: task.priority.symbol)
                .foregroundStyle(priorityColor)
        }
        if !task.subtasks.isEmpty {
            Label("\(task.completedSubtaskCount)/\(task.subtasks.count)", systemImage: "checklist")
        }
        if let active = focus.active, active.taskID == task.id {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = focus.goalSeconds(for: active) - Int(focus.elapsed(at: context.date))
                let value = (remaining < 0 ? "+" : "") + FocusConsoleView.formatDuration(abs(remaining))
                Label(value, systemImage: active.isPaused ? "pause.circle" : "hourglass")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 88, alignment: .leading)
                    .foregroundStyle(DeckTheme.cyan)
                    .help(remaining < 0 ? language.text("本次专注超出目标的时长", "Time over this session's goal")
                                       : language.text("本次专注剩余时间", "Time left in this focus session"))
            }
        } else {
            let seconds = focus.seconds(for: task.id)
            if seconds > 0 {
                let minutes = max(1, Int(round(Double(seconds) / 60)))
                Label(language.format("已专注 %d 分钟", "%dm focused", minutes), systemImage: "waveform.path.ecg")
            }
        }
    }

    @ViewBuilder
    private var planDetails: some View {
        if let dueAt = displayedStart {
            let late = !task.isCompleted && dueAt < Calendar.current.startOfDay(for: Date())
            let prefix = late ? language.text("往日计划 ", "Past plan ") : language.text("计划 ", "Planned ")
            Label(prefix + dueText(dueAt),
                  systemImage: task.reminderEnabled && task.reminderAt == nil ? "bell.fill" : "calendar")
                .foregroundStyle(late ? DeckTheme.warning : DeckTheme.muted)
        }
        if task.recurrence != .none {
            let basis = task.recurrenceFromCompletion ? language.text(" · 按完成日期", " · From completion") : ""
            let cadence = task.recurrence.cadence(interval: task.recurrenceInterval, in: language.current)
            Label(cadence + basis, systemImage: "repeat")
        }
    }

    private var isFocused: Bool { focus.active?.taskID == task.id }

    private var anotherTaskIsRunning: Bool {
        guard let active = focus.active, active.taskID != task.id else { return false }
        return !active.isPaused
    }

    private var focusSymbol: String {
        guard isFocused else { return "play.fill" }
        return focus.active?.isPaused == true ? "play.fill" : "pause.fill"
    }

    private var focusActionTitle: String {
        guard isFocused else {
            if focus.active?.isPaused == true {
                return language.text("切换到此任务", "Switch Focus to This Task")
            }
            return language.text("开始专注", "Start Focus")
        }
        return focus.active?.isPaused == true
            ? language.text("继续专注", "Resume Focus")
            : language.text("暂停专注", "Pause Focus")
    }

    private var restoreActionTitle: String {
        language.text("恢复为未完成", "Restore as Incomplete")
    }

    private func dueText(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) {
            return language.text("今天 ", "Today ") + String(LocalTimeInput.clock(date, in: .current).prefix(5))
        }
        return date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(language.current.locale))
    }

    private var priorityColor: Color {
        switch task.priority {
        case .normal: return DeckTheme.muted
        case .important: return DeckTheme.text
        case .urgent: return DeckTheme.warning
        }
    }

    private func toggle() {
        let wasCompleted = task.isCompleted
        var generatedTask: TaskItem?
        withAnimation(.easeInOut(duration: 0.2)) { generatedTask = store.toggle(task) }
        guard let saved = store.activeTasks.first(where: { $0.id == task.id }),
              saved.isCompleted != wasCompleted else { return }
        if wasCompleted {
            notifications.schedule(for: saved)
        } else {
            if isFocused { focus.refreshFromDatabase() }
            notifications.cancel(for: saved)
        }
        if let generatedTask { notifications.schedule(for: generatedTask) }
    }

    private var canOfferSkip: Bool {
        !task.isCompleted && !task.isDeleted && task.dueAt != nil && task.recurrence != .none && task.generatedNextTaskID == nil
    }

    private func skipOccurrence() {
        guard canOfferSkip, !isFocused, let updated = store.skipOccurrence(task) else {
            skipFailed = true
            return
        }
        notifications.cancel(for: task)
        notifications.schedule(for: updated)
    }

    private func reschedule(to date: Date?, accepting approved: Planner.RepeatReview? = nil) {
        if let date {
            store.refreshFromDisk()
            let current = CalendarAvailability.shared.review(task, at: date, tasks: store.tasks, focus: focus)
            if let approved, current != approved { moveFailed = true; return }
            if approved == nil && current.requiresApproval {
                bookingReview = current
                return
            }
        }
        guard let updated = store.reschedule(task, to: date) else { moveFailed = true; return }
        notifications.cancel(for: task)
        notifications.schedule(for: updated)
    }
}

private struct EmptyTasksView: View {
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter
    let filtered: Bool

    private var heading: String {
        if filtered { return language.text("没有匹配的任务", "No matching tasks") }
        switch filter {
        case .completed: return language.text("还没有完成记录", "No completed tasks yet")
        case .overdue: return language.text("往日计划均已完成", "No open tasks from past days")
        case .today: return language.text("今天没有待办", "Nothing scheduled for today")
        case .tomorrow: return language.text("明天没有待办", "Nothing scheduled for tomorrow")
        case .nextSevenDays: return language.text("未来七天没有待办", "Nothing scheduled for the next seven days")
        case .inbox: return language.text("收件箱为空", "Inbox is empty")
        case .allTasks: return language.text("没有待办任务", "No open tasks")
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: filtered ? "magnifyingglass" : (filter == .today ? "terminal" : filter.symbol))
                .font(.system(size: 32, weight: .medium))
                .foregroundStyle(DeckTheme.cyan)
                .padding(.bottom, 4)
                .accessibilityHidden(true)
            Text(heading)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(DeckTheme.text)
            if filtered {
                Text(language.text("调整搜索或筛选条件", "Change the search or filters."))
            } else if filter == .completed {
                Text(language.text("已完成的任务会出现在这里", "Completed tasks will appear here."))
            } else {
                Text(language.text("按 ⌘N 新建任务", "Press ⌘N to add a task."))
            }
        }
        .foregroundStyle(DeckTheme.muted)
        .font(.system(size: 12))
    }
}
