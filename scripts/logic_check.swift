import Foundation
import SQLite3

@main
struct LogicCheck {
    @MainActor
    static func main() throws {
        try checkLegacyTaskMigration()
        try checkLegacyFocusMigration()
        try checkPreviousAppGroupDatabaseMigration()
        try checkSharedStorageMigration()
        try checkCorruptDatabaseProtection()
        try checkSchedulesAndWidgetCompletion()
        try checkDailyPlanning()
        checkQuickEntry()
        checkSlotSuggestions()
        try checkTaskLifecycleAndBackups()
        try checkTrashUndoAndSafeRestore()
        try checkVersionOneDatabaseMigration()
        try checkEstimateMigration()
        try checkEstimateAndTimingArchive()
        try checkSubtasksSearchAndFilters()
        try checkSharedWriteCoordination()
        try checkFocusLifecycle()
        try checkArchiveRoundTrip()
        try checkCompletionStreak()
        checkLanguagePreference()
        print("TaskDeck storage, migration, backup, editing, planning, quick entry, slots, focus, widget and JSON checks passed")
    }

    private static func checkQuickEntry() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let now = date(2026, 3, 7, 16)
        func parse(_ raw: String) -> QuickEntry {
            QuickEntry.parse(raw, now: now, calendar: calendar)
        }
        let full = parse("  !1 Write   @ToMoRrOw/09:15  release\t#Studio_设计-7 01H05M   ")
        precondition(full.hasTokens && full.title == "Write release")
        precondition(full.estimatedMinutes == 65 && full.direction == "Studio_设计-7" && full.priority == .urgent)
        precondition(full.dueAt == date(2026, 3, 8, 9, 15) && !full.isInbox)
        let plain = parse("  Draft   with\ttabs  ")
        precondition(!plain.hasTokens && plain.title == "Draft   with\ttabs")
        precondition(!parse("  \t ").hasTokens && parse("  \t ").title.isEmpty)
        precondition(parse("Work 30m").dueAt == nil && !parse("Work 30m").isInbox)
        precondition(parse("\u{FEFF}Work\u{FEFF}30m").estimatedMinutes == 30)
        precondition(!parse("Work\u{0085}!1").hasTokens)
        precondition(parse("Work @TODAY").dueAt == date(2026, 3, 7, 9))
        precondition(parse("Work @今天/00:00").dueAt == date(2026, 3, 7, 0))
        precondition(parse("Work @明天").dueAt == date(2026, 3, 8, 9))
        precondition(parse("Work @tomorrow/03:00").dueAt == date(2026, 3, 8, 3))
        precondition(parse("Work @2028-02-29/23:59").dueAt == date(2028, 2, 29, 23, 59))
        precondition(parse("Work @1583-01-01").dueAt == date(1583, 1, 1, 9))
        precondition(parse("Work @9999-12-31/15:59").dueAt == date(9999, 12, 31, 15, 59))
        let overlap = parse("Work @2026-11-01/01:30")
        precondition(overlap.dueAt == ISO8601DateFormatter().date(from: "2026-11-01T08:30:00Z"))
        var otherCalendar = Calendar(identifier: .buddhist)
        otherCalendar.timeZone = calendar.timeZone
        let gregorian = QuickEntry.parse("Work @2026-03-08", now: now, calendar: otherCalendar)
        precondition(gregorian.dueAt == date(2026, 3, 8, 9))
        for token in ["@INBOX", "@收件箱"] {
            let entry = parse("Work \(token) !3")
            precondition(entry.isInbox && entry.dueAt == nil && entry.priority == .normal)
        }
        for (word, minutes) in ["1m": 1, "05M": 5, "24h": 1440, "1h30m": 90, "59h59m": 3599,
                                "60h": 3600, "3600m": 3600] {
            precondition(parse("Work \(word)").estimatedMinutes == minutes)
        }
        let mixed = parse("Work #123 @later #Cafe\u{301}-2 !2 9m,")
        precondition(mixed.direction == "Cafe\u{301}-2" && mixed.priority == .important)
        precondition(mixed.title == "Work #123 @later 9m,")

        for token in [
            "0m", "-9m", "0h5m", "60h1m", "1h00m", "1h003m", "1h60m", "1.5h", "3601m", "３m",
            "18446744073709551616h", "@", "@today/", "@today/9:00", "@today/24:00", "@today/23:60",
            "@today/90:00", "@inbox/11:45", "@today/09:00/", "@2026-3-07", "@2025-02-29",
            "@1582-12-31", "@9999-12-31/16:00", "@2026-04-31", "@2026-03-08/02:30",
            "@tomorrow/02:00", "@tomorrow/０３:00", "#", "#123", "#-abc", "#Name.", "#a\u{200D}",
            "x#Tag", "!4", "!１"
        ] {
            let raw = "Keep   \(token)"
            let entry = parse(raw)
            precondition(!entry.hasTokens && entry.title == raw, "Invalid token consumed: \(token)")
        }
        for raw in ["!1", "@today  20m #A", "!1 !2 15m", "Work   !2 !3  #A #B  10m 10m @inbox @today"] {
            let entry = parse(raw)
            precondition(!entry.hasTokens && entry.title == raw)
        }
        let repeated = parse("Write #A  #B  @today @inbox 20m !1 !2")
        precondition(repeated.title == "Write #A #B @today @inbox !1 !2")
        precondition(repeated.estimatedMinutes == 20 && !repeated.isInbox && repeated.dueAt == nil)
    }

    private static func checkSlotSuggestions() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 11))!
        let tomorrow = calendar.dateInterval(of: .day, for: now)!.end
        let earlier = now.addingTimeInterval(-86_400)
        func task(_ id: Int, _ minutes: Int, _ due: Date? = nil, _ priority: TaskPriority = .normal) -> TaskItem {
            TaskItem(id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", id))!,
                     direction: "Test", title: "Task \(id)", estimatedMinutes: minutes, priority: priority, dueAt: due)
        }
        var revised = task(1, 55, now, .urgent)
        revised.estimatedMinutes = 20
        let late = task(2, 5, earlier, .urgent)
        let inbox = task(3, 15, nil, .urgent)
        let important = task(4, 10, earlier, .important)
        let lastSecond = task(5, 1, tomorrow.addingTimeInterval(-1))
        let tieA = task(6, 14)
        let tieB = task(7, 14)
        let shorter = task(8, 10)
        let overByOne = task(9, 20)
        let spent = task(10, 1)
        let exceeded = task(11, 1)
        var completed = task(12, 1)
        completed.completedAt = now
        var deleted = task(13, 1)
        deleted.deletedAt = now
        let active = task(14, 1)
        let tasks = [shorter, tieB, lastSecond, important, late, inbox, tieA, revised, overByOne, spent,
                     exceeded, completed, deleted, active, task(15, 1, tomorrow), task(16, 31), task(17, 61)]
        func session(_ task: TaskItem, _ seconds: Int, end: Date) -> FocusSession {
            FocusSession(taskID: task.id, taskTitle: task.title, direction: task.direction,
                         startedAt: end.addingTimeInterval(-Double(seconds)), endedAt: end, durationSeconds: seconds)
        }
        let sessions = [session(revised, 200, end: earlier), session(revised, 100, end: now),
                        session(lastSecond, 59, end: now), session(overByOne, 299, end: now),
                        session(spent, 60, end: now), session(exceeded, 61, end: now)]
        func matches(_ minutes: Int) -> [SlotSuggestion] {
            SlotSuggestion.matches(tasks: tasks, sessions: sessions, activeID: active.id,
                                   minutes: minutes, now: now, calendar: calendar)
        }
        let fits = matches(15)
        precondition(fits.map(\.task.id) == [late, revised, inbox, important, lastSecond, tieA, tieB, shorter].map(\.id))
        precondition(fits.map(\.remainingSeconds) == [300, 900, 900, 600, 1, 840, 840, 600])
        precondition(matches(0).isEmpty && matches(-1).isEmpty)
        precondition(matches(30).count == 9 && matches(60).count == 10 && matches(Int.max).count == 11)
        precondition(matches(30).first { $0.task.id == overByOne.id }?.remainingSeconds == 901)
    }

    @MainActor
    private static func checkLegacyTaskMigration() throws {
        let root = temporaryRoot("TaskDeckLegacyTaskMigration")
        let legacyURL = root.appendingPathComponent("Legacy/tasks.json")
        let databaseURL = root.appendingPathComponent("Shared/TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyID = UUID()
        let legacyJSON = """
        [
          {
            "id" : "\(legacyID.uuidString)",
            "direction" : "旧版任务",
            "title" : "升级后仍需保留",
            "estimatedMinutes" : 30,
            "reminderEnabled" : false,
            "createdAt" : "2026-08-31T12:00:00Z"
          }
        ]
        """
        let legacyData = Data(legacyJSON.utf8)
        try FileManager.default.createDirectory(
            at: legacyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try legacyData.write(to: legacyURL, options: .atomic)

        let store = TaskStore(databaseURL: databaseURL, legacyTaskURL: legacyURL)
        precondition(store.persistenceError == nil)
        precondition(store.tasks.count == 1)
        precondition(store.tasks.first?.id == legacyID)
        precondition(store.tasks.first?.originalEstimatedMinutes == 30)
        precondition(store.tasks.first?.priority == .normal)
        precondition(store.tasks.first?.recurrence == TaskRecurrence.none)
        precondition(store.tasks.first?.notes.isEmpty == true)

        // Migration copies data into SQLite and a legacy backup. It never moves,
        // edits, or deletes the user's original JSON file.
        let preservedLegacyData = try Data(contentsOf: legacyURL)
        precondition(preservedLegacyData == legacyData)
        let legacyBackup = databaseURL.deletingLastPathComponent()
            .appendingPathComponent("Backups/Legacy/tasks-before-sqlite.json")
        let legacyBackupData = try Data(contentsOf: legacyBackup)
        precondition(legacyBackupData == legacyData)
    }

    @MainActor
    private static func checkLegacyFocusMigration() throws {
        let root = temporaryRoot("TaskDeckLegacyFocusMigration")
        let legacyDirectory = root.appendingPathComponent("Legacy")
        let databaseURL = root.appendingPathComponent("Shared/TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: legacyDirectory, withIntermediateDirectories: true)

        let taskID = UUID()
        let base = Date(timeIntervalSince1970: 1_788_200_000)
        let session = FocusSession(
            taskID: taskID,
            taskTitle: "保留专注历史",
            direction: "数据升级",
            startedAt: base,
            endedAt: base.addingTimeInterval(600),
            durationSeconds: 600
        )
        let runtime = FocusRuntimeState(active: ActiveFocus(
            taskID: taskID,
            taskTitle: "保留运行中计时",
            direction: "数据升级",
            initiatedAt: base,
            estimatedMinutes: 25,
            runningSince: nil,
            accumulatedSeconds: 120
        ))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let sessionsData = try encoder.encode([session])
        let runtimeData = try encoder.encode(runtime)
        let sessionsURL = legacyDirectory.appendingPathComponent("focus-sessions.json")
        let runtimeURL = legacyDirectory.appendingPathComponent("focus-runtime.json")
        try sessionsData.write(to: sessionsURL, options: .atomic)
        try runtimeData.write(to: runtimeURL, options: .atomic)

        let focus = FocusStore(databaseURL: databaseURL, legacyDirectory: legacyDirectory)
        precondition(focus.sessions == [session])
        precondition(focus.active == runtime.active)
        let preservedSessionsData = try Data(contentsOf: sessionsURL)
        let preservedRuntimeData = try Data(contentsOf: runtimeURL)
        precondition(preservedSessionsData == sessionsData)
        precondition(preservedRuntimeData == runtimeData)

        let backupRoot = databaseURL.deletingLastPathComponent().appendingPathComponent("Backups/Legacy")
        let backedUpSessionsData = try Data(contentsOf: backupRoot.appendingPathComponent("focus-sessions-before-sqlite.json"))
        let backedUpRuntimeData = try Data(contentsOf: backupRoot.appendingPathComponent("focus-runtime-before-sqlite.json"))
        precondition(backedUpSessionsData == sessionsData)
        precondition(backedUpRuntimeData == runtimeData)
    }

    @MainActor
    private static func checkSharedStorageMigration() throws {
        let root = temporaryRoot("TaskDeckSharedStorage")
        let legacyURL = root.appendingPathComponent("Legacy/tasks.json")
        let groupRoot = root.appendingPathComponent("GroupContainer")
        let databaseURL = TaskDeckShared.databaseURL(groupRoot: groupRoot)
        defer { try? FileManager.default.removeItem(at: root) }

        let recurring = TaskItem(
            direction: "升级安全",
            title: "保留原任务并共享给 Widget",
            estimatedMinutes: 20,
            dueAt: Date(timeIntervalSince1970: 1_788_200_000),
            recurrence: .daily
        )
        let originalData = try encodeLegacyTasks([recurring])
        try FileManager.default.createDirectory(
            at: legacyURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try originalData.write(to: legacyURL, options: .atomic)

        let store = TaskStore(databaseURL: databaseURL, legacyTaskURL: legacyURL)
        precondition(store.tasks.count == 1)
        let completedAt = Date(timeIntervalSince1970: 1_788_200_500)
        let didToggle = try TaskDeckShared.toggleTask(id: recurring.id, at: databaseURL, now: completedAt)
        precondition(didToggle)

        let sharedTasks = try TaskDeckShared.loadTasks(from: databaseURL)
        precondition(sharedTasks.first(where: { $0.id == recurring.id })?.completedAt == completedAt)
        precondition(sharedTasks.count == 2)
        let preservedLegacyData = try Data(contentsOf: legacyURL)
        precondition(preservedLegacyData == originalData)

        // Re-opening the same database is idempotent and does not re-import JSON.
        let reopened = TaskStore(databaseURL: databaseURL, legacyTaskURL: legacyURL)
        precondition(reopened.tasks.count == 2)

        // Once migration is marked complete, intentionally deleting every task
        // must not resurrect the preserved legacy JSON on a later launch.
        try TaskDatabase(url: databaseURL).replaceTasks([], reason: "delete-all-check")
        let reopenedAfterDeleteAll = TaskStore(databaseURL: databaseURL, legacyTaskURL: legacyURL)
        precondition(reopenedAfterDeleteAll.tasks.isEmpty)
    }

    @MainActor
    private static func checkPreviousAppGroupDatabaseMigration() throws {
        let root = temporaryRoot("TaskDeckPreviousAppGroupMigration")
        let oldDatabaseURL = root.appendingPathComponent("OldGroup/TaskDeck/taskdeck.sqlite3")
        let newDatabaseURL = root.appendingPathComponent("NewGroup/TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let base = Date(timeIntervalSince1970: 1_788_500_000)
        let task = TaskItem(
            direction: "正式发布",
            title: "从旧 App Group 保留任务",
            estimatedMinutes: 35,
            priority: .important,
            createdAt: base
        )
        let session = FocusSession(
            taskID: task.id,
            taskTitle: task.title,
            direction: task.direction,
            startedAt: base,
            endedAt: base.addingTimeInterval(900),
            durationSeconds: 900
        )
        let active = ActiveFocus(
            taskID: task.id,
            taskTitle: task.title,
            direction: task.direction,
            initiatedAt: base.addingTimeInterval(1_000),
            estimatedMinutes: 35,
            runningSince: nil,
            accumulatedSeconds: 120
        )
        let oldDatabase = try TaskDatabase(url: oldDatabaseURL)
        try oldDatabase.replaceAll(
            tasks: [task],
            sessions: [session],
            active: active,
            reason: "prepare-previous-group"
        )
        let oldBytes = try Data(contentsOf: oldDatabaseURL)

        let migrated = try TaskDeckShared.taskDatabase(
            at: newDatabaseURL,
            legacyDatabaseURL: oldDatabaseURL
        )
        let migratedTasks = try migrated.loadTasks()
        let migratedSessions = try migrated.loadFocusSessions()
        let migratedActive = try migrated.loadActiveFocus()
        precondition(migratedTasks == [task])
        precondition(migratedSessions == [session])
        precondition(migratedActive == active)
        let oldBytesAfterMigration = try Data(contentsOf: oldDatabaseURL)
        precondition(oldBytesAfterMigration == oldBytes)

        let preservedDatabaseURL = newDatabaseURL.deletingLastPathComponent()
            .appendingPathComponent("Backups/Legacy/taskdeck-before-app-group-migration.sqlite3")
        let preservedBytes = try Data(contentsOf: preservedDatabaseURL)
        precondition(preservedBytes == oldBytes)

        try migrated.replaceAll(tasks: [], sessions: [], active: nil, reason: "clear-after-group-migration")
        let reopened = try TaskDeckShared.taskDatabase(
            at: newDatabaseURL,
            legacyDatabaseURL: oldDatabaseURL
        )
        let reopenedTasks = try reopened.loadTasks()
        let reopenedSessions = try reopened.loadFocusSessions()
        let reopenedActive = try reopened.loadActiveFocus()
        precondition(reopenedTasks.isEmpty)
        precondition(reopenedSessions.isEmpty)
        precondition(reopenedActive == nil)
    }

    @MainActor
    private static func checkCorruptDatabaseProtection() throws {
        let root = temporaryRoot("TaskDeckCorruptDatabase")
        let databaseURL = root.appendingPathComponent("taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let corruptData = Data("{ this is not sqlite".utf8)
        try corruptData.write(to: databaseURL, options: .atomic)

        let store = TaskStore(databaseURL: databaseURL)
        precondition(store.persistenceError != nil)
        let rejected = store.add(
            direction: "安全检查",
            title: "这条记录只能留在内存",
            estimatedMinutes: 10,
            dueAt: nil,
            reminderEnabled: false
        )
        precondition(rejected == nil && store.tasks.isEmpty)
        let databaseDataAfterAttemptedSave = try Data(contentsOf: databaseURL)
        precondition(databaseDataAfterAttemptedSave == corruptData)
    }

    @MainActor
    private static func checkSchedulesAndWidgetCompletion() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func date(_ day: Int, _ hour: Int = 9) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        for day in 2...8 {
            precondition(TaskSchedule.nextMondayMorning(after: date(day, 14), calendar: calendar) == date(9))
        }
        precondition(TaskRecurrence.daily.nextDate(after: date(2), completedAt: date(5, 8), calendar: calendar) == date(5))
        precondition(TaskRecurrence.weekdays.nextDate(after: date(2), completedAt: date(6), calendar: calendar) == date(9))
        precondition(TaskRecurrence.weekly.nextDate(after: date(2), completedAt: date(16), calendar: calendar) == date(23))
        precondition(TaskRecurrence.monthly.nextDate(after: date(2), completedAt: date(5), calendar: calendar)
            == calendar.date(byAdding: .month, value: 1, to: date(2)))

        let root = temporaryRoot("TaskDeckWidgetFocus")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        let task = store.add(direction: "Test", title: "Recurring", estimatedMinutes: 20,
                             dueAt: date(2), reminderEnabled: true, recurrence: .daily)!
        let other = store.add(direction: "Test", title: "Another", estimatedMinutes: 20,
                              dueAt: nil, reminderEnabled: false)!
        var revised = task
        revised.estimatedMinutes = 35
        precondition(store.update(revised)?.originalEstimatedMinutes == 20)
        let now = date(9, 14)
        precondition(focus.beginOrToggle(task, now: now.addingTimeInterval(-120)))
        focus.pause(now: now.addingTimeInterval(-90))
        focus.resume(now: now.addingTimeInterval(-45))
        let completion = try TaskDeckShared.completeTask(id: task.id, at: url, now: now, calendar: calendar)
        let repeated = try TaskDeckShared.completeTask(id: task.id, at: url, now: now, calendar: calendar)
        precondition(repeated == nil && completion?.nextTask?.dueAt == date(10))
        precondition(completion?.task.originalEstimatedMinutes == 20)
        precondition(completion?.nextTask?.originalEstimatedMinutes == 35)
        precondition(TaskDeckShared.reminderRequest(for: completion!.task, language: .english, now: now) == nil)
        precondition(TaskDeckShared.reminderRequest(for: completion!.nextTask!, language: .english, now: now) != nil)
        store.refreshFromDisk()
        focus.refreshFromDatabase()
        precondition(store.tasks.count == 3 && focus.active == nil && focus.seconds(for: task.id) == 75)
        precondition(store.update(task) == nil, "A stale editor must not restore a completed task")
        precondition(focus.beginOrToggle(other, now: now))
        focus.pause(now: now.addingTimeInterval(15))
        _ = try TaskDeckShared.toggleTask(id: other.id, at: url, now: now.addingTimeInterval(30))
        let reopened = FocusStore(databaseURL: url)
        precondition(reopened.active == nil && reopened.seconds(for: other.id) == 15)
        let next = completion!.nextTask!
        precondition(store.toggle(next, now: date(14, 0))?.dueAt == date(14))
        precondition(store.report(for: .day, reference: date(13)).completedCount == 0)
        precondition(store.report(for: .day, reference: date(14)).completedCount == 1)
        precondition(store.toggle(next, now: date(14, 12)) == nil && store.tasks.count == 4)
    }

    @MainActor
    private static func checkDailyPlanning() throws {
        let root = temporaryRoot("TaskDeckDailyPlanning")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 11))!
        let midnight = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: midnight)!
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: midnight)!
        precondition(tomorrow.timeIntervalSince(midnight) == 23 * 3_600)

        let done = (1...2).map {
            TaskItem(direction: "Plan", title: "Task \($0)", estimatedMinutes: 240, dueAt: now, completedAt: now)
        }
        let inbox = (1...8).map {
            TaskItem(direction: "Inbox", title: "Idea \($0)", estimatedMinutes: 90)
        }
        let older = TaskItem(direction: "Plan", title: "Carried", estimatedMinutes: 75, dueAt: midnight.addingTimeInterval(-1))
        let later = TaskItem(direction: "Plan", title: "Next week", estimatedMinutes: 60, dueAt: nextWeek)
        let unscheduledDone = TaskItem(direction: "Inbox", title: "Quick", estimatedMinutes: 40, completedAt: now)
        let deleted = TaskItem(direction: "Plan", title: "Deleted", estimatedMinutes: 60, dueAt: now, deletedAt: now)
        let fixture = done + inbox + [older, later, unscheduledDone, deleted]
        try TaskDatabase(url: url).replaceTasks(fixture)
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let full = store.dailyPlan(on: now)
        precondition(full.progress == 1 && full.plannedMinutes == 480 && full.excessMinutes == 0)
        precondition(store.tasks(for: .inbox, reference: now).count == 8)
        precondition(store.tasks(for: .overdue, reference: now).map(\.id) == [older.id])
        precondition(store.tasks(for: .allTasks, reference: now).count == 10)
        precondition(store.report(for: .day, reference: now).completedCount == 3)
        precondition(store.tasks(for: .nextSevenDays, reference: now).isEmpty)
        let tonight = TaskSchedule.today(after: tomorrow.addingTimeInterval(-90), calendar: calendar)
        precondition(tonight < tomorrow && tonight > tomorrow.addingTimeInterval(-90))
        let added = store.reschedule(inbox[0], to: tonight)!
        let over = store.dailyPlan(on: now)
        precondition(over.plannedMinutes == 570 && over.excessMinutes == 90 && over.availableMinutes == 0)
        precondition(over.progress == 2.0 / 3.0 && over.load == 1.1875)
        precondition(over.completionPercent == 66 && over.pending.map(\.id) == [added.id])
        precondition(DailyPlan.duration(over.excessMinutes) == "1h 30m")
        precondition(store.dailyPlan(on: now, budgetMinutes: 600).availableMinutes == 30)
        precondition(store.tasks(for: .nextSevenDays, reference: now).map(\.id) == [added.id])
        _ = store.reschedule(added, to: TaskSchedule.tomorrowMorning(after: now, calendar: calendar))
        let reopened = TaskStore(databaseURL: url, calendar: calendar)
        precondition(reopened.dailyPlan(on: now).progress == 1)
        precondition(reopened.tasks(for: .inbox, reference: now).count == 7)
        precondition(reopened.tasks(for: .tomorrow, reference: now).map(\.id) == [added.id])
        precondition(reopened.dailyPlan(on: tomorrow).plannedMinutes == 90)
        precondition(reopened.reschedule(added, to: nil)?.dueAt == nil)
        precondition(reopened.tasks(for: .inbox, reference: now).count == 8)
        precondition(reopened.reschedule(done[0], to: tomorrow) == nil)

        let focus = FocusStore(databaseURL: url, calendar: calendar)
        precondition(focus.beginOrToggle(older, now: midnight.addingTimeInterval(-300)))
        focus.pause(now: midnight.addingTimeInterval(120))
        precondition(focus.focusedToday(at: now) == 120)
        focus.resume(now: now.addingTimeInterval(-180))
        precondition(focus.focusedToday(at: now) == 300)
        _ = focus.finish(now: now)
        precondition(focus.focusedToday(at: now) == 300 && focus.seconds(for: older.id) == 600)
    }

    @MainActor
    private static func checkTaskLifecycleAndBackups() throws {
        let root = temporaryRoot("TaskDeckTaskLifecycle")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TaskStore(databaseURL: databaseURL)
        let task = store.add(
            direction: "产品发布",
            title: "输出三条改版结论",
            estimatedMinutes: 45,
            dueAt: Date().addingTimeInterval(3_600),
            reminderEnabled: true
        )!
        var editable = store.add(
            direction: "学习",
            title: "回顾 Swift 并记五条笔记",
            estimatedMinutes: 25,
            dueAt: nil,
            reminderEnabled: false
        )!

        editable.title = "回顾 Swift 并记录五条笔记"
        editable.estimatedMinutes = 50
        editable.priority = .urgent
        editable.notes = "从并发模型开始"
        let updated = store.update(editable)
        precondition(updated?.title == "回顾 Swift 并记录五条笔记")
        precondition(updated?.estimatedMinutes == 50)
        precondition(updated?.originalEstimatedMinutes == 25)
        precondition(updated?.priority == .urgent)
        precondition(updated?.id == editable.id)

        let delayedDate = Date().addingTimeInterval(7_200)
        precondition(store.reschedule(editable, to: delayedDate)?.dueAt == delayedDate)
        store.toggle(task)
        precondition(store.report(for: .day).completedCount == 1)
        precondition(store.report(for: .day).estimatedMinutes == 45)

        let reloaded = TaskStore(databaseURL: databaseURL)
        precondition(reloaded.tasks.first(where: { $0.id == editable.id })?.estimatedMinutes == 50)
        precondition(reloaded.tasks.first(where: { $0.id == editable.id })?.originalEstimatedMinutes == 25)
        precondition(reloaded.tasks(for: .completed).first?.title == "输出三条改版结论")

        let recurring = store.add(
            direction: "健康",
            title: "完成训练",
            estimatedMinutes: 35,
            dueAt: Date().addingTimeInterval(10_800),
            reminderEnabled: true,
            recurrence: .daily
        )!
        precondition(store.toggle(recurring)?.recurrence == .daily)
        let completed = store.tasks.first { $0.id == recurring.id }!
        _ = store.toggle(completed)
        precondition(store.tasks.first { $0.id == recurring.id }?.isCompleted == false)
        precondition(store.toggle(recurring) == nil)

        // Generate more than the retention limit and verify the newest 30 remain.
        for index in 0..<32 {
            var repeatedlyEdited = editable
            repeatedlyEdited.estimatedMinutes = 50 + index
            _ = store.update(repeatedlyEdited)
        }
        let backupDirectory = databaseURL.deletingLastPathComponent()
            .appendingPathComponent("Backups/Database")
        let backups = try FileManager.default.contentsOfDirectory(
            at: backupDirectory,
            includingPropertiesForKeys: nil
        ).filter { $0.pathExtension == "sqlite3" }
        precondition(backups.count == 30)
        let database = try TaskDatabase(url: databaseURL)
        guard let oldest = try database.listBackups().last else {
            preconditionFailure("Missing backup at the retention limit")
        }
        let expected = try TaskDatabase(url: oldest.url, readOnly: true).loadTasks()
        try database.restoreBackup(at: oldest.url)
        let restored = try database.loadTasks()
        precondition(restored == expected)
        precondition(restored.first { $0.id == editable.id }?.originalEstimatedMinutes == 25)
    }

    @MainActor
    private static func checkTrashUndoAndSafeRestore() throws {
        let root = temporaryRoot("TaskDeckTrashAndRestore")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let store = TaskStore(databaseURL: databaseURL)
        let focus = FocusStore(databaseURL: databaseURL)
        let first = store.add(direction: "安全删除", title: "保留任务 A", estimatedMinutes: 20, dueAt: nil, reminderEnabled: false)!
        store.delete(first)
        precondition(store.activeTasks.isEmpty)
        precondition(store.trashedTasks.map(\.id) == [first.id])
        precondition(store.tasks(for: .inbox).isEmpty)
        precondition(store.report(for: .day).createdCount == 0)
        let couldToggleDeletedTask = try TaskDeckShared.toggleTask(id: first.id, at: databaseURL)
        precondition(!couldToggleDeletedTask)

        let reopened = TaskStore(databaseURL: databaseURL)
        precondition(reopened.trashedTasks.first?.id == first.id)
        precondition(reopened.undoLastDelete() == nil)
        precondition(store.undoLastDelete()?.id == first.id)
        precondition(store.activeTasks.first?.id == first.id)

        _ = store.add(direction: "安全恢复", title: "保留任务 B", estimatedMinutes: 25, dueAt: nil, reminderEnabled: false)
        let database = try TaskDatabase(url: databaseURL)
        guard let oneTaskBackup = try database.listBackups().first(where: { $0.isValid && $0.taskCount == 1 }) else {
            preconditionFailure("Expected an automatic backup containing one task")
        }
        _ = store.add(direction: "安全恢复", title: "稍后移除的任务 C", estimatedMinutes: 30, dueAt: nil, reminderEnabled: false)
        precondition(store.activeTasks.count == 3)
        try store.restoreBackup(oneTaskBackup, focusStore: focus)
        precondition(store.activeTasks.count == 1)
        precondition(store.activeTasks.first?.id == first.id)
        let backupsAfterRestore = try database.listBackups()
        precondition(backupsAfterRestore.contains(where: { $0.url.lastPathComponent.contains("before-restore") }))

        let bytesBeforeInvalidRestore = try Data(contentsOf: databaseURL)
        let corruptURL = database.backupDirectory.appendingPathComponent("TaskDeck-corrupt.sqlite3")
        try Data("not a sqlite database".utf8).write(to: corruptURL, options: .atomic)
        guard let corruptBackup = try database.listBackups().first(where: { $0.url.lastPathComponent == corruptURL.lastPathComponent }) else {
            preconditionFailure("Expected corrupt backup to remain visible")
        }
        precondition(!corruptBackup.isValid)
        do {
            try database.restoreBackup(at: corruptURL)
            preconditionFailure("A corrupt backup must not be restored")
        } catch { }
        let bytesAfterCorruptRestore = try Data(contentsOf: databaseURL)
        precondition(bytesAfterCorruptRestore == bytesBeforeInvalidRestore)

        let outsideURL = root.appendingPathComponent("outside.sqlite3")
        try Data(contentsOf: databaseURL).write(to: outsideURL, options: .atomic)
        do {
            try database.restoreBackup(at: outsideURL)
            preconditionFailure("A database outside the managed backup folder must not be restored")
        } catch { }
        let bytesAfterOutsideRestore = try Data(contentsOf: databaseURL)
        precondition(bytesAfterOutsideRestore == bytesBeforeInvalidRestore)
    }

    private static func checkVersionOneDatabaseMigration() throws {
        let root = temporaryRoot("TaskDeckVersionOneMigration")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let taskID = UUID()
        try executeRawSQLite(at: databaseURL, sql: """
        CREATE TABLE tasks (
            id TEXT PRIMARY KEY NOT NULL, direction TEXT NOT NULL, title TEXT NOT NULL,
            notes TEXT NOT NULL, estimated_minutes INTEGER NOT NULL, priority TEXT NOT NULL,
            due_at REAL, reminder_enabled INTEGER NOT NULL, recurrence TEXT NOT NULL,
            created_at REAL NOT NULL, completed_at REAL, generated_next_task_id TEXT
        );
        INSERT INTO tasks VALUES ('\(taskID.uuidString)', '迁移', '版本一任务', '', 25, 'normal', NULL, 0, 'none', 1788200000, NULL, NULL);
        PRAGMA user_version = 1;
        """)

        let database = try TaskDatabase(url: databaseURL)
        let tasks = try database.loadTasks()
        precondition(tasks.count == 1)
        precondition(tasks.first?.id == taskID)
        precondition(tasks.first?.deletedAt == nil)
        let schemaVersion = try scalarRawSQLite(at: databaseURL, sql: "PRAGMA user_version")
        let deletedColumnCount = try scalarRawSQLite(
            at: databaseURL,
            sql: "SELECT COUNT(*) FROM pragma_table_info('tasks') WHERE name = 'deleted_at'"
        )
        precondition(schemaVersion == 4)
        precondition(deletedColumnCount == 1)
        precondition(tasks.first?.originalEstimatedMinutes == 25)
    }

    @MainActor
    private static func checkEstimateMigration() throws {
        let root = temporaryRoot("TaskDeckEstimateMigration")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let task = TaskItem(direction: "Test", title: "Existing task", estimatedMinutes: 60)
        try TaskDatabase(url: url).replaceTasks([task])
        try executeRawSQLite(at: url, sql: """
        ALTER TABLE tasks DROP COLUMN original_estimated_minutes;
        PRAGMA user_version = 3;
        CREATE TRIGGER block_migration BEFORE UPDATE ON tasks
        BEGIN SELECT RAISE(ABORT, 'Simulated interruption'); END;
        """)
        let legacy = try TaskDatabase(url: url, readOnly: true).loadTasks()
        precondition(legacy.first?.originalEstimatedMinutes == 60)
        do {
            _ = try TaskDatabase(url: url)
            preconditionFailure("A failed backfill must roll back the schema change")
        } catch let error as TaskDatabaseError {
            precondition(error.message.contains("Simulated interruption"))
        }
        let columns = try scalarRawSQLite(at: url, sql: """
            SELECT COUNT(*) FROM pragma_table_info('tasks') WHERE name = 'original_estimated_minutes'
            """)
        let oldVersion = try scalarRawSQLite(at: url, sql: "PRAGMA user_version")
        precondition(columns == 0 && oldVersion == 3)
        try executeRawSQLite(at: url, sql: "DROP TRIGGER block_migration")

        let store = TaskStore(databaseURL: url)
        let saved = try scalarRawSQLite(at: url, sql: "SELECT original_estimated_minutes FROM tasks")
        precondition(saved == 60)
        guard let backup = try store.listBackups().first(where: { $0.url.lastPathComponent.contains("before-schema-v4") }) else {
            preconditionFailure("Missing pre-migration backup")
        }
        let prior = try TaskDatabase(url: backup.url, readOnly: true).loadTasks()
        precondition(prior.first?.id == task.id && prior.first?.originalEstimatedMinutes == 60)
        let draft = TaskItem(id: task.id, direction: "Test", title: "Revised", estimatedMinutes: 85)
        precondition(store.update(draft)?.originalEstimatedMinutes == 60)

        // Version 3 readers use explicit columns. Their writes must preserve known
        // baselines while newly inserted tasks get a baseline on the next upgrade.
        let revised = try scalarRawSQLite(at: url, sql: "SELECT estimated_minutes FROM tasks")
        precondition(revised == 85)
        try executeRawSQLite(at: url, sql: """
            UPDATE tasks SET estimated_minutes = 90;
            INSERT INTO tasks (id, direction, title, notes, estimated_minutes, priority,
                reminder_enabled, recurrence, created_at)
            VALUES ('\(UUID().uuidString)', 'Test', 'Legacy insert', '', 15, 'normal', 0, 'none', 1788000000);
            PRAGMA user_version = 3;
            """)
        for _ in 0..<2 {
            let tasks = try TaskDatabase(url: url).loadTasks()
            let edited = tasks.first { $0.id == task.id }
            precondition(edited?.estimatedMinutes == 90 && edited?.originalEstimatedMinutes == 60)
            precondition(tasks.first { $0.id != task.id }?.originalEstimatedMinutes == 15)
        }
    }

    private static func checkEstimateAndTimingArchive() throws {
        let root = temporaryRoot("TaskDeckTiming")
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try TaskDatabase(url: root.appendingPathComponent("taskdeck.sqlite3"))
        for value in ["null", "-4", "0", "3601", "2.5", "true", "\"55\""] {
            let legacy = """
                [{"title":"Legacy","estimatedMinutes":45,"originalEstimatedMinutes":\(value)}]
                """
            let tasks = try TaskDeckArchiveCodec.decodeLegacyTasks(Data(legacy.utf8))
            precondition(tasks.first?.originalEstimatedMinutes == 45)
        }
        let now = Date(timeIntervalSince1970: 1_788_500_000)
        let task = TaskItem(direction: "Test", title: "Tracked", estimatedMinutes: 85, originalEstimatedMinutes: 60)
        let session = FocusSession(
            taskID: task.id, taskTitle: task.title, direction: task.direction,
            startedAt: now, endedAt: now, durationSeconds: 0
        )
        let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: [task], focusSessions: [session], activeFocus: nil
        ))
        guard case let .archive(archive) = try TaskDeckArchiveCodec.decode(data) else {
            preconditionFailure("Expected a full archive")
        }
        try database.replaceAll(tasks: archive.tasks, sessions: archive.focusSessions, active: nil)
        let tasks = try database.loadTasks()
        let sessions = try database.loadFocusSessions()
        precondition(tasks.first?.estimatedMinutes == 85 && tasks.first?.originalEstimatedMinutes == 60)
        precondition(sessions.count == 1 && sessions.first?.durationSeconds == 0)

        var entry = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        var records = entry["focusSessions"] as! [[String: Any]]
        for invalid in [-1, Int(Int32.max) + 1] {
            records[0]["durationSeconds"] = invalid
            entry["focusSessions"] = records
            do {
                _ = try TaskDeckArchiveCodec.decode(JSONSerialization.data(withJSONObject: entry))
                preconditionFailure("Invalid session duration accepted")
            } catch is TaskDatabaseError {}
        }
        let invalidTimer = ActiveFocus(
            taskID: task.id, taskTitle: task.title, direction: task.direction,
            initiatedAt: now, estimatedMinutes: 85, runningSince: nil, accumulatedSeconds: 1e30
        )
        let invalidArchive = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: [task], focusSessions: [], activeFocus: invalidTimer
        ))
        do {
            _ = try TaskDeckArchiveCodec.decode(invalidArchive)
            preconditionFailure("Invalid timer passed archive checks")
        } catch is TaskDatabaseError {}
        do {
            try database.replaceAll(tasks: [], sessions: [], active: invalidTimer)
            preconditionFailure("Invalid timer replaced the workspace")
        } catch is TaskDatabaseError {}
        let invalidBackup = database.backupDirectory.appendingPathComponent("invalid-timer.sqlite3")
        try FileManager.default.copyItem(at: database.url, to: invalidBackup)
        try executeRawSQLite(at: invalidBackup, sql: """
            INSERT INTO focus_runtime VALUES (1, '\(task.id.uuidString)', 'Test', '', 1788500000, 85, NULL, 1e30);
            DELETE FROM tasks;
            """)
        do {
            try database.restoreBackup(at: invalidBackup)
            preconditionFailure("Invalid timer passed backup restoration")
        } catch let error as TaskDatabaseError {
            precondition(error.operation == "Read timer")
        }
        let liveBytes = try Data(contentsOf: database.url)
        for (index, update) in [
            "duration_seconds = -1",
            "duration_seconds = 2147483648",
            "duration_seconds = 0.5",
            "ended_at = started_at - 1",
            "started_at = 'invalid'"
        ].enumerated() {
            let bad = database.backupDirectory.appendingPathComponent("bad-session-\(index).sqlite3")
            try FileManager.default.copyItem(at: database.url, to: bad)
            try executeRawSQLite(at: bad, sql: "DELETE FROM tasks; UPDATE focus_sessions SET \(update)")
            do {
                try database.restoreBackup(at: bad)
                preconditionFailure("Invalid session passed backup restoration")
            } catch let error as TaskDatabaseError {
                precondition(error.operation == "Read focus")
            }
            let unchanged = try Data(contentsOf: database.url)
            precondition(unchanged == liveBytes)
        }
        let badTask = database.backupDirectory.appendingPathComponent("bad-task.sqlite3")
        try FileManager.default.copyItem(at: database.url, to: badTask)
        try executeRawSQLite(at: badTask, sql: "UPDATE tasks SET id = 'invalid'")
        do {
            try database.restoreBackup(at: badTask)
            preconditionFailure("Invalid task passed backup restoration")
        } catch let error as TaskDatabaseError {
            precondition(error.message.contains("invalid ID"))
        }
        let afterRollback = try database.loadTasks()
        let restoredSessions = try database.loadFocusSessions()
        precondition(afterRollback == tasks && restoredSessions == sessions)
    }

    @MainActor
    private static func checkSubtasksSearchAndFilters() throws {
        let root = temporaryRoot("TaskDeckSubtasksSearchFilters")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TaskStore(databaseURL: databaseURL)

        let overdue = store.add(
            direction: "发布",
            title: "完成 1.8 验收",
            notes: "包含数据库和界面",
            estimatedMinutes: 40,
            priority: .urgent,
            dueAt: Date().addingTimeInterval(-3_600),
            reminderEnabled: false,
            subtasks: [
                Subtask(title: "验收 API 搜索", position: 0),
                Subtask(title: "检查菜单栏", position: 1)
            ]
        )!
        let unscheduled = store.add(
            direction: "学习",
            title: "整理 SwiftUI 笔记",
            estimatedMinutes: 25,
            priority: .important,
            dueAt: nil,
            reminderEnabled: false
        )!
        _ = store.add(
            direction: "计划",
            title: "准备下周迭代",
            estimatedMinutes: 30,
            dueAt: Date().addingTimeInterval(3 * 86_400),
            reminderEnabled: false
        )

        precondition(store.tasks(for: .today, searchText: "API").map(\.id) == [overdue.id])
        precondition(store.tasks(for: .allTasks, priorityFilter: .urgent, dateFilter: .overdue).map(\.id) == [overdue.id])
        precondition(store.tasks(for: .inbox, priorityFilter: .important, dateFilter: .unscheduled).map(\.id) == [unscheduled.id])
        precondition(store.tasks(for: .allTasks, dateFilter: .upcoming).count == 1)

        let firstSubtaskID = overdue.subtasks[0].id
        store.toggleSubtask(taskID: overdue.id, subtaskID: firstSubtaskID)
        var persisted = TaskStore(databaseURL: databaseURL).tasks.first(where: { $0.id == overdue.id })
        precondition(persisted?.subtasks.first?.isCompleted == true)
        precondition(persisted?.completedSubtaskCount == 1)

        _ = store.addSubtask(to: overdue, title: "  生成发布说明  ")
        persisted = TaskStore(databaseURL: databaseURL).tasks.first(where: { $0.id == overdue.id })
        precondition(persisted?.subtasks.last?.title == "生成发布说明")
        if let lastID = persisted?.subtasks.last?.id {
            store.deleteSubtask(taskID: overdue.id, subtaskID: lastID)
        }
        persisted = TaskStore(databaseURL: databaseURL).tasks.first(where: { $0.id == overdue.id })
        precondition(persisted?.subtasks.count == 2)

        let recurring = store.add(
            direction: "例行",
            title: "执行双步骤巡检",
            estimatedMinutes: 20,
            dueAt: Date().addingTimeInterval(3_600),
            reminderEnabled: false,
            recurrence: .daily,
            subtasks: [Subtask(title: "步骤一", completedAt: Date()), Subtask(title: "步骤二")]
        )!
        guard let next = store.toggle(recurring) else {
            preconditionFailure("Expected a new recurring task")
        }
        precondition(next.subtasks.count == 2)
        precondition(next.subtasks.allSatisfy { !$0.isCompleted })
        precondition(Set(next.subtasks.map(\.id)).isDisjoint(with: Set(recurring.subtasks.map(\.id))))

        let focus = FocusStore(databaseURL: databaseURL)
        let archiveData = try store.exportArchive(focusStore: focus)
        guard case let .archive(archive) = try TaskDeckArchiveCodec.decode(archiveData) else {
            preconditionFailure("Expected TaskDeck archive")
        }
        precondition(archive.schemaVersion == 5)
        precondition(archive.tasks.first(where: { $0.id == overdue.id })?.subtasks.count == 2)
    }

    @MainActor
    private static func checkFocusLifecycle() throws {
        let root = temporaryRoot("TaskDeckFocusLifecycle")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let task = TaskItem(direction: "写作", title: "完成专注测试", estimatedMinutes: 25)
        let base = Date(timeIntervalSince1970: 1_788_200_000)
        let focus = FocusStore(databaseURL: databaseURL)
        precondition(focus.beginOrToggle(task, now: base))
        focus.pause(now: base.addingTimeInterval(600))
        precondition(Int(focus.elapsed(at: base.addingTimeInterval(800))) == 600)
        focus.resume(now: base.addingTimeInterval(900))
        precondition(focus.finish(now: base.addingTimeInterval(1_500))?.durationSeconds == 600)

        let interval = DateInterval(start: base, end: base.addingTimeInterval(2_000))
        precondition(focus.totalSeconds(in: interval) == 1_200)
        let reloaded = FocusStore(databaseURL: databaseURL)
        precondition(reloaded.sessions.count == 2)
        precondition(reloaded.active == nil)
        precondition(reloaded.totalSeconds(in: interval) == 1_200)
    }

    @MainActor
    private static func checkSharedWriteCoordination() throws {
        let root = temporaryRoot("TaskDeckSharedWriteCoordination")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let firstWindow = TaskStore(databaseURL: databaseURL)
        let staleWindow = TaskStore(databaseURL: databaseURL)
        let firstTask = firstWindow.add(
            direction: "并发安全",
            title: "Widget 先完成这件事",
            estimatedMinutes: 20,
            dueAt: nil,
            reminderEnabled: false
        )!
        _ = staleWindow.add(
            direction: "并发安全",
            title: "旧视图再添加一件事",
            estimatedMinutes: 15,
            dueAt: nil,
            reminderEnabled: false
        )
        let tasksAfterBothAdds = try TaskDeckShared.loadTasks(from: databaseURL)
        precondition(tasksAfterBothAdds.count == 2)

        let completedAt = Date(timeIntervalSince1970: 1_788_400_000)
        _ = try TaskDeckShared.toggleTask(id: firstTask.id, at: databaseURL, now: completedAt)
        guard var taskFromStaleWindow = staleWindow.tasks.first(where: { $0.id != firstTask.id }) else {
            preconditionFailure("Expected the task added from the stale view")
        }
        taskFromStaleWindow.priority = .urgent
        _ = staleWindow.update(taskFromStaleWindow)

        let coordinatedTasks = try TaskDeckShared.loadTasks(from: databaseURL)
        precondition(coordinatedTasks.count == 2)
        precondition(coordinatedTasks.first(where: { $0.id == firstTask.id })?.completedAt == completedAt)
        precondition(coordinatedTasks.first(where: { $0.id == taskFromStaleWindow.id })?.priority == .urgent)
    }

    @MainActor
    private static func checkArchiveRoundTrip() throws {
        let root = temporaryRoot("TaskDeckArchiveRoundTrip")
        let sourceURL = root.appendingPathComponent("Source/taskdeck.sqlite3")
        let targetURL = root.appendingPathComponent("Target/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let sourceTasks = TaskStore(databaseURL: sourceURL)
        let sourceFocus = FocusStore(databaseURL: sourceURL)
        let task = sourceTasks.add(
            direction: "导入导出",
            title: "验证完整 JSON 归档",
            estimatedMinutes: 40,
            priority: .important,
            dueAt: nil,
            reminderEnabled: false
        )!
        let base = Date(timeIntervalSince1970: 1_788_300_000)
        precondition(sourceFocus.beginOrToggle(task, now: base))
        _ = sourceFocus.finish(note: "完成归档验证", now: base.addingTimeInterval(300))
        let archiveData = try sourceTasks.exportArchive(focusStore: sourceFocus)

        guard case let .archive(decoded) = try TaskDeckArchiveCodec.decode(archiveData) else {
            preconditionFailure("Expected a complete TaskDeck archive")
        }
        precondition(decoded.schemaVersion == 5)
        precondition(decoded.tasks.count == 1)
        precondition(decoded.focusSessions.count == 1)
        precondition(decoded.focusSessions.first?.note == "完成归档验证")

        let targetTasks = TaskStore(databaseURL: targetURL)
        let targetFocus = FocusStore(databaseURL: targetURL)
        try targetTasks.importArchive(archiveData, focusStore: targetFocus)
        precondition(targetTasks.tasks == decoded.tasks)
        precondition(targetFocus.sessions == decoded.focusSessions)

        let targetBackupDirectory = targetURL.deletingLastPathComponent()
            .appendingPathComponent("Backups/Database")
        let importBackups = try FileManager.default.contentsOfDirectory(
            at: targetBackupDirectory,
            includingPropertiesForKeys: nil
        )
        precondition(importBackups.contains(where: { $0.pathExtension == "sqlite3" }))

        // Legacy arrays remain import-compatible and replace tasks only.
        let legacyTask = TaskItem(direction: "兼容", title: "导入旧版 JSON", estimatedMinutes: 15)
        try targetTasks.importArchive(encodeLegacyTasks([legacyTask]), focusStore: targetFocus)
        precondition(targetTasks.tasks.count == 1)
        precondition(targetTasks.tasks.first?.id == legacyTask.id)
        precondition(targetTasks.tasks.first?.title == legacyTask.title)
        precondition(targetFocus.sessions.count == 1)
    }

    @MainActor
    private static func checkCompletionStreak() throws {
        let root = temporaryRoot("TaskDeckStreak")
        let databaseURL = root.appendingPathComponent("TaskDeck/taskdeck.sqlite3")
        defer { try? FileManager.default.removeItem(at: root) }

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let tasks = (0..<3).map { offset in
            TaskItem(
                direction: "连续行动",
                title: "第 \(offset + 1) 天",
                estimatedMinutes: 15,
                completedAt: calendar.date(byAdding: .day, value: -offset, to: today)
            )
        }
        try TaskDatabase(url: databaseURL).replaceTasks(tasks, reason: "streak-check")
        precondition(TaskStore(databaseURL: databaseURL).completionStreak() == 3)
    }

    @MainActor
    private static func checkLanguagePreference() {
        let suiteName = "TaskDeckLanguageCheck-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            preconditionFailure("Could not create isolated user defaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let language = LanguageStore(defaults: defaults, syncsSharedDefaults: false)
        precondition(language.current == .simplifiedChinese)
        language.current = .english
        precondition(defaults.string(forKey: LanguageStore.defaultsKey) == AppLanguage.english.rawValue)
        precondition(TaskFilter.today.title(in: language.current) == "Today")
        precondition(TaskPriority.urgent.title(in: language.current) == "Urgent")
        precondition(TaskRecurrence.weekdays.title(in: language.current) == "Weekdays")
        precondition(ReportPeriod.month.reportTitle(in: language.current) == "Monthly Action Report")
    }

    private static func temporaryRoot(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)")
    }

    private static func encodeLegacyTasks(_ tasks: [TaskItem]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(tasks)
    }

    private static func executeRawSQLite(at url: URL, sql: String) throws {
        var database: OpaquePointer?
        guard sqlite3_open(url.path, &database) == SQLITE_OK, let database else {
            throw NSError(domain: "TaskDeckLogicCheck", code: 1)
        }
        defer { sqlite3_close(database) }
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "TaskDeckLogicCheck", code: 2)
        }
    }

    private static func scalarRawSQLite(at url: URL, sql: String) throws -> Int {
        var database: OpaquePointer?
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let database else {
            throw NSError(domain: "TaskDeckLogicCheck", code: 3)
        }
        defer { sqlite3_close(database) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw NSError(domain: "TaskDeckLogicCheck", code: 4)
        }
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_ROW else {
            throw NSError(domain: "TaskDeckLogicCheck", code: 5)
        }
        return Int(sqlite3_column_int(statement, 0))
    }
}
