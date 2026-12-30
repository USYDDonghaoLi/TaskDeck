import Combine
import Foundation
import WidgetKit

struct QuickEntry: Equatable, Sendable {
    let title: String
    var estimatedMinutes: Int?
    var direction: String?
    var priority: TaskPriority?
    var dueAt: Date?
    var isInbox = false

    var hasTokens: Bool {
        estimatedMinutes != nil || direction != nil || priority != nil || dueAt != nil || isInbox
    }

    private enum Schedule {
        case inbox
        case date(Date)
    }

    // Match JavaScript trim and whitespace splitting, including pasted byte-order marks.
    private static let whitespace = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\u{FEFF}"))
        .subtracting(CharacterSet(charactersIn: "\u{0085}\u{200B}"))
    private static let directionPattern = try? NSRegularExpression(pattern: #"\A#\p{L}[\p{L}\p{M}\p{Nd}_-]*\z"#)

    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> QuickEntry {
        let literal = QuickEntry(title: raw.trimmingCharacters(in: whitespace))
        let words = literal.title.unicodeScalars.split(whereSeparator: whitespace.contains).map { Substring($0) }
        guard words.count > 1 else { return literal }

        // Keep every occurrence of an ambiguous field in the title. Token kinds
        // have disjoint syntax, so each recognized word contributes exactly once.
        var recognized = 0
        var consumed = Set<Int>()
        func single<Value>(_ read: (Substring) -> Value?) -> Value? {
            var count = 0
            var match: (index: Int, value: Value)?
            for (index, word) in words.enumerated() {
                guard let value = read(word) else { continue }
                count += 1
                match = (index, value)
            }
            recognized += count
            guard count == 1, let match else { return nil }
            consumed.insert(match.index)
            return match.value
        }

        let duration = single(parseDuration)
        let direction = single { word -> String? in
            guard word.first == "#" else { return nil }
            let token = String(word)
            let range = NSRange(token.startIndex..., in: token)
            guard directionPattern?.firstMatch(in: token, range: range) != nil else { return nil }
            return String(word.dropFirst())
        }
        let priority = single { word -> TaskPriority? in
            switch word {
            case "!1": return .urgent
            case "!2": return .important
            case "!3": return .normal
            default: return nil
            }
        }
        let schedule = single { parseSchedule($0, now: now, timeZone: calendar.timeZone) }
        guard !consumed.isEmpty, recognized < words.count else { return literal }
        let title = words.indices.filter { !consumed.contains($0) }.map { words[$0] }.joined(separator: " ")
        var entry = QuickEntry(title: title, estimatedMinutes: duration, direction: direction, priority: priority)
        switch schedule {
        case .inbox: entry.isInbox = true
        case .date(let date): entry.dueAt = date
        case nil: break
        }
        return entry
    }

    private static func number(_ text: Substring) -> Int? {
        guard text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return Int(text)
    }

    private static func parseDuration(_ word: Substring) -> Int? {
        guard let first = word.utf8.first, (48...57).contains(first) else { return nil }
        let parts = word.lowercased().split(separator: "h", omittingEmptySubsequences: false)
        if parts.count == 1 {
            guard parts[0].last == "m", let minutes = number(parts[0].dropLast()),
                  (1...TaskItem.maximumEstimatedMinutes).contains(minutes) else { return nil }
            return minutes
        }
        guard parts.count == 2, let hours = number(parts[0]), (1...60).contains(hours) else { return nil }
        if parts[1].isEmpty { return hours * 60 }
        guard parts[1].last == "m", parts[1].count <= 3, let minutes = number(parts[1].dropLast()),
              (1...59).contains(minutes), hours * 60 + minutes <= TaskItem.maximumEstimatedMinutes else { return nil }
        return hours * 60 + minutes
    }

    private static func parseSchedule(_ word: Substring, now: Date, timeZone: TimeZone) -> Schedule? {
        guard word.first == "@" else { return nil }
        let text = word.dropFirst().lowercased()
        if text == "inbox" || text == "收件箱" { return .inbox }
        let pieces = text.split(separator: "/", omittingEmptySubsequences: false)
        guard pieces.count <= 2 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts: DateComponents
        switch pieces[0] {
        case "today", "今天":
            parts = calendar.dateComponents([.year, .month, .day], from: now)
        case "tomorrow", "明天":
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) else { return nil }
            parts = calendar.dateComponents([.year, .month, .day], from: tomorrow)
        default:
            let day = pieces[0].split(separator: "-", omittingEmptySubsequences: false)
            guard day.map(\.count) == [4, 2, 2], let year = number(day[0]),
                  let month = number(day[1]), let date = number(day[2]) else { return nil }
            // Use complete Gregorian years shared by both clients.
            guard (1583...9999).contains(year) else { return nil }
            parts = DateComponents(year: year, month: month, day: date)
        }
        parts.hour = 9
        parts.minute = 0
        if pieces.count == 2 {
            let clock = pieces[1].split(separator: ":", omittingEmptySubsequences: false)
            guard clock.map(\.count) == [2, 2], let hour = number(clock[0]),
                  let minute = number(clock[1]) else { return nil }
            parts.hour = hour
            parts.minute = minute
        }
        // Reject normalized dates and daylight-saving gaps. Backups require
        // a four-digit UTC year even when the local day is still in range.
        guard let date = calendar.date(from: parts), calendar.date(date, matchesComponents: parts) else { return nil }
        calendar.timeZone = .gmt
        guard calendar.component(.year, from: date) <= 9999 else { return nil }
        return .date(date)
    }
}

struct SlotSuggestion: Equatable, Sendable {
    let task: TaskItem
    let remainingSeconds: Int

    static func matches(
        tasks: [TaskItem], sessions: [FocusSession], activeID: UUID?, minutes: Int,
        now: Date = Date(), calendar: Calendar = .current
    ) -> [SlotSuggestion] {
        guard minutes > 0, let tomorrow = calendar.dateInterval(of: .day, for: now)?.end else { return [] }
        let limit = min(minutes, TaskItem.maximumEstimatedMinutes) * 60
        var recorded = [UUID: Int]()
        for session in sessions {
            recorded[session.taskID, default: 0] += session.durationSeconds
        }
        return tasks.compactMap { task -> SlotSuggestion? in
            guard !task.isCompleted, !task.isDeleted, task.id != activeID,
                  task.dueAt.map({ $0 < tomorrow }) ?? true else { return nil }
            let remaining = task.estimatedMinutes * 60 - recorded[task.id, default: 0]
            guard remaining > 0, remaining <= limit else { return nil }
            return SlotSuggestion(task: task, remainingSeconds: remaining)
        }.sorted { left, right in
            if left.task.priority != right.task.priority {
                return left.task.priority.sortOrder > right.task.priority.sortOrder
            }
            switch (left.task.dueAt, right.task.dueAt) {
            case let (a?, b?) where a != b: return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            default: break
            }
            if left.remainingSeconds != right.remainingSeconds { return left.remainingSeconds > right.remainingSeconds }
            return left.task.id.uuidString < right.task.id.uuidString
        }
    }
}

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
        guard TaskItem.hasTitle(title) else { return nil }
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
        guard TaskItem.hasTitle(task.title) else { return nil }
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
