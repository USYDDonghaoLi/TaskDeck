import SwiftUI

struct TaskBoardView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter
    let direction: String?
    let searchText: String
    let priorityFilter: TaskPriorityFilter
    let dateFilter: TaskDateFilter
    let highlightedTaskID: UUID?
    let onEdit: (TaskItem) -> Void

    private var tasks: [TaskItem] {
        store.tasks(
            for: filter,
            direction: direction,
            searchText: searchText,
            priorityFilter: priorityFilter,
            dateFilter: dateFilter
        )
    }

    private var groupedTasks: [(String, [TaskItem])] {
        if filter == .nextSevenDays && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let calendar = Calendar.current
            let days = Dictionary(grouping: tasks) { calendar.startOfDay(for: $0.dueAt ?? .distantFuture) }
            return days.sorted { $0.key < $1.key }.map { date, items in
                let title = date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().locale(language.current.locale))
                return (title, items.sorted { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) })
            }
        }
        return Dictionary(grouping: tasks, by: \.normalizedDirection)
            .map { ($0.key, $0.value) }
            .sorted { $0.0.localizedCompare($1.0) == .orderedAscending }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                let groups = groupedTasks
                LazyVStack(alignment: .leading, spacing: 22) {
                    if filter == .today || filter == .inbox || filter == .overdue {
                        TodayPulse(compact: filter != .today)
                    }
                    if (filter == .today || (filter == .allTasks && direction != nil))
                        && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        TimeSlotPicker(direction: direction, priorityFilter: priorityFilter, dateFilter: dateFilter)
                    }

                    if groups.isEmpty {
                        EmptyTasksView(filter: filter)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 54)
                    } else {
                        ForEach(groups, id: \.0) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text("// \((group.0 == "未分类" ? language.text("未分类", "Uncategorized") : group.0).uppercased())")
                                        .font(.system(size: 9, weight: .black))
                                        .foregroundStyle(DeckTheme.cyan)
                                        .tracking(1.2)
                                    Rectangle()
                                        .fill(DeckTheme.border)
                                        .frame(height: 1)
                                    Text("\(group.1.count)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(DeckTheme.muted)
                                }

                                ForEach(group.1) { task in
                                    TaskCard(
                                        task: task,
                                        isHighlighted: task.id == highlightedTaskID,
                                        onEdit: onEdit
                                    )
                                    .id(task.id)
                                }
                            }
                        }
                    }
                }
                .padding(24)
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

private struct TimeSlotPicker: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore
    @State private var minutes: Int?
    @State private var couldNotStart = false

    let direction: String?
    let priorityFilter: TaskPriorityFilter
    let dateFilter: TaskDateFilter

    private var focusBlocked: Bool {
        experience.pendingIdleReview != nil || experience.pomodoroBreak != nil
    }

    private func matches(for minutes: Int, now: Date) -> [SlotSuggestion] {
        let candidates = store.tasks(for: .allTasks, direction: direction, priorityFilter: priorityFilter,
                                     dateFilter: dateFilter, reference: now)
        return SlotSuggestion.matches(tasks: candidates, sessions: focus.sessions, activeID: focus.active?.taskID,
                                      minutes: minutes, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Label("Time available", systemImage: "clock")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DeckTheme.text)
                Spacer(minLength: 4)
                ForEach([15, 30, 60], id: \.self) { slot in
                    let selected = minutes == slot
                    Button {
                        minutes = selected ? nil : slot
                        couldNotStart = false
                    } label: {
                        Text("\(slot)m")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .frame(minWidth: 44, minHeight: 28)
                            .background(selected ? DeckTheme.cyan : DeckTheme.panelRaised,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(selected ? DeckTheme.void : DeckTheme.text)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(slot) minutes available")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(selected ? "Hide suggestions" : "Find tasks with up to \(slot) minutes remaining")
                }
            }
            if minutes != nil && focusBlocked {
                Text(experience.pendingIdleReview == nil
                     ? "Finish your break before starting another task."
                     : "Review your idle time before switching tasks.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(DeckTheme.warning)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let minutes {
                let suggestions = matches(for: minutes, now: Date())
                Text(suggestions.isEmpty
                     ? "Nothing fits. Try another slot or check your filters."
                     : "Time left is based on your latest estimate and recorded focus.")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(suggestions.prefix(3), id: \.task.id) { suggestion in
                    row(suggestion)
                }
                if couldNotStart {
                    Label("Could not start focus. Check the task and timer, then try again.",
                          systemImage: "exclamationmark.triangle")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(DeckTheme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .deckPanel(radius: 12, padding: 12)
    }

    private func row(_ suggestion: SlotSuggestion) -> some View {
        let task = suggestion.task
        let remaining = (suggestion.remainingSeconds + 59) / 60
        let action = focus.active == nil ? "Start" : "Switch"
        let list: TaskFilter = task.dueAt.map { Calendar.current.isDateInToday($0) ? .today : .overdue } ?? .inbox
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
            Text("\(remaining)m left")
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
            .accessibilityLabel("\(action) focus on \(task.title), \(remaining) minutes left")
            .help(focus.active == nil ? "Start focus" : "Save the current session and switch to this task")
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
              focus.switchTo(choice.task, now: now) else {
            couldNotStart = true
            return
        }
        experience.recordRecentTask(id)
        self.minutes = nil
        couldNotStart = false
    }
}

private struct TodayPulse: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore

    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var notifications: NotificationManager
    @AppStorage(DailyPlan.budgetKey) private var budget = DailyPlan.defaultBudget
    @State private var editingBudget = false
    let compact: Bool

    var body: some View {
        let plan = store.dailyPlan(budgetMinutes: budget)
        let overloaded = plan.excessMinutes > 0
        let accent = overloaded ? DeckTheme.warning : DeckTheme.cyan
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if !compact {
                    ProgressRing(progress: plan.progress)
                        .frame(width: 40, height: 40)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("TODAY'S PLAN")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(DeckTheme.muted)
                        .tracking(1.2)
                    Text(language.format("已清除 %d / %d 个节点", "%d / %d nodes cleared", plan.completedCount, plan.tasks.count))
                        .font(.system(size: 12, weight: .bold))
                        .accessibilityLabel(language.text("今日完成率", "Today's completion rate"))
                        .accessibilityValue("\(plan.completedCount) / \(plan.tasks.count)")
                }
                if !plan.tasks.isEmpty {
                    Text("\(plan.completionPercent)%")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DeckTheme.cyan)
                }
                Spacer(minLength: 4)
                Button { editingBudget.toggle() } label: {
                    Label("Budget  \(DailyPlan.duration(plan.budgetMinutes))", systemImage: "slider.horizontal.3")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DeckTheme.text)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Adjust your daily time budget")
                .popover(isPresented: $editingBudget) {
                    DailyBudgetEditor()
                        .padding(16)
                        .frame(width: 300)
                        .background(DeckTheme.panel)
                        .foregroundStyle(DeckTheme.text)
                        .fontDesign(.monospaced)
                }
            }
            if !compact {
                HStack(spacing: 4) {
                    metric("PLANNED", DailyPlan.duration(plan.plannedMinutes), DeckTheme.text)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        metric("FOCUSED", DailyPlan.duration(focus.focusedToday(at: context.date) / 60), DeckTheme.lime)
                    }
                    .help("Time focused today across all tasks, including the running timer.")
                    metric(overloaded ? "OVER BUDGET" : "UNALLOCATED",
                           DailyPlan.duration(overloaded ? plan.excessMinutes : plan.availableMinutes), accent)
                }
            }

            GeometryReader { proxy in
                Capsule().fill(DeckTheme.panelRaised)
                    .overlay(alignment: .leading) {
                        Capsule().fill(accent)
                            .frame(width: proxy.size.width * min(1, plan.load))
                    }
            }
            .frame(height: 5)
            .accessibilityHidden(true)

            HStack(spacing: 6) {
                let percent = Int((100 * plan.load).rounded(overloaded ? .up : .down))
                let status = overloaded ? "Over by \(DailyPlan.duration(plan.excessMinutes))" :
                    plan.availableMinutes == 0 ? "Fully planned" : "\(DailyPlan.duration(plan.availableMinutes)) available"
                Label("\(percent)%  ·  \(status)", systemImage: overloaded ? "exclamationmark.triangle.fill" : "clock")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(accent)
                    .accessibilityLabel("Planned \(DailyPlan.duration(plan.plannedMinutes)). \(status)")
                Spacer(minLength: 3)
                if overloaded && plan.completedCount < plan.tasks.count {
                    Menu {
                        ForEach(plan.pending) { task in
                            Button("\(DailyPlan.duration(task.estimatedMinutes))  ·  \(task.title)") {
                                if let moved = store.reschedule(task, to: TaskSchedule.tomorrowMorning()) {
                                    notifications.cancel(for: task)
                                    notifications.schedule(for: moved)
                                }
                            }
                        }
                    } label: {
                        Label("Move to tomorrow", systemImage: "calendar.badge.clock")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DeckTheme.text)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .padding(.horizontal, 6)
                    .frame(height: 24)
                    .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 6))
                    .help("Choose a task to move to tomorrow at 09:00")
                }
            }
        }
        .deckPanel()
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(overloaded ? accent.opacity(0.6) : .clear))
        .environment(\.colorScheme, .dark)
    }

    private func metric(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(DeckTheme.muted)
            Text(value)
                .font(.system(size: 15, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct DailyBudgetEditor: View {
    @AppStorage(DailyPlan.budgetKey) private var minutes = DailyPlan.defaultBudget

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Stepper(value: $minutes, in: DailyPlan.budgetRange, step: 15) {
                Text("Daily budget  ·  \(DailyPlan.duration(minutes))")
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
            Text("Applies every day on this Mac. Completed tasks keep their planned time. Focus time is tracked separately.")
                .font(.system(size: 10))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .environment(\.colorScheme, .dark)
    }
}

private struct ProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(DeckTheme.panelRaised, lineWidth: 6)
            Circle()
                .trim(from: 0, to: max(0.015, progress))
                .stroke(
                    DeckTheme.cyan,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: DeckTheme.cyan.opacity(0.45), radius: 4)
            Image(systemName: progress >= 1 ? "checkmark" : "bolt.fill")
                .font(.system(size: 14, weight: .black))
                .foregroundStyle(progress >= 1 ? DeckTheme.lime : DeckTheme.cyan)
        }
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
        if let day = task.deadlineDay {
            let warning = DeadlineWarning.check(day, planned: task.dueAt, completed: task.isCompleted)
            let label = language.text("截止 \(day)", "Deadline \(day)")
            TaskMetadataLayout {
                Label(label, systemImage: warning == nil ? "flag" : "exclamationmark.triangle.fill")
                if let warning { Text(warning.title(in: language.current)) }
            }
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(warning == nil ? (task.isCompleted ? DeckTheme.muted : DeckTheme.cyan) : DeckTheme.warning)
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
    let task: TaskItem

    var body: some View {
        if task.reminderAt != nil, let date = task.effectiveReminderAt {
            ReminderStatus(trigger: Self.triggerDate(date)) { passed in
                let past = !task.isCompleted && passed
                let title = past ? "Past reminder" : "Reminder"
                Label("\(title) \(Self.timestamp(date))", systemImage: past ? "bell.slash" : "bell.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(past ? DeckTheme.warning : (task.isCompleted ? DeckTheme.muted : DeckTheme.cyan))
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

private struct TaskCard: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @State private var skipFailed = false
    let task: TaskItem
    let isHighlighted: Bool
    let onEdit: (TaskItem) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggle) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(task.isCompleted ? DeckTheme.lime : DeckTheme.panelRaised)
                        .frame(width: 27, height: 27)
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(task.isCompleted ? DeckTheme.lime : DeckTheme.cyan.opacity(0.45), lineWidth: 1)
                        .frame(width: 27, height: 27)
                    if task.isCompleted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(DeckTheme.void)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isCompleted
                ? language.text("将任务恢复为未完成", "Restore task as incomplete")
                : language.text("完成任务", "Complete task"))
            .accessibilityValue(task.title)
            .help(task.isCompleted
                ? language.text("恢复为未完成", "Restore as incomplete")
                : language.text("标记完成", "Mark as completed"))

            VStack(alignment: .leading, spacing: 7) {
                Text(task.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(task.isCompleted ? DeckTheme.muted : DeckTheme.text)
                    .strikethrough(task.isCompleted, color: DeckTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                if !task.notes.isEmpty {
                    Text(task.notes)
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(DeckTheme.muted)
                        .lineLimit(2)
                }


                if !task.subtasks.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(task.subtasks) { subtask in
                            HStack(spacing: 7) {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.15)) {
                                        store.toggleSubtask(taskID: task.id, subtaskID: subtask.id)
                                    }
                                } label: {
                                    Image(systemName: subtask.isCompleted ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(subtask.isCompleted ? DeckTheme.lime : DeckTheme.cyan.opacity(0.75))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(subtask.isCompleted
                                    ? language.text("将子任务恢复为未完成", "Restore subtask as incomplete")
                                    : language.text("完成子任务", "Complete subtask"))
                                .accessibilityValue(subtask.title)
                                Text(subtask.title)
                                    .font(.system(size: 8, weight: .medium))
                                    .foregroundStyle(subtask.isCompleted ? DeckTheme.muted : DeckTheme.text)
                                    .strikethrough(subtask.isCompleted)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                Button {
                                    store.deleteSubtask(taskID: task.id, subtaskID: subtask.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 7, weight: .bold))
                                        .foregroundStyle(DeckTheme.muted.opacity(0.7))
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
                    taskStats
                    planDetails
                }
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(DeckTheme.muted)
                TaskReminderLabel(task: task)
                TaskDeadlineLabel(task: task)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !task.isCompleted && (task.dueAt ?? .distantPast) < Calendar.current.startOfDay(for: Date()) {
                Button {
                    reschedule(to: TaskSchedule.today())
                } label: {
                    Label(TaskFilter.today.title(in: language.current), systemImage: "calendar.badge.plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DeckTheme.cyan)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(DeckTheme.cyan.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Add to today's plan")
                .accessibilityLabel("Add \(task.title) to today's plan")
            }

            Button {
                onEdit(task)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(DeckTheme.text)
                    .frame(width: 28, height: 28)
                    .background(DeckTheme.panelRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(DeckTheme.border))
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
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(isFocused && !task.isCompleted ? DeckTheme.void : DeckTheme.cyan)
                    .frame(width: 28, height: 28)
                    .background(isFocused && !task.isCompleted ? DeckTheme.cyan : DeckTheme.cyan.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .accessibilityLabel((task.isCompleted ? restoreActionTitle : focusActionTitle) + " " + task.title)
            .disabled(!task.isCompleted && anotherTaskIsRunning)
            .opacity(!task.isCompleted && anotherTaskIsRunning ? 0.35 : 1)
            .help(task.isCompleted ? restoreActionTitle : focusActionTitle)

            Menu {
                Button(language.text("编辑任务", "Edit Task")) { onEdit(task) }
                Button(task.isCompleted
                    ? language.text("恢复任务", "Restore Task")
                    : language.text("标记完成", "Mark Completed"), action: toggle)
                if !task.isCompleted && !anotherTaskIsRunning {
                    Button(focusActionTitle) {
                        _ = focus.beginOrToggle(task)
                    }
                }
                if !task.isCompleted {
                    if task.dueAt != nil && task.recurrence == .none && (!task.reminderEnabled || task.reminderAt != nil) {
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
        .padding(14)
        .background(task.isCompleted ? DeckTheme.panel.opacity(0.48) : DeckTheme.panel)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(
                    isHighlighted ? DeckTheme.cyan : (task.isCompleted ? DeckTheme.border.opacity(0.5) : DeckTheme.border),
                    lineWidth: isHighlighted ? 2 : 1
                )
        )
        .shadow(color: isHighlighted ? DeckTheme.cyan.opacity(0.35) : .clear, radius: 10)
        .alert(language.text("未能跳过本次", "Could not skip this occurrence"), isPresented: $skipFailed) {
            Button(language.text("知道了", "OK"), role: .cancel) {}
        } message: {
            Text(language.text("请检查任务日期、重复规则和专注计时后重试。", "Check the dates, repeat rule, and focus timer, then try again."))
        }
        .overlay(alignment: .leading) {
            if task.priority != .normal && !task.isCompleted {
                RoundedRectangle(cornerRadius: 2)
                    .fill(priorityColor)
                    .frame(width: 3, height: 32)
                    .padding(.leading, 1)
            }
        }
    }

    @ViewBuilder
    private var taskStats: some View {
        if task.priority != .normal {
            Label(task.priority.title(in: language.current), systemImage: task.priority.symbol)
                .foregroundStyle(priorityColor)
        }
        Label(DailyPlan.duration(task.estimatedMinutes).uppercased(), systemImage: "timer")
        if !task.subtasks.isEmpty {
            Label("\(task.completedSubtaskCount)/\(task.subtasks.count)", systemImage: "checklist")
                .foregroundStyle(DeckTheme.cyan)
        }
        let seconds = focus.seconds(for: task.id)
        if seconds > 0 {
            let minutes = max(1, Int(round(Double(seconds) / 60)))
            Label(language.format("实投 %dM", "FOCUS %dM", minutes), systemImage: "waveform.path.ecg")
                .foregroundStyle(DeckTheme.cyan)
        }
    }

    @ViewBuilder
    private var planDetails: some View {
        if let dueAt = task.dueAt {
            Label(language.text("计划 ", "Planned ") + dueText(dueAt),
                  systemImage: task.reminderEnabled && task.reminderAt == nil ? "bell.fill" : "calendar")
                .foregroundStyle(isOverdue(dueAt) && !task.isCompleted ? DeckTheme.warning : DeckTheme.muted)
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
            return language.text("今天 ", "Today ") + date.formatted(.dateTime.hour().minute().locale(language.current.locale))
        }
        return date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(language.current.locale))
    }

    private func isOverdue(_ date: Date) -> Bool { date < Date() }

    private var priorityColor: Color {
        switch task.priority {
        case .normal: return DeckTheme.cyan
        case .important: return DeckTheme.violet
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

    private func reschedule(to date: Date?) {
        if let updated = store.reschedule(task, to: date) {
            notifications.cancel(for: task)
            notifications.schedule(for: updated)
        }
    }
}

private struct EmptyTasksView: View {
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter

    var body: some View {
        VStack(spacing: 13) {
            ZStack {
                Circle()
                    .stroke(DeckTheme.cyan.opacity(0.15), lineWidth: 1)
                    .frame(width: 72, height: 72)
                Circle()
                    .stroke(DeckTheme.cyan.opacity(0.08), lineWidth: 1)
                    .frame(width: 52, height: 52)
                Image(systemName: filter == .completed ? "clock.arrow.circlepath" : "checkmark")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(DeckTheme.cyan)
            }
            Text(filter == .completed
                ? language.text("还没有完成记录", "No completed tasks yet")
                : language.text("任务队列为空", "Task queue is empty"))
                .font(.system(size: 12, weight: .bold))
            Text(filter == .completed
                ? language.text("完成任务后，战绩会出现在这里", "Your completed work will appear here.")
                : language.text("现在很安静。也许正适合开始一件重要的事。", "It is quiet here—perhaps a good time to begin something important."))
                .font(.system(size: 9))
                .foregroundStyle(DeckTheme.muted)
        }
    }
}
