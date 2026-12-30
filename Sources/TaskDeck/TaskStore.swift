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
                  task.visibleStart(on: now, calendar: calendar).map({ $0 < tomorrow }) ?? true else { return nil }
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

enum SmartScheduleError: Error {
    case unavailable, invalidSelection, stale, noMoves, cannotUndo
}

struct SmartSchedulePreview {
    fileprivate let original: TaskDatabase.ScheduleState
    fileprivate let timeZoneID: String
    let day: Date
    let placements: [SmartPlacement]
    let budget: DailyPlan
    let otherDays: [(date: Date, plan: DailyPlan)]

    var moves: [SmartPlacement] { placements.filter(\.moves) }
    var movedTasks: [TaskItem] {
        moves.map(\.projected)
    }
}

struct BatchEdit {
    enum Action {
        case reschedule(Date), direction(String), priority(TaskPriority)
    }

    let original: TaskDatabase.ScheduleState
    let changed: [TaskItem]
    let overlaps: Set<UUID>
    let afterDeadline: Set<UUID>
    let zone: String

    private static func reschedule(_ item: inout TaskItem, to day: Date, calendar: Calendar) throws {
        guard item.dueAt.map({ !calendar.isDate($0, inSameDayAs: day) }) ?? true else { return }
        let clock = item.dueAt.map { calendar.dateComponents([.hour, .minute, .second], from: $0) }
        guard let slot = Planner.slot(on: day, minute: (clock?.hour ?? 9) * 60 + (clock?.minute ?? 0),
                                      calendar: calendar) else { throw SmartScheduleError.invalidSelection }
        let date = slot.addingTimeInterval(Double(clock?.second ?? 0))
        guard Planner.canPlace(item, at: date, calendar: calendar) else { throw SmartScheduleError.invalidSelection }
        item.dueAt = date
    }

    init(state: TaskDatabase.ScheduleState, ids: Set<UUID>, action: Action, calendar: Calendar = .current) throws {
        guard !ids.isEmpty, state.active.map({ !ids.contains($0.taskID) }) ?? true else {
            throw SmartScheduleError.invalidSelection
        }
        let local = DayStamp.gregorian(calendar.timeZone)
        var updated = state.tasks
        var edits: [TaskItem] = []
        var selected = 0
        for index in updated.indices where ids.contains(updated[index].id) {
            var item = updated[index]
            guard !item.isCompleted, !item.isDeleted else { throw SmartScheduleError.invalidSelection }
            selected += 1
            switch action {
            case .reschedule(let day):
                try Self.reschedule(&item, to: day, calendar: local)
            case .direction(let value):
                let direction = value.trimmingCharacters(in: .whitespacesAndNewlines)
                guard TaskItem.hasTitle(direction) else { throw SmartScheduleError.invalidSelection }
                item.direction = direction
            case .priority(let priority):
                item.priority = priority
            }
            if item != updated[index] {
                edits.append(item)
                updated[index] = item
            }
        }
        guard selected == ids.count else { throw SmartScheduleError.stale }
        var conflicts = Set<UUID>(), late = Set<UUID>()
        if case .reschedule = action {
            for item in edits {
                guard let start = item.dueAt else { continue }
                if !Planner.conflicts(for: item, at: start, tasks: updated).isEmpty { conflicts.insert(item.id) }
                if let day = item.deadlineDay, DayStamp.string(start, calendar: local) > day { late.insert(item.id) }
            }
        }
        original = state
        changed = edits
        overlaps = conflicts
        afterDeadline = late
        zone = local.timeZone.identifier
    }
}

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [TaskItem] = []
    @Published private(set) var persistenceError: String?
    @Published private(set) var lastDeletedTask: TaskItem?
    @Published private var lastSchedule: SmartSchedulePreview?

    var canUndoSchedule: Bool { lastSchedule != nil }

    let databaseURL: URL
    private let calendar: Calendar
    private var database: TaskDatabase?
    private var loadFailed = false
    private(set) var dailyWorkspace: String?
    var dailyTop: [TaskItem] {
        DailyTopPicks(day: DayStamp.string(Date(), calendar: calendar), workspace: dailyWorkspace,
                      tasks: tasks, calendar: calendar).orderedTasks(in: tasks)
    }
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
            let state = try database.loadScheduleState()
            dailyWorkspace = state.workspace
            tasks = state.tasks
        } catch {
            loadFailed = true
            persistenceError = "任务数据库读取失败，旧 JSON 与数据库文件均已保留。"
            NSLog("TaskDeck could not initialize task database: %@", error.localizedDescription)
        }
        calendarObserver = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange),
                   NotificationCenter.default.publisher(for: DailyTopPicks.didChange))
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
            return activeTasks.filter { !$0.isCompleted && ($0.lastPlanStart ?? .distantFuture) < start }
        case .tomorrow, .nextSevenDays:
            let start = calendar.startOfDay(for: reference)
            let from = filter == .tomorrow ? calendar.date(byAdding: .day, value: 1, to: start) ?? start : start
            let end = calendar.date(byAdding: .day, value: filter == .tomorrow ? 1 : 7, to: from) ?? from
            return activeTasks.filter { task in
                !task.isCompleted && task.scheduleParts.contains { $0.startAt >= from && $0.startAt < end }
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
        subtasks: [Subtask] = [],
        deadlineDay: String? = nil,
        recurrenceInterval: Int = 1,
        recurrenceFromCompletion: Bool = false,
        reminderAt: Date? = nil
    ) -> TaskItem? {
        guard TaskItem.hasTitle(title), DayStamp.supportsPlan(dueAt), (1...99).contains(recurrenceInterval),
              DayStamp.supportsReminder(reminderAt), deadlineDay.map(DayStamp.isValid) ?? true else { return nil }
        let task = TaskItem(
            direction: direction,
            title: title,
            notes: notes,
            estimatedMinutes: estimatedMinutes,
            priority: priority,
            dueAt: dueAt,
            reminderEnabled: reminderEnabled,
            recurrence: recurrence,
            subtasks: normalizedSubtasks(subtasks),
            deadlineDay: deadlineDay,
            recurrenceInterval: recurrenceInterval,
            recurrenceFromCompletion: recurrenceFromCompletion,
            reminderAt: reminderAt
        )
        let saved = mutateTasks(reason: "task-add") { persistedTasks in
            persistedTasks.append(task)
            return true
        }
        return saved ? task : nil
    }

    @discardableResult
    func update(_ task: TaskItem, expectedPlan: String? = nil) -> TaskItem? {
        guard TaskItem.hasTitle(task.title), DayStamp.supportsPlan(task.dueAt), (1...99).contains(task.recurrenceInterval),
              DayStamp.supportsReminder(task.reminderAt), task.deadlineDay.map(DayStamp.isValid) ?? true else { return nil }
        var updated: TaskItem?
        let changed = mutateTasks(reason: "task-edit") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: {
                $0.id == task.id && !$0.isDeleted && $0.matchesCompletion(of: task)
                    && (expectedPlan == nil || $0.planToken == expectedPlan)
            }) else {
                return false
            }
            // Apply editable fields to the stored record so even a rebuilt draft
            // cannot replace its original estimate or recurrence history.
            var current = persistedTasks[index]
            current.direction = task.direction.trimmingCharacters(in: .whitespacesAndNewlines)
            current.title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
            current.notes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if task.dueAt != current.dueAt || task.estimatedMinutes != current.estimatedMinutes {
                current.plannedBlocks = []
                if task.dueAt == nil { current.scheduleLocked = false }
            }
            current.estimatedMinutes = TaskItem.normalizedEstimatedMinutes(task.estimatedMinutes)
            current.priority = task.priority
            current.dueAt = task.dueAt
            current.reminderEnabled = task.effectiveReminderAt != nil
            current.reminderAt = task.reminderEnabled ? task.reminderAt : nil
            if task.recurrence != .monthly || task.recurrenceFromCompletion { current.recurrenceAnchorDay = nil }
            current.recurrence = task.dueAt == nil ? .none : task.recurrence
            current.deadlineDay = task.deadlineDay
            current.recurrenceInterval = current.recurrence.supportsInterval ? task.recurrenceInterval : 1
            current.recurrenceFromCompletion = current.recurrence != .none && task.recurrenceFromCompletion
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
            guard let result = try TaskDeckShared.markComplete(
                id: task.id, in: &persistedTasks, now: now, calendar: calendar, expectedPlan: task.planToken
            ) else { return false }
            generatedTask = result.nextTask
            return true
        }
        return saved ? generatedTask : nil
    }

    @discardableResult
    func reschedule(_ task: TaskItem, to date: Date?) -> TaskItem? {
        guard DayStamp.supportsPlan(date) else { return nil }
        var updatedTask: TaskItem?
        let saved = mutateTasks(reason: "task-reschedule") { persistedTasks in
            guard let index = persistedTasks.firstIndex(where: { $0.id == task.id && !$0.isDeleted }) else {
                return false
            }
            guard !persistedTasks[index].isCompleted, persistedTasks[index].planToken == task.planToken else { return false }
            guard !persistedTasks[index].scheduleLocked, persistedTasks[index].plannedBlocks.isEmpty else { return false }
            persistedTasks[index].dueAt = date
            if date == nil {
                if persistedTasks[index].reminderAt == nil { persistedTasks[index].reminderEnabled = false }
                persistedTasks[index].recurrence = .none
                persistedTasks[index].recurrenceInterval = 1
                persistedTasks[index].recurrenceFromCompletion = false
            }
            updatedTask = persistedTasks[index]
            return true
        }
        return saved ? updatedTask : nil
    }

    @discardableResult
    func moveBlock(_ task: TaskItem, to start: Date, accepting conflicts: [TaskItem] = []) -> TaskItem? {
        guard Planner.canPlace(task, at: start, calendar: calendar) else { return nil }
        var approved: [UUID: TaskItem] = [:]
        for conflict in conflicts {
            guard approved.updateValue(conflict, forKey: conflict.id) == nil else { return nil }
        }
        var moved: TaskItem?
        let saved = mutateTasks(reason: "planner-move") { tasks in
            guard let index = tasks.firstIndex(where: { $0.id == task.id }),
                  Self.matchesBlock(tasks[index], task) else { return false }
            // The confirmation may be older than another window's edits.
            let actual = Planner.conflicts(for: tasks[index], at: start, tasks: tasks)
            guard actual.count == approved.count else { return false }
            for other in actual {
                guard let expected = approved[other.id], Self.matchesBlock(other, expected) else { return false }
            }
            tasks[index].dueAt = start
            moved = tasks[index]
            return true
        }
        return saved ? moved : nil
    }

    func toggleScheduleLock(_ task: TaskItem) throws {
        try changeSchedule(reason: "schedule-lock") { current in
            guard let original = current.tasks.first(where: { $0.id == task.id }),
                  Self.matchesBlock(original, task), !original.isCompleted, !original.isDeleted,
                  current.active?.taskID != original.id, original.dueAt != nil else { throw SmartScheduleError.stale }
            var copy = original
            copy.scheduleLocked.toggle()
            return [copy]
        }
    }

    func previewSchedule(ids: Set<UUID>, day: Date, startMinute: Int, endMinute: Int,
                         budgetMinutes: Int, now: Date = Date(),
                         options: ScheduleOptions = ScheduleOptions()) throws -> SmartSchedulePreview {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        let state = try database.loadScheduleState()
        let local = DayStamp.gregorian(calendar.timeZone)
        guard !ids.isEmpty, options.valid, state.active.map({ !ids.contains($0.taskID) }) ?? true,
              SmartSchedule.validHours(start: startMinute, end: endMinute) else {
            throw SmartScheduleError.invalidSelection
        }
        let placements = SmartSchedule.preview(tasks: state.tasks, ids: ids, day: day,
                                                startMinute: startMinute, endMinute: endMinute,
                                                now: now, calendar: local, options: options, sessions: state.sessions)
        guard placements.count == ids.count else { throw SmartScheduleError.invalidSelection }
        let changes = Dictionary(uniqueKeysWithValues: placements.filter(\.moves).map { ($0.id, $0.projected) })
        let projected = state.tasks.map { changes[$0.id] ?? $0 }
        let budget = DailyPlan(tasks: projected, on: day, calendar: local, budgetMinutes: budgetMinutes)
        let start = local.startOfDay(for: day)
        let days = Set(changes.values.flatMap { task in
            task.scheduleParts.map { local.startOfDay(for: $0.startAt) }
        }).subtracting([start]).sorted()
        let otherDays = days.map { ($0, DailyPlan(tasks: projected, on: $0, calendar: local, budgetMinutes: budgetMinutes)) }
        return SmartSchedulePreview(original: state, timeZoneID: local.timeZone.identifier, day: day,
                                    placements: placements, budget: budget, otherDays: otherDays)
    }

    func batchState() throws -> TaskDatabase.ScheduleState {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        return try database.loadScheduleState()
    }

    func applyBatch(_ edit: BatchEdit) throws {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        guard !edit.changed.isEmpty, calendar.timeZone.identifier == edit.zone else { throw SmartScheduleError.stale }
        do {
            tasks = try database.applyBatch(expected: edit.original, replacements: edit.changed)
        } catch {
            refreshFromDisk()
            throw error
        }
        persistenceError = nil
        lastSchedule = nil
        #if !TASKDECK_LOCAL_WIDGET
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        #endif
        TaskDeckShared.notifyDataChanged()
    }

    func applySchedule(_ preview: SmartSchedulePreview, now: Date = Date()) throws {
        let moved = preview.movedTasks
        guard !moved.isEmpty else { throw SmartScheduleError.noMoves }
        try changeSchedule(reason: "smart-schedule") { current in
            guard current == preview.original, calendar.timeZone.identifier == preview.timeZoneID,
                  moved.allSatisfy({ ($0.dueAt ?? .distantPast) >= now }) else {
                throw SmartScheduleError.stale
            }
            return moved
        }
        lastSchedule = preview
    }

    func undoSchedule() throws {
        guard let preview = lastSchedule else { throw SmartScheduleError.cannotUndo }
        let originals = Dictionary(uniqueKeysWithValues: preview.moves.map { ($0.id, $0.task) })
        try changeSchedule(reason: "undo-smart-schedule") { current in
            guard current.workspace == preview.original.workspace else {
                lastSchedule = nil
                throw SmartScheduleError.cannotUndo
            }
            let byID = Dictionary(uniqueKeysWithValues: current.tasks.map { ($0.id, $0) })
            for expected in preview.movedTasks {
                guard current.active?.taskID != expected.id, let task = byID[expected.id],
                      Self.matchesBlock(task, expected) else { throw SmartScheduleError.cannotUndo }
            }
            // Restore the whole batch virtually before checking its old slots.
            // Pre-existing overlaps are allowed, newly occupied slots are not.
            let restored = current.tasks.map { originals[$0.id] ?? $0 }
            for task in originals.values {
                guard let start = task.dueAt else { continue }
                let prior = Planner.conflicts(for: task, at: start, tasks: preview.original.tasks)
                for other in Planner.conflicts(for: task, at: start, tasks: restored) {
                    guard prior.contains(where: { $0.id == other.id && $0.dueAt == other.dueAt
                        && $0.estimatedMinutes == other.estimatedMinutes && $0.plannedBlocks == other.plannedBlocks }) else {
                        throw SmartScheduleError.cannotUndo
                    }
                }
            }
            return Array(originals.values)
        }
        lastSchedule = nil
    }

    private func changeSchedule(reason: String, changes: (TaskDatabase.ScheduleState) throws -> [TaskItem]) throws {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        do {
            tasks = try database.updateSchedule(reason: reason, changes: changes)
        } catch {
            refreshFromDisk()
            throw error
        }
        persistenceError = nil
        #if !TASKDECK_LOCAL_WIDGET
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        #endif
        TaskDeckShared.notifyDataChanged()
    }

    nonisolated static func matchesBlock(_ current: TaskItem, _ expected: TaskItem) -> Bool {
        if current == expected { return true }
        // The SQLite epoch can lose a fraction of a microsecond when a newly
        // added task is reloaded. Compare dates at their stored precision.
        func same(_ lhs: Date?, _ rhs: Date?) -> Bool {
            lhs?.timeIntervalSince1970 == rhs?.timeIntervalSince1970
        }
        guard current.id == expected.id, current.direction == expected.direction, current.title == expected.title,
              current.notes == expected.notes, current.priority == expected.priority,
              current.estimatedMinutes == expected.estimatedMinutes,
              current.originalEstimatedMinutes == expected.originalEstimatedMinutes,
              current.recurrenceAnchorDay == expected.recurrenceAnchorDay,
              current.plannedBlocks == expected.plannedBlocks, current.scheduleLocked == expected.scheduleLocked,
              current.recurrence == expected.recurrence, current.recurrenceInterval == expected.recurrenceInterval,
              current.recurrenceFromCompletion == expected.recurrenceFromCompletion,
              current.deadlineDay == expected.deadlineDay, current.reminderEnabled == expected.reminderEnabled,
              current.generatedNextTaskID == expected.generatedNextTaskID,
              same(current.createdAt, expected.createdAt), same(current.completedAt, expected.completedAt),
              same(current.deletedAt, expected.deletedAt), same(current.dueAt, expected.dueAt),
              same(current.reminderAt, expected.reminderAt), current.subtasks.count == expected.subtasks.count
        else { return false }
        return zip(current.subtasks, expected.subtasks).allSatisfy { lhs, rhs in
            lhs.id == rhs.id && lhs.title == rhs.title && lhs.position == rhs.position
                && same(lhs.createdAt, rhs.createdAt) && same(lhs.completedAt, rhs.completedAt)
        }
    }

    @discardableResult
    func skipOccurrence(_ task: TaskItem, now: Date = Date()) -> TaskItem? {
        guard !task.isDeleted, !task.isCompleted, task.generatedNextTaskID == nil,
              task.recurrence != .none, let expected = task.dueAt else { return nil }
        var updated: TaskItem?
        let saved = mutateTasks(reason: "task-skip", unlessFocusing: task.id) { tasks in
            guard let index = tasks.firstIndex(where: { $0.id == task.id }) else { return false }
            let current = tasks[index]
            guard !current.isDeleted, !current.isCompleted, current.generatedNextTaskID == nil,
                  let scheduled = current.dueAt, abs(scheduled.timeIntervalSince(expected)) < 0.000_001,
                  current.title == task.title, current.direction == task.direction,
                  current.reminderEnabled == task.reminderEnabled,
                  current.reminderAt?.timeIntervalSince1970 == task.reminderAt?.timeIntervalSince1970,
                  current.priority == task.priority,
                  current.estimatedMinutes == task.estimatedMinutes,
                  current.recurrenceAnchorDay == task.recurrenceAnchorDay,
                  current.plannedBlocks == task.plannedBlocks, current.scheduleLocked == task.scheduleLocked,
                  current.recurrence == task.recurrence, current.recurrenceInterval == task.recurrenceInterval,
                  current.recurrenceFromCompletion == task.recurrenceFromCompletion,
                  current.deadlineDay == task.deadlineDay,
                  let next = current.nextOccurrence(after: now, calendar: calendar, skipping: true) else { return false }
            tasks[index].dueAt = next.dueAt
            tasks[index].recurrenceAnchorDay = current.monthlyAnchor(calendar)
            tasks[index].plannedBlocks = []
            tasks[index].scheduleLocked = false
            tasks[index].deadlineDay = next.deadlineDay
            tasks[index].reminderAt = next.reminderAt
            updated = tasks[index]
            return true
        }
        return saved ? updated : nil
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
            let state = try database.loadScheduleState()
            dailyWorkspace = state.workspace
            tasks = state.tasks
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
            activeFocus: focusStore.active, focusGoalSeconds: focusStore.portableGoalSeconds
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
        guard try database.loadActiveFocus() == nil else { throw TaskDeckImportError.destinationTimer }
        try database.restoreBackup(at: backup.url)
        focusStore.clearRecordUndo()
        lastSchedule = nil
        lastDeletedTask = nil
        refreshFromDisk()
        focusStore.refreshFromDatabase()
        #if !TASKDECK_LOCAL_WIDGET
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        #endif
    }

    func previewImport(_ data: Data) throws -> TaskDeckImportPreview {
        guard let database else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Database is unavailable")
        }
        return try database.previewImport(data)
    }

    func importArchive(_ data: Data, focusStore: FocusStore) throws {
        try importArchive(previewImport(data), focusStore: focusStore)
    }

    func importArchive(_ preview: TaskDeckImportPreview, focusStore: FocusStore) throws {
        guard let database else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Database is unavailable")
        }
        try database.applyImport(preview)
        focusStore.clearRecordUndo()
        lastSchedule = nil
        lastDeletedTask = nil
        refreshFromDisk()
        focusStore.refreshFromDatabase()
        focusStore.restoreImportedGoal(preview.focusGoalSeconds, matching: preview.after.active)
        #if !TASKDECK_LOCAL_WIDGET
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        #endif
    }

    @discardableResult
    private func mutateTasks(
        reason: String,
        finishingFocus: (taskID: UUID, at: Date)? = nil,
        unlessFocusing: UUID? = nil,
        _ mutation: (inout [TaskItem]) throws -> Bool
    ) -> Bool {
        guard !loadFailed, let database else { return false }
        do {
            var latestTasks = tasks
            let changed = try database.mutateTasks(
                reason: reason, finishingFocus: finishingFocus, unlessFocusing: unlessFocusing
            ) { persistedTasks in
                let changed = try mutation(&persistedTasks)
                latestTasks = persistedTasks
                return changed
            }
            tasks = latestTasks
            persistenceError = nil
            if changed {
                #if !TASKDECK_LOCAL_WIDGET
                WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
                #endif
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
            guard let dueAt = task.lastPlanStart else { return false }
            return !task.isCompleted && dueAt < reference
        case .today:
            return task.plannedMinutes(on: reference, calendar: calendar) > 0
        case .upcoming:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: reference)) ?? reference
            return !task.isCompleted && task.scheduleParts.contains { $0.startAt >= tomorrow }
        case .unscheduled:
            return task.dueAt == nil
        case .hasDeadline:
            return task.deadlineDay != nil
        case .deadlineToday:
            return task.deadlineDay == DayStamp.string(reference, calendar: calendar)
        case .pastDeadline:
            guard let day = task.deadlineDay, !task.isCompleted else { return false }
            return day < DayStamp.string(reference, calendar: calendar)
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

/// A saved view stores a query and filters, never a snapshot of matching tasks.
struct SavedTaskView: Identifiable, Codable, Equatable {
    static let key = "TaskDeck.savedViews.v1"
    let id: UUID
    let name: String
    let list: TaskFilter
    let direction: String?
    let query: String
    let priority: TaskPriorityFilter
    let date: TaskDateFilter

    init(name: String, list: TaskFilter, direction: String?, query: String,
         priority: TaskPriorityFilter, date: TaskDateFilter) {
        self.id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.list = list
        self.direction = direction
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.priority = priority
        self.date = date
    }

    static func read(_ data: Data) -> [SavedTaskView]? {
        guard let views = try? JSONDecoder().decode([SavedTaskView].self, from: data),
              Set(views.map(\.id)).count == views.count,
              views.allSatisfy({ TaskItem.hasTitle($0.name) }) else { return nil }
        return views
    }

    func canSave(in views: [SavedTaskView]) -> Bool {
        TaskItem.hasTitle(name) && name.count <= 48 &&
            !views.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }
}
