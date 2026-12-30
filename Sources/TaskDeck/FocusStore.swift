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

    // A recommendation sets a local goal for one run, never a task estimate or an archive field.
    private struct SlotGoal: Codable {
        static let key = "TaskDeck.slotGoal.v1"
        let workspace: String?
        let taskID: UUID
        let initiatedAt: Date
        let seconds: Int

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

    func restoreImportedGoal(_ seconds: Int?, matching imported: ActiveFocus?) {
        guard imported == active else { return }
        slotGoal = nil
        goalDefaults?.removeObject(forKey: SlotGoal.key)
        guard let seconds, let active else { return }
        let goal = SlotGoal(workspace: workspace, taskID: active.taskID, initiatedAt: active.initiatedAt, seconds: seconds)
        guard goal.matches(active, in: workspace) else { return }
        slotGoal = goal
        if let data = try? JSONEncoder().encode(goal) { goalDefaults?.set(data, forKey: SlotGoal.key) }
    }

    func goalSeconds(for active: ActiveFocus) -> Int {
        if let slotGoal, slotGoal.matches(active, in: workspace) { return slotGoal.seconds }
        return active.estimatedMinutes * 60
    }

    private func restoreGoal(in workspace: String?) {
        self.workspace = workspace
        if let goalDefaults {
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
        guard task.id != active?.taskID, suggestion.remainingSeconds > 0,
              suggestion.remainingSeconds == task.estimatedMinutes * 60 - seconds(for: task.id),
              switchTo(task, now: now), let active, active.taskID == task.id else { return false }
        let goal = SlotGoal(workspace: workspace, taskID: task.id, initiatedAt: active.initiatedAt,
                            seconds: suggestion.remainingSeconds)
        slotGoal = goal
        if let data = try? JSONEncoder().encode(goal) { goalDefaults?.set(data, forKey: SlotGoal.key) }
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
    func finish(note: String = "", now: Date = Date()) -> FocusSession? {
        guard let active else { return nil }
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
        reason: String
    ) -> Bool {
        guard let database else { return false }
        do {
            let changed = try database.saveActiveFocus(updated, matching: expected, reason: reason)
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
