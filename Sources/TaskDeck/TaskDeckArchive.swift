import Foundation

struct TaskDeckArchive: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let tasks: [TaskItem]
    let focusSessions: [FocusSession]
    let activeFocus: ActiveFocus?
    let focusGoalSeconds: Int?

    init(
        schemaVersion: Int = 5,
        exportedAt: Date = Date(),
        tasks: [TaskItem],
        focusSessions: [FocusSession],
        activeFocus: ActiveFocus?,
        focusGoalSeconds: Int? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.tasks = tasks
        self.focusSessions = focusSessions
        self.activeFocus = activeFocus
        self.focusGoalSeconds = focusGoalSeconds
    }
}

enum TaskDeckImport {
    case archive(TaskDeckArchive)
    case legacyTasks([TaskItem])
}

enum TaskDeckImportError: LocalizedError {
    case destinationTimer
    case invalidTimerTask
    case stalePreview
    case backupFailed(String)

    var errorDescription: String? {
        switch self {
        case .destinationTimer:
            return "Finish the running or paused timer before importing or restoring a workspace."
        case .invalidTimerTask:
            return "The backup timer must refer to an open task in the same file."
        case .stalePreview:
            return "The workspace changed. Review the file again before importing."
        case let .backupFailed(reason):
            return "Could not save the pre-import backup. " + reason
        }
    }
}

struct TaskDeckImportState: Equatable {
    let tasks: [TaskItem]
    let sessions: [FocusSession]
    let active: ActiveFocus?

    var trashCount: Int { tasks.lazy.filter(\.isDeleted).count }
    var taskCount: Int { tasks.count - trashCount }
}

// Decode once so legacy tasks without IDs keep the same generated values on confirmation.
struct TaskDeckImportPreview {
    let before: TaskDeckImportState
    let after: TaskDeckImportState
    let isLegacy: Bool
    let focusGoalSeconds: Int?

    init(data: Data, before: TaskDeckImportState) throws {
        self.before = before
        switch try TaskDeckArchiveCodec.decode(data) {
        case let .archive(archive):
            isLegacy = false
            focusGoalSeconds = archive.focusGoalSeconds
            after = TaskDeckImportState(tasks: archive.tasks, sessions: archive.focusSessions, active: archive.activeFocus)
        case let .legacyTasks(tasks):
            guard before.active == nil else { throw TaskDeckImportError.destinationTimer }
            isLegacy = true
            focusGoalSeconds = nil
            after = TaskDeckImportState(tasks: tasks, sessions: before.sessions, active: nil)
        }
    }
}

// JSON and SQLite share the same duration bounds, including explicit zeroes.
extension FocusSession {
    var hasSupportedTiming: Bool {
        endedAt >= startedAt && (0...Int(Int32.max)).contains(durationSeconds)
    }
}

extension ActiveFocus {
    var hasSupportedTiming: Bool {
        (0...Double(Int32.max)).contains(accumulatedSeconds)
            && (runningSince ?? initiatedAt) >= initiatedAt
    }
}

enum TaskDeckArchiveCodec {
    static func encode(_ archive: TaskDeckArchive) throws -> Data {
        guard archive.tasks.allSatisfy(\.hasValidSchedule) else {
            throw TaskDatabaseError(operation: "Export JSON", message: "Invalid plan, reminder, deadline or repetition")
        }
        return try encoder.encode(archive)
    }

    static func decode(_ data: Data) throws -> TaskDeckImport {
        guard data.count <= 50 * 1_024 * 1_024 else {
            throw TaskDatabaseError(operation: "Import JSON", message: "File exceeds the 50 MB safety limit")
        }

        if let archive = try? decoder.decode(TaskDeckArchive.self, from: data) {
            try validate(tasks: archive.tasks, sessions: archive.focusSessions)
            try validateTimer(archive.activeFocus)
            if let goal = archive.focusGoalSeconds,
               archive.activeFocus == nil || !(1...(TaskItem.maximumEstimatedMinutes * 60)).contains(goal) {
                throw TaskDeckImportError.invalidTimerTask
            }
            if let active = archive.activeFocus,
               !archive.tasks.contains(where: { $0.id == active.taskID && !$0.isDeleted && !$0.isCompleted }) {
                throw TaskDeckImportError.invalidTimerTask
            }
            return .archive(archive)
        }

        let tasks = try decoder.decode([TaskItem].self, from: data)
        try validate(tasks: tasks, sessions: [])
        return .legacyTasks(tasks)
    }

    static func decodeLegacyTasks(_ data: Data) throws -> [TaskItem] {
        let tasks = try decoder.decode([TaskItem].self, from: data)
        try validate(tasks: tasks, sessions: [])
        return tasks
    }

    static func decodeLegacySessions(_ data: Data) throws -> [FocusSession] {
        let sessions = try decoder.decode([FocusSession].self, from: data)
        try validate(tasks: [], sessions: sessions)
        return sessions
    }

    static func decodeLegacyRuntime(_ data: Data) throws -> ActiveFocus? {
        let active = try decoder.decode(FocusRuntimeState.self, from: data).active
        try validateTimer(active)
        return active
    }

    private static func validateTimer(_ timer: ActiveFocus?) throws {
        if let timer, !timer.hasSupportedTiming {
            throw TaskDatabaseError(operation: "Import JSON", message: "Invalid timer duration or start date")
        }
    }

    private static func validate(tasks: [TaskItem], sessions: [FocusSession]) throws {
        guard Set(tasks.map(\.id)).count == tasks.count else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Duplicate task IDs")
        }
        guard tasks.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Every task must have a name")
        }
        guard tasks.allSatisfy(\.hasValidSchedule) else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Invalid plan, reminder, deadline or repetition")
        }
        guard Set(sessions.map(\.id)).count == sessions.count else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Duplicate focus session IDs")
        }
        guard sessions.allSatisfy(\.hasSupportedTiming) else {
            throw TaskDatabaseError(operation: "Import JSON", message: "Invalid focus duration or date range")
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
