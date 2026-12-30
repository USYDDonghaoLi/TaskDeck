import Foundation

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
