import Darwin
import Foundation

/// A portable reference to one active block. The task's schedule stays authoritative.
struct FocusBlockTransfer: Codable, Equatable, Sendable {
    let taskID: UUID
    let initiatedAt: Date
    let goalSeconds: Int
    let number: Int
    let count: Int
    let startAt: Date
    let endAt: Date
    let minutes: Int

    func matches(_ active: ActiveFocus?, goal: Int?, tasks: [TaskItem]) -> Bool {
        guard let active, active.taskID == taskID, active.initiatedAt == initiatedAt,
              goalSeconds == goal, (1...TaskItem.maximumEstimatedMinutes * 60).contains(goalSeconds),
              let task = tasks.first(where: { $0.id == taskID }), !task.isCompleted, !task.isDeleted else { return false }
        let parts = task.scheduleParts
        guard count == parts.count, number > 0, number <= count else { return false }
        let part = parts[number - 1]
        return part.startAt == startAt && part.end == endAt && part.minutes == minutes
    }
}

struct TaskDeckArchive: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let tasks: [TaskItem]
    let focusSessions: [FocusSession]
    let activeFocus: ActiveFocus?
    let focusGoalSeconds: Int?
    let focusBlock: FocusBlockTransfer?

    init(
        schemaVersion: Int? = nil,
        exportedAt: Date = Date(),
        tasks: [TaskItem],
        focusSessions: [FocusSession],
        activeFocus: ActiveFocus?,
        focusGoalSeconds: Int? = nil,
        focusBlock: FocusBlockTransfer? = nil
    ) {
        self.schemaVersion = schemaVersion ?? (tasks.contains { $0.project != nil } ? 10 : tasks.contains { $0.seriesTiming != nil } ? 9 : focusBlock != nil ? 8 : tasks.contains { $0.availableAt != nil } ? 7 :
            tasks.contains { $0.recurrenceOriginAt != nil } ? 6 : 5)
        self.exportedAt = exportedAt
        self.tasks = tasks
        self.focusSessions = focusSessions
        self.activeFocus = activeFocus
        self.focusGoalSeconds = focusGoalSeconds
        self.focusBlock = self.schemaVersion >= 8 && focusBlock?.matches(activeFocus, goal: focusGoalSeconds, tasks: tasks) == true
            ? focusBlock : nil
    }

    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        // The optional block may be stale or malformed. Never lose a valid timer because of it.
        self.init(schemaVersion: try data.decode(Int.self, forKey: .schemaVersion),
                  exportedAt: try data.decode(Date.self, forKey: .exportedAt),
                  tasks: try data.decode([TaskItem].self, forKey: .tasks),
                  focusSessions: try data.decode([FocusSession].self, forKey: .focusSessions),
                  activeFocus: try data.decodeIfPresent(ActiveFocus.self, forKey: .activeFocus),
                  focusGoalSeconds: try data.decodeIfPresent(Int.self, forKey: .focusGoalSeconds),
                  focusBlock: try? data.decode(FocusBlockTransfer.self, forKey: .focusBlock))
    }
}

enum TaskDeckImport {
    case archive(TaskDeckArchive)
    case legacyTasks([TaskItem])
}

enum TaskDeckImportError: LocalizedError {
    case unsupportedSchema
    case destinationTimer
    case invalidTimerTask
    case stalePreview
    case backupFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedSchema:
            return "Unsupported TaskDeck archive. Update TaskDeck before importing."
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
    // Only compare these on the device. Portable files carry neither value.
    var workspace: String? = nil
    var weeklyCommitments: String? = nil

    var trashCount: Int { tasks.lazy.filter(\.isDeleted).count }
    var taskCount: Int { tasks.count - trashCount }
}

// Decode once so legacy tasks without IDs keep the same generated values on confirmation.
enum SnapshotChoice { case pause, savedOnly, keepRunning }

struct TimerSnapshot {
    let active: ActiveFocus
    let capturedAt: Date?
    let now: Date
    var reliable: Bool {
        guard let start = active.runningSince, let capturedAt else { return false }
        return start <= capturedAt && capturedAt <= now
    }
    var savedSeconds: TimeInterval {
        guard reliable, let start = active.runningSince, let capturedAt else { return active.accumulatedSeconds }
        return active.accumulatedSeconds + capturedAt.timeIntervalSince(start)
    }
    func resolve(_ choice: SnapshotChoice) throws -> (ActiveFocus, FocusSession?) {
        guard let start = active.runningSince else { return (active, nil) }
        var updated = active
        var segment: FocusSession?
        switch choice {
        case .keepRunning:
            guard active.accumulatedSeconds + max(0, now.timeIntervalSince(start)) <= Double(Int32.max) else {
                throw TaskDeckImportError.invalidTimerTask
            }
        case .pause:
            guard reliable, let capturedAt else { throw TaskDeckImportError.stalePreview }
            updated.accumulatedSeconds = savedSeconds
            updated.runningSince = nil
            guard updated.hasSupportedTiming else { throw TaskDeckImportError.invalidTimerTask }
            segment = active.session(startedAt: start, endedAt: capturedAt, seconds: capturedAt.timeIntervalSince(start))
        case .savedOnly:
            updated.runningSince = nil
        }
        return (updated, segment)
    }
}

struct TaskDeckImportPreview {
    let before: TaskDeckImportState
    private(set) var after: TaskDeckImportState
    private(set) var snapshotAt: Date?
    private(set) var reviewedTimer = false
    let isLegacy: Bool
    let focusGoalSeconds: Int?
    private(set) var focusBlock: FocusBlockTransfer?
    private(set) var isMerge = false

    func resolvingTimer(_ choice: SnapshotChoice, now: Date = Date()) throws -> Self {
        guard !reviewedTimer, let active = after.active, !active.isPaused else { return self }
        let (updated, segment) = try TimerSnapshot(active: active, capturedAt: snapshotAt, now: now).resolve(choice)
        var result = self
        result.after = TaskDeckImportState(tasks: after.tasks, sessions: after.sessions + [segment].compactMap { $0 }, active: updated)
        result.reviewedTimer = true
        return result
    }

    fileprivate init(merging before: TaskDeckImportState, tasks: [TaskItem], sessions: [FocusSession]) {
        self.before = before
        after = TaskDeckImportState(tasks: tasks, sessions: sessions, active: nil,
                                    workspace: before.workspace, weeklyCommitments: before.weeklyCommitments)
        isLegacy = false
        isMerge = true
        focusGoalSeconds = nil
    }

    init(data: Data, before: TaskDeckImportState) throws {
        self.before = before
        switch try TaskDeckArchiveCodec.decode(data) {
        case let .archive(archive):
            isLegacy = false
            snapshotAt = archive.exportedAt
            focusGoalSeconds = archive.focusGoalSeconds
            focusBlock = archive.focusBlock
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
    static let supportedSchemas = 1...10
    static func encode(_ archive: TaskDeckArchive) throws -> Data {
        guard DeliveryProject.valid(archive.tasks), archive.tasks.allSatisfy(\.hasValidSchedule) else {
            throw TaskDatabaseError(operation: "Export JSON", message: "Invalid plan, reminder, deadline or repetition")
        }
        return try encoder.encode(archive)
    }

    static func decode(_ data: Data) throws -> TaskDeckImport {
        guard data.count <= 50 * 1_024 * 1_024 else {
            throw TaskDatabaseError(operation: "Import JSON", message: "File exceeds the 50 MB safety limit")
        }

        var decoded = try? decoder.decode(TaskDeckArchive.self, from: data)
        // A missing timestamp must never turn into the current time on import.
        if decoded == nil, var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           object["exportedAt"] == nil, object["activeFocus"] is [String: Any] {
            object["exportedAt"] = "1583-01-01T00:00:00Z"
            decoded = try decoder.decode(TaskDeckArchive.self, from: JSONSerialization.data(withJSONObject: object))
        }
        if let archive = decoded {
            guard supportedSchemas.contains(archive.schemaVersion) else { throw TaskDeckImportError.unsupportedSchema }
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
        guard DeliveryProject.valid(tasks), tasks.allSatisfy(\.hasValidSchedule) else {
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

// Manual sharing uses ordinary portable backups. Never treat absence as deletion:
// only a task carrying deletedAt can move an existing item into Trash, by choice.
enum TaskDeckMergeError: LocalizedError {
    case unstable, timer, unresolved, changed, duplicateSteps, overlap, cannotWrite, incompleteSeries, partialWrite, invalidChain
    case splitSeries(String), missingPrerequisites

    var errorDescription: String? {
        switch self {
        case .missingPrerequisites: return "Review the missing prerequisites or confirm keeping these tasks blocked."
        case .unstable: return "Use an exported TaskDeck backup with stable task and step IDs and creation dates."
        case .timer: return "Finish running or paused timers on both devices before sharing."
        case .unresolved: return "Choose a source for every field group or record."
        case .invalidChain: return "The selected repeat links form a cycle or share a successor. Review both copies."
        case .changed: return "The shared file changed. Select it again and review the latest contents."
        case .splitSeries(let title):
            return "Two open copies of a repeating task would remain. Keep the linked series or move the duplicate to Trash before merging. \(title)"
        case .duplicateSteps: return "The resulting tasks contain duplicate step IDs. Check both copies."
        case .overlap: return "Two devices recorded overlapping time. Correct the records before merging."
        case .incompleteSeries: return "Keep linked repeating tasks together or skip the entire chain."
        case .partialWrite: return "Partial merges only change this device. The shared file stays intact."
        case .cannotWrite: return "The shared file could not be safely updated. Export a new JSON file instead."
        }
    }
}

private extension TaskDeckArchiveCodec {
    // SQLite retains fractions of a second. Compare at archive precision without
    // rewriting unchanged native records or discarding their original timestamps.
    static func mergeData<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }
}

struct TaskDeckFileMerge {
    enum Choice: Hashable { case local, file }
    enum Part: String, CaseIterable {
        case title, notes, priority, direction, subtasks, plan, record

        static func group(for field: String) -> Part {
            switch field {
            case "title": return .title
            case "notes": return .notes
            case "priority": return .priority
            case "direction": return .direction
            case "subtasks": return .subtasks
            case "estimatedMinutes", "originalEstimatedMinutes", "dueAt", "plannedBlocks", "scheduleLocked",
                 "deadlineDay", "reminderEnabled", "reminderAt", "recurrence", "recurrenceInterval",
                 "recurrenceFromCompletion", "recurrenceAnchorDay", "seriesTiming", "project", "recurrenceOriginAt", "availableAt", "completedAt", "generatedNextTaskID":
                return .plan
            default: return .record
            }
        }
    }
    struct Conflict: Identifiable {
        let id: String
        let isTask: Bool
        let localTitle: String
        let fileTitle: String
        let localDeleted: Bool
        let fileDeleted: Bool
        let differences: [Difference]

        // A creation mismatch, a deletion or an unknown field blocks mixing records.
        var parts: [Part] {
            guard isTask, !localDeleted, !fileDeleted, !differences.isEmpty else { return [.record] }
            let available = Set(differences.map { Part.group(for: $0.field) })
            if available.contains(.record) { return [.record] }
            return Part.allCases.filter(available.contains)
        }

        func choiceID(_ part: Part) -> String {
            parts.count == 1 ? id : id + "/" + part.rawValue
        }

        func resolved(by choices: [String: Choice]) -> Bool {
            let keys = parts.map(choiceID)
            if keys.count == 1 { return choices[id] != nil }
            if choices[id] != nil { return !keys.contains { choices[$0] != nil } }
            return keys.allSatisfy { choices[$0] != nil }
        }

        func combining(_ local: TaskItem, _ file: TaskItem, choices: [String: Choice]) -> TaskItem {
            if let whole = choices[id] { return whole == .local ? local : file }
            // No common ancestor. Start with an intact plan, then apply independent
            // decisions. In particular, never splice successor IDs and completion.
            let available = Set(parts)
            func source(_ part: Part) -> TaskItem {
                available.contains(part) && choices[id + "/" + part.rawValue] == .file ? file : local
            }
            var combined = source(.plan)
            combined.title = source(.title).title
            combined.notes = source(.notes).notes
            combined.priority = source(.priority).priority
            combined.direction = source(.direction).direction
            combined.subtasks = source(.subtasks).subtasks
            return combined
        }
    }
    struct Difference {
        let field: String
        let local: String
        let file: String
    }

    struct ProjectChange: Identifiable {
        let local: DeliveryProject
        let file: DeliveryProject
        var id: String { "project-" + local.id.uuidString }
    }

    struct LinkReview {
        var missing = [String]()
        var include = Set<UUID>()
    }

    let projectChanges: [ProjectChange]
    let preview: TaskDeckImportPreview
    let conflicts: [Conflict]
    let newTasks: [TaskItem]
    let newSessions: [FocusSession]
    let localOnly: Int
    let identical: Int
    private let fileBudget: Int?

    init(data: Data, preview: TaskDeckImportPreview) throws {
        guard preview.before.active == nil, preview.after.active == nil else { throw TaskDeckMergeError.timer }
        // The old import path intentionally invents missing identifiers. Merging
        // such a list more than once would create duplicates instead of a union.
        struct Header: Decodable {
            struct Task: Decodable { let id: UUID; let createdAt: String }
            let schemaVersion: Int
            let tasks: [Task]
            let budgetMinutes: Int?
        }
        guard !preview.isLegacy, let header = try? JSONDecoder().decode(Header.self, from: data),
              TaskDeckArchiveCodec.supportedSchemas.contains(header.schemaVersion), header.tasks.map(\.id) == preview.after.tasks.map(\.id),
              (15...1440).contains(header.budgetMinutes ?? 480) else { throw TaskDeckMergeError.unstable }
        self.preview = preview
        fileBudget = header.budgetMinutes
        var changes: [Conflict] = []
        var matches = 0
        var retained = 0
        func compare<Record: Identifiable & Encodable>(
            _ local: [Record], _ file: [Record], tasks: Bool, title: (Record) -> String, deleted: (Record) -> Bool
        ) throws -> [Record] where Record.ID == UUID {
            let byID = Dictionary(uniqueKeysWithValues: local.map { ($0.id, $0) })
            var added: [Record] = []
            for incoming in file {
                guard let here = byID[incoming.id] else { added.append(incoming); continue }
                let first = try TaskDeckArchiveCodec.mergeData(here)
                let second = try TaskDeckArchiveCodec.mergeData(incoming)
                guard first != second else { matches += 1; continue }
                let left = try JSONSerialization.jsonObject(with: first) as? [String: Any] ?? [:]
                let right = try JSONSerialization.jsonObject(with: second) as? [String: Any] ?? [:]
                func format(_ value: Any?) throws -> String {
                    guard let value else { return "—" }
                    if let value = value as? String { return value }
                    let raw = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
                    return String(decoding: raw, as: UTF8.self)
                }
                let differences = try Set(left.keys).union(right.keys).sorted().compactMap { field -> Difference? in
                    let a = try format(left[field])
                    let b = try format(right[field])
                    return a == b ? nil : Difference(field: field, local: a, file: b)
                }
                changes.append(Conflict(
                    id: Self.key(tasks, incoming.id), isTask: tasks, localTitle: title(here), fileTitle: title(incoming),
                    localDeleted: deleted(here), fileDeleted: deleted(incoming), differences: differences
                ))
            }
            retained += local.count - (file.count - added.count)
            return added
        }
        // Shared metadata is reviewed once per project. Membership and prerequisites
        // stay attached to their individual plans.
        let here = Dictionary(preview.before.tasks.compactMap(\.project).map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        projectChanges = preview.after.tasks.compactMap { task in
            guard let file = task.project, let local = here[file.id], seen.insert(file.id).inserted,
                  file.name != local.name || file.deadlineAt != local.deadlineAt else { return nil }
            return ProjectChange(local: local, file: file)
        }
        let byID = Dictionary(uniqueKeysWithValues: preview.after.tasks.map { ($0.id, $0) })
        let normalizedLocal = preview.before.tasks.map { current -> TaskItem in
            guard let prior = current.project, let file = byID[current.id]?.project, prior.id == file.id else { return current }
            var item = current
            item.project?.name = file.name
            item.project?.deadlineAt = file.deadlineAt
            return item
        }
        newTasks = try compare(normalizedLocal, preview.after.tasks, tasks: true, title: { $0.title }, deleted: { $0.isDeleted })
        newSessions = try compare(preview.before.sessions, preview.after.sessions, tasks: false, title: { $0.taskTitle }, deleted: { _ in false })
        conflicts = changes
        localOnly = retained
        identical = matches
    }

    private static func key(_ task: Bool, _ id: UUID) -> String {
        (task ? "task-" : "session-") + id.uuidString
    }

    private func mergedTasks(_ choices: [String: Choice], excludingTasks: Set<UUID>) -> [TaskItem] {
        let byID = Dictionary(uniqueKeysWithValues: conflicts.map { ($0.id, $0) })
        let incoming = Dictionary(uniqueKeysWithValues: preview.after.tasks.map { ($0.id, $0) })
        let accepted = newTasks.filter { !excludingTasks.contains($0.id) }
        return preview.before.tasks.map { item in
            guard let conflict = byID[Self.key(true, item.id)], let file = incoming[item.id] else { return item }
            return conflict.combining(item, file, choices: choices)
        } + accepted
    }

    func projectReview(_ choices: [String: Choice], excludingTasks: Set<UUID>) -> LinkReview {
        projectReview(for: mergedTasks(choices, excludingTasks: excludingTasks))
    }

    private func projectReview(for tasks: [TaskItem]) -> LinkReview {
        let records = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let additions = Dictionary(uniqueKeysWithValues: newTasks.map { ($0.id, $0) })
        var review = LinkReview()
        func include(_ id: UUID, project: UUID) {
            guard records[id] == nil, let item = additions[id], !item.isDeleted,
                  let step = item.project, step.id == project, review.include.insert(id).inserted else { return }
            // A selected prerequisite may require an omitted ancestor.
            for prior in step.requires { include(prior, project: project) }
        }
        for task in tasks where !task.isDeleted {
            guard let step = task.project else { continue }
            for id in step.requires {
                let prior = records[id]
                if prior?.project?.id == step.id && prior?.isDeleted == false { continue }
                let title = prior?.title ?? additions[id]?.title ?? String(id.uuidString.prefix(8))
                review.missing.append(task.title + " ← " + title)
                include(id, project: step.id)
            }
        }
        return review
    }

    func resolve(_ choices: [String: Choice], excludingTasks: Set<UUID> = [],
                 excludingSessions: Set<UUID> = [], keepBlocked: Bool = false) throws -> TaskDeckImportPreview {
        guard conflicts.allSatisfy({ $0.resolved(by: choices) }),
              projectChanges.allSatisfy({ choices[$0.id] != nil }) else { throw TaskDeckMergeError.unresolved }
        let headers = Dictionary(uniqueKeysWithValues: projectChanges.map {
            ($0.local.id, choices[$0.id] == .file ? $0.file : $0.local)
        })
        var tasks = mergedTasks(choices, excludingTasks: excludingTasks)
        for index in tasks.indices {
            guard let item = tasks[index].project, let source = headers[item.id] else { continue }
            tasks[index].project?.name = source.name
            tasks[index].project?.deadlineAt = source.deadlineAt
        }
        guard keepBlocked || projectReview(for: tasks).missing.isEmpty else { throw TaskDeckMergeError.missingPrerequisites }
        if !excludingTasks.isEmpty {
            let accepted = newTasks.filter { !excludingTasks.contains($0.id) }
            let selected = Set(accepted.map(\.id))
            for task in tasks {
                if let next = task.generatedNextTaskID, excludingTasks.contains(next) {
                    throw TaskDeckMergeError.incompleteSeries
                }
            }
            for task in newTasks where excludingTasks.contains(task.id) {
                if let next = task.generatedNextTaskID, selected.contains(next) {
                    throw TaskDeckMergeError.incompleteSeries
                }
            }
        }
        try checkSeries(tasks)
        let steps = tasks.flatMap { $0.subtasks.map(\.id) }
        guard Set(steps).count == steps.count else { throw TaskDeckMergeError.duplicateSteps }
        let chosenSessions = Dictionary(uniqueKeysWithValues: preview.after.sessions.compactMap { row in
            choices[Self.key(false, row.id)] == .file ? (row.id, row) : nil
        })
        let sessions = preview.before.sessions.map { chosenSessions[$0.id] ?? $0 }
            + newSessions.filter { !excludingSessions.contains($0.id) }
        let warnings = historyWarnings(choices)
        guard warnings.allSatisfy({ !$0.value.replacing && excludingSessions.contains($0.key) }) else {
            throw TaskDeckMergeError.overlap
        }
        let result = TaskDeckImportPreview(merging: preview.before, tasks: tasks, sessions: sessions)
        // Validate the complete union, including the 50 MB limit, before committing.
        _ = try TaskDeckArchiveCodec.decode(archiveData(result))
        return result
    }

    // Independent completions of the same occurrence create different UUIDs.
    // A record choice alone must not silently leave two live repeat chains.
    private func checkSeries(_ merged: [TaskItem]) throws {
        let local = Dictionary(uniqueKeysWithValues: preview.before.tasks.map { ($0.id, $0) })
        let result = Dictionary(uniqueKeysWithValues: merged.map { ($0.id, $0) })
        // Two valid snapshots can produce an invalid chain when mixed. A missing
        // permanent deletion is tolerated, but retained nodes must form paths.
        var linked = Set<UUID>()
        for row in merged {
            if let next = row.generatedNextTaskID, result[next] != nil, !linked.insert(next).inserted {
                throw TaskDeckMergeError.invalidChain
            }
        }
        var checked = Set<UUID>()
        for head in merged where !linked.contains(head.id) {
            var next: UUID? = head.id
            while let key = next, let item = result[key], checked.insert(key).inserted {
                next = item.generatedNextTaskID
            }
        }
        guard checked.count == merged.count else { throw TaskDeckMergeError.invalidChain }
        func openTask(_ id: UUID?) -> UUID? {
            var next = id
            var visited = Set<UUID>()
            while let key = next, visited.insert(key).inserted, let item = result[key] {
                if !item.isCompleted && !item.isDeleted { return key }
                next = item.generatedNextTaskID
            }
            return nil
        }
        for incoming in preview.after.tasks {
            guard let here = local[incoming.id], let parent = result[incoming.id],
                  here.generatedNextTaskID != incoming.generatedNextTaskID else { continue }
            let retained = parent.generatedNextTaskID
            let other = retained == here.generatedNextTaskID ? incoming.generatedNextTaskID : here.generatedNextTaskID
            guard let extra = openTask(other) else { continue }
            if let current = openTask(retained), current != extra {
                throw TaskDeckMergeError.splitSeries(parent.title)
            }
            if retained == nil && !parent.isDeleted && !parent.isCompleted && parent.recurrence != .none {
                throw TaskDeckMergeError.splitSeries(parent.title)
            }
        }
    }

    struct HistoryWarning {
        let incoming: FocusSession
        let local: FocusSession
        let duplicate: Bool
        let replacing: Bool
    }

    // Existing overlaps within one archive are allowed. Only compare opposite
    // sides of the chosen union, at the whole-second precision of portable data.
    // Include unchecked additions so the preview can explain them in advance.
    func historyWarnings(_ choices: [String: Choice]) -> [UUID: HistoryWarning] {
        struct Slot: Hashable {
            let task: UUID
            let start: Double
            let end: Double
            init(_ row: FocusSession) {
                task = row.taskID
                start = floor(row.startedAt.timeIntervalSince1970)
                end = floor(row.endedAt.timeIntervalSince1970)
            }
        }
        let local = Dictionary(uniqueKeysWithValues: preview.before.sessions.map { ($0.id, Slot($0)) })
        let file = Dictionary(uniqueKeysWithValues: preview.after.sessions.map { ($0.id, Slot($0)) })
        func changed(_ id: UUID) -> Bool {
            local[id]?.start != file[id]?.start || local[id]?.end != file[id]?.end
        }
        let retained = preview.before.sessions.filter {
            changed($0.id) && (file[$0.id] == nil || choices[Self.key(false, $0.id)] != .file)
        }.sorted { $0.startedAt < $1.startedAt }
        let incoming = preview.after.sessions.filter {
            changed($0.id) && (local[$0.id] == nil || choices[Self.key(false, $0.id)] == .file)
        }.sorted { $0.endedAt < $1.endedAt }
        // In order of file end time, keep the furthest local end seen so far.
        var index = 0
        var latest: FocusSession?
        var exact = [Slot: FocusSession]()
        var result = [UUID: HistoryWarning]()
        for row in incoming {
            let slot = Slot(row)
            guard slot.end > slot.start else { continue }
            while index < retained.count {
                let other = retained[index]
                let span = Slot(other)
                guard span.start < slot.end else { break }
                index += 1
                guard span.end > span.start else { continue }
                exact[span] = other
                if latest == nil || other.endedAt > latest!.endedAt { latest = other }
            }
            guard let witness = exact[slot] ?? latest, Slot(witness).end > slot.start else { continue }
            result[row.id] = HistoryWarning(incoming: row, local: witness, duplicate: exact[slot] != nil,
                                            replacing: local[row.id] != nil)
        }
        return result
    }

    func sharedData(_ result: TaskDeckImportPreview) throws -> Data {
        // Omitting file-only additions is a local filter, never a request to delete them.
        let tasks = Set(result.after.tasks.map(\.id))
        let sessions = Set(result.after.sessions.map(\.id))
        guard newTasks.allSatisfy({ tasks.contains($0.id) }),
              newSessions.allSatisfy({ sessions.contains($0.id) }) else { throw TaskDeckMergeError.partialWrite }
        return try archiveData(result)
    }

    private func archiveData(_ result: TaskDeckImportPreview) throws -> Data {
        let archive = TaskDeckArchive(tasks: result.after.tasks, focusSessions: result.after.sessions, activeFocus: nil)
        let data = try TaskDeckArchiveCodec.encode(archive)
        // The portable web preference belongs to the source, never to this Mac.
        guard let fileBudget, var json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return data }
        json["budgetMinutes"] = fileBudget
        return try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

// Access is scoped to a single user selection. A changed, missing or redirected
// file never becomes a new destination. Coordinate with document providers too.
enum TaskDeckSharedFile {
    static func read(_ url: URL) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= 50 * 1024 * 1024 else {
            throw TaskDeckMergeError.unstable
        }
        return try Data(contentsOf: url)
    }

    static func check(_ url: URL, expected: Data) throws {
        guard try read(url) == expected else { throw TaskDeckMergeError.changed }
    }

    static func update(_ url: URL, expected: Data, data: Data) throws {
        // Local files can be locked directly. Cloud document providers also
        // need the system coordinator to arbitrate their replace operations.
        guard try url.resourceValues(forKeys: [.isUbiquitousItemKey]).isUbiquitousItem == true else {
            return try commit(url, expected: expected, data: data)
        }
        let coordinator = NSFileCoordinator()
        var coordination: NSError?
        var outcome: Result<Void, Error>?
        coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordination) { target in
            outcome = Result {
                guard target.standardizedFileURL == url.standardizedFileURL else { throw TaskDeckMergeError.changed }
                try commit(target, expected: expected, data: data)
            }
        }
        if let coordination { throw coordination }
        guard let outcome else { throw TaskDeckMergeError.cannotWrite }
        try outcome.get()
    }

    private static func commit(_ target: URL, expected: Data, data: Data) throws {
        let fd = open(target.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw TaskDeckMergeError.cannotWrite }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw TaskDeckMergeError.cannotWrite }
        try check(target, expected: expected)
        let backup = target.deletingLastPathComponent()
            .appendingPathComponent("TaskDeck-before-merge-" + UUID().uuidString + ".json")
        try expected.write(to: backup, options: .withoutOverwriting)
        try check(target, expected: expected)
        try data.write(to: target, options: .atomic)
    }
}
