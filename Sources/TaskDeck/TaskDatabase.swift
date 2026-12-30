import Foundation
import SQLite3

struct TaskDatabaseError: LocalizedError {
    let operation: String
    let message: String

    var errorDescription: String? { "\(operation): \(message)" }
}

struct DatabaseBackupInfo: Identifiable, Equatable, Sendable {
    let url: URL
    let createdAt: Date
    let size: Int64
    let taskCount: Int?
    let focusSessionCount: Int?
    let validationError: String?
    var timer: ActiveFocus? = nil
    var goal: FocusGoal? = nil

    var id: URL { url }
    var isValid: Bool { validationError == nil }
}

final class TaskDatabase {
    let url: URL
    let backupDirectory: URL
    let wasCreated: Bool

    private let fileManager: FileManager
    private let isReadOnly: Bool
    private let backupLimit = 30
    private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(
        url: URL,
        backupDirectory: URL? = nil,
        readOnly: Bool = false,
        fileManager: FileManager = .default
    ) throws {
        self.url = url
        self.backupDirectory = backupDirectory
            ?? url.deletingLastPathComponent().appendingPathComponent("Backups/Database", isDirectory: true)
        self.fileManager = fileManager
        isReadOnly = readOnly
        wasCreated = !fileManager.fileExists(atPath: url.path)

        if readOnly {
            guard !wasCreated else {
                throw TaskDatabaseError(operation: "Open SQLite", message: "Read-only database does not exist")
            }
            try withConnection { database in
                try configure(database)
            }
            return
        }

        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try withConnection { database in
            try configure(database)
            try createSchema(database)
            try migrateSchema(database)
        }
    }

    func loadTasks() throws -> [TaskItem] {
        try withConnection { database in
            try configure(database)
            return try readTasks(database)
        }
    }

    func taskCount() throws -> Int {
        try withConnection { database in
            try configure(database)
            return try scalarInt(database, sql: "SELECT COUNT(*) FROM tasks")
        }
    }

    func focusSessionCount() throws -> Int {
        try withConnection { database in
            try configure(database)
            return try scalarInt(database, sql: "SELECT COUNT(*) FROM focus_sessions")
        }
    }

    func listBackups() throws -> [DatabaseBackupInfo] {
        guard fileManager.fileExists(atPath: backupDirectory.path) else { return [] }
        let urls = try fileManager.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        return urls
            .filter { $0.pathExtension == "sqlite3" }
            .map { backupInfo(for: $0) }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func restoreBackup(at backupURL: URL, reviewed: DatabaseBackupInfo? = nil, choice: SnapshotChoice = .pause) throws {
        try requireWritable()
        let candidate = backupURL.standardizedFileURL
        let root = backupDirectory.standardizedFileURL
        guard candidate.deletingLastPathComponent() == root,
              candidate.pathExtension == "sqlite3",
              fileManager.fileExists(atPath: candidate.path) else {
            throw TaskDatabaseError(operation: "Restore backup", message: "The selected file is not a TaskDeck database backup")
        }
        try validateDatabase(at: candidate)

        // Stage the selected file before creating any backup. At the retention
        // limit, the next backup can prune the very file being restored.
        let temporaryURL = url.deletingLastPathComponent()
            .appendingPathComponent("TaskDeck-restore-\(UUID().uuidString).sqlite3")
        defer { try? fileManager.removeItem(at: temporaryURL) }
        try copyDatabase(from: candidate, to: temporaryURL)

        let staged = try TaskDatabase(
            url: temporaryURL,
            backupDirectory: backupDirectory,
            fileManager: fileManager
        )
        try staged.withConnection { database in
            try staged.configure(database)
            var goal = try staged.backupGoal(database)
            if let reviewed {
                let old = try staged.readActiveFocus(database)
                let current = backupInfo(for: candidate)
                guard old == reviewed.timer, goal == reviewed.goal, current == reviewed else {
                    throw TaskDeckImportError.stalePreview
                }
                if let old, !old.isPaused {
                    let snapshot = TimerSnapshot(active: old, capturedAt: reviewed.createdAt, now: Date())
                    let (updated, segment) = try snapshot.resolve(choice)
                    if let segment { try staged.insertFocusSession(segment, in: database) }
                    try staged.writeActiveFocus(updated, in: database)
                }
            }
            try staged.resetFocusWorkspace(database, restoringBackup: true)
            if goal != nil {
                goal?.workspace = try staged.readFocusWorkspace(database)
                try staged.writeFocusGoal(goal, in: database)
            }
        }
        try validateDatabase(at: temporaryURL)
        _ = try staged.loadTasks()
        _ = try staged.loadFocusSessions()
        _ = try staged.loadActiveFocus()

        try withConnection { database in
            try configure(database)
            try createBackup(from: database, reason: "before-restore")
        }

        _ = try fileManager.replaceItemAt(
            url,
            withItemAt: temporaryURL,
            backupItemName: nil,
            options: [.usingNewMetadataOnly]
        )
        try withConnection { database in
            try configure(database)
            try createSchema(database)
            try migrateSchema(database)
        }
    }

    func hasMigrationMarker(_ key: String) throws -> Bool {
        try withConnection { database in
            try configure(database)
            let statement = try prepare(database, sql: "SELECT COUNT(*) FROM metadata WHERE key = ?")
            defer { sqlite3_finalize(statement) }
            try bind(key, to: statement, at: 1, database: database)
            guard sqlite3_step(statement) == SQLITE_ROW else {
                throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
            }
            return sqlite3_column_int(statement, 0) > 0
        }
    }

    func markMigration(_ key: String) throws {
        try modify(reason: "migration-marker") { database in
            let statement = try prepare(database, sql: "INSERT OR REPLACE INTO metadata (key, value) VALUES (?, '1')")
            defer { sqlite3_finalize(statement) }
            try bind(key, to: statement, at: 1, database: database)
            try stepDone(database, statement: statement)
        }
    }

    func replaceTasks(_ tasks: [TaskItem], reason: String = "tasks", replacingWorkspace: Bool = false) throws {
        try requireWritable()
        try modify(reason: reason) { database in
            try syncTasks(tasks, in: database, replacingAll: false)
            if replacingWorkspace { try resetFocusWorkspace(database) }
        }
    }

    @discardableResult
    func mutateTasks(
        reason: String,
        finishingFocus: (taskID: UUID, at: Date)? = nil,
        unlessFocusing: UUID? = nil,
        _ mutation: (inout [TaskItem]) throws -> Bool
    ) throws -> Bool {
        try requireWritable()
        return try withConnection { database in
            try configure(database)
            try createBackup(from: database, reason: reason)
            try execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
            do {
                // The active timer may have changed since the menu opened.
                if let unlessFocusing, try readActiveFocus(database)?.taskID == unlessFocusing {
                    try execute(database, sql: "COMMIT")
                    return false
                }
                var tasks = try readTasks(database)
                let changed = try mutation(&tasks)
                if changed {
                    try syncTasks(tasks, in: database, replacingAll: false)
                    if let finishingFocus,
                       let active = try readActiveFocus(database),
                       active.taskID == finishingFocus.taskID {
                        try finishActiveFocus(active, at: finishingFocus.at, in: database)
                    }
                }
                try execute(database, sql: "COMMIT")
                return changed
            } catch {
                try? execute(database, sql: "ROLLBACK")
                throw error
            }
        }
    }

    struct ScheduleState: Equatable {
        let tasks: [TaskItem]
        let sessions: [FocusSession]
        let active: ActiveFocus?
        let workspace: String?
    }

    private func readScheduleState(_ database: OpaquePointer) throws -> ScheduleState {
        try ScheduleState(tasks: readTasks(database), sessions: readFocusSessions(database), active: readActiveFocus(database),
                          workspace: readFocusWorkspace(database))
    }

    func loadScheduleState() throws -> ScheduleState {
        try withConnection(readOnly: true) { database in
            try execute(database, sql: "BEGIN DEFERRED TRANSACTION")
            defer { try? execute(database, sql: "ROLLBACK") }
            return try readScheduleState(database)
        }
    }

    private func readWeeklyCommitments(_ database: OpaquePointer) throws -> String? {
        let statement = try prepare(database, sql: "SELECT value FROM metadata WHERE key = 'weekly_commitments_v1'")
        defer { sqlite3_finalize(statement) }
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return text(statement, 0)
        case SQLITE_DONE: return nil
        default: throw TaskDatabaseError(operation: "Read weekly commitments", message: String(cString: sqlite3_errmsg(database)))
        }
    }

    func weeklyCommitmentData() throws -> String? {
        try withConnection(readOnly: true) { try readWeeklyCommitments($0) }
    }

    // Recheck the proposed week and current workspace while holding the writer lock.
    func updateWeeklyCommitments(workspace: String?, update: (String?, [TaskItem]) throws -> String) throws {
        try modify(reason: nil) { database in
            guard try readFocusWorkspace(database) == workspace else { throw TaskDeckImportError.stalePreview }
            let value = try update(readWeeklyCommitments(database), readTasks(database))
            _ = try backupUnderWriteLock(reason: "weekly-commitment")
            let sql = "INSERT OR REPLACE INTO metadata (key, value) VALUES ('weekly_commitments_v1', ?)"
            let statement = try prepare(database, sql: sql)
            defer { sqlite3_finalize(statement) }
            try bind(value, to: statement, at: 1, database: database)
            try stepDone(database, statement: statement)
        }
    }

    func applyBatch(expected: ScheduleState, replacements: [TaskItem]) throws -> [TaskItem] {
        try requireWritable()
        return try modify(reason: nil) { database in
            let snapshot = try readScheduleState(database)
            guard snapshot == expected, !replacements.isEmpty,
                  Set(replacements.map(\.id)).count == replacements.count else {
                throw TaskDatabaseError(operation: "Batch edit", message: "Review the latest tasks before editing")
            }
            let changes = Dictionary(uniqueKeysWithValues: replacements.map { ($0.id, $0) })
            let eligible = Set(snapshot.tasks.filter {
                !$0.isDeleted && !$0.isCompleted && $0.id != snapshot.active?.taskID
            }.map(\.id))
            guard eligible.isSuperset(of: changes.keys),
                  replacements.allSatisfy({ !$0.isDeleted && !$0.isCompleted && $0.hasValidScheduleFields }) else {
                throw TaskDatabaseError(operation: "Batch edit", message: "Selection changed")
            }
            let backup = try backupUnderWriteLock(reason: "batch-edit")
            try validateDatabase(at: backup)
            try syncTasks(snapshot.tasks.map { changes[$0.id] ?? $0 }, in: database, replacingAll: false)
            return try readTasks(database)
        }
    }

    // Validate the preview or undo under the same lock that updates the dates.
    // Neither a failed validation nor a partial batch can change the plan.
    func updateSchedule(reason: String, changes: (ScheduleState) throws -> [TaskItem]) throws -> [TaskItem] {
        try modify(reason: nil) { database in
            let snapshot = try readScheduleState(database)
            let moved = try changes(snapshot)
            guard !moved.isEmpty else { return snapshot.tasks }
            let backup = try backupUnderWriteLock(reason: reason)
            try validateDatabase(at: backup)
            let statement = try prepare(database, sql: """
                UPDATE tasks SET due_at = ?, planned_blocks = ?, schedule_locked = ?, recurrence_anchor_day = ?, recurrence_origin_at = ? WHERE id = ? AND completed_at IS NULL AND deleted_at IS NULL
                """)
            defer { sqlite3_finalize(statement) }
            for task in moved {
                sqlite3_reset(statement)
                bind(task.dueAt, to: statement, at: 1)
                try bindBlocks(task, to: statement, at: 2, database: database)
                if let anchor = task.recurrenceAnchorDay { sqlite3_bind_int(statement, 4, Int32(anchor)) }
                else { sqlite3_bind_null(statement, 4) }
                bind(task.recurrenceOriginAt, to: statement, at: 5)
                try bind(task.id.uuidString, to: statement, at: 6, database: database)
                try stepDone(database, statement: statement)
                guard sqlite3_changes(database) == 1 else {
                    throw TaskDatabaseError(operation: "Update schedule", message: "Task changed during scheduling")
                }
            }
            return try readTasks(database)
        }
    }

    /// Finish the matching timer under the task write lock. A concurrent
    /// pause, switch or finish must never be overwritten by a stale widget.
    private func finishActiveFocus(_ active: ActiveFocus, at now: Date, in database: OpaquePointer) throws {
        let statement = try prepare(database, sql: """
        SELECT COALESCE(SUM(duration_seconds), 0) FROM focus_sessions
        WHERE task_id = ? AND started_at >= ?
        """)
        defer { sqlite3_finalize(statement) }
        try bind(active.taskID.uuidString, to: statement, at: 1, database: database)
        sqlite3_bind_double(statement, 2, active.initiatedAt.timeIntervalSince1970)
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw TaskDatabaseError(operation: "Read focus duration", message: String(cString: sqlite3_errmsg(database)))
        }
        let recorded = Int(sqlite3_column_int64(statement, 0))
        for session in active.finalSessions(at: now, alreadyRecordedSeconds: recorded) {
            try insertFocusSession(session, in: database)
        }
        try execute(database, sql: "DELETE FROM focus_runtime WHERE singleton_id = 1; DELETE FROM metadata WHERE key = 'focus_goal_v1'")
    }

    func loadFocusSessions() throws -> [FocusSession] {
        try withConnection { database in
            try configure(database)
            return try readFocusSessions(database)
        }
    }

    func loadActiveFocus() throws -> ActiveFocus? {
        try withConnection { database in
            try configure(database)
            return try readActiveFocus(database)
        }
    }

    func hasFocusData() throws -> Bool {
        try withConnection { database in
            try configure(database)
            let sessionCount = try scalarInt(database, sql: "SELECT COUNT(*) FROM focus_sessions")
            let runtimeCount = try scalarInt(database, sql: "SELECT COUNT(*) FROM focus_runtime")
            return sessionCount > 0 || runtimeCount > 0
        }
    }

    func replaceFocus(
        sessions: [FocusSession],
        active: ActiveFocus?,
        reason: String = "focus"
    ) throws {
        try requireWritable()
        try modify(reason: reason) { database in
            try writeFocus(sessions: sessions, active: active, in: database)
        }
    }

    /// Recheck the original row, the timer and all conflicting intervals together
    /// under the write lock. Publish a transaction snapshot only after commit.
    func applyRecord(
        _ request: FocusRecordRequest, now: Date, calendar: Calendar
    ) throws -> (sessions: [FocusSession], active: ActiveFocus?, change: FocusRecordChange?) {
        try modify(reason: nil) { database in
            let sessions = try readFocusSessions(database)
            let active = try readActiveFocus(database)
            let change = try request.resolve(
                sessions: sessions, active: active, workspace: readFocusWorkspace(database),
                now: now, calendar: calendar
            ) { id in
                try readTasks(database).first { $0.id == id }
            }
            guard let change else { return (sessions, active, nil) }
            // Rejected submissions must not displace useful backups. Under
            // BEGIN IMMEDIATE a separate reader can copy the committed state
            // while another writer cannot slip in between validation and save.
            _ = try backupUnderWriteLock(reason: "focus-record")
            try writeRecord(change, in: database)
            let saved = try readFocusSessions(database)
            let id = change.after?.id ?? change.before?.id
            guard saved.first(where: { $0.id == id }) == change.after else { throw FocusRecordError.stale }
            return (saved, active, change)
        }
    }

    /// Read the timer, goal, session rows and undo marker from the same SQLite snapshot.
    func loadFocusState() throws -> (sessions: [FocusSession], active: ActiveFocus?, workspace: String?, goal: FocusGoal?) {
        try withConnection { database in
            try configure(database)
            try execute(database, sql: "BEGIN DEFERRED TRANSACTION")
            defer { try? execute(database, sql: "ROLLBACK") }
            let active = try readActiveFocus(database)
            let workspace = try readFocusWorkspace(database)
            return try (readFocusSessions(database), active, workspace,
                        readFocusGoal(database, active: active, workspace: workspace))
        }
    }

    @discardableResult
    func saveActiveFocus(
        _ active: ActiveFocus,
        matching expected: ActiveFocus?,
        reason: String,
        expectedTask: TaskItem? = nil,
        goal: FocusGoal? = nil
    ) throws -> Bool {
        try modify(reason: reason) { database in
            let persisted = try readActiveFocus(database)
            guard focusIdentityMatches(persisted, expected) else { return false }
            if let expectedTask {
                guard active.taskID == expectedTask.id, try readTasks(database).contains(expectedTask) else { return false }
            }
            try writeActiveFocus(active, in: database)
            if expected == nil {
                if let goal, try !goal.matches(active, in: readFocusWorkspace(database)) {
                    throw TaskDeckImportError.stalePreview
                }
                try writeFocusGoal(goal, in: database)
            }
            return true
        }
    }

    @discardableResult
    func pauseFocus(
        _ session: FocusSession?,
        active updated: ActiveFocus,
        matching expected: ActiveFocus,
        reason: String = "focus-pause"
    ) throws -> Bool {
        try modify(reason: reason) { database in
            guard focusIdentityMatches(try readActiveFocus(database), expected) else { return false }
            if let session { try insertFocusSession(session, in: database) }
            try writeActiveFocus(updated, in: database)
            return true
        }
    }

    @discardableResult
    func finishFocus(
        _ session: FocusSession,
        matching expected: ActiveFocus,
        reason: String = "focus-finish"
    ) throws -> Bool {
        try finishFocus([session], matching: expected, note: session.note, reason: reason)
    }

    @discardableResult
    func finishFocus(
        _ sessions: [FocusSession],
        matching expected: ActiveFocus,
        note: String? = nil,
        remainingMinutes: Int? = nil,
        reason: String = "focus-finish"
    ) throws -> Bool {
        try modify(reason: reason) { database in
            guard focusIdentityMatches(try readActiveFocus(database), expected) else { return false }
            if remainingMinutes != nil, try readActiveFocus(database) != expected {
                throw TaskDeckImportError.stalePreview
            }
            let normalizedNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let savedNote = normalizedNote.flatMap { $0.isEmpty ? nil : $0 }
            for (index, session) in sessions.enumerated() {
                let value = index == sessions.indices.last && savedNote != nil
                    ? session.withNote(savedNote)
                    : session
                try insertFocusSession(value, in: database)
            }
            // Commit the final segment and its revised estimate in one transaction.
            if let remainingMinutes {
                var tasks = try readTasks(database)
                guard let index = tasks.firstIndex(where: { $0.id == expected.taskID }) else {
                    throw TaskDeckImportError.stalePreview
                }
                tasks[index] = try tasks[index].revisingRemainingMinutes(remainingMinutes, sessions: readFocusSessions(database))
                try syncTasks(tasks, in: database, replacingAll: false)
            }
            if sessions.isEmpty, let savedNote {
                try attachNoteToLatestSession(
                    savedNote,
                    taskID: expected.taskID,
                    since: expected.initiatedAt,
                    in: database
                )
            }
            try execute(database, sql: "DELETE FROM focus_runtime WHERE singleton_id = 1; DELETE FROM metadata WHERE key = 'focus_goal_v1'")
            return true
        }
    }

    @discardableResult
    func switchFocus(
        from expected: ActiveFocus,
        finalSessions: [FocusSession],
        to newActive: ActiveFocus,
        reason: String = "focus-switch"
    ) throws -> Bool {
        try modify(reason: reason) { database in
            guard focusIdentityMatches(try readActiveFocus(database), expected) else { return false }
            for session in finalSessions { try insertFocusSession(session, in: database) }
            try writeActiveFocus(newActive, in: database)
            try writeFocusGoal(nil, in: database)
            return true
        }
    }

    @discardableResult
    func discardActiveFocus(
        matching expected: ActiveFocus,
        reason: String = "focus-discard"
    ) throws -> Bool {
        try modify(reason: reason) { database in
            guard focusIdentityMatches(try readActiveFocus(database), expected) else { return false }
            let deleteSessions = try prepare(database, sql: """
            DELETE FROM focus_sessions
            WHERE task_id = ? AND started_at >= ?
            """)
            defer { sqlite3_finalize(deleteSessions) }
            try bind(expected.taskID.uuidString, to: deleteSessions, at: 1, database: database)
            sqlite3_bind_double(deleteSessions, 2, expected.initiatedAt.timeIntervalSince1970)
            try stepDone(database, statement: deleteSessions)
            try execute(database, sql: "DELETE FROM focus_runtime WHERE singleton_id = 1; DELETE FROM metadata WHERE key = 'focus_goal_v1'")
            return true
        }
    }

    func previewImport(_ data: Data) throws -> TaskDeckImportPreview {
        let before = try withConnection(readOnly: true) { database in
            try execute(database, sql: "BEGIN DEFERRED TRANSACTION")
            defer { try? execute(database, sql: "ROLLBACK") }
            return try readImportState(database)
        }
        return try TaskDeckImportPreview(data: data, before: before)
    }

    private func readImportState(_ database: OpaquePointer) throws -> TaskDeckImportState {
        try TaskDeckImportState(
            tasks: readTasks(database), sessions: readFocusSessions(database), active: readActiveFocus(database),
            workspace: readFocusWorkspace(database), weeklyCommitments: readWeeklyCommitments(database)
        )
    }

    func applyImport(_ incoming: TaskDeckImportPreview) throws {
        let preview = try incoming.resolvingTimer(.pause)
        try modify(reason: nil) { database in
            let current = try readImportState(database)
            if current.active != nil { throw TaskDeckImportError.destinationTimer }
            guard current == preview.before else { throw TaskDeckImportError.stalePreview }

            // The writer lock freezes the reviewed workspace. Back up its committed
            // state through a second, read-only connection before replacing any rows.
            if preview.isMerge && current == preview.after { return }
            let reason = preview.isMerge ? "file-merge" : (preview.isLegacy ? "legacy-json-import" : "json-import")
            do {
                let backup = try backupUnderWriteLock(reason: reason)
                try validateDatabase(at: backup)
            } catch {
                throw TaskDeckImportError.backupFailed(error.localizedDescription)
            }
            try syncTasks(preview.after.tasks, in: database, replacingAll: !preview.isLegacy)
            if preview.isLegacy {
                try resetFocusWorkspace(database)
            } else {
                try writeFocus(sessions: preview.after.sessions, active: preview.after.active, in: database,
                               replacingWorkspace: !preview.isMerge)
                if let active = preview.after.active, let seconds = preview.focusGoalSeconds {
                    var goal = FocusGoal(workspace: try readFocusWorkspace(database), taskID: active.taskID,
                                         initiatedAt: active.initiatedAt, seconds: seconds)
                    if let block = preview.focusBlock, block.matches(active, goal: seconds, tasks: preview.after.tasks) {
                        goal.block = .init(part: ScheduledPart(startAt: block.startAt, minutes: block.minutes),
                                           number: block.number, count: block.count)
                    }
                    try writeFocusGoal(goal, in: database)
                }
            }
        }
    }

    func replaceAll(
        tasks: [TaskItem],
        sessions: [FocusSession],
        active: ActiveFocus?,
        reason: String = "json-import"
    ) throws {
        try requireWritable()
        try modify(reason: reason) { database in
            try syncTasks(tasks, in: database, replacingAll: true)
            try writeFocus(sessions: sessions, active: active, in: database)
        }
    }

    private func modify<T>(reason: String?, changes: (OpaquePointer) throws -> T) throws -> T {
        try requireWritable()
        return try withConnection { database in
            try configure(database)
            if let reason { try createBackup(from: database, reason: reason) }
            try execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
            do {
                let result = try changes(database)
                try execute(database, sql: "COMMIT")
                return result
            } catch {
                try? execute(database, sql: "ROLLBACK")
                throw error
            }
        }
    }

    private func withConnection<T>(readOnly: Bool = false, _ body: (OpaquePointer) throws -> T) throws -> T {
        var database: OpaquePointer?
        let flags = isReadOnly || readOnly
            ? SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
            : SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(url.path, &database, flags, nil) == SQLITE_OK, let database else {
            let message = database.map { String(cString: sqlite3_errmsg($0)) } ?? "Could not open database"
            if let database { sqlite3_close(database) }
            throw TaskDatabaseError(operation: "Open SQLite", message: message)
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 5_000)
        return try body(database)
    }

    private func configure(_ database: OpaquePointer) throws {
        try execute(database, sql: "PRAGMA foreign_keys = ON")
        if !isReadOnly {
            try execute(database, sql: "PRAGMA journal_mode = DELETE")
            try execute(database, sql: "PRAGMA synchronous = FULL")
        }
    }

    private func requireWritable() throws {
        guard !isReadOnly else {
            throw TaskDatabaseError(operation: "Write SQLite", message: "Database was opened read-only")
        }
    }

    private func createSchema(_ database: OpaquePointer) throws {
        try execute(database, sql: """
        CREATE TABLE IF NOT EXISTS tasks (
            id TEXT PRIMARY KEY NOT NULL,
            direction TEXT NOT NULL,
            title TEXT NOT NULL,
            notes TEXT NOT NULL,
            estimated_minutes INTEGER NOT NULL,
            priority TEXT NOT NULL,
            due_at REAL,
            reminder_enabled INTEGER NOT NULL,
            recurrence TEXT NOT NULL,
            created_at REAL NOT NULL,
            completed_at REAL,
            generated_next_task_id TEXT,
            deleted_at REAL,
            original_estimated_minutes INTEGER,
            deadline_day TEXT,
            recurrence_interval INTEGER NOT NULL DEFAULT 1,
            recurrence_from_completion INTEGER NOT NULL DEFAULT 0,
            reminder_at REAL,
            planned_blocks TEXT,
            schedule_locked INTEGER NOT NULL DEFAULT 0,
            recurrence_anchor_day INTEGER,
            recurrence_origin_at REAL,
            available_at REAL,
            series_timing TEXT,
            delivery_project TEXT
        );
        CREATE INDEX IF NOT EXISTS tasks_due_at_idx ON tasks(due_at);
        CREATE INDEX IF NOT EXISTS tasks_completed_at_idx ON tasks(completed_at);
        CREATE INDEX IF NOT EXISTS tasks_direction_idx ON tasks(direction);

        CREATE TABLE IF NOT EXISTS metadata (
            key TEXT PRIMARY KEY NOT NULL,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS subtasks (
            id TEXT PRIMARY KEY NOT NULL,
            task_id TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
            title TEXT NOT NULL,
            position INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            completed_at REAL
        );
        CREATE INDEX IF NOT EXISTS subtasks_task_id_idx ON subtasks(task_id, position);

        CREATE TABLE IF NOT EXISTS focus_sessions (
            id TEXT PRIMARY KEY NOT NULL,
            task_id TEXT NOT NULL,
            task_title TEXT NOT NULL,
            direction TEXT NOT NULL,
            started_at REAL NOT NULL,
            ended_at REAL NOT NULL,
            duration_seconds INTEGER NOT NULL,
            note TEXT
        );
        CREATE INDEX IF NOT EXISTS focus_sessions_task_idx ON focus_sessions(task_id);
        CREATE INDEX IF NOT EXISTS focus_sessions_ended_idx ON focus_sessions(ended_at);

        CREATE TABLE IF NOT EXISTS focus_runtime (
            singleton_id INTEGER PRIMARY KEY CHECK(singleton_id = 1),
            task_id TEXT NOT NULL,
            task_title TEXT NOT NULL,
            direction TEXT NOT NULL,
            initiated_at REAL NOT NULL,
            estimated_minutes INTEGER NOT NULL,
            running_since REAL,
            accumulated_seconds REAL NOT NULL
        );
        """)
    }

    private func migrateSchema(_ database: OpaquePointer) throws {
        let additions = [
            ("tasks", "deleted_at", "REAL"),
            ("focus_sessions", "note", "TEXT"),
            ("tasks", "original_estimated_minutes", "INTEGER"),
            ("tasks", "deadline_day", "TEXT"),
            ("tasks", "recurrence_interval", "INTEGER NOT NULL DEFAULT 1"),
            ("tasks", "recurrence_from_completion", "INTEGER NOT NULL DEFAULT 0"),
            ("tasks", "reminder_at", "REAL"),
            ("tasks", "planned_blocks", "TEXT"),
            ("tasks", "schedule_locked", "INTEGER NOT NULL DEFAULT 0"),
            ("tasks", "recurrence_anchor_day", "INTEGER"),
            ("tasks", "recurrence_origin_at", "REAL"),
            ("tasks", "available_at", "REAL"),
            ("tasks", "series_timing", "TEXT"),
            ("tasks", "delivery_project", "TEXT")
        ]
        let missing = try additions.filter { try !columnExists($0.1, in: $0.0, database: database) }
        let version = try scalarInt(database, sql: "PRAGMA user_version")
        if missing.isEmpty && version >= 12 { return }
        if !missing.isEmpty || version > 0 {
            try createBackup(from: database, reason: "before-schema-v12")
        }

        try execute(database, sql: "BEGIN IMMEDIATE TRANSACTION")
        do {
            // The main app and the widget may open the same older file together.
            for (table, column, type) in missing {
                if try !columnExists(column, in: table, database: database) {
                    try execute(database, sql: "ALTER TABLE \(table) ADD COLUMN \(column) \(type)")
                }
            }
            // Older builds can still insert rows without the new column.
            try execute(database, sql: """
                UPDATE tasks SET original_estimated_minutes = estimated_minutes
                WHERE original_estimated_minutes IS NULL;
                CREATE INDEX IF NOT EXISTS tasks_deleted_at_idx ON tasks(deleted_at);
                """)
            if try scalarInt(database, sql: "PRAGMA user_version") < 12 {
                try execute(database, sql: "PRAGMA user_version = 12")
            }
            try execute(database, sql: "COMMIT")
        } catch {
            try? execute(database, sql: "ROLLBACK")
            throw error
        }
    }

    private func readTasks(_ database: OpaquePointer) throws -> [TaskItem] {
        // Read older backups directly without changing their schema.
        let additions = [
            ("deleted_at", "NULL"), ("original_estimated_minutes", "NULL"),
            ("deadline_day", "NULL"), ("recurrence_interval", "1"), ("recurrence_from_completion", "0"),
            ("reminder_at", "NULL"), ("planned_blocks", "NULL"), ("schedule_locked", "0"), ("recurrence_anchor_day", "NULL"),
            ("recurrence_origin_at", "NULL"), ("available_at", "NULL"), ("series_timing", "NULL"), ("delivery_project", "NULL")
        ]
        let columns = try additions.map { name, fallback in
            try columnExists(name, in: "tasks", database: database) ? name : fallback
        }.joined(separator: ", ")
        let sql = """
        SELECT id, direction, title, notes, estimated_minutes, priority,
               due_at, reminder_enabled, recurrence, created_at,
               completed_at, generated_next_task_id, \(columns)
        FROM tasks
        ORDER BY created_at ASC
        """
        let statement = try prepare(database, sql: sql)
        defer { sqlite3_finalize(statement) }

        var tasks: [TaskItem] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            guard let id = UUID(uuidString: text(statement, 0)) else {
                throw TaskDatabaseError(operation: "Read SQLite", message: "A task has an invalid ID")
            }
            let dueAt = date(statement, 6)
            let completedAt = date(statement, 10)
            let generatedID = nullableText(statement, 11).flatMap(UUID.init(uuidString:))
            let deletedAt = date(statement, 12)
            guard sqlite3_column_type(statement, 14) == SQLITE_NULL
                    || (sqlite3_column_type(statement, 14) == SQLITE_TEXT && sqlite3_column_bytes(statement, 14) == 10),
                  sqlite3_column_type(statement, 15) == SQLITE_INTEGER,
                  sqlite3_column_type(statement, 16) == SQLITE_INTEGER,
                  [SQLITE_NULL, SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(statement, 17)) else {
                throw TaskDatabaseError(operation: "Read task", message: "Invalid schedule fields")
            }
            let deadline = nullableText(statement, 14)
            let interval = Int(sqlite3_column_int64(statement, 15))
            let basis = sqlite3_column_int64(statement, 16)
            let reminderAt = date(statement, 17)
            guard deadline.map(DayStamp.isValid) ?? true, (1...99).contains(interval), basis == 0 || basis == 1,
                  DayStamp.supportsReminder(reminderAt) else {
                throw TaskDatabaseError(operation: "Read task", message: "Invalid reminder, deadline or repetition")
            }
            let anchor = sqlite3_column_type(statement, 20) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, 20))
            let lock = sqlite3_column_int64(statement, 19)
            guard [SQLITE_NULL, SQLITE_FLOAT, SQLITE_INTEGER].contains(sqlite3_column_type(statement, 22)),
                  [SQLITE_NULL, SQLITE_FLOAT, SQLITE_INTEGER].contains(sqlite3_column_type(statement, 21)),
                  [SQLITE_NULL, SQLITE_INTEGER].contains(sqlite3_column_type(statement, 20)),
                  sqlite3_column_type(statement, 19) == SQLITE_INTEGER, lock == 0 || lock == 1,
                  [SQLITE_TEXT, SQLITE_NULL].contains(sqlite3_column_type(statement, 18)) else {
                throw TaskDatabaseError(operation: "Read task", message: "Invalid schedule fields")
            }
            let blocks = try nullableText(statement, 18).map {
                try JSONDecoder().decode([ScheduledPart].self, from: Data($0.utf8))
            } ?? []
            var task = TaskItem(
                id: id,
                direction: text(statement, 1),
                title: text(statement, 2),
                notes: text(statement, 3),
                estimatedMinutes: Int(sqlite3_column_int64(statement, 4)),
                originalEstimatedMinutes: sqlite3_column_type(statement, 13) == SQLITE_INTEGER
                    ? Int(sqlite3_column_int64(statement, 13)) : nil,
                priority: TaskPriority(rawValue: text(statement, 5)) ?? .normal,
                dueAt: dueAt,
                reminderEnabled: sqlite3_column_int(statement, 7) != 0,
                recurrence: TaskRecurrence(rawValue: text(statement, 8)) ?? .none,
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 9)),
                completedAt: completedAt,
                generatedNextTaskID: generatedID,
                deletedAt: deletedAt,
                deadlineDay: deadline,
                recurrenceInterval: interval,
                recurrenceFromCompletion: basis == 1,
                reminderAt: reminderAt, recurrenceAnchorDay: anchor,
                recurrenceOriginAt: date(statement, 21), availableAt: date(statement, 22), plannedBlocks: blocks, scheduleLocked: lock == 1
            )
            task.seriesTiming = try nullableText(statement, 23).map { try JSONDecoder().decode(SeriesTiming.self, from: Data($0.utf8)) }
            task.project = try nullableText(statement, 24).map { try JSONDecoder().decode(DeliveryProject.self, from: Data($0.utf8)) }
            guard task.hasValidBlocks && task.hasValidOrigin && DayStamp.supportsReminder(task.availableAt) else {
                throw TaskDatabaseError(operation: "Read task", message: "Invalid task schedule")
            }
            tasks.append(task)
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        guard DeliveryProject.valid(tasks) else {
            throw TaskDatabaseError(operation: "Read project", message: "Invalid project or circular dependency")
        }
        let subtasks = try readSubtasks(database)
        for index in tasks.indices {
            tasks[index].subtasks = subtasks[tasks[index].id] ?? []
        }
        return tasks
    }

    private func bindBlocks(_ task: TaskItem, to statement: OpaquePointer, at index: Int32,
                            database: OpaquePointer) throws {
        guard task.hasValidBlocks && task.hasValidOrigin && DayStamp.supportsReminder(task.availableAt) else {
            throw TaskDatabaseError(operation: "Save task", message: "Invalid task schedule")
        }
        let data = task.plannedBlocks.isEmpty ? nil : try JSONEncoder().encode(task.plannedBlocks)
        try bind(data.map { String(decoding: $0, as: UTF8.self) }, to: statement, at: index, database: database)
        sqlite3_bind_int(statement, index + 1, task.scheduleLocked ? 1 : 0)
    }

    private func syncTasks(
        _ tasks: [TaskItem],
        in database: OpaquePointer,
        replacingAll: Bool
    ) throws {
        guard DeliveryProject.valid(tasks) else {
            throw TaskDatabaseError(operation: "Save project", message: "Invalid project or circular dependency")
        }
        if replacingAll {
            try execute(database, sql: "DELETE FROM tasks")
        } else {
            let incomingIDs = Set(tasks.map { $0.id.uuidString })
            let existing = try existingTaskIDs(database)
            for id in existing where !incomingIDs.contains(id) {
                let delete = try prepare(database, sql: "DELETE FROM tasks WHERE id = ?")
                defer { sqlite3_finalize(delete) }
                try bind(id, to: delete, at: 1, database: database)
                try stepDone(database, statement: delete)
            }
        }

        let sql = """
        INSERT INTO tasks (
            id, direction, title, notes, estimated_minutes, priority,
            due_at, reminder_enabled, recurrence, created_at,
            completed_at, generated_next_task_id, deleted_at, original_estimated_minutes,
            deadline_day, recurrence_interval, recurrence_from_completion, reminder_at,
            planned_blocks, schedule_locked, recurrence_anchor_day, recurrence_origin_at, available_at, series_timing, delivery_project
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            direction = excluded.direction,
            title = excluded.title,
            notes = excluded.notes,
            estimated_minutes = excluded.estimated_minutes,
            original_estimated_minutes = excluded.original_estimated_minutes,
            priority = excluded.priority,
            due_at = excluded.due_at,
            reminder_enabled = excluded.reminder_enabled,
            reminder_at = excluded.reminder_at,
            recurrence_anchor_day = excluded.recurrence_anchor_day,
            recurrence_origin_at = excluded.recurrence_origin_at,
            available_at = excluded.available_at,
            delivery_project = excluded.delivery_project,
            series_timing = excluded.series_timing,
            planned_blocks = excluded.planned_blocks,
            schedule_locked = excluded.schedule_locked,
            recurrence = excluded.recurrence,
            deadline_day = excluded.deadline_day,
            recurrence_interval = excluded.recurrence_interval,
            recurrence_from_completion = excluded.recurrence_from_completion,
            created_at = excluded.created_at,
            completed_at = excluded.completed_at,
            generated_next_task_id = excluded.generated_next_task_id,
            deleted_at = excluded.deleted_at
        """
        for task in tasks {
            guard task.hasValidScheduleFields else {
                throw TaskDatabaseError(operation: "Save task", message: "Invalid reminder, deadline or repetition")
            }
            let statement = try prepare(database, sql: sql)
            defer { sqlite3_finalize(statement) }
            try bind(task.id.uuidString, to: statement, at: 1, database: database)
            try bind(task.direction, to: statement, at: 2, database: database)
            try bind(task.title, to: statement, at: 3, database: database)
            try bind(task.notes, to: statement, at: 4, database: database)
            sqlite3_bind_int(statement, 5, Int32(TaskItem.normalizedEstimatedMinutes(task.estimatedMinutes)))
            try bind(task.priority.rawValue, to: statement, at: 6, database: database)
            bind(task.dueAt, to: statement, at: 7)
            sqlite3_bind_int(statement, 8, task.reminderEnabled ? 1 : 0)
            try bind(task.recurrence.rawValue, to: statement, at: 9, database: database)
            sqlite3_bind_double(statement, 10, task.createdAt.timeIntervalSince1970)
            bind(task.completedAt, to: statement, at: 11)
            try bind(task.generatedNextTaskID?.uuidString, to: statement, at: 12, database: database)
            bind(task.deletedAt, to: statement, at: 13)
            sqlite3_bind_int(statement, 14, Int32(task.originalEstimatedMinutes))
            try bind(task.deadlineDay, to: statement, at: 15, database: database)
            sqlite3_bind_int(statement, 16, Int32(task.recurrenceInterval))
            sqlite3_bind_int(statement, 17, task.recurrenceFromCompletion ? 1 : 0)
            bind(task.reminderAt, to: statement, at: 18)
            try bindBlocks(task, to: statement, at: 19, database: database)
            if let anchor = task.recurrenceAnchorDay { sqlite3_bind_int(statement, 21, Int32(anchor)) }
            else { sqlite3_bind_null(statement, 21) }
            bind(task.recurrenceOriginAt, to: statement, at: 22)
            bind(task.availableAt, to: statement, at: 23)
            try bind(task.project.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }, to: statement, at: 25, database: database)
            try bind(task.seriesTiming.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) }, to: statement, at: 24, database: database)
            try stepDone(database, statement: statement)
        }
        try syncSubtasks(for: tasks, in: database)
    }

    private func readSubtasks(_ database: OpaquePointer) throws -> [UUID: [Subtask]] {
        let statement = try prepare(database, sql: """
        SELECT id, task_id, title, position, created_at, completed_at
        FROM subtasks ORDER BY task_id, position, created_at
        """)
        defer { sqlite3_finalize(statement) }
        var grouped: [UUID: [Subtask]] = [:]
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            guard
                let id = UUID(uuidString: text(statement, 0)),
                let taskID = UUID(uuidString: text(statement, 1))
            else {
                throw TaskDatabaseError(operation: "Read SQLite", message: "A subtask has an invalid ID")
            }
            grouped[taskID, default: []].append(Subtask(
                id: id,
                title: text(statement, 2),
                position: Int(sqlite3_column_int(statement, 3)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 4)),
                completedAt: date(statement, 5)
            ))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        return grouped
    }

    private func syncSubtasks(for tasks: [TaskItem], in database: OpaquePointer) throws {
        try execute(database, sql: "DELETE FROM subtasks")
        let sql = """
        INSERT INTO subtasks (id, task_id, title, position, created_at, completed_at)
        VALUES (?, ?, ?, ?, ?, ?)
        """
        for task in tasks {
            for (position, subtask) in task.subtasks.enumerated() {
                let statement = try prepare(database, sql: sql)
                defer { sqlite3_finalize(statement) }
                try bind(subtask.id.uuidString, to: statement, at: 1, database: database)
                try bind(task.id.uuidString, to: statement, at: 2, database: database)
                try bind(subtask.title, to: statement, at: 3, database: database)
                sqlite3_bind_int(statement, 4, Int32(position))
                sqlite3_bind_double(statement, 5, subtask.createdAt.timeIntervalSince1970)
                bind(subtask.completedAt, to: statement, at: 6)
                try stepDone(database, statement: statement)
            }
        }
    }

    private func columnExists(
        _ column: String,
        in table: String,
        database: OpaquePointer
    ) throws -> Bool {
        let statement = try prepare(database, sql: "PRAGMA table_info(\(table))")
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            if text(statement, 1) == column { return true }
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Read SQLite schema", message: String(cString: sqlite3_errmsg(database)))
        }
        return false
    }

    private func existingTaskIDs(_ database: OpaquePointer) throws -> Set<String> {
        let statement = try prepare(database, sql: "SELECT id FROM tasks")
        defer { sqlite3_finalize(statement) }
        var result = Set<String>()
        var stepResult = sqlite3_step(statement)
        while stepResult == SQLITE_ROW {
            result.insert(text(statement, 0))
            stepResult = sqlite3_step(statement)
        }
        guard stepResult == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        return result
    }

    private func readFocusSessions(_ database: OpaquePointer) throws -> [FocusSession] {
        let noteColumn = (try columnExists("note", in: "focus_sessions", database: database))
            ? "note"
            : "NULL AS note"
        let statement = try prepare(database, sql: """
        SELECT id, task_id, task_title, direction, started_at, ended_at, duration_seconds, \(noteColumn)
        FROM focus_sessions ORDER BY ended_at DESC
        """)
        defer { sqlite3_finalize(statement) }
        var sessions: [FocusSession] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            guard
                let id = UUID(uuidString: text(statement, 0)),
                let taskID = UUID(uuidString: text(statement, 1))
            else {
                throw TaskDatabaseError(operation: "Read SQLite", message: "A focus session has an invalid ID")
            }
            // Check raw values before any narrowing or model normalization.
            guard sqlite3_column_type(statement, 6) == SQLITE_INTEGER,
                  [SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(statement, 4)),
                  [SQLITE_INTEGER, SQLITE_FLOAT].contains(sqlite3_column_type(statement, 5)) else {
                throw TaskDatabaseError(operation: "Read focus", message: "Non-numeric focus timing")
            }
            let duration = sqlite3_column_int64(statement, 6)
            let start = sqlite3_column_double(statement, 4)
            let end = sqlite3_column_double(statement, 5)
            guard (0...Int64(Int32.max)).contains(duration),
                  start.isFinite, end.isFinite, end >= start else {
                throw TaskDatabaseError(operation: "Read focus", message: "Invalid focus duration or date range")
            }
            sessions.append(FocusSession(
                id: id,
                taskID: taskID,
                taskTitle: text(statement, 2),
                direction: text(statement, 3),
                startedAt: Date(timeIntervalSince1970: start),
                endedAt: Date(timeIntervalSince1970: end),
                durationSeconds: Int(duration),
                note: nullableText(statement, 7)
            ))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        return sessions
    }

    private func readActiveFocus(_ database: OpaquePointer) throws -> ActiveFocus? {
        let statement = try prepare(database, sql: """
        SELECT task_id, task_title, direction, initiated_at, estimated_minutes,
               running_since, accumulated_seconds
        FROM focus_runtime WHERE singleton_id = 1
        """)
        defer { sqlite3_finalize(statement) }
        let result = sqlite3_step(statement)
        if result == SQLITE_DONE { return nil }
        guard result == SQLITE_ROW else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        guard let taskID = UUID(uuidString: text(statement, 0)) else {
            throw TaskDatabaseError(operation: "Read SQLite", message: "Active focus has an invalid task ID")
        }
        let active = ActiveFocus(
            taskID: taskID,
            taskTitle: text(statement, 1),
            direction: text(statement, 2),
            initiatedAt: Date(timeIntervalSince1970: sqlite3_column_double(statement, 3)),
            estimatedMinutes: TaskItem.normalizedEstimatedMinutes(Int(sqlite3_column_int64(statement, 4))),
            runningSince: date(statement, 5),
            accumulatedSeconds: sqlite3_column_double(statement, 6)
        )
        guard active.hasSupportedTiming else {
            throw TaskDatabaseError(operation: "Read timer", message: "Invalid timer duration or start date")
        }
        return active
    }

    private func writeFocus(
        sessions: [FocusSession],
        active: ActiveFocus?,
        in database: OpaquePointer,
        replacingWorkspace: Bool = true
    ) throws {
        // A merge retains local task IDs and device-local picks in this workspace.
        if replacingWorkspace { try resetFocusWorkspace(database) }
        try execute(database, sql: "DELETE FROM focus_sessions; DELETE FROM focus_runtime;")
        for session in sessions {
            try insertFocusSession(session, in: database)
        }
        if let active {
            try writeActiveFocus(active, in: database)
        }
    }

    // A deleted record has no row to compare when undoing its deletion. Rotate
    // this marker on replacement so another window cannot restore it into an import.
    private func resetFocusWorkspace(_ database: OpaquePointer, restoringBackup: Bool = false) throws {
        // A native backup already contains its own commitments. A portable replacement never does.
        if !restoringBackup { try execute(database, sql: "DELETE FROM metadata WHERE key = 'weekly_commitments_v1'") }
        try execute(database, sql: """
        DELETE FROM metadata WHERE key = 'focus_goal_v1';
        INSERT OR REPLACE INTO metadata (key, value) VALUES ('focus_workspace', hex(randomblob(16)))
        """)
    }

    private func readFocusGoal(_ database: OpaquePointer, active: ActiveFocus?, workspace: String?) throws -> FocusGoal? {
        guard let active else { return nil }
        let statement = try prepare(database, sql: "SELECT value FROM metadata WHERE key = 'focus_goal_v1'")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW,
              let goal = try? JSONDecoder().decode(FocusGoal.self, from: Data(text(statement, 0).utf8)),
              goal.matches(active, in: workspace) else { return nil }
        return goal
    }

    // Stale schedule details cannot identify a block, but the timer target remains useful.
    private func backupGoal(_ database: OpaquePointer) throws -> FocusGoal? {
        guard let active = try readActiveFocus(database),
              var goal = try readFocusGoal(database, active: active, workspace: readFocusWorkspace(database)) else { return nil }
        if let block = goal.block {
            let task = try readTasks(database).first { $0.id == active.taskID && !$0.isCompleted && !$0.isDeleted }
            let parts = task?.scheduleParts ?? []
            if block.count != parts.count || block.number < 1 || block.number > parts.count || parts[block.number - 1] != block.part {
                goal.block = nil
            }
        }
        return goal
    }

    private func writeFocusGoal(_ goal: FocusGoal?, in database: OpaquePointer) throws {
        guard let goal else {
            try execute(database, sql: "DELETE FROM metadata WHERE key = 'focus_goal_v1'")
            return
        }
        let statement = try prepare(database, sql: "INSERT OR REPLACE INTO metadata (key, value) VALUES ('focus_goal_v1', ?)")
        defer { sqlite3_finalize(statement) }
        try bind(String(decoding: JSONEncoder().encode(goal), as: UTF8.self), to: statement, at: 1, database: database)
        try stepDone(database, statement: statement)
    }

    func saveFocusGoal(_ goal: FocusGoal, expected: FocusGoal?) throws {
        try modify(reason: nil) { database in
            let workspace = try readFocusWorkspace(database)
            let active = try readActiveFocus(database)
            guard goal.matches(active, in: workspace),
                  try readFocusGoal(database, active: active, workspace: workspace) == expected else {
                throw TaskDeckImportError.stalePreview
            }
            try writeFocusGoal(goal, in: database)
        }
    }

    private func readFocusWorkspace(_ database: OpaquePointer) throws -> String? {
        let statement = try prepare(database, sql: "SELECT value FROM metadata WHERE key = 'focus_workspace'")
        defer { sqlite3_finalize(statement) }
        switch sqlite3_step(statement) {
        case SQLITE_ROW: return text(statement, 0)
        case SQLITE_DONE: return nil
        default: throw TaskDatabaseError(operation: "Read workspace", message: String(cString: sqlite3_errmsg(database)))
        }
    }

    private func writeRecord(_ change: FocusRecordChange, in database: OpaquePointer) throws {
        guard let before = change.before else {
            guard let after = change.after else { throw FocusRecordError.stale }
            try insertFocusSession(after, in: database)
            return
        }
        let statement: OpaquePointer
        if let after = change.after {
            if before.hasSameInterval(as: after), before.durationSeconds == after.durationSeconds {
                // Leave the exact stored REAL values and measured seconds untouched.
                statement = try prepare(database, sql: "UPDATE focus_sessions SET note = ?2 WHERE id = ?1 COLLATE NOCASE")
            } else {
                statement = try prepare(database, sql: """
                UPDATE focus_sessions SET note = ?2, started_at = ?3, ended_at = ?4, duration_seconds = ?5
                WHERE id = ?1 COLLATE NOCASE
                """)
                bind(after.startedAt, to: statement, at: 3)
                bind(after.endedAt, to: statement, at: 4)
                sqlite3_bind_int64(statement, 5, Int64(after.durationSeconds))
            }
        } else {
            statement = try prepare(database, sql: "DELETE FROM focus_sessions WHERE id = ?1 COLLATE NOCASE")
        }
        defer { sqlite3_finalize(statement) }
        try bind(before.id.uuidString, to: statement, at: 1, database: database)
        if let after = change.after { try bind(after.note, to: statement, at: 2, database: database) }
        try stepDone(database, statement: statement)
        guard sqlite3_changes(database) == 1 else { throw FocusRecordError.stale }
    }

    private func insertFocusSession(_ session: FocusSession, in database: OpaquePointer) throws {
        guard session.hasSupportedTiming else {
            throw TaskDatabaseError(operation: "Save focus", message: "Invalid focus duration or date range")
        }
        let statement = try prepare(database, sql: """
        INSERT INTO focus_sessions (
            id, task_id, task_title, direction, started_at, ended_at, duration_seconds, note
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            task_id = excluded.task_id,
            task_title = excluded.task_title,
            direction = excluded.direction,
            started_at = excluded.started_at,
            ended_at = excluded.ended_at,
            duration_seconds = excluded.duration_seconds,
            note = excluded.note
        """)
        defer { sqlite3_finalize(statement) }
        try bind(session.id.uuidString, to: statement, at: 1, database: database)
        try bind(session.taskID.uuidString, to: statement, at: 2, database: database)
        try bind(session.taskTitle, to: statement, at: 3, database: database)
        try bind(session.direction, to: statement, at: 4, database: database)
        sqlite3_bind_double(statement, 5, session.startedAt.timeIntervalSince1970)
        sqlite3_bind_double(statement, 6, session.endedAt.timeIntervalSince1970)
        sqlite3_bind_int(statement, 7, Int32(session.durationSeconds))
        try bind(session.note, to: statement, at: 8, database: database)
        try stepDone(database, statement: statement)
    }

    private func attachNoteToLatestSession(
        _ note: String,
        taskID: UUID,
        since initiatedAt: Date,
        in database: OpaquePointer
    ) throws {
        let statement = try prepare(database, sql: """
        UPDATE focus_sessions SET note = ?
        WHERE id = (
            SELECT id FROM focus_sessions
            WHERE task_id = ? AND started_at >= ?
            ORDER BY ended_at DESC LIMIT 1
        )
        """)
        defer { sqlite3_finalize(statement) }
        try bind(note, to: statement, at: 1, database: database)
        try bind(taskID.uuidString, to: statement, at: 2, database: database)
        sqlite3_bind_double(statement, 3, initiatedAt.timeIntervalSince1970)
        try stepDone(database, statement: statement)
    }

    private func writeActiveFocus(_ active: ActiveFocus, in database: OpaquePointer) throws {
        guard active.hasSupportedTiming else {
            throw TaskDatabaseError(operation: "Save timer", message: "Invalid timer duration or start date")
        }
        let statement = try prepare(database, sql: """
        INSERT INTO focus_runtime (
            singleton_id, task_id, task_title, direction, initiated_at,
            estimated_minutes, running_since, accumulated_seconds
        ) VALUES (1, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(singleton_id) DO UPDATE SET
            task_id = excluded.task_id,
            task_title = excluded.task_title,
            direction = excluded.direction,
            initiated_at = excluded.initiated_at,
            estimated_minutes = excluded.estimated_minutes,
            running_since = excluded.running_since,
            accumulated_seconds = excluded.accumulated_seconds
        """)
        defer { sqlite3_finalize(statement) }
        try bind(active.taskID.uuidString, to: statement, at: 1, database: database)
        try bind(active.taskTitle, to: statement, at: 2, database: database)
        try bind(active.direction, to: statement, at: 3, database: database)
        sqlite3_bind_double(statement, 4, active.initiatedAt.timeIntervalSince1970)
        sqlite3_bind_int(statement, 5, Int32(TaskItem.normalizedEstimatedMinutes(active.estimatedMinutes)))
        bind(active.runningSince, to: statement, at: 6)
        sqlite3_bind_double(statement, 7, active.accumulatedSeconds)
        try stepDone(database, statement: statement)
    }

    private func focusIdentityMatches(_ persisted: ActiveFocus?, _ expected: ActiveFocus?) -> Bool {
        switch (persisted, expected) {
        case (nil, nil):
            return true
        case let (persisted?, expected?):
            return persisted.taskID == expected.taskID
                && abs(persisted.initiatedAt.timeIntervalSince1970
                    - expected.initiatedAt.timeIntervalSince1970) < 0.000_001
        default:
            return false
        }
    }

    private func backupUnderWriteLock(reason: String) throws -> URL {
        try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        return try withConnection(readOnly: true) { source in
            try copyBackup(from: source, reason: reason)
        }
    }

    private func createBackup(from source: OpaquePointer, reason: String) throws {
        guard fileManager.fileExists(atPath: url.path) else { return }
        try fileManager.createDirectory(at: backupDirectory, withIntermediateDirectories: true)
        try copyBackup(from: source, reason: reason)
    }

    @discardableResult
    private func copyBackup(from source: OpaquePointer, reason: String) throws -> URL {
        let timestamp = Self.backupDateFormatter.string(from: Date())
        let safeReason = reason.replacingOccurrences(
            of: "[^A-Za-z0-9_-]",
            with: "-",
            options: .regularExpression
        )
        let name = "TaskDeck-\(timestamp)-\(safeReason)-\(UUID().uuidString.prefix(8)).sqlite3"
        let destinationURL = backupDirectory.appendingPathComponent(name)
        var destination: OpaquePointer?
        guard sqlite3_open_v2(
            destinationURL.path,
            &destination,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let destination else {
            if let destination { sqlite3_close(destination) }
            throw TaskDatabaseError(operation: "Create backup", message: "Could not open backup database")
        }
        defer { sqlite3_close(destination) }

        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw TaskDatabaseError(
                operation: "Create backup",
                message: String(cString: sqlite3_errmsg(destination))
            )
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE, finishResult == SQLITE_OK else {
            try? fileManager.removeItem(at: destinationURL)
            throw TaskDatabaseError(operation: "Create backup", message: "SQLite backup failed")
        }
        try pruneBackups()
        return destinationURL
    }

    private func backupInfo(for file: URL) -> DatabaseBackupInfo {
        // Ignore cached resource values from directory enumeration when rechecking the file.
        let backupURL = URL(fileURLWithPath: file.standardizedFileURL.path)
        let values = try? backupURL.resourceValues(forKeys: [
            .creationDateKey,
            .contentModificationDateKey,
            .fileSizeKey
        ])
        let createdAt = values?.contentModificationDate
            ?? .distantPast
        let size = Int64(values?.fileSize ?? 0)
        do {
            try validateDatabase(at: backupURL)
            let backup = try TaskDatabase(
                url: backupURL,
                backupDirectory: backupDirectory,
                readOnly: true,
                fileManager: fileManager
            )
            return DatabaseBackupInfo(
                url: backupURL,
                createdAt: createdAt,
                size: size,
                taskCount: try backup.taskCount(),
                focusSessionCount: try backup.focusSessionCount(),
                validationError: nil,
                timer: try backup.loadActiveFocus(),
                goal: try backup.withConnection { try backup.backupGoal($0) }
            )
        } catch {
            return DatabaseBackupInfo(
                url: backupURL,
                createdAt: createdAt,
                size: size,
                taskCount: nil,
                focusSessionCount: nil,
                validationError: error.localizedDescription
            )
        }
    }

    private func validateDatabase(at databaseURL: URL) throws {
        var database: OpaquePointer?
        guard sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            throw TaskDatabaseError(operation: "Validate backup", message: "Could not open the database")
        }
        defer { sqlite3_close(database) }
        sqlite3_busy_timeout(database, 5_000)
        let statement = try prepare(database, sql: "PRAGMA integrity_check")
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW, text(statement, 0).lowercased() == "ok" else {
            throw TaskDatabaseError(operation: "Validate backup", message: "SQLite integrity check failed")
        }
        _ = try scalarInt(database, sql: "SELECT COUNT(*) FROM tasks")
        _ = try scalarInt(database, sql: "SELECT COUNT(*) FROM focus_sessions")
    }

    private func copyDatabase(from sourceURL: URL, to destinationURL: URL) throws {
        var source: OpaquePointer?
        var destination: OpaquePointer?
        guard sqlite3_open_v2(
            sourceURL.path,
            &source,
            SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let source else {
            if let source { sqlite3_close(source) }
            throw TaskDatabaseError(operation: "Restore backup", message: "Could not open the selected backup")
        }
        defer { sqlite3_close(source) }

        guard sqlite3_open_v2(
            destinationURL.path,
            &destination,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        ) == SQLITE_OK, let destination else {
            if let destination { sqlite3_close(destination) }
            throw TaskDatabaseError(operation: "Restore backup", message: "Could not create the restore database")
        }
        defer { sqlite3_close(destination) }

        guard let backup = sqlite3_backup_init(destination, "main", source, "main") else {
            throw TaskDatabaseError(
                operation: "Restore backup",
                message: String(cString: sqlite3_errmsg(destination))
            )
        }
        let stepResult = sqlite3_backup_step(backup, -1)
        let finishResult = sqlite3_backup_finish(backup)
        guard stepResult == SQLITE_DONE, finishResult == SQLITE_OK else {
            throw TaskDatabaseError(operation: "Restore backup", message: "SQLite restore copy failed")
        }
    }

    private func pruneBackups() throws {
        let urls = try fileManager.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        )
        let backups = urls.filter { $0.pathExtension == "sqlite3" }.sorted { left, right in
            let leftDate = (try? left.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let rightDate = (try? right.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return leftDate > rightDate
        }
        for expired in backups.dropFirst(backupLimit) {
            try fileManager.removeItem(at: expired)
        }
    }

    private func execute(_ database: OpaquePointer, sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &errorMessage) == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) }
                ?? String(cString: sqlite3_errmsg(database))
            sqlite3_free(errorMessage)
            throw TaskDatabaseError(operation: "Execute SQLite", message: message)
        }
    }

    private func prepare(_ database: OpaquePointer, sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw TaskDatabaseError(
                operation: "Prepare SQLite",
                message: String(cString: sqlite3_errmsg(database))
            )
        }
        return statement
    }

    private func scalarInt(_ database: OpaquePointer, sql: String) throws -> Int {
        let statement = try prepare(database, sql: sql)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw TaskDatabaseError(operation: "Read SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
        return Int(sqlite3_column_int(statement, 0))
    }

    private func stepDone(_ database: OpaquePointer, statement: OpaquePointer) throws {
        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw TaskDatabaseError(operation: "Write SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
    }

    private func bind(
        _ value: String?,
        to statement: OpaquePointer,
        at index: Int32,
        database: OpaquePointer
    ) throws {
        let result: Int32
        if let value {
            result = value.withCString {
                sqlite3_bind_text(statement, index, $0, -1, transient)
            }
        } else {
            result = sqlite3_bind_null(statement, index)
        }
        guard result == SQLITE_OK else {
            throw TaskDatabaseError(operation: "Bind SQLite", message: String(cString: sqlite3_errmsg(database)))
        }
    }

    private func bind(_ value: Date?, to statement: OpaquePointer, at index: Int32) {
        if let value {
            sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
        } else {
            sqlite3_bind_null(statement, index)
        }
    }

    private func text(_ statement: OpaquePointer, _ index: Int32) -> String {
        guard let pointer = sqlite3_column_text(statement, index) else { return "" }
        return String(cString: pointer)
    }

    private func nullableText(_ statement: OpaquePointer, _ index: Int32) -> String? {
        sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : text(statement, index)
    }

    private func date(_ statement: OpaquePointer, _ index: Int32) -> Date? {
        sqlite3_column_type(statement, index) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(statement, index))
    }

    private static let backupDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return formatter
    }()
}

extension TaskDatabase {
    // Validate and change the entire group while holding one write lock. A later
    // edit or timer on any member protects every item from partial undo.
    func commitCapture(_ items: [TaskItem], workspace: String?, expected: [TaskItem]? = nil,
                       undoAt: Date? = nil) throws -> [TaskItem] {
        try requireWritable()
        return try modify(reason: nil) { database in
            let state = try readScheduleState(database)
            let ids = Set(items.map(\.id))
            let stale = TaskDatabaseError(operation: "Capture", message: "The preview or original batch changed")
            guard workspace == state.workspace, !items.isEmpty, ids.count == items.count,
                  items.allSatisfy({ !$0.isCompleted && !$0.isDeleted && $0.hasValidSchedule }) else {
                throw stale
            }
            var tasks = state.tasks
            if let undoAt {
                let originals = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
                guard tasks.filter({ ids.contains($0.id) }).count == items.count,
                      state.active.map({ !ids.contains($0.taskID) }) ?? true,
                      !state.sessions.contains(where: { ids.contains($0.taskID) }) else {
                    throw stale
                }
                for index in tasks.indices where ids.contains(tasks[index].id) {
                    guard originals[tasks[index].id] == tasks[index] else { throw stale }
                    tasks[index].deletedAt = undoAt
                }
            } else {
                guard expected == tasks, tasks.allSatisfy({ !ids.contains($0.id) }) else { throw stale }
                tasks.append(contentsOf: items)
            }
            let backup = try backupUnderWriteLock(reason: undoAt == nil ? "capture-list" : "undo-capture-list")
            try validateDatabase(at: backup)
            try syncTasks(tasks, in: database, replacingAll: false)
            return try readTasks(database)
        }
    }
}
