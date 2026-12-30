import UserNotifications
import XCTest

final class TaskDeckTests: XCTestCase {
    @MainActor
    func testPlannerRechecksCrossDayConflictsBeforeSchedulingAnInboxTask() throws {
        try withTemporaryDatabase { url in
            let calendar = DayStamp.gregorian(.gmt)
            let store = TaskStore(databaseURL: url, calendar: calendar)
            let other = TaskStore(databaseURL: url, calendar: calendar)
            let midnight = try XCTUnwrap(ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z"))
            let start = midnight.addingTimeInterval(-600)
            let alert = start.addingTimeInterval(-3600)
            let inbox = try XCTUnwrap(store.add(direction: "", title: "Prepare handoff",
                estimatedMinutes: 30, dueAt: nil, reminderEnabled: true,
                deadlineDay: "2026-12-31", reminderAt: alert))
            let meeting = try XCTUnwrap(other.add(direction: "Team", title: "Midnight review",
                estimatedMinutes: 20, dueAt: midnight, reminderEnabled: true))
            XCTAssertNil(store.moveBlock(inbox, to: start))
            let revised = try XCTUnwrap(other.moveBlock(meeting, to: midnight.addingTimeInterval(300)))
            XCTAssertNil(store.moveBlock(inbox, to: start, accepting: [meeting]))
            let moved = try XCTUnwrap(store.moveBlock(inbox, to: start, accepting: [revised]))
            XCTAssertEqual(moved.effectiveReminderAt, alert)
            XCTAssertEqual(moved.deadlineDay, inbox.deadlineDay)
            let reopened = TaskStore(databaseURL: url, calendar: calendar)
            let evening = Planner.blocks(tasks: reopened.tasks, on: start, calendar: calendar)
            let morning = Planner.blocks(tasks: reopened.tasks, on: midnight, calendar: calendar)
            XCTAssertEqual(evening.map(\.end), [midnight])
            XCTAssertEqual(evening.map(\.columnCount), [1])
            XCTAssertEqual(morning.map(\.columnCount), [2, 2])
            XCTAssertEqual(morning.first?.task.id, inbox.id)
            XCTAssertEqual(morning.first?.end, midnight.addingTimeInterval(1200))
            XCTAssertEqual(morning.last?.task.effectiveReminderAt, revised.dueAt)
        }
    }

    @MainActor
    func testReminderRefreshReplacesMovedNotificationsAndProtectsFocusAlerts() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let planned = TaskItem(direction: "Planning", title: "Launch", estimatedMinutes: 25,
            dueAt: now.addingTimeInterval(5400), reminderEnabled: true)
        let inbox = TaskItem(direction: "", title: "Follow up", estimatedMinutes: 10,
            reminderEnabled: true, reminderAt: now.addingTimeInterval(1201))
        let request = try XCTUnwrap(TaskDeckShared.reminderRequest(for: planned, language: .english, now: now))
        let unchanged = NotificationManager.PendingReminder(request)
        let immediate = UNNotificationRequest(identifier: "taskdeck.pomodoro.test",
            content: UNMutableNotificationContent(), trigger: nil)
        let focus = NotificationManager.PendingReminder(immediate)
        let changes = NotificationManager.reminderChanges(tasks: [planned, inbox], pending: [unchanged, focus],
                                                         language: .english, now: now)
        XCTAssertTrue(changes.cancel.isEmpty)
        XCTAssertEqual(changes.schedule.map(\.identifier), [inbox.id.uuidString])
        let pending = try XCTUnwrap(changes.schedule.first)
        let trigger = try XCTUnwrap(pending.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.date, inbox.reminderAt)
        var moved = planned
        moved.reminderAt = now.addingTimeInterval(503)
        let updated = NotificationManager.reminderChanges(tasks: [moved],
            pending: [unchanged, focus, NotificationManager.PendingReminder(pending)], language: .english, now: now)
        XCTAssertEqual(updated.cancel, [inbox.id.uuidString])
        XCTAssertEqual(updated.schedule.map(\.identifier), [planned.id.uuidString])
        let expired = NotificationManager.reminderChanges(tasks: [moved], pending: [unchanged, focus],
            language: .english, now: now.addingTimeInterval(504))
        XCTAssertTrue(expired.schedule.isEmpty)
        XCTAssertEqual(expired.cancel, [planned.id.uuidString])
    }

    @MainActor
    func testFocusHistoryUndoCannotCrossAnImportOrDatabaseRestore() throws {
        try withTemporaryDatabase { url in
            let store = TaskStore(databaseURL: url)
            let focus = FocusStore(databaseURL: url)
            let task = try XCTUnwrap(store.add(direction: "Planning", title: "Review",
                estimatedMinutes: 25, dueAt: nil, reminderEnabled: false))
            let start = Date(timeIntervalSince1970: 1_700_000_000)
            let end = start.addingTimeInterval(120)
            let now = end.addingTimeInterval(60)
            try focus.addRecord(taskID: task.id, start: start, end: end, note: "First", now: now)
            XCTAssertTrue(focus.canUndoRecordChange)
            let backup = try store.exportArchive(focusStore: focus)
            let original = try XCTUnwrap(focus.sessions.first)
            try focus.editRecord(expected: original, note: "Updated", now: now)
            XCTAssertEqual(focus.sessions.first?.durationSeconds, 120)
            XCTAssertEqual(focus.sessions.first?.note, "Updated")
            try store.importArchive(backup, focusStore: focus)
            XCTAssertFalse(focus.canUndoRecordChange)
            XCTAssertEqual(focus.sessions, [original])
            _ = try XCTUnwrap(store.add(direction: "Planning", title: "Later",
                estimatedMinutes: 10, dueAt: nil, reminderEnabled: false))
            let sqlBackup = try XCTUnwrap(store.listBackups().first {
                $0.isValid && $0.taskCount == 1 && $0.focusSessionCount == 1
            })
            try focus.deleteRecord(expected: original)
            XCTAssertTrue(focus.sessions.isEmpty)
            XCTAssertTrue(focus.canUndoRecordChange)
            try store.restoreBackup(sqlBackup, focusStore: focus)
            XCTAssertFalse(focus.canUndoRecordChange)
            XCTAssertEqual(focus.sessions.count, 1)
            XCTAssertEqual(focus.sessions.first?.id, original.id)
            XCTAssertEqual(FocusStore(databaseURL: url).seconds(for: task.id), 120)
        }
    }

    @MainActor
    func testSavedViewsRememberCriteriaAndReevaluateLocalDays() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let day = try XCTUnwrap(DayStamp.date("2026-12-30"))
            let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: day))
            let first = try XCTUnwrap(store.add(direction: "Work", title: "Red", estimatedMinutes: 30,
                priority: .urgent, dueAt: nil, reminderEnabled: false, deadlineDay: "2026-12-30"))
            let second = try XCTUnwrap(store.add(direction: "Work", title: "Blue", estimatedMinutes: 20,
                priority: .urgent, dueAt: nil, reminderEnabled: false, deadlineDay: "2026-12-31"))
            let view = SavedTaskView(name: "  Critical  ", list: .inbox, direction: "Work", query: " ",
                                     priority: .urgent, date: .deadlineToday)
            let data = try JSONEncoder().encode([view])
            let saved = try XCTUnwrap(SavedTaskView.read(data)?.first)
            XCTAssertEqual(saved, view)
            XCTAssertEqual(saved.name, "Critical")
            XCTAssertEqual(saved.query, "")
            XCTAssertTrue(saved.canSave(in: []))
            XCTAssertFalse(saved.canSave(in: [view]))
            XCTAssertNil(SavedTaskView.read(Data("{}".utf8)))
            let duplicates = try JSONEncoder().encode([view, view])
            XCTAssertNil(SavedTaskView.read(duplicates))
            for (reference, expected) in [(day, first), (tomorrow, second)] {
                let results = store.tasks(for: saved.list, direction: saved.direction, searchText: saved.query,
                                          priorityFilter: saved.priority, dateFilter: saved.date, reference: reference)
                XCTAssertEqual(results.map(\.id), [expected.id])
            }
            XCTAssertEqual(store.tasks(for: .inbox, dateFilter: .hasDeadline, reference: tomorrow).count, 2)
            XCTAssertEqual(store.tasks(for: .inbox, dateFilter: .pastDeadline, reference: tomorrow).first?.id, first.id)
            _ = store.toggle(first)
            XCTAssertTrue(store.tasks(for: .completed, dateFilter: .pastDeadline, reference: tomorrow).isEmpty)
        }
    }

    @MainActor
    func testFocusHUDCompletionWorkflowPersistsFocusAndCompletesTask() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(store.add(
                direction: "Deep Work",
                title: "Complete from floating controls",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false
            ))
            let startedAt = Date(timeIntervalSince1970: 1_810_000_000)

            XCTAssertTrue(focus.beginOrToggle(task, now: startedAt))
            XCTAssertNotNil(focus.finish(now: startedAt.addingTimeInterval(90)))
            XCTAssertNil(focus.active)
            XCTAssertNil(store.toggle(task))

            let reopenedStore = TaskStore(databaseURL: databaseURL)
            let reopenedFocus = FocusStore(databaseURL: databaseURL)
            XCTAssertTrue(reopenedStore.tasks.first?.isCompleted == true)
            XCTAssertEqual(reopenedFocus.sessions.first?.taskID, task.id)
            XCTAssertEqual(reopenedFocus.sessions.first?.durationSeconds, 90)
        }
    }

    @MainActor
    func testFocusBarPinAndTemporaryReveal() {
        let state = FocusHUDPresentationState()
        state.apply(mode: .onHover)
        state.isInteracting = { true }
        state.collapseIfIdle()
        XCTAssertTrue(state.isExpanded)
        state.isInteracting = { false }
        state.collapseIfIdle()
        XCTAssertFalse(state.isExpanded)
        state.hoverChanged(true)
        XCTAssertTrue(state.isExpanded)
        state.hoverChanged(false)
        state.apply(mode: .always)
        state.revealTemporarily()
        state.collapseIfIdle()
        XCTAssertTrue(state.isExpanded)
        state.apply(mode: .hidden)
        state.hoverChanged(true)
        state.revealTemporarily()
        XCTAssertFalse(state.isExpanded)
    }

    @MainActor
    func testFocusHUDVisibilityModeDefaultsAndPersists() throws {
        try withTemporaryDatabase { databaseURL in
            let suiteName = "TaskDeckHUDModeXCTest-\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let focus = FocusStore(databaseURL: databaseURL)
            let notifications = NotificationManager(refreshesStatus: false)
            let language = LanguageStore(defaults: defaults, syncsSharedDefaults: false)
            let experience = FocusExperienceController(
                focus: focus,
                notifications: notifications,
                language: language,
                defaults: defaults,
                startsTimer: false
            )

            XCTAssertEqual(experience.hudVisibilityMode, .always)
            experience.hudVisibilityMode = .onHover
            XCTAssertEqual(
                defaults.string(forKey: "TaskDeck.focus.hudVisibilityMode"),
                FocusHUDVisibilityMode.onHover.rawValue
            )

            let reopened = FocusExperienceController(
                focus: FocusStore(databaseURL: databaseURL),
                notifications: notifications,
                language: language,
                defaults: defaults,
                startsTimer: false
            )
            XCTAssertEqual(reopened.hudVisibilityMode, .onHover)
        }
    }

    @MainActor
    func testFocusHUDSubtaskTogglePersistsWithoutInterruptingFocus() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(store.add(
                direction: "Release",
                title: "Ship the focus HUD",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false,
                subtasks: [
                    Subtask(title: "Verify the controls"),
                    Subtask(title: "Write the release notes")
                ]
            ))
            let subtaskID = try XCTUnwrap(task.subtasks.first?.id)

            XCTAssertTrue(focus.beginOrToggle(task, now: Date(timeIntervalSince1970: 1_812_000_000)))
            store.toggleSubtask(taskID: task.id, subtaskID: subtaskID)

            XCTAssertEqual(focus.active?.taskID, task.id)
            XCTAssertFalse(focus.active?.isPaused ?? true)
            XCTAssertTrue(focus.sessions.isEmpty)
            let reopened = TaskStore(databaseURL: databaseURL)
            XCTAssertTrue(reopened.tasks.first?.subtasks.first?.isCompleted == true)
            XCTAssertFalse(reopened.tasks.first?.isCompleted ?? true)
        }
    }

    @MainActor
    func testTaskLifecyclePersistsWithoutTouchingUserData() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(store.add(
                direction: "Release",
                title: "Ship a precise build",
                estimatedMinutes: 30,
                priority: .urgent,
                dueAt: nil,
                reminderEnabled: false
            ))
            XCTAssertEqual(store.activeTasks.count, 1)
            XCTAssertEqual(store.toggle(task), nil)
            XCTAssertTrue(store.tasks.first?.isCompleted == true)

            let reopened = TaskStore(databaseURL: databaseURL)
            XCTAssertEqual(reopened.tasks.first?.id, task.id)
            XCTAssertTrue(reopened.tasks.first?.isCompleted == true)
        }
    }

    @MainActor
    func testSubtasksSearchAndCompoundFilters() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(store.add(
                direction: "Quality",
                title: "Verify version 1.9",
                notes: "Accessibility pass",
                estimatedMinutes: 45,
                priority: .urgent,
                dueAt: Date().addingTimeInterval(-600),
                reminderEnabled: false,
                subtasks: [Subtask(title: "Run VoiceOver audit")]
            ))

            XCTAssertEqual(store.tasks(for: .today, searchText: "VoiceOver").map(\.id), [task.id])
            XCTAssertEqual(
                store.tasks(for: .allTasks, priorityFilter: .urgent, dateFilter: .overdue).map(\.id),
                [task.id]
            )

            let subtaskID = try XCTUnwrap(task.subtasks.first?.id)
            store.toggleSubtask(taskID: task.id, subtaskID: subtaskID)
            let persisted = TaskStore(databaseURL: databaseURL).tasks.first
            XCTAssertTrue(persisted?.subtasks.first?.isCompleted == true)
        }
    }

    @MainActor
    func testTrashUndoAndSafeBackupRestore() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let first = try XCTUnwrap(store.add(
                direction: "Safety",
                title: "Keep this task",
                estimatedMinutes: 20,
                dueAt: nil,
                reminderEnabled: false
            ))
            store.delete(first)
            XCTAssertTrue(store.activeTasks.isEmpty)
            XCTAssertEqual(store.trashedTasks.first?.id, first.id)
            XCTAssertEqual(store.undoLastDelete()?.id, first.id)

            _ = store.add(
                direction: "Safety",
                title: "Second task",
                estimatedMinutes: 20,
                dueAt: nil,
                reminderEnabled: false
            )
            let database = try TaskDatabase(url: databaseURL)
            let backup = try XCTUnwrap(database.listBackups().first { $0.isValid && $0.taskCount == 1 })
            try store.restoreBackup(backup, focusStore: focus)
            XCTAssertEqual(store.activeTasks.map(\.id), [first.id])
            XCTAssertTrue(try database.listBackups().contains { $0.url.lastPathComponent.contains("before-restore") })
        }
    }

    func testLegacyTaskJSONRemainsImportCompatible() throws {
        let json = """
        [{
          "direction": "Legacy",
          "title": "Preserve old JSON",
          "estimatedMinutes": 25,
          "reminderEnabled": false,
          "createdAt": "2026-01-01T00:00:00Z"
        }]
        """
        guard case let .legacyTasks(tasks) = try TaskDeckArchiveCodec.decode(Data(json.utf8)) else {
            return XCTFail("Expected a legacy task array")
        }
        XCTAssertEqual(tasks.count, 1)
        XCTAssertTrue(tasks[0].subtasks.isEmpty)
        XCTAssertNil(tasks[0].deletedAt)
    }

    @MainActor
    func testLanguageSelectionPersistsAndUpdatesCopy() throws {
        let suiteName = "TaskDeckLanguageXCTest-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let language = LanguageStore(defaults: defaults, syncsSharedDefaults: false)
        XCTAssertEqual(language.current, .simplifiedChinese)
        XCTAssertEqual(language.text("设置", "Settings"), "设置")

        language.current = .english
        XCTAssertEqual(language.text("设置", "Settings"), "Settings")
        XCTAssertEqual(
            defaults.string(forKey: LanguageStore.defaultsKey),
            AppLanguage.english.rawValue
        )

        let reopened = LanguageStore(defaults: defaults, syncsSharedDefaults: false)
        XCTAssertEqual(reopened.current, .english)
    }

    func testFocusWritesPreserveHistoryAndRejectStaleWindows() throws {
        try withTemporaryDatabase { databaseURL in
            let database = try TaskDatabase(url: databaseURL)
            let taskID = UUID()
            let laterTaskID = UUID()
            let start = Date(timeIntervalSince1970: 1_800_000_000)
            let previous = FocusSession(
                taskID: taskID,
                taskTitle: "Previous focus",
                direction: "Quality",
                startedAt: start.addingTimeInterval(-600),
                endedAt: start.addingTimeInterval(-300),
                durationSeconds: 300
            )
            let active = ActiveFocus(
                taskID: taskID,
                taskTitle: "Current focus",
                direction: "Quality",
                initiatedAt: start,
                estimatedMinutes: 25,
                runningSince: start,
                accumulatedSeconds: 0
            )
            try database.replaceFocus(sessions: [previous], active: active, reason: "test-seed")

            let finished = FocusSession(
                taskID: taskID,
                taskTitle: active.taskTitle,
                direction: active.direction,
                startedAt: start,
                endedAt: start.addingTimeInterval(120),
                durationSeconds: 120
            )
            XCTAssertTrue(try database.finishFocus(finished, matching: active))
            XCTAssertEqual(Set(try database.loadFocusSessions().map(\.id)), [previous.id, finished.id])

            let newer = ActiveFocus(
                taskID: laterTaskID,
                taskTitle: "Newer focus",
                direction: "Release",
                initiatedAt: start.addingTimeInterval(180),
                estimatedMinutes: 45,
                runningSince: start.addingTimeInterval(180),
                accumulatedSeconds: 0
            )
            XCTAssertTrue(try database.saveActiveFocus(newer, matching: nil, reason: "test-newer-start"))

            let staleFinish = FocusSession(
                taskID: taskID,
                taskTitle: active.taskTitle,
                direction: active.direction,
                startedAt: start,
                endedAt: start.addingTimeInterval(240),
                durationSeconds: 240
            )
            XCTAssertFalse(try database.finishFocus(staleFinish, matching: active))
            XCTAssertEqual(Set(try database.loadFocusSessions().map(\.id)), [previous.id, finished.id])
            XCTAssertEqual(try database.loadActiveFocus()?.taskID, laterTaskID)
        }
    }

    @MainActor
    func testQuickEntryRejectsBlankTitlesBeforeSaving() throws {
        try withTemporaryDatabase { url in
            let store = TaskStore(databaseURL: url)
            for raw in ["\u{200B} 15m", "\u{0085} @today", "\u{200B}\u{FEFF}"] {
                let draft = QuickEntry.parse(raw)
                XCTAssertNil(store.add(direction: "Check", title: draft.title,
                                       estimatedMinutes: 25, dueAt: nil, reminderEnabled: false))
            }
            XCTAssertTrue(TaskStore(databaseURL: url).tasks.isEmpty)
        }
    }

    @MainActor
    func testQuickEntryAndFocusSwitchMatchTimeSlotsAfterReopening() throws {
        try withTemporaryDatabase { url in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            let store = TaskStore(databaseURL: url)
            let draft = QuickEntry.parse("Draft @inbox 45m #Design !1", now: now)
            let first = try XCTUnwrap(store.add(direction: try XCTUnwrap(draft.direction),
                                                title: draft.title,
                                                estimatedMinutes: try XCTUnwrap(draft.estimatedMinutes),
                                                priority: try XCTUnwrap(draft.priority),
                                                dueAt: draft.dueAt, reminderEnabled: false))
            let other = try XCTUnwrap(store.add(direction: "Test", title: "Check", estimatedMinutes: 10,
                                                dueAt: nil, reminderEnabled: false))
            let focus = FocusStore(databaseURL: url)
            XCTAssertTrue(focus.beginOrToggle(first, now: now.addingTimeInterval(-1800)))
            XCTAssertTrue(focus.switchTo(other, now: now))
            let reopened = FocusStore(databaseURL: url)
            let matches = SlotSuggestion.matches(tasks: store.tasks(for: .allTasks), sessions: reopened.sessions,
                                                  activeID: reopened.active?.taskID, minutes: 15, now: now)
            XCTAssertEqual(matches.map(\.task.id), [first.id])
            XCTAssertEqual(matches.first?.remainingSeconds, 900)
            let choice = try XCTUnwrap(matches.first?.task)
            XCTAssertTrue(reopened.switchTo(choice, now: now.addingTimeInterval(30)))
            let final = FocusStore(databaseURL: url)
            XCTAssertEqual(final.active?.taskID, first.id)
            XCTAssertEqual(final.sessions.map(\.durationSeconds).sorted(), [30, 1800])
            XCTAssertEqual(TaskStore(databaseURL: url).tasks(for: .inbox).count, 2)
        }
    }

    func testPointSessionsBelongToOnlyOnePeriodAndRetainNotes() {
        let boundary = Date(timeIntervalSince1970: 1_800_000_000)
        let before = DateInterval(start: boundary.addingTimeInterval(-60), end: boundary)
        let after = DateInterval(start: boundary, duration: 60)
        for seconds in [0, 1] {
            let session = FocusSession(taskID: UUID(), taskTitle: "Review", direction: "Planning",
                                       startedAt: boundary, endedAt: boundary,
                                       durationSeconds: seconds, note: "Measured")
            XCTAssertNil(session.clipped(to: before))
            XCTAssertEqual(session.clipped(to: after)?.durationSeconds, seconds)
            XCTAssertEqual(session.clipped(to: after)?.note, "Measured")
        }
    }

    func testCrossMidnightFocusIsAllocatedToEachDay() throws {
        let midnight = Date(timeIntervalSince1970: 1_800_057_600)
        let session = FocusSession(
            taskID: UUID(),
            taskTitle: "Cross midnight",
            direction: "Quality",
            startedAt: midnight.addingTimeInterval(-600),
            endedAt: midnight.addingTimeInterval(600),
            durationSeconds: 1_200
        )
        let previousDay = DateInterval(
            start: midnight.addingTimeInterval(-86_400),
            end: midnight
        )
        let nextDay = DateInterval(
            start: midnight,
            end: midnight.addingTimeInterval(86_400)
        )

        XCTAssertEqual(session.seconds(in: previousDay), 600)
        XCTAssertEqual(session.seconds(in: nextDay), 600)
        XCTAssertEqual(session.seconds(in: previousDay) + session.seconds(in: nextDay), session.durationSeconds)
        XCTAssertEqual(session.clipped(to: previousDay)?.endedAt, midnight)
        XCTAssertEqual(session.clipped(to: nextDay)?.startedAt, midnight)
    }

    @MainActor
    func testPausedFocusCanSwitchTasksAndKeepSeparateSegments() throws {
        try withTemporaryDatabase { databaseURL in
            let tasks = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let first = try XCTUnwrap(tasks.add(
                direction: "Build",
                title: "First task",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false
            ))
            let second = try XCTUnwrap(tasks.add(
                direction: "Review",
                title: "Second task",
                estimatedMinutes: 45,
                dueAt: nil,
                reminderEnabled: false
            ))
            let start = Date(timeIntervalSince1970: 1_800_000_000)

            XCTAssertTrue(focus.beginOrToggle(first, now: start))
            focus.pause(now: start.addingTimeInterval(600))
            XCTAssertTrue(focus.active?.isPaused == true)
            XCTAssertEqual(focus.seconds(for: first.id), 600)

            XCTAssertTrue(focus.beginOrToggle(second, now: start.addingTimeInterval(900)))
            XCTAssertEqual(focus.active?.taskID, second.id)
            XCTAssertFalse(focus.active?.isPaused == true)
            focus.pause(now: start.addingTimeInterval(1_200))
            XCTAssertEqual(focus.seconds(for: second.id), 300)

            var edited = second
            edited.title = "Updated while focused"
            edited.estimatedMinutes = 120
            let saved = try XCTUnwrap(tasks.update(edited))
            focus.updateActiveTaskDetails(from: saved)
            XCTAssertEqual(focus.active?.taskTitle, edited.title)
            XCTAssertEqual(focus.active?.estimatedMinutes, 120)

            _ = focus.finish(now: start.addingTimeInterval(1_300))
            XCTAssertNil(focus.active)
            let reopened = FocusStore(databaseURL: databaseURL)
            XCTAssertEqual(reopened.seconds(for: first.id), 600)
            XCTAssertEqual(reopened.seconds(for: second.id), 300)

            XCTAssertTrue(reopened.beginOrToggle(first, now: start.addingTimeInterval(2_000)))
            reopened.pause(now: start.addingTimeInterval(2_060))
            XCTAssertEqual(reopened.seconds(for: first.id), 660)
            reopened.discardActive()
            XCTAssertNil(reopened.active)
            XCTAssertEqual(reopened.seconds(for: first.id), 600)
        }
    }

    @MainActor
    func testRunningFocusCanSwitchTasksAndKeepSeparateSegments() throws {
        try withTemporaryDatabase { databaseURL in
            let tasks = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let first = try XCTUnwrap(tasks.add(
                direction: "Build",
                title: "First running task",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false
            ))
            let second = try XCTUnwrap(tasks.add(
                direction: "Review",
                title: "Second running task",
                estimatedMinutes: 45,
                dueAt: nil,
                reminderEnabled: false
            ))
            let start = Date(timeIntervalSince1970: 1_820_000_000)

            XCTAssertTrue(focus.beginOrToggle(first, now: start))
            XCTAssertTrue(focus.switchTo(second, now: start.addingTimeInterval(75)))
            XCTAssertEqual(focus.active?.taskID, second.id)
            XCTAssertFalse(focus.active?.isPaused == true)
            XCTAssertEqual(focus.seconds(for: first.id), 75)

            focus.pause(now: start.addingTimeInterval(195))
            XCTAssertEqual(focus.seconds(for: second.id), 120)

            let reopened = FocusStore(databaseURL: databaseURL)
            XCTAssertEqual(reopened.active?.taskID, second.id)
            XCTAssertTrue(reopened.active?.isPaused == true)
            XCTAssertEqual(reopened.seconds(for: first.id), 75)
            XCTAssertEqual(reopened.seconds(for: second.id), 120)
        }
    }

    @MainActor
    func testFocusSummaryPersistsWhenFinishingRunningOrPaused() throws {
        try withTemporaryDatabase { databaseURL in
            let tasks = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(tasks.add(
                direction: "Writing",
                title: "Capture an outcome",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false
            ))
            let start = Date(timeIntervalSince1970: 1_830_000_000)

            XCTAssertTrue(focus.beginOrToggle(task, now: start))
            XCTAssertNotNil(focus.finish(note: "Drafted the first section", now: start.addingTimeInterval(90)))
            XCTAssertEqual(FocusStore(databaseURL: databaseURL).sessions.first?.note, "Drafted the first section")

            XCTAssertTrue(focus.beginOrToggle(task, now: start.addingTimeInterval(200)))
            focus.pause(now: start.addingTimeInterval(260))
            XCTAssertNil(focus.finish(note: "Reviewed the draft", now: start.addingTimeInterval(300)))

            let reopened = FocusStore(databaseURL: databaseURL)
            XCTAssertEqual(reopened.sessions.count, 2)
            XCTAssertEqual(reopened.sessions.first?.note, "Reviewed the draft")
            XCTAssertEqual(reopened.sessions.last?.note, "Drafted the first section")
        }
    }

    @MainActor
    func testIdleReviewCanExcludeOrIncludeIdleTimeWithoutLosingFocusedTime() throws {
        try withTemporaryDatabase { databaseURL in
            let tasks = TaskStore(databaseURL: databaseURL)
            let focus = FocusStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(tasks.add(
                direction: "Research",
                title: "Review idle accounting",
                estimatedMinutes: 25,
                dueAt: nil,
                reminderEnabled: false
            ))
            let start = Date(timeIntervalSince1970: 1_840_000_000)

            XCTAssertTrue(focus.beginOrToggle(task, now: start))
            let excluded = try XCTUnwrap(focus.pauseForIdleReview(
                idleStartedAt: start.addingTimeInterval(60),
                now: start.addingTimeInterval(360)
            ))
            XCTAssertEqual(excluded.durationSeconds, 300)
            XCTAssertEqual(focus.seconds(for: task.id), 60)
            focus.resume(now: start.addingTimeInterval(360))
            focus.pause(now: start.addingTimeInterval(420))
            XCTAssertEqual(focus.seconds(for: task.id), 120)
            _ = focus.finish(now: start.addingTimeInterval(430))

            XCTAssertTrue(focus.beginOrToggle(task, now: start.addingTimeInterval(500)))
            let included = try XCTUnwrap(focus.pauseForIdleReview(
                idleStartedAt: start.addingTimeInterval(560),
                now: start.addingTimeInterval(860)
            ))
            XCTAssertTrue(focus.includeIdleReview(included))
            XCTAssertEqual(focus.seconds(for: task.id), 480)
        }
    }

    @MainActor
    func testRestoringCompletedTaskPreservesTaskAndFocusHistory() throws {
        try withTemporaryDatabase { databaseURL in
            let store = TaskStore(databaseURL: databaseURL)
            let task = try XCTUnwrap(store.add(
                direction: "Recovery",
                title: "Keep every field",
                notes: "Important context",
                estimatedMinutes: 90,
                priority: .urgent,
                dueAt: Date(timeIntervalSince1970: 1_900_000_000),
                reminderEnabled: true,
                subtasks: [Subtask(title: "Preserve this step")]
            ))
            let database = try TaskDatabase(url: databaseURL)
            let session = FocusSession(
                taskID: task.id,
                taskTitle: task.title,
                direction: task.direction,
                startedAt: Date(timeIntervalSince1970: 1_800_000_000),
                endedAt: Date(timeIntervalSince1970: 1_800_000_300),
                durationSeconds: 300
            )
            try database.replaceFocus(sessions: [session], active: nil, reason: "test-seed")

            _ = store.toggle(task)
            let completed = try XCTUnwrap(store.tasks.first)
            XCTAssertTrue(completed.isCompleted)
            _ = store.toggle(completed)

            let restored = try XCTUnwrap(TaskStore(databaseURL: databaseURL).tasks.first)
            XCTAssertFalse(restored.isCompleted)
            XCTAssertEqual(restored.id, task.id)
            XCTAssertEqual(restored.direction, task.direction)
            XCTAssertEqual(restored.title, task.title)
            XCTAssertEqual(restored.notes, task.notes)
            XCTAssertEqual(restored.estimatedMinutes, task.estimatedMinutes)
            XCTAssertEqual(restored.priority, task.priority)
            XCTAssertEqual(restored.dueAt, task.dueAt)
            XCTAssertEqual(restored.subtasks.map(\.id), task.subtasks.map(\.id))
            XCTAssertEqual(restored.subtasks.map(\.title), task.subtasks.map(\.title))
            XCTAssertEqual(restored.subtasks.map(\.completedAt), task.subtasks.map(\.completedAt))
            XCTAssertEqual(try database.loadFocusSessions(), [session])
        }
    }

    func testEstimatedDurationIsClampedToSixtyHours() {
        let tooLong = TaskItem(direction: "", title: "Long", estimatedMinutes: 4_000)
        let tooShort = TaskItem(direction: "", title: "Short", estimatedMinutes: 0)
        XCTAssertEqual(tooLong.estimatedMinutes, 3_600)
        XCTAssertEqual(tooShort.estimatedMinutes, 1)
    }

    @MainActor
    func testWidgetCompletionCommitsFocusAndRecurrenceOnce() throws {
        try withTemporaryDatabase { url in
            let database = try TaskDatabase(url: url)
            let start = Date(timeIntervalSince1970: 1_840_000_000)
            let task = TaskItem(
                direction: "Widget", title: "Recurring work", estimatedMinutes: 25,
                dueAt: start.addingTimeInterval(-3 * 86_400), reminderEnabled: true, recurrence: .daily,
                subtasks: [Subtask(title: "Step", completedAt: start)]
            )
            try database.replaceTasks([task])
            let focus = FocusStore(databaseURL: url)
            XCTAssertTrue(focus.beginOrToggle(task, now: start))
            focus.pause(now: start.addingTimeInterval(60))
            focus.resume(now: start.addingTimeInterval(90))
            let finish = start.addingTimeInterval(180)
            let completed = try XCTUnwrap(TaskDeckShared.completeTask(id: task.id, at: url, now: finish))
            XCTAssertFalse(try TaskDeckShared.toggleTask(id: task.id, at: url, now: finish))
            XCTAssertNil(try database.loadActiveFocus())
            XCTAssertEqual(try database.loadFocusSessions().map(\.durationSeconds).sorted(), [60, 90])
            XCTAssertEqual(try database.taskCount(), 2)
            XCTAssertNil(TaskDeckShared.reminderRequest(for: completed.task, language: .english, now: finish))
            let next = try XCTUnwrap(completed.nextTask)
            XCTAssertEqual(completed.task.generatedNextTaskID, next.id)
            XCTAssertGreaterThan(try XCTUnwrap(next.dueAt), finish)
            XCTAssertEqual(next.subtasks.map(\.isCompleted), [false])
            let request = TaskDeckShared.reminderRequest(for: next, language: .english, now: finish)
            XCTAssertEqual(request?.identifier, next.id.uuidString)
            XCTAssertNil(focus.finish(now: finish.addingTimeInterval(120)))
            XCTAssertEqual(try database.focusSessionCount(), 2)
        }
    }

    @MainActor
    func testWidgetPreservesUnrelatedTimerAndDoesNotDoubleCountPausedWork() throws {
        try withTemporaryDatabase { url in
            let database = try TaskDatabase(url: url)
            let start = Date(timeIntervalSince1970: 1_840_000_000)
            let task = TaskItem(direction: "Widget", title: "Paused", estimatedMinutes: 10)
            let other = TaskItem(direction: "Widget", title: "Unrelated", estimatedMinutes: 10)
            try database.replaceTasks([task, other])
            let focus = FocusStore(databaseURL: url)
            XCTAssertTrue(focus.beginOrToggle(task, now: start))
            XCTAssertTrue(try TaskDeckShared.toggleTask(id: other.id, at: url, now: start.addingTimeInterval(30)))
            XCTAssertEqual(try database.loadActiveFocus()?.taskID, task.id)
            focus.pause(now: start.addingTimeInterval(60))
            XCTAssertTrue(try TaskDeckShared.toggleTask(id: task.id, at: url, now: start.addingTimeInterval(180)))
            XCTAssertNil(try database.loadActiveFocus())
            XCTAssertEqual(try database.loadFocusSessions().map(\.durationSeconds), [60])
        }
    }

    @MainActor
    func testPlanningViewsUseLocalDayBoundariesAcrossDaylightSavingTime() throws {
        try withTemporaryDatabase { url in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
            let start = calendar.startOfDay(for: now)
            let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: start))
            let afterTomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: start))
            let nextWeek = try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: start))
            XCTAssertEqual(tomorrow.timeIntervalSince(start), 23 * 3_600)

            func item(_ title: String, _ due: Date?, completed: Date? = nil, deleted: Date? = nil) -> TaskItem {
                TaskItem(
                    direction: "Planning", title: title, estimatedMinutes: 30, dueAt: due,
                    createdAt: start.addingTimeInterval(-86_400), completedAt: completed, deletedAt: deleted
                )
            }
            let inbox = item("Capture", nil)
            let previous = item("Backlog", start.addingTimeInterval(-1))
            let today = item("Today", start)
            let done = item("Done today", start, completed: now)
            let upcoming = item("Tomorrow", tomorrow)
            let later = item("Later", afterTomorrow)
            let last = item("Last second", nextWeek.addingTimeInterval(-1))
            let outside = item("Next week", nextWeek)
            let capturedDone = item("Unscheduled completion", nil, completed: now)
            let early = item("Finished early", tomorrow, completed: now)
            let late = item("Finished late", previous.dueAt, completed: now)
            let deleted = item("Trashed", now, deleted: now)
            try TaskDatabase(url: url).replaceTasks([
                inbox, previous, today, done, upcoming, later, last, outside, capturedDone, early, late, deleted
            ])
            let store = TaskStore(databaseURL: url, calendar: calendar)
            let ids = { (filter: TaskFilter) in Set(store.tasks(for: filter, reference: now).map(\.id)) }
            XCTAssertEqual(ids(.inbox), [inbox.id])
            XCTAssertEqual(ids(.overdue), [previous.id])
            XCTAssertEqual(ids(.today), [today.id, done.id])
            XCTAssertEqual(ids(.tomorrow), [upcoming.id])
            XCTAssertEqual(ids(.nextSevenDays), [today.id, upcoming.id, later.id, last.id])
            XCTAssertEqual(ids(.allTasks), [inbox.id, previous.id, today.id, upcoming.id, later.id, last.id, outside.id])
            XCTAssertEqual(ids(.completed), [done.id, capturedDone.id, early.id, late.id])
            XCTAssertEqual(store.report(for: .day, reference: now).completedCount, 4)
            let plan = store.dailyPlan(on: now, budgetMinutes: 90)
            XCTAssertEqual(plan.plannedMinutes, 60)
            XCTAssertEqual(plan.availableMinutes, 30)
            XCTAssertEqual(plan.excessMinutes, 0)
            XCTAssertEqual(plan.progress, 0.5)
            XCTAssertEqual(store.tasks(for: .today, reference: tomorrow).map(\.id), [upcoming.id])
        }
    }

    @MainActor
    func testCapturingIdeasPreservesProgressUntilScheduledEvenNearMidnight() throws {
        try withTemporaryDatabase { url in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 50)))
            let done = (1...2).map {
                TaskItem(direction: "Plan", title: "Finished \($0)", estimatedMinutes: 30,
                         dueAt: now, createdAt: now, completedAt: now)
            }
            let ideas = (1...8).map {
                TaskItem(direction: "Inbox", title: "Idea \($0)", estimatedMinutes: 15, createdAt: now)
            }
            try TaskDatabase(url: url).replaceTasks(done + ideas)
            let store = TaskStore(databaseURL: url, calendar: calendar)
            let full = store.dailyPlan(on: now, budgetMinutes: 60)
            XCTAssertEqual(full.progress, 1)
            XCTAssertEqual(full.load, 1)
            XCTAssertEqual(full.availableMinutes, 0)
            XCTAssertEqual(full.excessMinutes, 0)
            XCTAssertEqual(store.tasks(for: .inbox, reference: now).count, 8)

            let target = TaskSchedule.today(after: now, calendar: calendar)
            XCTAssertGreaterThan(target, now)
            XCTAssertTrue(calendar.isDate(target, inSameDayAs: now))
            let scheduled = try XCTUnwrap(store.reschedule(ideas[0], to: target))
            XCTAssertEqual(scheduled.id, ideas[0].id)
            XCTAssertFalse(scheduled.reminderEnabled)
            let reopened = TaskStore(databaseURL: url, calendar: calendar)
            XCTAssertEqual(Set(reopened.tasks(for: .inbox, reference: now).map(\.id)), Set(ideas.dropFirst().map(\.id)))
            let over = reopened.dailyPlan(on: now, budgetMinutes: 60)
            XCTAssertEqual(over.completedCount, 2)
            XCTAssertEqual(over.progress, 2.0 / 3.0, accuracy: 0.000_001)
            XCTAssertEqual(over.plannedMinutes, 75)
            XCTAssertEqual(over.availableMinutes, 0)
            XCTAssertEqual(over.excessMinutes, 15)
            XCTAssertEqual(over.load, 1.25)

            reopened.toggle(scheduled, now: now.addingTimeInterval(60))
            let finished = reopened.dailyPlan(on: now, budgetMinutes: 60)
            XCTAssertEqual(finished.progress, 1)
            XCTAssertEqual(finished.plannedMinutes, 75)
            let tomorrow = reopened.dailyPlan(on: now.addingTimeInterval(600))
            XCTAssertTrue(tomorrow.tasks.isEmpty)
            XCTAssertEqual(tomorrow.progress, 0)
            XCTAssertEqual(tomorrow.load, 0)
            XCTAssertEqual(tomorrow.availableMinutes, DailyPlan.defaultBudget)
        }
    }

    private func withTemporaryDatabase(
        _ body: (URL) throws -> Void
    ) throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskDeckXCTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try body(root.appendingPathComponent("taskdeck.sqlite3"))
    }
}
