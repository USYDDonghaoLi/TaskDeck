import Foundation

// Keep the legacy preference format readable while making SQLite backups self-contained.
struct FocusGoal: Codable, Equatable, Sendable {
    struct Block: Codable, Equatable, Sendable {
        let part: ScheduledPart
        let number: Int
        let count: Int
    }

    static let key = "TaskDeck.slotGoal.v1"
    var workspace: String?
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

struct FocusSession: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let taskID: UUID
    let taskTitle: String
    let direction: String
    let startedAt: Date
    let endedAt: Date
    let durationSeconds: Int
    let note: String?

    init(
        id: UUID = UUID(),
        taskID: UUID,
        taskTitle: String,
        direction: String,
        startedAt: Date,
        endedAt: Date,
        durationSeconds: Int,
        note: String? = nil
    ) {
        self.id = id
        self.taskID = taskID
        self.taskTitle = taskTitle
        self.direction = direction
        self.startedAt = startedAt
        self.endedAt = endedAt
        // A stored zero is a measured value. A missing session is untracked.
        self.durationSeconds = max(0, durationSeconds)
        let cleanedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.note = cleanedNote.isEmpty ? nil : cleanedNote
    }

    /// Returns only the recorded focus time that belongs to `interval`.
    /// Cumulative rounding keeps adjacent day slices additive, so splitting a
    /// cross-midnight session never invents or loses recorded seconds overall.
    func clipped(to interval: DateInterval) -> FocusSession? {
        // Whole-second archive dates can collapse a short segment to a point.
        // Attribute it to exactly one period, keeping explicit zeroes and notes.
        if startedAt == endedAt {
            return startedAt >= interval.start && startedAt < interval.end ? self : nil
        }
        guard endedAt > interval.start, startedAt < interval.end else { return nil }

        let clippedStart = max(startedAt, interval.start)
        let clippedEnd = min(endedAt, interval.end)
        guard clippedEnd > clippedStart else { return nil }

        let wallSeconds = endedAt.timeIntervalSince(startedAt)
        let startOffset = max(0, clippedStart.timeIntervalSince(startedAt))
        let endOffset = min(wallSeconds, clippedEnd.timeIntervalSince(startedAt))
        let startUnits = Int((Double(durationSeconds) * startOffset / wallSeconds).rounded(.down))
        let endUnits = Int((Double(durationSeconds) * endOffset / wallSeconds).rounded(.down))
        let allocatedSeconds = endUnits - startUnits
        guard allocatedSeconds > 0 || durationSeconds == 0 else { return nil }

        return FocusSession(
            id: id,
            taskID: taskID,
            taskTitle: taskTitle,
            direction: direction,
            startedAt: clippedStart,
            endedAt: clippedEnd,
            durationSeconds: allocatedSeconds,
            note: note
        )
    }

    func seconds(in interval: DateInterval) -> Int {
        clipped(to: interval)?.durationSeconds ?? 0
    }

    func withNote(_ note: String?) -> FocusSession {
        FocusSession(
            id: id,
            taskID: taskID,
            taskTitle: taskTitle,
            direction: direction,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: durationSeconds,
            note: note
        )
    }

    /// Paused segments can still be amended by finish, discard and idle review.
    func isProtected(by active: ActiveFocus?) -> Bool {
        guard let active else { return false }
        return startedAt >= active.initiatedAt || endedAt > active.initiatedAt
    }

    func overlaps(_ other: FocusSession) -> Bool {
        startedAt < endedAt && other.startedAt < other.endedAt
            && startedAt < other.endedAt && other.startedAt < endedAt
    }

    func hasSameInterval(as other: FocusSession) -> Bool {
        startedAt == other.startedAt && endedAt == other.endedAt
    }

    fileprivate static func manual(
        id: UUID = UUID(), taskID: UUID, taskTitle: String, direction: String,
        start: Date, end: Date, note: String, now: Date, calendar: Calendar
    ) throws -> FocusSession {
        let calendars = [DayStamp.gregorian(calendar.timeZone), DayStamp.gregorian(.gmt)]
        guard now.timeIntervalSince1970.isFinite, [start, end].allSatisfy({ instant in
            instant.timeIntervalSince1970.isFinite && calendars.allSatisfy { calendar in
                calendar.component(.era, from: instant) == 1
                    && (1583...9999).contains(calendar.component(.year, from: instant))
            }
        }) else { throw FocusRecordError.invalidDates }
        guard end <= now else { throw FocusRecordError.future }
        let startSeconds = start.timeIntervalSince1970.rounded(.down)
        let endSeconds = end.timeIntervalSince1970.rounded(.down)
        let elapsed = endSeconds - startSeconds
        guard elapsed >= 1 else { throw FocusRecordError.duration }
        guard elapsed <= Double(Int32.max) else { throw FocusRecordError.tooLong }
        return FocusSession(
            id: id, taskID: taskID, taskTitle: taskTitle, direction: direction,
            startedAt: Date(timeIntervalSince1970: startSeconds),
            endedAt: Date(timeIntervalSince1970: endSeconds),
            durationSeconds: Int(elapsed), note: note
        )
    }
}

struct FocusRecordChange {
    let before: FocusSession?
    let after: FocusSession?
    let priorOverlaps: [UUID: FocusSession]
    let workspace: String?
}

enum FocusRecordRequest {
    case add(taskID: UUID, start: Date, end: Date, note: String)
    case edit(expected: FocusSession, start: Date?, end: Date?, note: String)
    case delete(expected: FocusSession)
    case undo(FocusRecordChange)

    func resolve(
        sessions: [FocusSession], active: ActiveFocus?, workspace: String?,
        now: Date, calendar: Calendar, lookupTask: (UUID) throws -> TaskItem?
    ) throws -> FocusRecordChange? {
        let before: FocusSession?
        let after: FocusSession?
        var allowedOverlaps: [UUID: FocusSession] = [:]
        var checkOverlaps = true
        switch self {
        case let .add(taskID, start, end, note):
            guard let task = try lookupTask(taskID), !task.isDeleted else { throw FocusRecordError.missingTask }
            before = nil
            after = try FocusSession.manual(
                taskID: taskID, taskTitle: task.title, direction: task.normalizedDirection,
                start: start, end: end, note: note, now: now, calendar: calendar
            )
        case let .edit(expected, start, end, note):
            before = expected
            let start = start ?? expected.startedAt
            let end = end ?? expected.endedAt
            if start == expected.startedAt && end == expected.endedAt {
                // A measured duration need not match wall time, even for a zero-second record.
                checkOverlaps = false
                after = expected.withNote(note)
            } else {
                after = try FocusSession.manual(
                    id: expected.id, taskID: expected.taskID, taskTitle: expected.taskTitle,
                    direction: expected.direction, start: start, end: end, note: note, now: now, calendar: calendar
                )
            }
        case let .delete(expected):
            before = expected
            after = nil
        case let .undo(change):
            guard change.workspace == workspace else { throw FocusRecordError.stale }
            before = change.after
            after = change.before
            allowedOverlaps = change.priorOverlaps
        }

        guard let id = before?.id ?? after?.id,
              sessions.first(where: { $0.id == id }) == before else { throw FocusRecordError.stale }
        guard before?.isProtected(by: active) != true, after?.isProtected(by: active) != true else {
            throw FocusRecordError.protected
        }
        guard after?.note?.utf8.contains(0) != true else { throw FocusRecordError.invalidNote }
        guard before != after else { return nil }
        var priorOverlaps: [UUID: FocusSession] = [:]
        for other in sessions where other.id != id {
            if before?.overlaps(other) == true { priorOverlaps[other.id] = other }
            if checkOverlaps, after?.overlaps(other) == true,
               allowedOverlaps[other.id]?.hasSameInterval(as: other) != true {
                throw FocusRecordError.overlap
            }
        }
        return FocusRecordChange(before: before, after: after, priorOverlaps: priorOverlaps, workspace: workspace)
    }
}

enum FocusRecordError: String, LocalizedError {
    case unavailable = "Focus history is unavailable. Reopen TaskDeck and try again."
    case missingTask = "Choose a task that is still available."
    case stale = "This record changed. Refresh the list and try again."
    case protected = "Finish the current timer before changing records in its time range."
    case invalidDates = "Choose valid dates between 1583 and 9999."
    case future = "The end time must not be in the future."
    case duration = "Choose an end time at least one second after the start."
    case tooLong = "Choose a shorter time range. The limit is about 68 years."
    case overlap = "This time overlaps another focus record."
    case invalidNote = "Remove null characters from the note."
    case undoUnavailable = "There is no focus history change to undo."

    var errorDescription: String? { rawValue }
}

struct ActiveFocus: Codable, Equatable, Sendable {
    let taskID: UUID
    var taskTitle: String
    var direction: String
    let initiatedAt: Date
    var estimatedMinutes: Int
    var runningSince: Date?
    var accumulatedSeconds: TimeInterval

    var isPaused: Bool { runningSince == nil }

    func session(startedAt: Date, endedAt: Date, seconds: TimeInterval) -> FocusSession? {
        guard endedAt > startedAt, seconds >= 0.5 else { return nil }
        return FocusSession(
            taskID: taskID,
            taskTitle: taskTitle,
            direction: direction,
            startedAt: startedAt,
            endedAt: endedAt,
            durationSeconds: Int(seconds.rounded())
        )
    }

    /// Pauses already write their own segments. Legacy timers may also carry
    /// time accumulated before segmented recording was introduced.
    func finalSessions(at now: Date, alreadyRecordedSeconds: Int) -> [FocusSession] {
        var result: [FocusSession] = []
        if let legacy = session(
            startedAt: initiatedAt,
            endedAt: runningSince ?? now,
            seconds: accumulatedSeconds - Double(alreadyRecordedSeconds)
        ) {
            result.append(legacy)
        }
        if let runningSince, let running = session(
            startedAt: runningSince,
            endedAt: now,
            seconds: now.timeIntervalSince(runningSince)
        ) {
            result.append(running)
        }
        return result
    }
}

struct FocusRuntimeState: Codable {
    var active: ActiveFocus?
}

struct IdleFocusReview: Identifiable, Equatable, Sendable {
    let id: UUID
    let taskID: UUID
    let focusInitiatedAt: Date
    let startedAt: Date
    let endedAt: Date

    init(
        id: UUID = UUID(),
        taskID: UUID,
        focusInitiatedAt: Date,
        startedAt: Date,
        endedAt: Date
    ) {
        self.id = id
        self.taskID = taskID
        self.focusInitiatedAt = focusInitiatedAt
        self.startedAt = startedAt
        self.endedAt = max(startedAt, endedAt)
    }

    var durationSeconds: Int {
        max(0, Int(endedAt.timeIntervalSince(startedAt).rounded()))
    }
}

extension TaskItem {
    // The latest estimate is a total in whole minutes. Never shorten a booking,
    // move a lock or round a partially worked minute down.
    func revisingRemainingMinutes(_ minutes: Int, sessions: [FocusSession]) throws -> TaskItem {
        let seconds = sessions.reduce(0) { $0 + ($1.taskID == id ? $1.durationSeconds : 0) }
        let spent = seconds / 60 + (seconds % 60 == 0 ? 0 : 1)
        guard !isCompleted, !isDeleted, minutes > 0, minutes <= Self.maximumEstimatedMinutes - spent else {
            throw TaskDatabaseError(operation: "Work left", message: "Enter positive minutes within the 3600-minute total.")
        }
        var updated = self
        updated.estimatedMinutes = spent + minutes
        if updated.estimatedMinutes != estimatedMinutes {
            updated.plannedBlocks = scheduleParts
        }
        guard updated.hasValidSchedule else {
            throw TaskDatabaseError(operation: "Work left", message: "The new estimate must cover all existing bookings.")
        }
        return updated
    }
}
