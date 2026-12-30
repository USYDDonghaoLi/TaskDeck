import Foundation

@MainActor
final class FocusStore: ObservableObject {
    @Published private(set) var sessions: [FocusSession] = []
    @Published private(set) var active: ActiveFocus?
    @Published private(set) var persistenceError: String?
    @Published private var recordUndo: FocusRecordChange?

    let databaseURL: URL
    private let calendar: Calendar
    private var database: TaskDatabase?
    private var sharedChangeObserver: NSObjectProtocol?

    // Ordinary backups carry seconds. An explicit handoff may identify the active block.
    struct Block: Codable, Equatable {
        let part: ScheduledPart
        let number: Int
        let count: Int
    }

    private struct Interrupted: Codable {
        static let key = "TaskDeck.interruptedBlocks.v1"
        let workspace: String?
        let taskID: UUID
        let part: ScheduledPart
        let remaining: Int
    }

    private struct SlotGoal: Codable {
        static let key = "TaskDeck.slotGoal.v1"
        let workspace: String?
        let taskID: UUID
        let initiatedAt: Date
        var seconds: Int
        var block: Block? = nil

        func matches(_ active: ActiveFocus?, in workspace: String?) -> Bool {
            guard let active, self.workspace == workspace, taskID == active.taskID,
                  seconds > 0, seconds <= TaskItem.maximumEstimatedMinutes * 60 else { return false }
            return abs(initiatedAt.timeIntervalSince(active.initiatedAt)) < 0.000_001
        }
    }
    private let goalDefaults: UserDefaults?
    private var workspace: String?
    @Published private var slotGoal: SlotGoal?

    var portableGoalSeconds: Int? {
        guard let slotGoal, slotGoal.matches(active, in: workspace) else { return nil }
        return slotGoal.seconds
    }

    var activeBlock: Block? {
        guard portableGoalSeconds != nil else { return nil }
        return slotGoal?.block
    }

    func transferableBlock(tasks: [TaskItem]) -> FocusBlockTransfer? {
        guard let active, let block = activeBlock, let goal = portableGoalSeconds else { return nil }
        let candidate = FocusBlockTransfer(taskID: active.taskID, initiatedAt: active.initiatedAt, goalSeconds: goal,
                                           number: block.number, count: block.count, startAt: block.part.startAt,
                                           endAt: block.part.end, minutes: block.part.minutes)
        return candidate.matches(active, goal: goal, tasks: tasks) ? candidate : nil
    }

    private var interrupted: [Interrupted] = []

    private func storeInterrupted(_ entries: [Interrupted]) {
        interrupted = Array(entries.suffix(24))
        if let data = try? JSONEncoder().encode(interrupted) {
            goalDefaults?.set(data, forKey: Interrupted.key)
        }
    }

    private func interruptedBlock(at now: Date) -> Interrupted? {
        guard let active, let block = activeBlock else { return nil }
        let seconds = Double(goalSeconds(for: active)) - elapsed(at: now)
        guard seconds > 0 else { return nil }
        return Interrupted(workspace: workspace, taskID: active.taskID, part: block.part, remaining: Int(ceil(seconds)))
    }

    func remainingBlockSeconds(_ task: TaskItem, part: ScheduledPart) -> Int? {
        interrupted.last { $0.workspace == workspace && $0.taskID == task.id && $0.part == part }?.remaining
    }

    private func setGoal(_ goal: SlotGoal) {
        slotGoal = goal
        if let data = try? JSONEncoder().encode(goal) { goalDefaults?.set(data, forKey: SlotGoal.key) }
    }

    @discardableResult
    func startBlock(_ task: TaskItem, part: ScheduledPart, now: Date = Date()) -> Bool {
        let parts = task.scheduleParts
        guard active == nil, !task.isDeleted, !task.isCompleted, task.hasValidSchedule,
              let index = parts.firstIndex(of: part) else { return false }
        let seconds = remainingBlockSeconds(task, part: part) ?? part.minutes * 60
        let started = ActiveFocus(taskID: task.id, taskTitle: task.title, direction: task.normalizedDirection,
                                  initiatedAt: now, estimatedMinutes: task.estimatedMinutes, runningSince: now,
                                  accumulatedSeconds: 0)
        guard persistActive(started, matching: nil, reason: "focus-block", expectedTask: task),
              let active, active.taskID == task.id else { return false }
        setGoal(SlotGoal(workspace: workspace, taskID: task.id, initiatedAt: active.initiatedAt, seconds: seconds,
                         block: Block(part: part, number: index + 1, count: parts.count)))
        storeInterrupted(interrupted.filter { $0.taskID != task.id || $0.part != part })
        return true
    }

    // A timer hold is transient. An elapsed goal contributes no time to the solver.
    var runningGoalEnd: Date? {
        guard let active, let start = active.runningSince else { return nil }
        return start.addingTimeInterval(Double(goalSeconds(for: active)) - active.accumulatedSeconds)
    }

    struct ExtensionWarning: Equatable {
        enum Source: Equatable { case task(TaskItem), projection(TaskItem), calendar, unavailable }
        let source: Source
        let start: Date?
        let overlapMinutes: Int
        let cappedSeconds: Int?
    }

    // An overrun gets five real minutes from now. Paused sessions stay paused.
    func blockExtension(at now: Date) -> (target: Int, span: DateInterval)? {
        guard activeBlock != nil, let active else { return nil }
        let spent = elapsed(at: now)
        let ceiling = TaskItem.maximumEstimatedMinutes * 60
        guard spent.isFinite, spent >= 0, spent <= Double(ceiling - 300) else { return nil }
        let target = max(Int(spent), goalSeconds(for: active)) + 300
        guard target <= ceiling else { return nil }
        return (target, DateInterval(start: now, duration: Double(target) - spent))
    }

    func extensionWarning(at now: Date, busy: [DateInterval]?) -> ExtensionWarning? {
        guard let extra = blockExtension(at: now), let active, let block = activeBlock else { return nil }
        guard let busy, let tasks = try? database?.loadTasks() else {
            return ExtensionWarning(source: .unavailable, start: nil, overlapMinutes: 0, cappedSeconds: nil)
        }
        var first: ExtensionWarning?
        func consider(_ start: Date, _ end: Date, _ source: ExtensionWarning.Source) {
            let overlap = min(end, extra.span.end).timeIntervalSince(max(now, start))
            guard overlap > 0, start < (first?.start ?? .distantFuture) else { return }
            let cap = Int(floor(elapsed(at: now) + start.timeIntervalSince(now)))
            let canCap = start > now && cap > goalSeconds(for: active) && cap < extra.target
                && cap > Int(elapsed(at: now))
            first = ExtensionWarning(source: source, start: start, overlapMinutes: Int(ceil(overlap / 60)),
                                     cappedSeconds: canCap ? cap : nil)
        }
        for task in tasks where !task.isDeleted && !task.isCompleted {
            for part in task.scheduleParts where task.id != active.taskID || part != block.part {
                consider(part.startAt, part.end, .task(task))
            }
        }
        for hold in Planner.repeats(tasks, in: extra.span, now: now, calendar: calendar)
            where !hold.task.recurrenceFromCompletion {
            consider(hold.start, hold.end, .projection(hold.task))
        }
        for event in busy { consider(event.start, event.end, .calendar) }
        return first
    }

    @discardableResult
    func extendBlock(at now: Date, busy: [DateInterval]?, approved: Bool = false, cap: Int? = nil) -> Bool {
        guard var goal = slotGoal, let extra = blockExtension(at: now) else { return false }
        let conflict = extensionWarning(at: now, busy: busy)
        if let cap {
            guard cap == conflict?.cappedSeconds else { return false }
            goal.seconds = cap
        } else {
            guard approved || conflict == nil else { return false }
            goal.seconds = extra.target
        }
        setGoal(goal)
        return true
    }

    func restoreImportedGoal(_ seconds: Int?, matching imported: ActiveFocus?,
                             transfer: FocusBlockTransfer? = nil, tasks: [TaskItem] = []) {
        guard imported == active else { return }
        slotGoal = nil
        goalDefaults?.removeObject(forKey: SlotGoal.key)
        guard let seconds, let active else { return }
        var goal = SlotGoal(workspace: workspace, taskID: active.taskID, initiatedAt: active.initiatedAt, seconds: seconds)
        guard goal.matches(active, in: workspace) else { return }
        if let transfer, transfer.matches(active, goal: seconds, tasks: tasks) {
            goal.block = Block(part: ScheduledPart(startAt: transfer.startAt, minutes: transfer.minutes),
                               number: transfer.number, count: transfer.count)
        }
        setGoal(goal)
    }

    func goalSeconds(for active: ActiveFocus) -> Int {
        if let slotGoal, slotGoal.matches(active, in: workspace) { return slotGoal.seconds }
        return active.estimatedMinutes * 60
    }

    private func restoreGoal(in workspace: String?) {
        if self.workspace != workspace { interrupted = [] }
        self.workspace = workspace
        if let goalDefaults {
            let saved = goalDefaults.data(forKey: Interrupted.key).flatMap {
                try? JSONDecoder().decode([Interrupted].self, from: $0)
            } ?? []
            interrupted = saved.filter {
                $0.workspace == workspace && (1...TaskItem.maximumEstimatedMinutes * 60).contains($0.remaining)
            }

            slotGoal = goalDefaults.data(forKey: SlotGoal.key).flatMap { try? JSONDecoder().decode(SlotGoal.self, from: $0) }
        }
        if let slotGoal, !slotGoal.matches(active, in: workspace) {
            self.slotGoal = nil
            goalDefaults?.removeObject(forKey: SlotGoal.key)
        }
    }

    var canUndoRecordChange: Bool { recordUndo != nil }

    func clearRecordUndo() {
        recordUndo = nil
    }

    func addRecord(taskID: UUID, start: Date, end: Date, note: String, now: Date = Date()) throws {
        try applyRecord(.add(taskID: taskID, start: start, end: end, note: note), now: now)
    }

    func editRecord(
        expected: FocusSession, start: Date? = nil, end: Date? = nil, note: String, now: Date = Date()
    ) throws {
        try applyRecord(.edit(expected: expected, start: start, end: end, note: note), now: now)
    }

    func deleteRecord(expected: FocusSession) throws {
        try applyRecord(.delete(expected: expected), now: Date())
    }

    func undoLastRecordChange() throws {
        guard let recordUndo else { throw FocusRecordError.undoUnavailable }
        try applyRecord(.undo(recordUndo), now: Date())
    }

    private func applyRecord(_ request: FocusRecordRequest, now: Date) throws {
        guard let database else { throw FocusRecordError.unavailable }
        do {
            let result = try database.applyRecord(request, now: now, calendar: calendar)
            sessions = result.sessions
            active = result.active
            persistenceError = nil
            if let change = result.change {
                restoreGoal(in: change.workspace)
                if case .undo = request { clearRecordUndo() } else { recordUndo = change }
                TaskDeckShared.notifyDataChanged()
            }
        } catch {
            refreshFromDatabase()
            throw error
        }
    }

    init(
        databaseURL: URL? = nil,
        legacyDirectory: URL? = nil,
        calendar: Calendar = .autoupdatingCurrent,
        goalDefaults: UserDefaults? = nil
    ) {
        self.databaseURL = databaseURL ?? TaskDeckShared.databaseURL()
        self.calendar = calendar
        self.goalDefaults = goalDefaults ?? (databaseURL == nil ? .standard : nil)
        do {
            let database = try TaskDatabase(url: self.databaseURL)
            if databaseURL == nil || legacyDirectory != nil {
                try TaskDeckShared.migrateLegacyFocusIfNeeded(
                    into: database,
                    legacyDirectory: legacyDirectory
                )
            }
            self.database = database
            try load(from: database)
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not initialize focus database: %@", error.localizedDescription)
        }
        sharedChangeObserver = DistributedNotificationCenter.default().addObserver(
            forName: TaskDeckShared.changeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshFromDatabase() }
        }
    }

    @discardableResult
    func beginOrToggle(_ task: TaskItem, now: Date = Date()) -> Bool {
        if let current = active {
            if current.taskID != task.id {
                guard current.isPaused else { return false }
                return switchFocus(from: current, to: task, now: now)
            }
            var updated = current
            if let runningSince = updated.runningSince {
                let segmentSeconds = max(0, now.timeIntervalSince(runningSince))
                updated.accumulatedSeconds += segmentSeconds
                updated.runningSince = nil
                let session = current.session(
                    startedAt: runningSince,
                    endedAt: now,
                    seconds: segmentSeconds
                )
                return persistPause(session, updated: updated, matching: current)
            } else {
                updated.runningSince = now
            }
            return persistActive(updated, matching: current, reason: "focus-toggle")
        }

        let started = ActiveFocus(
            taskID: task.id,
            taskTitle: task.title,
            direction: task.normalizedDirection,
            initiatedAt: now,
            estimatedMinutes: task.estimatedMinutes,
            runningSince: now,
            accumulatedSeconds: 0
        )
        return persistActive(started, matching: nil, reason: "focus-start")
    }

    @discardableResult
    func switchTo(_ suggestion: SlotSuggestion, now: Date = Date()) -> Bool {
        let task = suggestion.task
        guard !task.isWaiting(at: now), task.id != active?.taskID, suggestion.remainingSeconds > 0,
              let current = try? database?.loadTasks().first(where: { $0.id == task.id }),
              !current.isWaiting(at: now), !current.isDeleted, !current.isCompleted,
              current.planToken == task.planToken,
              suggestion.remainingSeconds == task.estimatedMinutes * 60 - seconds(for: task.id),
              switchTo(task, now: now), let active, active.taskID == task.id else { return false }
        let goal = SlotGoal(workspace: workspace, taskID: task.id, initiatedAt: active.initiatedAt,
                            seconds: suggestion.remainingSeconds)
        setGoal(goal)
        return true
    }

    @discardableResult
    func switchTo(_ task: TaskItem, now: Date = Date()) -> Bool {
        guard !task.isCompleted, !task.isDeleted else { return false }
        guard let current = active else {
            return beginOrToggle(task, now: now)
        }
        guard current.taskID != task.id else { return true }
        return switchFocus(from: current, to: task, now: now)
    }

    func pause(now: Date = Date()) {
        guard let current = active, let runningSince = current.runningSince else { return }
        var updated = current
        let segmentSeconds = max(0, now.timeIntervalSince(runningSince))
        updated.accumulatedSeconds += segmentSeconds
        updated.runningSince = nil
        let session = current.session(
            startedAt: runningSince,
            endedAt: now,
            seconds: segmentSeconds
        )
        _ = persistPause(session, updated: updated, matching: current)
    }

    func resume(now: Date = Date()) {
        guard let current = active, current.runningSince == nil else { return }
        var updated = current
        updated.runningSince = now
        _ = persistActive(updated, matching: current, reason: "focus-resume")
    }

    @discardableResult
    func finish(note: String = "", now: Date = Date(), switching: Bool = false) -> FocusSession? {
        guard let active else { return nil }
        let interruption = switching ? interruptedBlock(at: now) : nil
        var finalSessions = sessionsNeededToFinish(active, now: now)
        let cleanedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanedNote.isEmpty, let lastIndex = finalSessions.indices.last {
            finalSessions[lastIndex] = finalSessions[lastIndex].withNote(cleanedNote)
        }
        guard let database else { return nil }
        do {
            let changed = try database.finishFocus(
                finalSessions,
                matching: active,
                note: cleanedNote.isEmpty ? nil : cleanedNote
            )
            try load(from: database)
            persistenceError = nil
            if changed {
                if let interruption { storeInterrupted(interrupted + [interruption]) }
                TaskDeckShared.notifyDataChanged()
                return finalSessions.last
            }
            return nil
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not finish focus data: %@", error.localizedDescription)
            return nil
        }
    }

    @discardableResult
    func pauseForIdleReview(idleStartedAt: Date, now: Date = Date()) -> IdleFocusReview? {
        guard let current = active, let runningSince = current.runningSince else { return nil }
        let idleStart = min(now, max(runningSince, idleStartedAt))
        guard now > idleStart else { return nil }

        var updated = current
        let focusedSeconds = max(0, idleStart.timeIntervalSince(runningSince))
        updated.accumulatedSeconds += focusedSeconds
        updated.runningSince = nil
        let focusedSession = current.session(
            startedAt: runningSince,
            endedAt: idleStart,
            seconds: focusedSeconds
        )
        guard persistPause(focusedSession, updated: updated, matching: current) else { return nil }
        return IdleFocusReview(
            taskID: current.taskID,
            focusInitiatedAt: current.initiatedAt,
            startedAt: idleStart,
            endedAt: now
        )
    }

    @discardableResult
    func includeIdleReview(_ review: IdleFocusReview) -> Bool {
        guard let current = active,
              current.taskID == review.taskID,
              abs(current.initiatedAt.timeIntervalSince(review.focusInitiatedAt)) < 0.000_001,
              current.isPaused,
              review.durationSeconds > 0 else { return false }
        var updated = current
        updated.accumulatedSeconds += Double(review.durationSeconds)
        let session = FocusSession(
            taskID: current.taskID,
            taskTitle: current.taskTitle,
            direction: current.direction,
            startedAt: review.startedAt,
            endedAt: review.endedAt,
            durationSeconds: review.durationSeconds
        )
        return persistPause(session, updated: updated, matching: current)
    }

    func discardActive() {
        guard let active, let database else { return }
        do {
            let changed = try database.discardActiveFocus(matching: active)
            try load(from: database)
            persistenceError = nil
            if changed { TaskDeckShared.notifyDataChanged() }
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not discard focus data: %@", error.localizedDescription)
        }
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        guard let active else { return 0 }
        return elapsed(for: active, at: date)
    }

    func sessions(in interval: DateInterval) -> [FocusSession] {
        sessions.compactMap { $0.clipped(to: interval) }.sorted { $0.endedAt > $1.endedAt }
    }

    func totalSeconds(in interval: DateInterval) -> Int {
        sessions(in: interval).reduce(0) { $0 + $1.durationSeconds }
    }

    func seconds(for taskID: UUID, in interval: DateInterval? = nil) -> Int {
        sessions.reduce(0) { result, session in
            guard session.taskID == taskID else { return result }
            return result + (interval.map(session.seconds(in:)) ?? session.durationSeconds)
        }
    }

    func seconds(on date: Date) -> Int {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        return totalSeconds(in: DateInterval(start: start, end: end))
    }

    /// Previously paused segments are persisted. Count only the unsaved running interval here.
    func focusedToday(at now: Date) -> Int {
        let start = calendar.startOfDay(for: now)
        let today = DateInterval(start: start, end: now)
        let recorded = sessions.reduce(0) { $0 + $1.seconds(in: today) }
        guard let running = active?.runningSince else { return recorded }
        return recorded + max(0, Int(now.timeIntervalSince(max(start, running))))
    }

    func refreshFromDatabase() {
        guard let database else { return }
        do {
            try load(from: database)
            persistenceError = nil
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not refresh focus database: %@", error.localizedDescription)
        }
    }

    func updateActiveTaskDetails(from task: TaskItem) {
        guard let current = active, current.taskID == task.id else { return }
        var updated = current
        updated.taskTitle = task.title
        updated.direction = task.normalizedDirection
        updated.estimatedMinutes = task.estimatedMinutes
        _ = persistActive(updated, matching: current, reason: "focus-task-edit")
    }

    private func elapsed(for active: ActiveFocus, at date: Date) -> TimeInterval {
        let runningSeconds = active.runningSince.map { max(0, date.timeIntervalSince($0)) } ?? 0
        return active.accumulatedSeconds + runningSeconds
    }

    private func load(from database: TaskDatabase) throws {
        let state = try database.loadFocusState()
        sessions = state.sessions
        active = state.active
        restoreGoal(in: state.workspace)
        if let recordUndo, state.workspace != recordUndo.workspace {
            clearRecordUndo()
        }
    }

    private func persistActive(
        _ updated: ActiveFocus,
        matching expected: ActiveFocus?,
        reason: String,
        expectedTask: TaskItem? = nil
    ) -> Bool {
        guard let database else { return false }
        do {
            let changed = try database.saveActiveFocus(updated, matching: expected, reason: reason, expectedTask: expectedTask)
            try load(from: database)
            persistenceError = nil
            if changed { TaskDeckShared.notifyDataChanged() }
            return changed
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not save focus data: %@", error.localizedDescription)
            return false
        }
    }

    private func persistPause(
        _ session: FocusSession?,
        updated: ActiveFocus,
        matching expected: ActiveFocus
    ) -> Bool {
        guard let database else { return false }
        do {
            let changed = try database.pauseFocus(session, active: updated, matching: expected)
            try load(from: database)
            persistenceError = nil
            if changed { TaskDeckShared.notifyDataChanged() }
            return changed
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not pause focus data: %@", error.localizedDescription)
            return false
        }
    }

    private func switchFocus(from current: ActiveFocus, to task: TaskItem, now: Date) -> Bool {
        guard let database else { return false }
        let interruption = interruptedBlock(at: now)
        let newActive = ActiveFocus(
            taskID: task.id,
            taskTitle: task.title,
            direction: task.normalizedDirection,
            initiatedAt: now,
            estimatedMinutes: task.estimatedMinutes,
            runningSince: now,
            accumulatedSeconds: 0
        )
        do {
            let changed = try database.switchFocus(
                from: current,
                finalSessions: sessionsNeededToFinish(current, now: now),
                to: newActive
            )
            try load(from: database)
            if changed, let interruption { storeInterrupted(interrupted + [interruption]) }
            persistenceError = nil
            if changed { TaskDeckShared.notifyDataChanged() }
            return changed
        } catch {
            persistenceError = error.localizedDescription
            NSLog("TaskDeck could not switch focus task: %@", error.localizedDescription)
            return false
        }
    }

    private func sessionsNeededToFinish(_ active: ActiveFocus, now: Date) -> [FocusSession] {
        let alreadyRecorded = sessions.reduce(0) { total, session in
            guard session.taskID == active.taskID, session.startedAt >= active.initiatedAt else { return total }
            return total + session.durationSeconds
        }
        return active.finalSessions(at: now, alreadyRecordedSeconds: alreadyRecorded)
    }
}
