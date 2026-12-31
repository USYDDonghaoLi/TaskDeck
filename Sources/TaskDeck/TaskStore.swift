import Combine
import Foundation
import WidgetKit

struct QuickEntry: Equatable, Sendable {
    let title: String
    var estimatedMinutes: Int?
    var direction: String?
    var priority: TaskPriority?
    var dueAt: Date?
    var availableAt: Date?
    var isInbox = false
    var deadlineDay: String?
    var recurrence: TaskRecurrence = .none
    var reminderAt: Date?

    var hasTokens: Bool {
        estimatedMinutes != nil || direction != nil || priority != nil || dueAt != nil || availableAt != nil || isInbox
    }

    enum TimeChoice: Hashable { case detected, plan, earliest, clear, noReminder, noDeadline }
    var hasTime: Bool { dueAt != nil || availableAt != nil || deadlineDay != nil }
    var canSwitchTime: Bool { recurrence == .none && reminderAt == nil && deadlineDay == nil && hasTime }

    func correctingTime(_ choice: TimeChoice) -> Self {
        var result = self
        switch choice {
        case .detected: break
        case .plan, .earliest:
            guard canSwitchTime else { return self }
            let stamp = dueAt ?? availableAt
            result.dueAt = choice == .plan ? stamp : nil
            result.availableAt = choice == .earliest ? stamp : nil
            result.isInbox = choice == .earliest
        case .clear:
            result.dueAt = nil
            result.availableAt = nil
            result.deadlineDay = nil
            result.recurrence = .none
            result.reminderAt = nil
            result.isInbox = true
        case .noReminder: result.reminderAt = nil
        case .noDeadline: result.deadlineDay = nil
        }
        return result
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

    private static func parseTokens(_ raw: String, now: Date, calendar: Calendar) -> QuickEntry {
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
        now: Date = Date(), calendar: Calendar = .current, workspace: [TaskItem]? = nil
    ) -> [SlotSuggestion] {
        guard minutes > 0, let tomorrow = calendar.dateInterval(of: .day, for: now)?.end else { return [] }
        let limit = min(minutes, TaskItem.maximumEstimatedMinutes) * 60
        var recorded = [UUID: Int]()
        for session in sessions {
            recorded[session.taskID, default: 0] += session.durationSeconds
        }
        return tasks.compactMap { task -> SlotSuggestion? in
            guard task.id != activeID, task.readyForFocus(in: workspace ?? tasks, at: now),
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
    fileprivate let guardedRange: DateInterval?
    fileprivate let busy: [DateInterval]
    fileprivate let focusUntil: Date?
    let budget: DailyPlan
    let otherDays: [(date: Date, plan: DailyPlan)]

    var moves: [SmartPlacement] { placements.filter(\.moves) }
    var movedTasks: [TaskItem] {
        moves.map(\.projected)
    }
}

struct BatchEdit {
    enum Action {
        case reschedule(Date), direction(String), priority(TaskPriority), remaining(Int)
    }

    let original: TaskDatabase.ScheduleState
    let changed: [TaskItem]
    let overlaps: Set<UUID>
    let reviews: [UUID: Planner.RepeatReview]
    let focusUntil: Date?
    let repeatHits: [UUID: [RepeatReservation]]
    let repeatAlternatives: [UUID: Date]
    let afterDeadline: Set<UUID>
    let zone: String
    let calendarBounds: DateInterval?

    func calendarOverlaps(in busy: [DateInterval]) -> Set<UUID> {
        guard calendarBounds != nil, !busy.isEmpty else { return [] }
        return Set(changed.compactMap { item in
            guard let part = item.scheduleParts.first,
                  busy.contains(where: { $0.start < part.end && part.startAt < $0.end }) else { return nil }
            return item.id
        })
    }

    private static func reschedule(_ item: inout TaskItem, to day: Date, calendar: Calendar) throws {
        guard item.dueAt.map({ !calendar.isDate($0, inSameDayAs: day) }) ?? true else { return }
        let clock = item.dueAt.map { calendar.dateComponents([.hour, .minute, .second], from: $0) }
        guard let slot = Planner.slot(on: day, minute: (clock?.hour ?? 9) * 60 + (clock?.minute ?? 0),
                                      calendar: calendar) else { throw SmartScheduleError.invalidSelection }
        let date = slot.addingTimeInterval(Double(clock?.second ?? 0))
        guard Planner.canPlace(item, at: date, calendar: calendar) else { throw SmartScheduleError.invalidSelection }
        item.moveOccurrence(to: date)
    }

    init(state: TaskDatabase.ScheduleState, ids: Set<UUID>, action: Action, calendar: Calendar = .current, now: Date = Date(), busy: [DateInterval] = [], focusUntil: Date? = nil) throws {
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
            case .remaining(let minutes):
                guard ids.count == 1 else { throw SmartScheduleError.invalidSelection }
                item = try item.revisingRemainingMinutes(minutes, sessions: state.sessions)
            }
            if item != updated[index] {
                edits.append(item)
                updated[index] = item
            }
        }
        guard selected == ids.count else { throw SmartScheduleError.stale }
        var conflicts = Set<UUID>(), late = Set<UUID>()
        var reviews = [UUID: Planner.RepeatReview]()
        self.focusUntil = focusUntil
        var hits = [UUID: [RepeatReservation]]()
        var alternatives = [UUID: Date]()
        if case .reschedule = action {
            // Only single-block moves are allowed, and all move to the selected day.
            let parts = edits.compactMap { $0.scheduleParts.first }
            if let start = parts.map(\.startAt).min(), let end = parts.map(\.end).max() {
                let dayEnd = local.dateInterval(of: .day, for: start)?.end ?? end
                calendarBounds = DateInterval(start: start, end: max(end, dayEnd))
            } else { calendarBounds = nil }
            for item in edits {
                guard let start = item.dueAt else { continue }
                if !Planner.conflicts(for: item, at: start, tasks: updated).isEmpty { conflicts.insert(item.id) }
                let review = Planner.repeatReview(for: item, at: start, tasks: updated, busy: busy, now: now, calendar: local,
                                                  activeID: state.active?.runningSince == nil ? nil : state.active?.taskID, focusUntil: focusUntil)
                reviews[item.id] = review
                if !review.hits.isEmpty { hits[item.id] = review.hits }
                alternatives[item.id] = review.alternative
                if item.runsPastDeadline(startingAt: start, calendar: local) { late.insert(item.id) }
            }
        } else { calendarBounds = nil }
        original = state
        changed = edits
        overlaps = conflicts
        self.reviews = reviews
        repeatHits = hits
        repeatAlternatives = alternatives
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
    @Published private var captureReceipt: (tasks: [TaskItem], workspace: String?)?
    var undoCaptureCount: Int { captureReceipt?.tasks.count ?? 0 }

    var canUndoSchedule: Bool { lastSchedule != nil }
    var scheduleUndoRange: DateInterval? { lastSchedule?.guardedRange }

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

    var focusCandidates: [TaskItem] {
        let now = Date()
        return pendingTasks.filter { $0.readyForFocus(in: tasks, at: now) }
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
        limitToList: Bool = false,
        priorityFilter: TaskPriorityFilter = .all,
        dateFilter: TaskDateFilter = .all,
        reference: Date = Date()
    ) -> [TaskItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let globalSearch = !query.isEmpty && !limitToList
        let base = globalSearch ? activeTasks : items(in: filter, reference: reference)
        return base
            .filter { globalSearch || direction == nil || $0.normalizedDirection == direction }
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
        reminderAt: Date? = nil,
        availableAt: Date? = nil
    ) -> TaskItem? {
        guard TaskItem.hasTitle(title), DayStamp.supportsPlan(dueAt), (1...99).contains(recurrenceInterval),
              DayStamp.supportsReminder(availableAt), DayStamp.supportsReminder(reminderAt), deadlineDay.map(DayStamp.isValid) ?? true else { return nil }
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
            reminderAt: reminderAt,
            availableAt: availableAt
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
              DayStamp.supportsReminder(task.availableAt), DayStamp.supportsReminder(task.reminderAt), task.deadlineDay.map(DayStamp.isValid) ?? true else { return nil }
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
            guard current.project == task.project, current.project == nil || task.recurrence == .none else { return false }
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
            current.recurrenceOriginAt = task.recurrenceOriginAt
            current.seriesTiming = task.seriesTiming
            current.recurrenceAnchorDay = task.recurrenceAnchorDay
            current.reminderEnabled = task.effectiveReminderAt != nil
            current.reminderAt = task.reminderEnabled ? task.reminderAt : nil
            if task.recurrence != .monthly || task.recurrenceFromCompletion { current.recurrenceAnchorDay = nil }
            current.recurrence = task.dueAt == nil ? .none : task.recurrence
            current.deadlineDay = task.deadlineDay
            current.availableAt = task.availableAt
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
            persistedTasks[index].moveOccurrence(to: date)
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
    func moveBlock(_ task: TaskItem, to start: Date, accepting conflicts: [TaskItem] = [],
                   repeats: [RepeatReservation] = [], now: Date = Date(), onlyThis: Bool = true) -> TaskItem? {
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
            let forecast = Planner.repeatReview(for: task, at: start, tasks: tasks, now: now, calendar: calendar)
            guard actual.count == approved.count, forecast.firm == repeats else { return false }
            for other in actual {
                guard let expected = approved[other.id], Self.matchesBlock(other, expected) else { return false }
            }
            tasks[index].moveOccurrence(to: start, onlyThis: onlyThis, calendar: calendar)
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
        var range: DateInterval?
        if options.protectDeadlines || placements.contains(where: { !$0.affectedParts.isEmpty || ($0.moves && $0.task.project != nil) }) {
            guard let end = local.date(byAdding: .day, value: options.days, to: start) else { throw SmartScheduleError.stale }
            range = DateInterval(start: start.addingTimeInterval(-Double(options.workHours.buffer) * 60), end: end)
        }
        return SmartSchedulePreview(original: state, timeZoneID: local.timeZone.identifier, day: day,
                                    placements: placements, guardedRange: range, busy: options.busy, focusUntil: options.focusUntil,
                                    budget: budget, otherDays: otherDays)
    }

    func batchState() throws -> TaskDatabase.ScheduleState {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        return try database.loadScheduleState()
    }

    func applyBatch(_ edit: BatchEdit, focusUntil: Date? = nil) throws {
        guard edit.calendarBounds == nil || edit.focusUntil == focusUntil else { throw SmartScheduleError.stale }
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

    func applySchedule(_ preview: SmartSchedulePreview, now: Date = Date(), currentBusy: [DateInterval] = [],
                       focusUntil: Date? = nil) throws {
        guard preview.focusUntil == focusUntil else { throw SmartScheduleError.stale }
        let moved = preview.movedTasks
        if preview.guardedRange != nil {
            guard currentBusy == preview.busy, preview.moves.allSatisfy({ $0.changesAreFuture(at: now) })
                else { throw SmartScheduleError.stale }
        }
        guard !moved.isEmpty else { throw SmartScheduleError.noMoves }
        try changeSchedule(reason: "smart-schedule") { current in
            guard current == preview.original, calendar.timeZone.identifier == preview.timeZoneID,
                  preview.moves.allSatisfy({ row in
                      guard !row.affectedParts.isEmpty || (row.start ?? .distantPast) >= now else { return false }
                      // Keep past blocks intact. Only newly placed parts need to satisfy the earliest start.
                      let added = Set(row.projected.scheduleParts).subtracting(row.task.scheduleParts)
                      return added.allSatisfy { $0.startAt >= now && !row.task.isWaiting(at: $0.startAt) }
                  }) else {
                throw SmartScheduleError.stale
            }
            let replacements = Dictionary(uniqueKeysWithValues: moved.map { ($0.id, $0) })
            let proposed = current.tasks.map { replacements[$0.id] ?? $0 }
            for task in moved where task.project != nil {
                let limits = SmartSchedule.dependencies(task, proposed, moving: [], now: now) { $0.scheduleParts }
                guard let first = task.scheduleParts.first, let last = task.scheduleParts.last,
                      first.startAt >= limits.earliest, last.end <= limits.latest else { throw SmartScheduleError.stale }
            }
            return moved
        }
        lastSchedule = preview
    }

    func undoSchedule(now: Date = Date(), currentBusy: [DateInterval] = [], focusUntil: Date? = nil) throws {
        guard let preview = lastSchedule, preview.focusUntil == focusUntil else { throw SmartScheduleError.cannotUndo }
        if preview.guardedRange != nil {
            guard currentBusy == preview.busy, preview.timeZoneID == calendar.timeZone.identifier,
                  preview.moves.allSatisfy({ $0.changesAreFuture(at: now) }) else { throw SmartScheduleError.cannotUndo }
        }
        let originals = Dictionary(uniqueKeysWithValues: preview.moves.map { ($0.id, $0.task) })
        try changeSchedule(reason: "undo-smart-schedule") { current in
            guard current.workspace == preview.original.workspace else {
                lastSchedule = nil
                throw SmartScheduleError.cannotUndo
            }
            if preview.guardedRange != nil {
                // Any new booking, recurrence edit or focus session can affect a restoration.
                let expected = Dictionary(uniqueKeysWithValues: preview.movedTasks.map { ($0.id, $0) })
                let original = Dictionary(uniqueKeysWithValues: preview.original.tasks.map { ($0.id, $0) })
                guard current.tasks.count == original.count, current.sessions == preview.original.sessions,
                      current.active == preview.original.active,
                      current.tasks.allSatisfy({ task in
                          guard let prior = expected[task.id] ?? original[task.id] else { return false }
                          return Self.matchesBlock(task, prior)
                      }) else { throw SmartScheduleError.cannotUndo }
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
              current.project == expected.project, current.seriesTiming == expected.seriesTiming, current.recurrenceAnchorDay == expected.recurrenceAnchorDay,
              same(current.recurrenceOriginAt, expected.recurrenceOriginAt), same(current.availableAt, expected.availableAt),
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
                  current.seriesTiming == task.seriesTiming, current.recurrenceAnchorDay == task.recurrenceAnchorDay,
                  current.recurrenceOriginAt?.timeIntervalSince1970 == task.recurrenceOriginAt?.timeIntervalSince1970,
                  current.availableAt?.timeIntervalSince1970 == task.availableAt?.timeIntervalSince1970,
                  current.plannedBlocks == task.plannedBlocks, current.scheduleLocked == task.scheduleLocked,
                  current.recurrence == task.recurrence, current.recurrenceInterval == task.recurrenceInterval,
                  current.recurrenceFromCompletion == task.recurrenceFromCompletion,
                  current.deadlineDay == task.deadlineDay,
                  let next = current.nextOccurrence(after: now, calendar: calendar, skipping: true) else { return false }
            tasks[index].dueAt = next.dueAt
            tasks[index].recurrenceOriginAt = nil
            tasks[index].recurrenceAnchorDay = current.monthlyAnchor(calendar)
            tasks[index].plannedBlocks = []
            tasks[index].scheduleLocked = false
            tasks[index].deadlineDay = next.deadlineDay
            tasks[index].reminderEnabled = current.seriesTiming?.reminderEnabled ?? current.reminderEnabled
            tasks[index].seriesTiming = nil
            tasks[index].reminderAt = next.reminderAt
            tasks[index].availableAt = next.availableAt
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

    func exportArchive(focusStore: FocusStore, includeCurrentBlock: Bool = false) throws -> Data {
        try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: tasks,
            focusSessions: focusStore.sessions,
            activeFocus: focusStore.active, focusGoalSeconds: focusStore.portableGoalSeconds,
            focusBlock: includeCurrentBlock ? focusStore.transferableBlock(tasks: tasks) : nil
        ))
    }

    // A handoff must carry the same session ID that was persisted on the source.
    // Read back a single database snapshot before encoding. A failed file write
    // leaves the saved timer paused so a retry cannot allocate another interval.
    func exportHandoff(focusStore: FocusStore, expected: ActiveFocus,
                       block: FocusBlockTransfer?, now: Date = Date()) throws -> Data {
        guard let database, focusStore.databaseURL == databaseURL, focusStore.active == expected,
              focusStore.transferableBlock(tasks: tasks) == block,
              expected.isPaused || focusStore.savePause(now: now) else { throw TaskDeckImportError.stalePreview }
        let saved = try database.loadScheduleState()
        guard let timer = saved.active, timer.isPaused, timer == focusStore.active,
              expected.taskID == timer.taskID, expected.initiatedAt == timer.initiatedAt,
              focusStore.transferableBlock(tasks: saved.tasks) == block else { throw TaskDeckImportError.stalePreview }
        return try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: saved.tasks, focusSessions: saved.sessions, activeFocus: timer,
            focusGoalSeconds: focusStore.portableGoalSeconds, focusBlock: block
        ))
    }

    func listBackups() throws -> [DatabaseBackupInfo] {
        guard let database else {
            throw TaskDatabaseError(operation: "List backups", message: "Database is unavailable")
        }
        return try database.listBackups()
    }

    func restoreBackup(_ backup: DatabaseBackupInfo, focusStore: FocusStore, choice: SnapshotChoice = .pause) throws {
        guard backup.isValid, let database else {
            throw TaskDatabaseError(operation: "Restore backup", message: "The backup is unavailable or invalid")
        }
        guard try database.loadActiveFocus() == nil else { throw TaskDeckImportError.destinationTimer }
        try database.restoreBackup(at: backup.url, reviewed: backup, choice: choice)
        focusStore.clearRecordUndo()
        lastSchedule = nil
        captureReceipt = nil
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

    func importArchive(_ input: TaskDeckImportPreview, focusStore: FocusStore) throws {
        let preview = try input.resolvingTimer(.pause)
        guard let database else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Database is unavailable")
        }
        try database.applyImport(preview)
        if preview.isMerge && preview.before == preview.after { return }
        focusStore.clearRecordUndo()
        lastSchedule = nil
        captureReceipt = nil
        lastDeletedTask = nil
        refreshFromDisk()
        focusStore.refreshFromDatabase()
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
        case .waiting:
            return task.isWaiting(at: reference)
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
    // A missing scope in legacy preferences means global search.
    let limitToList: Bool?

    init(name: String, list: TaskFilter, direction: String?, query: String,
         priority: TaskPriorityFilter, date: TaskDateFilter, limitToList: Bool = false) {
        self.id = UUID()
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.list = list
        self.direction = direction
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.priority = priority
        self.date = date
        self.limitToList = limitToList ? true : nil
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

// These phrases intentionally use the same local date validation and
// ambiguity rules as the Web parser. The raw draft remains editable.
extension QuickEntry {
    private static let reminderPattern = try? NSRegularExpression(pattern: #"(?:^|\s)(?:提前\s*([0-9]{1,4})\s*(分钟|小时)\s*提醒|remind(?: me)?\s+([0-9]{1,4})\s*(minutes?|mins?|hours?|hrs?)\s+before)(?=\s|$)"#, options: .caseInsensitive)
    private static let chineseDay = try? NSRegularExpression(pattern: #"(?:^|\s)(今天|明天|后天|(?:本|这|下|每)周[一二三四五六日天]|每天|每个?工作日)(之前|前|截止)?(?:\s*(早上|上午|下午|晚上|中午|凌晨)?\s*([0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})(?:点(半|(?:[0-9]{1,2}|[零〇一二两三四五六七八九十]{1,3})分)?|[:：]([0-9]{2})))?(之后才能开始|之后可以开始|之后可开始|后才能开始|后可以开始|后才可开始|后可开始|起可开始|才能开始|才可开始|之后|以后|后(?!天))?"#, options: .caseInsensitive)
    private static let englishDay = try? NSRegularExpression(pattern: #"(?:^|\s)(?:(by|before|due(?: on)?|deadline(?: on)?|available(?:\s+(?:from|after))?|not before|earliest start)\s+)?(today|tomorrow|day after tomorrow|every day|every weekday|(?:every|this|next) (?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))(?:\s+(?:at\s+)?([0-9]{1,2})(?::([0-9]{2}))?\s*(am|pm)|\s+(?:at\s+)?([0-9]{1,2}):([0-9]{2}))?(?=\s|$)"#, options: .caseInsensitive)
    private static let invalidTail = try? NSRegularExpression(pattern: #"^(?:之前|截止|前|后|早上|上午|下午|晚上|中午|凌晨|今天|明天|后天|(?:本|这|下|每)周|[、，,至和-](?:周|[一二三四五六日天])|[0-9]+[:：点]|[零〇一二两三四五六七八九十]+点|[:：]|(?:或|和|至|到|[-~])(?:今天|明天|后天|上午|下午|中午|晚上|凌晨|[0-9零一二两三四五六七八九十])|(?:at|or|and|to|after|before|until|by|from)\s+(?:at\s+)?[0-9]|[0-9]+\s*(?:am|pm)\b|(?:and|or|to)\s+(?:monday|tuesday|wednesday|thursday|friday|saturday|sunday))"#, options: .caseInsensitive)
    private static let estimatePattern = try? NSRegularExpression(pattern: #"(?:^|\s)(?:预计|用时|for\s+)?([0-9]{1,4})\s*(分钟|小时|hours?|hrs?|minutes?|mins?)(?=\s|$)"#, options: .caseInsensitive)
    private static let priorityPattern = try? NSRegularExpression(pattern: #"(?:^|\s)(高优先级|紧急|普通优先级|high priority|urgent|normal priority)(?=\s|$)"#, options: .caseInsensitive)

    private struct Phrase {
        let parts: [String?]
        let tail: String
        subscript(index: Int) -> String? { parts[index]?.lowercased() }
    }

    private static func quickNumber(_ raw: String) -> Int {
        if let value = Int(raw) { return value }
        let input = raw.replacingOccurrences(of: "两", with: "二").replacingOccurrences(of: "〇", with: "零")
        let digits = Array("零一二三四五六七八九")
        func digit(_ text: Substring) -> Int? {
            guard text.count == 1, let first = text.first else { return nil }
            return digits.firstIndex(of: first)
        }
        if let value = digit(input[...]) { return value }
        if input.first == "零", let value = digit(input.dropFirst()), value > 0 { return value }
        let parts = input.split(separator: "十", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return -1 }
        let tens = parts[0].isEmpty ? 1 : digit(parts[0]) ?? -1
        let units = parts[1].isEmpty ? 0 : digit(parts[1]) ?? -1
        guard tens > 0, units > 0 || parts[1].isEmpty else { return -1 }
        return tens * 10 + units
    }

    private static func applyDay(_ day: Phrase, chinese: Bool, now: Date, calendar: Calendar, entry: inout QuickEntry) -> Bool {
        let phrase = (chinese ? day[1] : day[2]) ?? ""
        let earliest = chinese ? day[7] != nil : day[1]?.hasPrefix("available") == true || day[1] == "not before" || day[1] == "earliest start"
        let deadline = chinese ? day[2] != nil : day[1] != nil && !earliest
        let period = chinese ? day[3] : day[5]
        let hourText = chinese ? day[4] : (day[3] ?? day[6])
        let minuteText = chinese ? (day[5]?.replacingOccurrences(of: "分", with: "") ?? day[6]) : (day[4] ?? day[7])
        var hour = hourText.map(quickNumber) ?? (earliest ? 0 : 9)
        let minute = minuteText == "半" ? 30 : minuteText.map(quickNumber) ?? 0
        if let period {
            guard (1...12).contains(hour) else { return false }
            switch period {
            case "下午", "晚上", "pm": hour = hour % 12 + 12
            case "中午": if hour < 11 { hour += 12 }
            default: hour %= 12
            }
        }
        guard (0...23).contains(hour), (0...59).contains(minute) else { return false }
        var offset = 0
        switch phrase {
        case "今天", "today": break
        case "明天", "tomorrow": offset = 1
        case "后天", "day after tomorrow": offset = 2
        case "每天", "every day": entry.recurrence = .daily
        case "每工作日", "每个工作日", "every weekday": entry.recurrence = .weekdays
        default:
            let names = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            let weekday = phrase.suffix(1).replacingOccurrences(of: "天", with: "日")
            let index = chinese ? "一二三四五六日".map(String.init).firstIndex(of: weekday)
                : names.firstIndex(of: String(phrase.split(separator: " ").last ?? ""))
            guard let index else { return false }
            offset = index - (calendar.component(.weekday, from: now) + 5) % 7
            if phrase.hasPrefix("下") || phrase.hasPrefix("next ") { offset += 7 }
            if phrase.hasPrefix("每") || phrase.hasPrefix("every ") {
                entry.recurrence = .weekly
                if offset < 0 { offset += 7 }
            }
        }
        guard !deadline || (entry.recurrence == .none && hourText == nil && !earliest),
              !earliest || (entry.recurrence == .none && (!chinese || day[7] != "后" || hourText != nil)) else { return false }
        for _ in 0..<4 {
            guard let target = calendar.date(byAdding: .day, value: offset, to: now) else { return false }
            if entry.recurrence == .weekdays && [1, 7].contains(calendar.component(.weekday, from: target)) {
                offset += 1
                continue
            }
            let key = DayStamp.string(target, calendar: calendar)
            if deadline {
                guard DayStamp.isValid(key) else { return false }
                entry.deadlineDay = key
                if entry.dueAt == nil { entry.isInbox = true }
                return true
            }
            let token = "@" + key + String(format: "/%02d:%02d", hour, minute)
            guard case let .date(dueAt) = parseSchedule(token[...], now: now, timeZone: calendar.timeZone) else { return false }
            if earliest {
                entry.availableAt = dueAt
                entry.isInbox = true
                return true
            }
            if entry.recurrence == .none || dueAt > now {
                entry.dueAt = dueAt
                return true
            }
            offset += entry.recurrence == .weekly ? 7 : 1
        }
        return false
    }

    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> QuickEntry {
        let literal = QuickEntry(title: raw.trimmingCharacters(in: whitespace))
        let local = DayStamp.gregorian(calendar.timeZone)
        guard !literal.title.isEmpty, literal.title.utf16.count <= 1024 else {
            return parseTokens(raw, now: now, calendar: local)
        }
        var remainder = literal.title
        var ambiguous = false
        func take(_ pattern: NSRegularExpression?) -> Phrase? {
            let text = remainder as NSString
            let matches = pattern?.matches(in: remainder, range: NSRange(location: 0, length: text.length)) ?? []
            if matches.count > 1 { ambiguous = true }
            guard matches.count == 1, let match = matches.first else { return nil }
            let parts = (0..<match.numberOfRanges).map { index -> String? in
                let range = match.range(at: index)
                return range.location == NSNotFound ? nil : text.substring(with: range)
            }
            let tail = text.substring(from: NSMaxRange(match.range)).trimmingCharacters(in: whitespace)
            remainder = text.replacingCharacters(in: match.range, with: " ")
            return Phrase(parts: parts, tail: tail)
        }
        let reminder = take(reminderPattern)
        let zh = take(chineseDay)
        let en = take(englishDay)
        let estimate = take(estimatePattern)
        let priority = take(priorityPattern)
        guard !ambiguous, zh == nil || en == nil else { return literal }
        guard reminder != nil || zh != nil || en != nil || estimate != nil || priority != nil else {
            return parseTokens(raw, now: now, calendar: local)
        }
        let words = remainder.unicodeScalars.split(whereSeparator: whitespace.contains).map { String($0) }
        let tokens = words.map { parseTokens("x " + $0, now: now, calendar: local) }
        guard !tokens.allSatisfy(\.hasTokens) else { return literal }
        var entry = parseTokens(words.joined(separator: " "), now: now, calendar: local)
        func duration(_ amount: String?, _ unit: String?) -> Int? {
            guard let amount, let quantity = Int(amount), let unit else { return nil }
            let minutes = quantity * (unit == "小时" || unit.hasPrefix("h") ? 60 : 1)
            return (1...TaskItem.maximumEstimatedMinutes).contains(minutes) ? minutes : nil
        }
        if let day = zh ?? en {
            guard invalidTail?.firstMatch(in: day.tail, range: NSRange(day.tail.startIndex..., in: day.tail)) == nil,
                  applyDay(day, chinese: zh != nil, now: now, calendar: local, entry: &entry),
                  entry.deadlineDay != nil || !tokens.contains(where: { $0.dueAt != nil || $0.isInbox }) else { return literal }
        }
        if let estimate {
            guard !tokens.contains(where: { $0.estimatedMinutes != nil }),
                  let minutes = duration(estimate[1], estimate[2]) else { return literal }
            entry.estimatedMinutes = minutes
        }
        if let priority {
            guard !tokens.contains(where: { $0.priority != nil }) else { return literal }
            switch priority[1] {
            case "高优先级", "high priority": entry.priority = .important
            case "紧急", "urgent": entry.priority = .urgent
            default: entry.priority = .normal
            }
        }
        if let reminder {
            guard let plan = entry.dueAt,
                  let lead = duration(reminder[1] ?? reminder[3], reminder[2] ?? reminder[4]) else { return literal }
            let stamp = plan.addingTimeInterval(-Double(lead * 60))
            guard DayStamp.supportsReminder(stamp) else { return literal }
            entry.reminderAt = stamp
        }
        return entry
    }

    static func templates(_ lines: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for line in lines where line.utf16.count <= 1024 {
            let text = line.trimmingCharacters(in: whitespace)
            if !text.isEmpty && seen.insert(text).inserted { result.append(text) }
            if result.count == 20 { break }
        }
        return result
    }
}

struct CapturePreview {
    struct Row: Identifiable {
        var id: UUID { task.id }
        let task: TaskItem
        let duplicate: Bool
        let sameTitle: Bool
    }

    // Identity and creation time are generated per row. Compare the task the user will actually get.
    private static func sameDetails(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        guard !lhs.isCompleted,
              lhs.direction == rhs.direction, lhs.notes == rhs.notes,
              lhs.estimatedMinutes == rhs.estimatedMinutes, lhs.priority == rhs.priority,
              lhs.dueAt == rhs.dueAt, lhs.deadlineDay == rhs.deadlineDay,
              lhs.plannedBlocks == rhs.plannedBlocks, lhs.scheduleLocked == rhs.scheduleLocked,
              lhs.reminderEnabled == rhs.reminderEnabled, lhs.reminderAt == rhs.reminderAt,
              lhs.recurrence == rhs.recurrence, lhs.recurrenceInterval == rhs.recurrenceInterval,
              lhs.project == rhs.project, lhs.seriesTiming == rhs.seriesTiming, lhs.recurrenceAnchorDay == rhs.recurrenceAnchorDay,
              lhs.recurrenceOriginAt == rhs.recurrenceOriginAt,
              lhs.availableAt == rhs.availableAt,
              lhs.recurrenceFromCompletion == rhs.recurrenceFromCompletion else { return false }
        return lhs.subtasks.elementsEqual(rhs.subtasks) {
            $0.title == $1.title && $0.isCompleted == $1.isCompleted
        }
    }

    let original: TaskDatabase.ScheduleState
    let rows: [Row]
    let usesTemplate: Bool

    enum Issue: Error { case invalidLines, changed }

    init(state: TaskDatabase.ScheduleState, text: String, direction: String = "",
         templateID: UUID? = nil, now: Date = Date(), calendar: Calendar = .current) throws {
        original = state
        usesTemplate = templateID != nil
        let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))
        func key(_ title: String) -> String {
            title.trimmingCharacters(in: trim).lowercased().precomposedStringWithCanonicalMapping
        }
        var indexed = Dictionary(grouping: state.tasks.filter { !$0.isDeleted }) { key($0.title) }
        func inspect(_ task: TaskItem) -> Row {
            let title = key(task.title)
            let existing = indexed[title] ?? []
            let duplicate = existing.contains { Self.sameDetails($0, task) }
            if !duplicate { indexed[title, default: []].append(task) }
            return Row(task: task, duplicate: duplicate, sameTitle: !existing.isEmpty)
        }
        if let id = templateID {
            guard let source = state.tasks.first(where: { $0.id == id && !$0.isDeleted }) else { throw Issue.changed }
            let name = text.trimmingCharacters(in: trim)
            guard !name.contains(where: { $0.isNewline }) else { throw Issue.invalidLines }
            let steps = source.subtasks.enumerated().map { offset, step in
                Subtask(title: step.title, position: offset, createdAt: now)
            }
            let task = TaskItem(direction: source.direction, title: name.isEmpty ? source.title : name,
                                notes: source.notes, estimatedMinutes: source.estimatedMinutes,
                                priority: source.priority, createdAt: now, subtasks: steps)
            guard TaskItem.hasTitle(task.title) else { throw Issue.invalidLines }
            rows = [inspect(task)]
            return
        }
        let lines = text.split(whereSeparator: { $0.isNewline }).map { $0.trimmingCharacters(in: trim) }.filter { !$0.isEmpty }
        guard (1...100).contains(lines.count), lines.allSatisfy({ $0.utf16.count <= 1024 }) else { throw Issue.invalidLines }
        rows = try lines.map { line in
            let item = QuickEntry.parse(line, now: now, calendar: calendar)
            guard TaskItem.hasTitle(item.title) else { throw Issue.invalidLines }
            let task = TaskItem(direction: item.direction ?? direction, title: item.title,
                                estimatedMinutes: item.estimatedMinutes ?? 25, priority: item.priority ?? .normal,
                                dueAt: item.dueAt, reminderEnabled: item.reminderAt != nil, recurrence: item.recurrence,
                                createdAt: now, deadlineDay: item.deadlineDay, reminderAt: item.reminderAt, availableAt: item.availableAt)
            return inspect(task)
        }
    }
}

extension TaskStore {
    @discardableResult
    func applyCapture(_ preview: CapturePreview, ids: Set<UUID>) throws -> Int {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        let added = preview.rows.filter { ids.contains($0.id) }.map(\.task)
        guard !added.isEmpty, added.count == ids.count else { throw CapturePreview.Issue.changed }
        tasks = try database.commitCapture(added, workspace: preview.original.workspace, expected: preview.original.tasks)
        captureReceipt = (tasks.filter { ids.contains($0.id) }, preview.original.workspace)
        notifyCaptureChange()
        return ids.count
    }

    func undoCapture(now: Date = Date()) throws {
        guard let database, !loadFailed, let receipt = captureReceipt else { throw CapturePreview.Issue.changed }
        tasks = try database.commitCapture(receipt.tasks, workspace: receipt.workspace, undoAt: now)
        captureReceipt = nil
        notifyCaptureChange()
    }

    private func notifyCaptureChange() {
        persistenceError = nil
        lastSchedule = nil
        #if !TASKDECK_LOCAL_WIDGET
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        #endif
        TaskDeckShared.notifyDataChanged()
    }
}

struct DeliveryPreview {
    let asOf: Date
    let options: [DeliveryOption]
    let rules: ScheduleOptions?
    fileprivate let state: TaskDatabase.ScheduleState
    fileprivate let id: UUID
    fileprivate let startMinute: Int
    fileprivate let endMinute: Int
    fileprivate let busy: [DateInterval]
    fileprivate let focusUntil: Date?
    fileprivate let zone: String
}

struct DeliveryUndo {
    var projectID: UUID { preview.id }
    fileprivate let appliedAt: Date
    fileprivate let original: [TaskItem]
    fileprivate let applied: [TaskItem]
    fileprivate let preview: DeliveryPreview
}

extension DeliveryProject {
    static func chain(_ ids: [UUID]) -> [UUID: [UUID]] {
        var links = [UUID: [UUID]]()
        for (index, id) in ids.enumerated() {
            links[id] = index == 0 ? [] : [ids[index - 1]]
        }
        return links
    }
}

extension TaskStore {
    func copyProject(source: UUID, name: String, deadlineAt: Date, expected: [TaskItem],
                     omitMissing: Bool = false, now: Date = Date()) throws -> UUID {
        let members = expected.filter { !$0.isDeleted && $0.project?.id == source }
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let due = Date(timeIntervalSince1970: floor(deadlineAt.timeIntervalSince1970))
        guard !members.isEmpty, DayStamp.supportsReminder(due) else { throw SmartScheduleError.invalidSelection }
        let id = UUID()
        let ids = Dictionary(uniqueKeysWithValues: members.map { ($0.id, UUID()) })
        // Construct fresh tasks so no booking, timer, completion or reminder can follow a template.
        let copies = try members.map { item -> TaskItem in
            guard let project = item.project, let newID = ids[item.id] else { throw SmartScheduleError.invalidSelection }
            let links = project.requires.compactMap { ids[$0] }
            guard omitMissing || links.count == project.requires.count else { throw SmartScheduleError.invalidSelection }
            var deadline: String?
            if let day = item.deadlineDay {
                deadline = DayStamp.shifted(day, from: project.deadlineAt, to: due, calendar: calendar)
                guard deadline != nil else { throw SmartScheduleError.invalidSelection }
            }
            let steps = item.subtasks.enumerated().map { Subtask(title: $1.title, position: $0, createdAt: now) }
            var copy = TaskItem(id: newID, direction: item.direction, title: item.title, notes: item.notes,
                                estimatedMinutes: item.estimatedMinutes, priority: item.priority, createdAt: now,
                                subtasks: steps, deadlineDay: deadline)
            copy.project = DeliveryProject(id: id, name: label, deadlineAt: due, requires: links)
            return copy
        }
        guard DeliveryProject.valid(expected + copies) else { throw SmartScheduleError.invalidSelection }
        guard mutateTasks(reason: "project-template", { current in
            guard current.count == expected.count, zip(current, expected).allSatisfy(Self.matchesBlock) else { return false }
            current.append(contentsOf: copies)
            return true
        }) else { throw SmartScheduleError.stale }
        lastSchedule = nil
        return id
    }
}

extension TaskStore {
    func saveProject(id: UUID, name: String, deadlineAt: Date, members: [UUID: [UUID]], expected: [TaskItem]) throws {
        let label = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard members.count <= 128, members.values.allSatisfy({ $0.allSatisfy(members.keys.contains) }) else {
            throw SmartScheduleError.invalidSelection
        }
        let due = Date(timeIntervalSince1970: floor(deadlineAt.timeIntervalSince1970))
        var proposed = expected
        var seen = 0
        for i in proposed.indices {
            let task = proposed[i]
            if let requires = members[task.id] {
                guard task.recurrence == .none, !task.isDeleted, task.project == nil || task.project?.id == id else {
                    throw SmartScheduleError.invalidSelection
                }
                proposed[i].project = DeliveryProject(id: id, name: label, deadlineAt: due, requires: requires)
                seen += 1
            } else if task.project?.id == id {
                if task.isDeleted && !members.isEmpty {
                    proposed[i].project?.name = label
                    proposed[i].project?.deadlineAt = due
                } else {
                    proposed[i].project = nil
                }
            }
        }
        guard seen == members.count, DeliveryProject.valid(proposed) else { throw SmartScheduleError.invalidSelection }
        guard mutateTasks(reason: "project-edit", { current in
            guard current.count == expected.count, zip(current, expected).allSatisfy(Self.matchesBlock) else { return false }
            for index in current.indices { current[index].project = proposed[index].project }
            return true
        }) else { throw SmartScheduleError.stale }
        lastSchedule = nil
    }

    func previewDelivery(id: UUID, startMinute: Int, endMinute: Int, busy: [DateInterval], focusUntil: Date?,
                         now: Date = Date(), rules: ScheduleOptions? = nil) throws -> DeliveryPreview {
        guard let database, !loadFailed else { throw SmartScheduleError.unavailable }
        let state = try database.loadScheduleState()
        guard state.tasks.count == tasks.count, zip(state.tasks, tasks).allSatisfy(Self.matchesBlock) else {
            throw SmartScheduleError.stale
        }
        let options = DeliveryPlanner.forecast(tasks: state.tasks, sessions: state.sessions, active: state.active, id: id,
                                               now: now, startMinute: startMinute, endMinute: endMinute, busy: busy,
                                               calendar: calendar, rules: rules, focusUntil: focusUntil)
        return DeliveryPreview(asOf: now, options: options, rules: rules, state: state, id: id, startMinute: startMinute, endMinute: endMinute,
                               busy: busy, focusUntil: focusUntil, zone: calendar.timeZone.identifier)
    }

    func applyDelivery(_ preview: DeliveryPreview, index: Int, busy: [DateInterval], focusUntil: Date?,
                       now: Date = Date()) throws -> DeliveryUndo {
        let fresh = try previewDelivery(id: preview.id, startMinute: preview.startMinute, endMinute: preview.endMinute,
                                        busy: busy, focusUntil: focusUntil, now: now, rules: preview.rules)
        guard fresh.state == preview.state, fresh.busy == preview.busy, fresh.focusUntil == preview.focusUntil,
              fresh.zone == preview.zone, fresh.options.indices.contains(index), preview.options.indices.contains(index),
              fresh.options[index] == preview.options[index] else { throw SmartScheduleError.stale }
        let choice = fresh.options[index]
        guard choice.reason == nil, choice.finish != nil else { throw SmartScheduleError.noMoves }
        var originals = [TaskItem](), updated = [TaskItem]()
        for var item in fresh.state.tasks {
            guard let parts = choice.parts[item.id], let first = parts.first, item.scheduleParts != parts else { continue }
            guard !item.isDeleted, !item.isCompleted, !item.scheduleLocked, item.recurrence == .none,
                  item.id != fresh.state.active?.taskID else { throw SmartScheduleError.stale }
            originals.append(item)
            item.dueAt = first.startAt
            item.plannedBlocks = parts.count == 1 && first.minutes == item.estimatedMinutes ? [] : parts
            guard item.hasValidSchedule else { throw SmartScheduleError.invalidSelection }
            updated.append(item)
        }
        guard !updated.isEmpty else { throw SmartScheduleError.noMoves }
        try changeSchedule(reason: "project-apply") { current in
            guard current == fresh.state else { throw SmartScheduleError.stale }
            return updated
        }
        lastSchedule = nil
        return DeliveryUndo(appliedAt: now, original: originals, applied: tasks, preview: preview)
    }

    func undoDelivery(_ undo: DeliveryUndo, busy: [DateInterval], focusUntil: Date?, now: Date = Date()) throws {
        guard busy == undo.preview.busy, focusUntil == undo.preview.focusUntil,
              calendar.timeZone.identifier == undo.preview.zone else { throw SmartScheduleError.cannotUndo }
        try changeSchedule(reason: "project-undo") { current in
            guard current.tasks == undo.applied, current.workspace == undo.preview.state.workspace,
                  current.active == undo.preview.state.active else { throw SmartScheduleError.cannotUndo }
            // Compare only work that started since application. Previously
            // missed bookings can still be restored without rewriting history.
            let started: (ScheduledPart) -> Bool = { $0.startAt >= undo.appliedAt && $0.startAt < now }
            for original in undo.original {
                guard let applied = current.tasks.first(where: { $0.id == original.id }),
                      applied.scheduleParts.filter(started) == original.scheduleParts.filter(started)
                else { throw SmartScheduleError.cannotUndo }
            }
            // The database operation restores scheduling columns only. Later sessions stay intact.
            return undo.original
        }
    }
}
