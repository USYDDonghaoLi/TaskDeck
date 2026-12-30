import Combine
import Foundation
import WidgetKit

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var persistenceError: String?
    @Published private(set) var lastDeletedTask: TaskItem?

    let databaseURL: URL
    private let calendar: Calendar
    private var database: TaskDatabase?
    private var loadFailed = false
    private var calendarObserver: AnyCancellable?
    private var sharedChangeObserver: NSObjectProtocol?

    init(
        databaseURL: URL? = nil,
        legacyTaskURL: URL? = nil,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.calendar = calendar
        self.databaseURL = databaseURL ?? TaskDeckShared.databaseURL()
        do {
            let database = try TaskDeckShared.taskDatabase(
                at: databaseURL,
                legacyTaskURL: legacyTaskURL
            )
            self.database = database
            tasks = try database.loadTasks()
        } catch {
            loadFailed = true
            persistenceError = "任务数据库读取失败，旧 JSON 与数据库文件均已保留。"
            NSLog("TaskDeck could not initialize task database: %@", error.localizedDescription)
        }
        calendarObserver = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
        sharedChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: TaskDeckShared.changeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshFromDisk() }
        }
    }

    var activeTasks: [TaskItem] { tasks.filter { !$0.isDeleted } }

    var trashedTasks: [TaskItem] {
        tasks.filter(\.isDeleted).sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
    }

    var directions: [String] {
        Array(Set(activeTasks.map(\.normalizedDirection))).sorted { $0.localizedCompare($1) == .orderedAscending }
    }

    var pendingTasks: [TaskItem] {
        activeTasks.filter { !$0.isCompleted }.sorted(by: TaskItem.displayOrder)
    }

    func dailyPlan(on date: Date = Date(), budgetMinutes: Int = DailyPlan.defaultBudget) -> DailyPlan {
        DailyPlan(tasks: tasks, on: date, calendar: calendar, budgetMinutes: budgetMinutes)
    }

    private func items(in filter: TaskFilter, reference: Date) -> [TaskItem] {
        switch filter {
        case .today:
            return dailyPlan(on: reference).tasks
        case .inbox:
            return activeTasks.filter { !$0.isCompleted && $0.dueAt == nil }
        case .overdue:
            let start = calendar.startOfDay(for: reference)
            return activeTasks.filter { !$0.isCompleted && ($0.dueAt ?? .distantFuture) < start }
        case .tomorrow, .nextSevenDays:
            let start = calendar.startOfDay(for: reference)
            let from = filter == .tomorrow ? calendar.date(byAdding: .day, value: 1, to: start) ?? start : start
            let end = calendar.date(byAdding: .day, value: filter == .tomorrow ? 1 : 7, to: from) ?? from
            return activeTasks.filter { task in
                guard !task.isCompleted, let date = task.dueAt else { return false }
                return date >= from && date < end
            }
        case .allTasks:
            return activeTasks.filter { !$0.isCompleted }
        case .completed:
            return activeTasks.filter(\.isCompleted)
        }
    }

    func count(for filter: TaskFilter) -> Int {
        let items = items(in: filter, reference: Date())
        return filter == .completed ? items.count : items.lazy.filter { !$0.isCompleted }.count
    }

    func tasks(
        for filter: TaskFilter,
        direction: String? = nil,
        searchText: String = "",
        priorityFilter: TaskPriorityFilter = .all,
        dateFilter: TaskDateFilter = .all,
        reference: Date = Date()
    ) -> [TaskItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = query.isEmpty ? items(in: filter, reference: reference) : activeTasks
        return base
            .filter { !query.isEmpty || direction == nil || $0.normalizedDirection == direction }
            .filter { task in
                guard !query.isEmpty else { return true }
                return task.title.localizedCaseInsensitiveContains(query)
                    || task.direction.localizedCaseInsensitiveContains(query)
                    || task.notes.localizedCaseInsensitiveContains(query)
                    || task.subtasks.contains { $0.title.localizedCaseInsensitiveContains(query) }
            }
            .filter { priorityFilter.priority == nil || $0.priority == priorityFilter.priority }
            .filter { matchesDateFilter($0, filter: dateFilter, reference: reference) }
            .sorted(by: TaskItem.displayOrder)
    }

    func add(
        direction: String,
        title: String,
        notes: String = "",
        estimatedMinutes: Int,
        priority: TaskPriority = .normal,
        dueAt: Date?,
        reminderEnabled: Bool,
        recurrence: TaskRecurrence = .none,
        subtasks: [Subtask] = []
    ) -> TaskItem? {
        let task = TaskItem(
            direction: direction,
            title: title,
            notes: notes,
            estimatedMinutes: estimatedMinutes,
            priority: priority,
            dueAt: dueAt,
            reminderEnabled: reminderEnabled,
            recurrence: recurrence,
            subtasks: normalizedSubtasks(subtasks)
        )
        let saved = mutateTasks(reason: "task-add") { persistedTasks in
            persistedTasks.append(task)
            return true
        }
        return saved ? task : nil
    }

    @discardableResult
    func update(_ task: TaskItem) -> TaskItem? {
        var updated: TaskItem?
        let changed = mutateTasks(reason: "task-edit") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: {
                $0.id == task.id && !$0.isDeleted && $0.matchesCompletion(of: task)
            }) else {
                return false
            }
            // Apply editable fields to the stored record so even a rebuilt draft
            // cannot replace its original estimate or recurrence history.
            var current = persistedTasks[index]
            current.direction = task.direction.trimmingCharacters(in: .whitespacesAndNewlines)
            current.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            current.notes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            current.estimatedMinutes = TaskItem.normalizedEstimatedMinutes(task.estimatedMinutes)
            current.priority = task.priority
            current.dueAt = task.dueAt
            current.reminderEnabled = task.reminderEnabled && task.dueAt != nil
            current.recurrence = task.dueAt == nil ? .none : task.recurrence
            current.subtasks = normalizedSubtasks(task.subtasks)
            persistedTasks[index] = current
            updated = current
            return true
        }
        return changed ? updated : nil
    }

    @discardableResult
    func toggle(_ task: TaskItem, now: Date = Date()) -> TaskItem? {
        var generatedTask: TaskItem?
        let saved = mutateTasks(
            reason: "task-toggle",
            finishingFocus: task.isCompleted ? nil : (task.id, now)
        ) { persistedTasks in
            if task.isCompleted {
                guard let index = persistedTasks.firstIndex(where: {
                    $0.id == task.id && !$0.isDeleted && $0.matchesCompletion(of: task)
                }) else { return false }
                persistedTasks[index].completedAt = nil
                return true
            }
            guard let result = TaskDeckShared.markComplete(
                id: task.id, in: &persistedTasks, now: now, calendar: calendar
            ) else { return false }
            generatedTask = result.nextTask
            return true
        }
        return saved ? generatedTask : nil
    }

    @discardableResult
    func reschedule(_ task: TaskItem, to date: Date?) -> TaskItem? {
        var updatedTask: TaskItem?
        let saved = mutateTasks(reason: "task-reschedule") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: { $0.id == task.id && !$0.isDeleted }) else {
                return false
            }
            let current = persistedTasks[index]
            guard !current.isCompleted,
                  date != nil || (!current.reminderEnabled && current.recurrence == .none) else { return false }
            persistedTasks[index].dueAt = date
            updatedTask = persistedTasks[index]
            return true
        }
        return saved ? updatedTask : nil
    }

    func delete(_ task: TaskItem) {
        _ = mutateTasks(reason: "task-delete") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: { $0.id == task.id && !$0.isDeleted }) else {
                return false
            }
            persistedTasks[index].deletedAt = Date()
            lastDeletedTask = persistedTasks[index]
            return true
        }
    }

    @discardableResult
    func addSubtask(to task: TaskItem, title: String) -> Subtask? {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else { return nil }
        var created: Subtask?
        _ = mutateTasks(reason: "subtask-add") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: { $0.id == task.id && !$0.isDeleted }) else {
                return false
            }
            let subtask = Subtask(title: cleanTitle, position: persistedTasks[index].subtasks.count)
            persistedTasks[index].subtasks.append(subtask)
            created = subtask
            return true
        }
        return created
    }

    func toggleSubtask(taskID: UUID, subtaskID: UUID) {
        _ = mutateTasks(reason: "subtask-toggle") { persistedTasks in
            guard
                let taskIndex = persistedTasks.firstIndex(where: { $0.id == taskID && !$0.isDeleted }),
                let subtaskIndex = persistedTasks[taskIndex].subtasks.firstIndex(where: { $0.id == subtaskID })
            else { return false }
            persistedTasks[taskIndex].subtasks[subtaskIndex].completedAt =
                persistedTasks[taskIndex].subtasks[subtaskIndex].isCompleted ? nil : Date()
            return true
        }
    }

    func deleteSubtask(taskID: UUID, subtaskID: UUID) {
        _ = mutateTasks(reason: "subtask-delete") { persistedTasks in
            guard let taskIndex = persistedTasks.firstIndex(where: { $0.id == taskID && !$0.isDeleted }) else {
                return false
            }
            let before = persistedTasks[taskIndex].subtasks.count
            persistedTasks[taskIndex].subtasks.removeAll { $0.id == subtaskID }
            persistedTasks[taskIndex].subtasks = normalizedSubtasks(persistedTasks[taskIndex].subtasks)
            return persistedTasks[taskIndex].subtasks.count != before
        }
    }

    @discardableResult
    func undoLastDelete() -> TaskItem? {
        guard let task = lastDeletedTask else { return nil }
        let restored = restore(task)
        if restored != nil { lastDeletedTask = nil }
        return restored
    }

    @discardableResult
    func restore(_ task: TaskItem) -> TaskItem? {
        var restored: TaskItem?
        _ = mutateTasks(reason: "task-restore") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: { $0.id == task.id && $0.isDeleted }) else {
                return false
            }
            persistedTasks[index].deletedAt = nil
            restored = persistedTasks[index]
            return true
        }
        return restored
    }

    func permanentlyDelete(_ task: TaskItem) {
        _ = mutateTasks(reason: "task-delete-permanently") { persistedTasks in
            guard persistedTasks.contains(where: { $0.id == task.id && $0.isDeleted }) else { return false }
            persistedTasks.removeAll { $0.id == task.id && $0.isDeleted }
            if lastDeletedTask?.id == task.id { lastDeletedTask = nil }
            return true
        }
    }

    func emptyTrash() {
        _ = mutateTasks(reason: "trash-empty") { persistedTasks in
            guard persistedTasks.contains(where: \.isDeleted) else { return false }
            persistedTasks.removeAll(where: \.isDeleted)
            lastDeletedTask = nil
            return true
        }
    }

    func report(for period: ReportPeriod, reference: Date = Date()) -> ReportSnapshot {
        let interval = Self.interval(for: period, reference: reference, calendar: calendar)
        let completed = activeTasks
            .filter { task in
                guard let date = task.completedAt else { return false }
                return date >= interval.start && date < interval.end
            }
            .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
        let created = activeTasks.filter { $0.createdAt >= interval.start && $0.createdAt < interval.end }
        let directionCount = Set(completed.map(\.normalizedDirection)).count
        return ReportSnapshot(
            interval: interval,
            completed: completed,
            createdCount: created.count,
            directionCount: directionCount
        )
    }

    func count(for direction: String) -> Int {
        tasks.lazy.filter { !$0.isDeleted && !$0.isCompleted && $0.normalizedDirection == direction }.count
    }

    func completionCount(on date: Date) -> Int {
        activeTasks.reduce(0) { count, task in
            guard let completedAt = task.completedAt, calendar.isDate(completedAt, inSameDayAs: date) else { return count }
            return count + 1
        }
    }

    func completionStreak(reference: Date = Date()) -> Int {
        let completedDays = Set(activeTasks.compactMap { task in
            task.completedAt.map { calendar.startOfDay(for: $0) }
        })
        guard !completedDays.isEmpty else { return 0 }

        var cursor = calendar.startOfDay(for: reference)
        if !completedDays.contains(cursor) {
            cursor = calendar.date(byAdding: .day, value: -1, to: cursor) ?? cursor
        }

        var streak = 0
        while completedDays.contains(cursor) {
            streak += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return streak
    }

    func refreshFromDisk() {
        guard let database else { return }
        do {
            tasks = try database.loadTasks()
            loadFailed = false
            persistenceError = nil
        } catch {
            persistenceError = "任务数据库刷新失败，当前界面继续保留已有数据。"
            NSLog("TaskDeck could not reload shared database: %@", error.localizedDescription)
        }
    }

    func exportArchive(focusStore: FocusStore) throws -> Data {
        try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: tasks,
            focusSessions: focusStore.sessions,
            activeFocus: focusStore.active
        ))
    }

    func listBackups() throws -> [DatabaseBackupInfo] {
        guard let database else {
            throw TaskDatabaseError(operation: "List backups", message: "Database is unavailable")
        }
        return try database.listBackups()
    }

    func restoreBackup(_ backup: DatabaseBackupInfo, focusStore: FocusStore) throws {
        guard backup.isValid, let database else {
            throw TaskDatabaseError(operation: "Restore backup", message: "The backup is unavailable or invalid")
        }
        try database.restoreBackup(at: backup.url)
        lastDeletedTask = nil
        refreshFromDisk()
        focusStore.refreshFromDatabase()
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
    }

    func importArchive(_ data: Data, focusStore: FocusStore) throws {
        guard let database else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Database is unavailable")
        }
        switch try TaskDeckArchiveCodec.decode(data) {
        case let .archive(archive):
            try database.replaceAll(
                tasks: archive.tasks,
                sessions: archive.focusSessions,
                active: archive.activeFocus
            )
        case let .legacyTasks(importedTasks):
            try database.replaceTasks(importedTasks, reason: "legacy-json-import")
        }
        refreshFromDisk()
        focusStore.refreshFromDatabase()
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
    }

    @discardableResult
    private func mutateTasks(
        reason: String,
        finishingFocus: (taskID: UUID, at: Date)? = nil,
        _ mutation: (inout [TaskItem]) -> Bool
    ) -> Bool {
        guard !loadFailed, let database else { return false }
        do {
            var latestTasks = tasks
            let changed = try database.mutateTasks(reason: reason, finishingFocus: finishingFocus) { persistedTasks in
                let changed = mutation(&persistedTasks)
                latestTasks = persistedTasks
                return changed
            }
            tasks = latestTasks
            persistenceError = nil
            if changed {
                WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
                TaskDeckShared.notifyDataChanged()
            }
            return changed
        } catch {
            persistenceError = "任务数据库保存失败，修改前备份仍然保留。"
            NSLog("TaskDeck could not save task database: %@", error.localizedDescription)
            return false
        }
    }

    private func matchesDateFilter(_ task: TaskItem, filter: TaskDateFilter, reference: Date) -> Bool {
        switch filter {
        case .all:
            return true
        case .overdue:
            guard let dueAt = task.dueAt else { return false }
            return !task.isCompleted && dueAt < reference
        case .today:
            guard let dueAt = task.dueAt else { return false }
            return calendar.isDate(dueAt, inSameDayAs: reference)
        case .upcoming:
            guard let dueAt = task.dueAt else { return false }
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: reference)) ?? reference
            return !task.isCompleted && dueAt >= tomorrow
        case .unscheduled:
            return task.dueAt == nil
        }
    }

    private func normalizedSubtasks(_ subtasks: [Subtask]) -> [Subtask] {
        subtasks
            .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .enumerated()
            .map { position, value in
                var subtask = value
                subtask.title = value.title.trimmingCharacters(in: .whitespacesAndNewlines)
                subtask.position = position
                return subtask
            }
    }

    private static func interval(for period: ReportPeriod, reference: Date, calendar: Calendar) -> DateInterval {
        switch period {
        case .day:
            let start = calendar.startOfDay(for: reference)
            return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start) ?? reference)
        case .week:
            return calendar.dateInterval(of: .weekOfYear, for: reference)
                ?? DateInterval(start: reference, duration: 7 * 86_400)
        case .month:
            return calendar.dateInterval(of: .month, for: reference)
                ?? DateInterval(start: reference, duration: 30 * 86_400)
        }
    }
}
