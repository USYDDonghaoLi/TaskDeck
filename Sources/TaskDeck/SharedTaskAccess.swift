import Foundation
import UserNotifications

enum TaskDeckShared {
    static let developmentAppGroupIdentifier = "group.local.taskdeck.shared"
    static var appGroupIdentifier: String {
        guard
            let configured = Bundle.main.object(forInfoDictionaryKey: "TaskDeckAppGroupIdentifier") as? String,
            !configured.isEmpty,
            !configured.contains("$(")
        else { return developmentAppGroupIdentifier }
        return configured
    }
    static let widgetKind = "local.taskdeck.macos.widget.today"
    static let changeNotification = Notification.Name("local.taskdeck.tasks.changed")
    static let widgetCompletionNotification = Notification.Name("local.taskdeck.widget.completed")
    static let relativeDatabasePath = "TaskDeck/taskdeck.sqlite3"
    static let legacyRelativeTaskPath = "TaskDeck/tasks.json"
    private static let taskMigrationKey = "legacy_tasks_to_sqlite_v1"
    private static let focusMigrationKey = "legacy_focus_to_sqlite_v1"
    private static let sharedDatabaseMigrationKey = "previous_app_group_sqlite_v1"
    private static let legacyAppGroupIdentifiers = [developmentAppGroupIdentifier]

    static func groupRoot(fileManager: FileManager = .default) -> URL {
        if let container = fileManager.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupIdentifier
        ) {
            return container
        }

        // Only the main app falls back to this path. The local widget reads
        // its display file, and the Xcode widget requires a shared container.
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(appGroupIdentifier, isDirectory: true)
    }

    static func groupRoot(
        for identifier: String,
        fileManager: FileManager = .default
    ) -> URL {
        if identifier == appGroupIdentifier,
           let container = fileManager.containerURL(
               forSecurityApplicationGroupIdentifier: identifier
           ) {
            return container
        }
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)
            .appendingPathComponent(identifier, isDirectory: true)
    }

    static func databaseURL(groupRoot: URL? = nil) -> URL {
        (groupRoot ?? self.groupRoot()).appendingPathComponent(relativeDatabasePath)
    }

    static func legacyTaskFileURL(groupRoot: URL? = nil) -> URL {
        (groupRoot ?? self.groupRoot()).appendingPathComponent(legacyRelativeTaskPath)
    }

    static func legacyApplicationSupportDirectory(fileManager: FileManager = .default) -> URL {
        fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("TaskDeck", isDirectory: true)
    }

    static func taskDatabase(
        at databaseURL: URL? = nil,
        legacyTaskURL: URL? = nil,
        legacyDatabaseURL: URL? = nil,
        fileManager: FileManager = .default
    ) throws -> TaskDatabase {
        let database = try TaskDatabase(url: databaseURL ?? self.databaseURL(), fileManager: fileManager)
        if databaseURL == nil || legacyTaskURL != nil || legacyDatabaseURL != nil {
            try migratePreviousSharedDatabaseIfNeeded(
                into: database,
                explicitLegacyURL: legacyDatabaseURL,
                fileManager: fileManager
            )
            try migrateLegacyTasksIfNeeded(
                into: database,
                explicitLegacyURL: legacyTaskURL,
                fileManager: fileManager
            )
        }
        return database
    }

    static func loadTasks(from databaseURL: URL? = nil) throws -> [TaskItem] {
        try TaskDatabase(url: databaseURL ?? self.databaseURL()).loadTasks()
    }

    static func saveTasks(_ tasks: [TaskItem], to databaseURL: URL? = nil) throws {
        try TaskDatabase(url: databaseURL ?? self.databaseURL())
            .replaceTasks(tasks, reason: "shared-task-save")
    }

    static func notifyDataChanged() {
        DistributedNotificationCenter.default().postNotificationName(
            changeNotification,
            object: nil
        )
    }

    struct Completion: Sendable {
        let task: TaskItem
        let nextTask: TaskItem?
    }

    @discardableResult
    static func toggleTask(
        id: UUID,
        at databaseURL: URL? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) throws -> Bool {
        try completeTask(id: id, at: databaseURL, now: now, calendar: calendar) != nil
    }

    /// A widget may deliver a stale action twice. Only a pending task can
    /// transition here. Restoration is an explicit action in the app.
    static func completeTask(
        id: UUID,
        at databaseURL: URL? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        expectedPlan: String? = nil
    ) throws -> Completion? {
        let database = try TaskDatabase(url: databaseURL ?? self.databaseURL())
        var completion: Completion?
        try database.mutateTasks(reason: "widget-complete", finishingFocus: (id, now)) { tasks in
            if expectedPlan != nil, tasks.first(where: { $0.id == id })?.isBlocked(in: tasks) == true { return false }
            completion = try markComplete(id: id, in: &tasks, now: now, calendar: calendar, expectedPlan: expectedPlan)
            return completion != nil
        }
        if completion != nil {
            notifyDataChanged()
            if databaseURL == nil {
                DistributedNotificationCenter.default().postNotificationName(widgetCompletionNotification, object: nil)
            }
        }
        return completion
    }

    static func markComplete(
        id: UUID,
        in tasks: inout [TaskItem],
        now: Date,
        calendar: Calendar,
        expectedPlan: String?
    ) throws -> Completion? {
        guard let index = tasks.firstIndex(where: { $0.id == id && !$0.isDeleted && !$0.isCompleted }) else {
            return nil
        }
        let completed = tasks[index]
        guard expectedPlan == nil || expectedPlan == completed.planToken else { return nil }
        var nextTask: TaskItem?
        if completed.generatedNextTaskID == nil, completed.recurrence != .none {
            guard let schedule = completed.nextOccurrence(after: now, calendar: calendar) else {
                throw TaskDatabaseError(operation: "Repeat task", message: "The next plan, deadline or reminder is out of range")
            }
            let next = TaskItem(
                direction: completed.direction,
                title: completed.title,
                notes: completed.notes,
                estimatedMinutes: completed.estimatedMinutes,
                priority: completed.priority,
                dueAt: schedule.dueAt,
                reminderEnabled: completed.seriesTiming?.reminderEnabled ?? completed.reminderEnabled,
                recurrence: completed.recurrence,
                createdAt: now,
                subtasks: completed.subtasks.enumerated().map { position, subtask in
                    Subtask(title: subtask.title, position: position, createdAt: now)
                },
                deadlineDay: schedule.deadlineDay,
                recurrenceInterval: completed.recurrenceInterval,
                recurrenceFromCompletion: completed.recurrenceFromCompletion,
                reminderAt: schedule.reminderAt,
                recurrenceAnchorDay: completed.monthlyAnchor(calendar),
                availableAt: schedule.availableAt
            )
            tasks[index].generatedNextTaskID = next.id
            tasks.append(next)
            nextTask = next
        }
        tasks[index].completedAt = now
        return Completion(task: tasks[index], nextTask: nextTask)
    }

    static func reminderRequest(
        for task: TaskItem,
        language: AppLanguage,
        now: Date = Date(),
        tasks: [TaskItem] = []
    ) -> UNNotificationRequest? {
        guard !task.isDeleted, !task.isCompleted, let date = task.effectiveReminderAt,
              !task.isBlocked(in: tasks),
              DayStamp.supportsPlan(date), DayStamp.supportsReminder(task.reminderAt),
              date.timeIntervalSince1970.rounded(.down) > now.timeIntervalSince1970 else { return nil }
        let content = UNMutableNotificationContent()
        content.title = "TASKDECK // \(task.displayDirection(in: language).uppercased())"
        content.body = task.title
        content.sound = .default
        // An absolute trigger must distinguish both occurrences of a repeated local hour.
        let components = DayStamp.gregorian(.gmt).dateComponents(
            [.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: date
        )
        return UNNotificationRequest(
            identifier: task.id.uuidString,
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        )
    }

    static func migrateLegacyFocusIfNeeded(
        into database: TaskDatabase,
        legacyDirectory: URL? = nil,
        fileManager: FileManager = .default
    ) throws {
        guard !(try database.hasMigrationMarker(focusMigrationKey)) else { return }
        if try database.hasFocusData() {
            try database.markMigration(focusMigrationKey)
            return
        }
        let directory = legacyDirectory ?? legacyApplicationSupportDirectory(fileManager: fileManager)
        let sessionsURL = directory.appendingPathComponent("focus-sessions.json")
        let runtimeURL = directory.appendingPathComponent("focus-runtime.json")
        guard fileManager.fileExists(atPath: sessionsURL.path)
            || fileManager.fileExists(atPath: runtimeURL.path) else {
            try database.markMigration(focusMigrationKey)
            return
        }

        let sessions: [FocusSession]
        if fileManager.fileExists(atPath: sessionsURL.path) {
            sessions = try TaskDeckArchiveCodec.decodeLegacySessions(Data(contentsOf: sessionsURL))
            try preserveLegacyFile(sessionsURL, as: "focus-sessions-before-sqlite.json", database: database)
        } else {
            sessions = []
        }

        let active: ActiveFocus?
        if fileManager.fileExists(atPath: runtimeURL.path) {
            active = try TaskDeckArchiveCodec.decodeLegacyRuntime(Data(contentsOf: runtimeURL))
            try preserveLegacyFile(runtimeURL, as: "focus-runtime-before-sqlite.json", database: database)
        } else {
            active = nil
        }
        try database.replaceFocus(sessions: sessions, active: active, reason: "focus-json-migration")
        try database.markMigration(focusMigrationKey)
    }

    static func storedLanguage() -> AppLanguage {
        let current = UserDefaults(suiteName: appGroupIdentifier)?
            .string(forKey: LanguageStore.defaultsKey)
        let legacy = legacyAppGroupIdentifiers
            .filter { $0 != appGroupIdentifier }
            .lazy
            .compactMap {
                UserDefaults(suiteName: $0)?.string(forKey: LanguageStore.defaultsKey)
            }
            .first
        let raw = current ?? legacy
        return raw.flatMap(AppLanguage.init(rawValue:)) ?? .simplifiedChinese
    }

    static func storeLanguage(_ language: AppLanguage) {
        UserDefaults(suiteName: appGroupIdentifier)?
            .set(language.rawValue, forKey: LanguageStore.defaultsKey)
    }

    private static func migrateLegacyTasksIfNeeded(
        into database: TaskDatabase,
        explicitLegacyURL: URL?,
        fileManager: FileManager
    ) throws {
        guard !(try database.hasMigrationMarker(taskMigrationKey)) else { return }
        if try database.taskCount() > 0 {
            try database.markMigration(taskMigrationKey)
            return
        }

        let candidates: [URL]
        if let explicitLegacyURL {
            candidates = [explicitLegacyURL]
        } else {
            candidates = [legacyTaskFileURL()]
                + legacyAppGroupIdentifiers
                    .filter { $0 != appGroupIdentifier }
                    .map {
                        groupRoot(for: $0, fileManager: fileManager)
                            .appendingPathComponent(legacyRelativeTaskPath)
                    }
                + [legacyApplicationSupportDirectory(fileManager: fileManager)
                    .appendingPathComponent("tasks.json")]
        }

        guard let source = candidates.first(where: { fileManager.fileExists(atPath: $0.path) }) else {
            try database.markMigration(taskMigrationKey)
            return
        }
        let data = try Data(contentsOf: source)
        let tasks = try TaskDeckArchiveCodec.decodeLegacyTasks(data)
        try preserveLegacyFile(source, as: "tasks-before-sqlite.json", database: database)
        try database.replaceTasks(tasks, reason: "task-json-migration")
        try database.markMigration(taskMigrationKey)
    }

    private static func migratePreviousSharedDatabaseIfNeeded(
        into database: TaskDatabase,
        explicitLegacyURL: URL?,
        fileManager: FileManager
    ) throws {
        guard !(try database.hasMigrationMarker(sharedDatabaseMigrationKey)) else { return }
        let taskCount = try database.taskCount()
        let hasFocusData = try database.hasFocusData()
        if taskCount > 0 || hasFocusData {
            try database.markMigration(sharedDatabaseMigrationKey)
            return
        }

        let candidates: [URL]
        if let explicitLegacyURL {
            candidates = [explicitLegacyURL]
        } else {
            candidates = legacyAppGroupIdentifiers
                .filter { $0 != appGroupIdentifier }
                .map {
                    groupRoot(for: $0, fileManager: fileManager)
                        .appendingPathComponent(relativeDatabasePath)
                }
        }
        let target = database.url.standardizedFileURL
        guard let source = candidates.first(where: {
            $0.standardizedFileURL != target && fileManager.fileExists(atPath: $0.path)
        }) else {
            try database.markMigration(sharedDatabaseMigrationKey)
            return
        }

        try preserveLegacyFile(
            source,
            as: "taskdeck-before-app-group-migration.sqlite3",
            database: database,
            fileManager: fileManager
        )
        let legacyDatabase = try TaskDatabase(
            url: source,
            readOnly: true,
            fileManager: fileManager
        )
        try database.replaceAll(
            tasks: legacyDatabase.loadTasks(),
            sessions: legacyDatabase.loadFocusSessions(),
            active: legacyDatabase.loadActiveFocus(),
            reason: "app-group-database-migration"
        )
        try database.markMigration(sharedDatabaseMigrationKey)
        try database.markMigration(taskMigrationKey)
        try database.markMigration(focusMigrationKey)
    }

    private static func preserveLegacyFile(
        _ source: URL,
        as name: String,
        database: TaskDatabase,
        fileManager: FileManager = .default
    ) throws {
        let directory = database.url.deletingLastPathComponent()
            .appendingPathComponent("Backups/Legacy", isDirectory: true)
        let destination = directory.appendingPathComponent(name)
        guard !fileManager.fileExists(atPath: destination.path) else { return }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try fileManager.copyItem(at: source, to: destination)
    }
}
