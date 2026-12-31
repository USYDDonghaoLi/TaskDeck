import Foundation
import SQLite3
import UserNotifications

@main
struct LogicCheck {
    @MainActor
    static func main() throws {
        try checkAvailabilityMigration()
        try checkAvailability()
        try checkOccurrenceMoves()
        try checkLegacyTaskMigration()
        try checkLegacyFocusMigration()
        try checkPreviousAppGroupDatabaseMigration()
        checkProjectLoad()
        try checkSharedStorageMigration()
        try checkCorruptDatabaseProtection()
        try checkSchedulesAndWidgetCompletion()
        try checkLocalWidgetSnapshot()
        try checkProjectReadiness()
        try checkRepeatSchedules()
        try checkDeadlinesAndSkipping()
        try checkOvernightWarnings()
        try checkCustomReminders()
        try checkReminderMigration()
        try checkScheduleMigration()
        try checkDailyPlanning()
        checkPlannerCalendar()
        checkPlannerBlocks()
        try checkPlannerMoves()
        try checkWorkHours()
        checkSmartScheduleSlots()
        try checkDeadlineRescue()
        checkProjectedRepeats()
        try checkManualReviews()
        try checkRepeatMoves()
        try checkSplitSchedule()
        checkCalendarExchange()
        try checkSmartScheduleTransactions()
        try checkDailyReview()
        checkWeeklyReview()
        try checkProjectWeeks()
        try checkWeeklyCommitments()
        checkQuickEntry()
        checkSlotSuggestions()
        try checkTaskLifecycleAndBackups()
        try checkTrashUndoAndSafeRestore()
        try checkVersionOneDatabaseMigration()
        try checkEstimateMigration()
        try checkEstimateAndTimingArchive()
        try checkSubtasksSearchAndFilters()
        try checkCaptureAndSearchScope()
        try checkProjectMergeReview()
        try checkProjectTemplates()
        try checkSharedWriteCoordination()
        try checkSlotFocusGoal()
        try checkScheduledBlockFocus()
        try checkBlockBackup()
        try checkRemainingEstimate()
        try checkSnapshotTimer()
        checkFocusBarPin()
        try checkFocusLifecycle()
        try checkFocusRecordEditing()
        try checkFocusRecordCoordination()
        try checkFocusRecordBackup()
        try checkArchiveRoundTrip()
        try checkImportPreviewAndRecovery()
        try checkCompletionStreak()
        checkLanguagePreference()
        checkDeliveryForecast()
        try checkProjectOrder()
        checkDeliveryHours()
        try checkDeliveryRepair()
        try checkDeliveryStorage()
        print("TaskDeck storage, migration, backup, editing, planning, timeline, reminders, deadlines, repeats, quick entry, slots, focus history, widget and JSON checks passed")
    }

    @MainActor
    private static func checkProjectTemplates() throws {
        let root = temporaryRoot("TaskDeckTemplate")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("db.sqlite3")
        let db = try TaskDatabase(url: url)
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/New_York")!)
        let day = DayStamp.date("2027-03-10", calendar: calendar)!
        let old = DayStamp.date("2027-03-12", calendar: calendar)!
        let new = DayStamp.date("2027-03-16", calendar: calendar)!
        let source = UUID()
        let step = Subtask(title: "Research", createdAt: day, completedAt: old)
        var first = TaskItem(direction: "Product", title: "Outline", notes: "Brief", estimatedMinutes: 45,
                             originalEstimatedMinutes: 25, priority: .important, dueAt: day, reminderEnabled: true,
                             createdAt: day, completedAt: old, subtasks: [step], deadlineDay: "2027-03-11",
                             reminderAt: day, availableAt: day, plannedBlocks: [ScheduledPart(startAt: day, minutes: 45)],
                             scheduleLocked: true)
        var second = TaskItem(direction: "", title: "Write", estimatedMinutes: 15, createdAt: day.addingTimeInterval(1))
        var last = TaskItem(direction: "", title: "Proof", estimatedMinutes: 15, createdAt: day.addingTimeInterval(2))
        first.project = DeliveryProject(id: source, name: "Original", deadlineAt: old, requires: [])
        second.project = DeliveryProject(id: source, name: "Original", deadlineAt: old, requires: [first.id])
        last.project = DeliveryProject(id: source, name: "Original", deadlineAt: old, requires: [first.id, second.id])
        let chain = DeliveryProject.chain([last.id, first.id, second.id])
        precondition(chain == [last.id: [], first.id: [last.id], second.id: [first.id]])
        try db.replaceTasks([first, second, last])
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let before = store.tasks
        let id = try store.copyProject(source: source, name: "  Next  ", deadlineAt: new, expected: before, now: new)
        let persisted = try db.loadTasks()
        let copies = persisted.filter { $0.project?.id == id }
        precondition(id != source && copies.count == 3 && Array(persisted.prefix(3)) == before)
        precondition(Set(persisted.map(\.id)).count == 6 && persisted == store.tasks)
        let a = copies[0], b = copies[1], c = copies[2]
        precondition(a.project?.name == "Next" && a.project?.deadlineAt == new && a.deadlineDay == "2027-03-15")
        precondition(a.priority == .important && a.estimatedMinutes == 45 && a.originalEstimatedMinutes == 45)
        precondition(a.notes == "Brief" && a.subtasks[0].title == "Research" && a.subtasks[0].id != step.id)
        precondition(!a.subtasks[0].isCompleted && !a.isCompleted && a.availableAt == nil && a.dueAt == nil)
        precondition(a.plannedBlocks.isEmpty && !a.scheduleLocked && !a.reminderEnabled && a.reminderAt == nil)
        precondition(b.isBlocked(in: copies) && c.project?.requires == [a.id, b.id])
        do {
            _ = try store.copyProject(source: source, name: "Stale", deadlineAt: new, expected: before)
            preconditionFailure("Stale project templates must fail")
        } catch SmartScheduleError.stale {}
        let after = try db.loadTasks()
        precondition(after == persisted)
        second.deletedAt = old
        try db.replaceTasks([first, second, last])
        let changed = TaskStore(databaseURL: url, calendar: calendar)
        do {
            _ = try changed.copyProject(source: source, name: "Missing", deadlineAt: new, expected: changed.tasks)
            preconditionFailure("Omitting missing links requires confirmation")
        } catch SmartScheduleError.invalidSelection {}
        let reduced = try changed.copyProject(source: source, name: "Reduced", deadlineAt: new, expected: changed.tasks,
                                              omitMissing: true, now: new)
        let included = changed.tasks.filter { $0.project?.id == reduced }
        precondition(included.map(\.title) == ["Outline", "Proof"] && included[1].project?.requires == [included[0].id])
        let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: changed.tasks, focusSessions: [], activeFocus: nil))
        _ = try TaskDeckArchiveCodec.decode(data)
    }

    private static func checkProjectMergeReview() throws {
        let id = UUID()
        let due = ISO8601DateFormatter().date(from: "2027-05-17T09:00:00Z")!
        var chain = [TaskItem]()
        for name in ["Outline", "Draft", "Check"] {
            var task = TaskItem(direction: "", title: name, estimatedMinutes: 15, createdAt: due)
            task.project = DeliveryProject(id: id, name: "Original", deadlineAt: due,
                                           requires: chain.last.map { [$0.id] } ?? [])
            chain.append(task)
        }
        func review(_ local: [TaskItem], _ incoming: [TaskItem]) throws -> TaskDeckFileMerge {
            let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: incoming, focusSessions: [], activeFocus: nil))
            let preview = try TaskDeckImportPreview(data: data, before: TaskDeckImportState(tasks: local, sessions: [], active: nil))
            return try TaskDeckFileMerge(data: data, preview: preview)
        }
        let subset = try review([], chain)
        let omitted: Set<UUID> = [chain[0].id, chain[1].id]
        let links = subset.projectReview([:], excludingTasks: omitted)
        precondition(links.include == omitted && links.missing == ["Check ← Draft"])
        do {
            _ = try subset.resolve([:], excludingTasks: omitted)
            preconditionFailure("Missing prerequisites need explicit confirmation")
        } catch TaskDeckMergeError.missingPrerequisites {}
        let partial = try subset.resolve([:], excludingTasks: omitted, keepBlocked: true)
        precondition(partial.after.tasks.count == 1 && partial.after.tasks[0].isBlocked(in: partial.after.tasks))
        do {
            _ = try subset.sharedData(partial)
            preconditionFailure("Partial project merge must not rewrite the source")
        } catch TaskDeckMergeError.partialWrite {}
        var incoming = chain
        for i in incoming.indices {
            incoming[i].project?.name = "Revised"
            incoming[i].project?.deadlineAt = due.addingTimeInterval(3600)
        }
        incoming[0].title = "New title"
        let merge = try review(chain, incoming)
        precondition(merge.projectChanges.count == 1 && merge.conflicts.count == 1)
        let key = merge.projectChanges[0].id
        let field = merge.conflicts[0].id
        do {
            _ = try merge.resolve([field: .file])
            preconditionFailure("Project metadata must be reviewed")
        } catch TaskDeckMergeError.unresolved {}
        let file = try merge.resolve([key: .file, field: .local])
        precondition(file.after.tasks.allSatisfy { $0.project?.name == "Revised" })
        precondition(file.after.tasks.first?.title == "Outline" && file.after.tasks.last?.project?.requires == [chain[1].id])
        let local = try merge.resolve([key: .local, field: .file])
        precondition(local.after.tasks.allSatisfy { $0.project?.deadlineAt == due })
        precondition(local.after.tasks.first?.title == "New title")
        let data = try merge.sharedData(local)
        _ = try TaskDeckArchiveCodec.decode(data)
    }

    private static func checkRepeatSchedules() throws {
        let utc = DayStamp.gregorian(.gmt)
        let origin = ISO8601DateFormatter().date(from: "2027-01-01T09:00:00Z")!
        let custom = TaskRecurrence.selectedDays(5)
        let dates = custom.previewDates(start: origin, interval: 1, fromCompletion: false, calendar: utc)
        precondition(dates.map { utc.component(.day, from: $0) } == [4, 6, 11])
        let endings = TaskRecurrence.lastWeekday.previewDates(start: origin, interval: 1, fromCompletion: false, calendar: utc)
        precondition(endings.map { utc.component(.day, from: $0) } == [29, 26, 31])
        let encodedRule = try JSONEncoder().encode(custom)
        let decodedRule = try JSONDecoder().decode(TaskRecurrence.self, from: encodedRule)
        precondition(decodedRule == custom && String(decoding: encodedRule, as: UTF8.self) == "\"days-5\"")
        precondition(TaskRecurrence(rawValue: "days-0") == nil && TaskRecurrence(rawValue: "days-128") == nil)
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func date(_ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0, year: Int = 2026) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        func next(
            _ cadence: TaskRecurrence, _ scheduled: Date, _ completed: Date,
            _ interval: Int = 1, fromCompletion: Bool = false
        ) -> Date? {
            cadence.nextDate(after: scheduled, completedAt: completed, calendar: calendar,
                             interval: interval, fromCompletion: fromCompletion)
        }
        precondition(next(.daily, date(3, 7), date(3, 11, 8), 2) == date(3, 11))
        precondition(next(.daily, date(3, 7), date(3, 11), 2) == date(3, 13))
        precondition(next(.daily, date(3, 7, 2, 30), date(3, 7, 12)) == date(3, 8, 3, 30))
        let overlap = next(.daily, date(10, 31, 1, 30), date(10, 31, 10))
        precondition(overlap == ISO8601DateFormatter().date(from: "2026-11-01T08:30:00Z"))
        precondition(next(.daily, date(3, 20, 14), date(3, 2, 19), 2, fromCompletion: true) == date(3, 4, 14))
        precondition(next(.weekly, date(3, 2), date(3, 16, 10), 2) == date(3, 30))
        precondition(next(.weekly, date(3, 2), date(3, 19, 15), 2, fromCompletion: true) == date(4, 2))
        precondition(next(.weekdays, date(3, 2), date(3, 6, 8), 5) == date(3, 6))
        precondition(next(.weekdays, date(3, 2), date(3, 6, 8), 5, fromCompletion: true) == date(3, 9))
        precondition(next(.monthly, date(1, 31), date(1, 31)) == date(2, 28))
        precondition(next(.monthly, date(1, 31), date(2, 28)) == date(3, 31))
        precondition(next(.monthly, date(1, 31), date(5, 1), 2) == date(5, 31))
        precondition(next(.monthly, date(1, 12, 14), date(1, 31, 16), 1, fromCompletion: true) == date(2, 28, 14))
        precondition(next(.monthly, date(1, 31, year: 2028), date(1, 31, year: 2028)) == date(2, 29, year: 2028))
        precondition(next(.daily, date(1, 1), date(1, 1), 99) == date(4, 10))
        precondition(next(.daily, date(1, 1), date(1, 1), 0) == nil)
        precondition(next(.weekly, date(1, 1), date(1, 1), 100) == nil)
        precondition(next(.daily, date(12, 30, 18, year: 9999), date(12, 30, 18, year: 9999)) == nil)
        let apia = DayStamp.gregorian(TimeZone(identifier: "Pacific/Apia")!)
        let thursday = DayStamp.date("2011-12-29", calendar: apia)!
        let nextWeek = TaskRecurrence.weekly.nextDate(after: thursday, completedAt: thursday, calendar: apia)
        precondition(nextWeek == DayStamp.date("2012-01-05", calendar: apia))

        for day in ["1583-01-01", "2000-02-29", "2026-03-08", "9999-12-31"] {
            precondition(DayStamp.isValid(day))
            for zone in ["Australia/Sydney", "Asia/Shanghai", "America/Los_Angeles"] {
                let local = DayStamp.gregorian(TimeZone(identifier: zone)!)
                let noon = DayStamp.date(day, calendar: local)!
                precondition(DayStamp.string(noon, calendar: local) == day)
            }
        }
        for day in ["", "1582-12-31", "2026-03-8", "2026-02-29", "2100-02-29", "2026-00-01",
                    " 2026-01-01", "2026-12-32", "2026-03-01T12:00", "10000-01-01"] {
            precondition(!DayStamp.isValid(day))
        }
        precondition(DayStamp.shifted("2026-03-09", from: date(3, 7, 23), to: date(3, 9, 1),
                                      calendar: calendar) == "2026-03-11")
        precondition(DayStamp.shifted("2026-03-09", from: date(3, 9), to: date(3, 7),
                                      calendar: calendar) == "2026-03-07")
        precondition(DayStamp.shifted("1583-01-01", from: date(3, 9), to: date(3, 7), calendar: calendar) == nil)
        precondition(DayStamp.shifted("1583-01-01", from: date(1, 1, 9, year: 9999), to: date(12, 31),
                                      calendar: calendar) == nil)

        for field in [
            #""deadlineDay":"2026-02-29""#, #""deadlineDay":42"#, #""deadlineDay":"""#,
            #""recurrenceInterval":0"#, #""recurrenceInterval":100"#, #""recurrenceInterval":1.5"#,
            #""recurrenceInterval":"2""#, #""recurrenceFromCompletion":1"#, #""recurrenceFromCompletion":"true""#
        ] {
            let data = Data("[{\"title\":\"Invalid\",\(field)}]".utf8)
            do {
                _ = try TaskDeckArchiveCodec.decode(data)
                preconditionFailure("Malformed schedule was accepted: \(field)")
            } catch is DecodingError {}
        }
        let nulls = Data(#"[{"title":"Old","deadlineDay":null,"recurrenceInterval":null,"recurrenceFromCompletion":null}]"#.utf8)
        let imported = try TaskDeckArchiveCodec.decodeLegacyTasks(nulls)[0]
        precondition(imported.deadlineDay == nil && imported.recurrenceInterval == 1 && !imported.recurrenceFromCompletion)
    }

    @MainActor
    private static func checkDeadlinesAndSkipping() throws {
        let root = temporaryRoot("TaskDeckRepeats")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func date(_ day: Int, _ hour: Int = 9) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        let recurring = store.add(
            direction: "Test", title: "Skip one", estimatedMinutes: 45, dueAt: date(7), reminderEnabled: true,
            recurrence: .daily, subtasks: [Subtask(title: "Step", createdAt: date(1), completedAt: date(2))],
            deadlineDay: "2026-03-10", recurrenceInterval: 2, recurrenceFromCompletion: true
        )!
        var edit = recurring
        edit.estimatedMinutes = 60
        let edited = store.update(edit)!
        precondition(edited.originalEstimatedMinutes == 45 && edited.deadlineDay == "2026-03-10")
        precondition(store.skipOccurrence(recurring, now: date(4)) == nil)
        precondition(focus.beginOrToggle(edited, now: date(4)))
        precondition(store.skipOccurrence(edited, now: date(4)) == nil)
        focus.pause(now: date(4, 10))
        precondition(store.skipOccurrence(edited, now: date(4, 10)) == nil)
        _ = focus.finish(now: date(4, 11))
        let recorded = focus.sessions
        let skipped = store.skipOccurrence(edited, now: date(5))!
        precondition(skipped.id == edited.id && skipped.dueAt == date(9) && skipped.deadlineDay == "2026-03-12")
        precondition(skipped.subtasks == edited.subtasks && !skipped.isCompleted && skipped.reminderEnabled)
        precondition(skipped.originalEstimatedMinutes == 45 && skipped.recurrenceFromCompletion)
        let invalidPlan = Date(timeIntervalSince1970: 253_402_300_800)
        precondition(store.reschedule(skipped, to: invalidPlan) == nil)
        var draft = edited
        draft.notes = "Stale editor"
        precondition(store.update(draft, expectedPlan: edited.planToken) == nil)
        precondition(store.reschedule(edited, to: date(6)) == nil)
        let legacyURL = root.appendingPathComponent("wide-year.sqlite3")
        let legacyDB = try TaskDatabase(url: legacyURL)
        let legacyTask = TaskItem(direction: "", title: "Old plan", estimatedMinutes: 15, dueAt: invalidPlan)
        try legacyDB.replaceTasks([legacyTask])
        let legacyStore = TaskStore(databaseURL: legacyURL)
        precondition(legacyStore.add(direction: "", title: "Valid", estimatedMinutes: 5, dueAt: nil, reminderEnabled: false) != nil)
        precondition(legacyStore.add(direction: "", title: "Invalid", estimatedMinutes: 5, dueAt: invalidPlan, reminderEnabled: false) == nil)
        precondition(legacyStore.reschedule(legacyTask, to: date(9)) != nil)
        precondition(legacyStore.tasks.count == 2 && legacyStore.tasks.allSatisfy(\.hasValidSchedule))
        precondition(focus.beginOrToggle(skipped, now: date(5)))
        let stale = try TaskDeckShared.completeTask(id: edited.id, at: url, now: date(5, 10),
                                                     calendar: calendar, expectedPlan: edited.planToken)
        precondition(stale == nil && store.toggle(edited, now: date(5, 10)) == nil)
        let checked = TaskStore(databaseURL: url, calendar: calendar)
        precondition(checked.tasks.count == 1 && checked.pendingTasks.first?.dueAt == date(9))
        precondition(FocusStore(databaseURL: url).active?.taskID == skipped.id)
        focus.discardActive()
        precondition(store.skipOccurrence(edited, now: date(5)) == nil)
        let moved = store.reschedule(skipped, to: date(10))!
        precondition(moved.deadlineDay == skipped.deadlineDay && store.skipOccurrence(skipped, now: date(5)) == nil)
        precondition(store.tasks.count == 1 && store.report(for: .month, reference: date(5)).completed.isEmpty)
        let storedHistory = try TaskDatabase(url: url).loadFocusSessions()
        precondition(storedHistory == recorded)
        let completion = try TaskDeckShared.completeTask(id: moved.id, at: url, now: date(13, 16),
                                                          calendar: calendar, expectedPlan: moved.planToken)!
        let next = completion.nextTask!
        // A one-off move keeps the three-day deadline offset relative to the original plan.
        precondition(next.dueAt == date(15) && next.deadlineDay == "2026-03-18")
        precondition(next.recurrenceInterval == 2 && next.recurrenceFromCompletion && next.originalEstimatedMinutes == 60)
        precondition(!next.subtasks[0].isCompleted && next.subtasks[0].id != edited.subtasks[0].id)
        precondition(store.skipOccurrence(moved, now: date(13, 17)) == nil)
        _ = store.toggle(completion.task, now: date(13, 18))
        let reopened = TaskStore(databaseURL: url, calendar: calendar)
        let previous = reopened.tasks.first { $0.id == moved.id }!
        precondition(!previous.isCompleted && previous.generatedNextTaskID == next.id)
        precondition(reopened.skipOccurrence(previous, now: date(13, 19)) == nil)
        _ = reopened.toggle(previous, now: date(13, 20))
        precondition(reopened.tasks.count == 2)
        let unscheduled = reopened.reschedule(next, to: nil)!
        precondition(unscheduled.deadlineDay == next.deadlineDay && unscheduled.dueAt == nil)
        precondition(!unscheduled.reminderEnabled && unscheduled.recurrence == .none)
        precondition(unscheduled.recurrenceInterval == 1 && !unscheduled.recurrenceFromCompletion)
        let inbox = TaskStore(databaseURL: url, calendar: calendar).tasks(for: .inbox)
        precondition(inbox.count == 1 && inbox.first?.deadlineDay == next.deadlineDay)
        let bad = reopened.add(direction: "", title: "Bad", estimatedMinutes: 5, dueAt: nil,
                               reminderEnabled: false, deadlineDay: "2026-02-29")
        precondition(bad == nil && reopened.tasks.count == 2)
        var invalidEdit = unscheduled
        invalidEdit.recurrenceInterval = 0
        precondition(reopened.update(invalidEdit) == nil)
        let badJSON = Data(#"[{"title":"Bad","deadlineDay":"2026-02-29"}]"#.utf8)
        do {
            try reopened.importArchive(badJSON, focusStore: focus)
            preconditionFailure("Malformed deadline replaced the workspace")
        } catch is DecodingError {}
        precondition(TaskStore(databaseURL: url).tasks.count == 2)
        let weekdays = reopened.add(direction: "", title: "Weekdays", estimatedMinutes: 10, dueAt: date(9),
                                    reminderEnabled: false, recurrence: .weekdays, deadlineDay: "2026-03-10",
                                    recurrenceInterval: 99, recurrenceFromCompletion: true)!
        precondition(weekdays.recurrenceInterval == 1 && weekdays.recurrenceFromCompletion)
        let successor = reopened.toggle(weekdays, now: date(13, 8))!
        precondition(successor.dueAt == date(16) && successor.deadlineDay == "2026-03-17")
        reopened.delete(successor)
        precondition(reopened.skipOccurrence(successor, now: date(13)) == nil)
        let overflow = reopened.add(direction: "", title: "Overflow", estimatedMinutes: 5, dueAt: date(15),
                                    reminderEnabled: false, recurrence: .daily, deadlineDay: "9999-12-31")!
        precondition(focus.beginOrToggle(overflow, now: date(15)))
        do {
            _ = try TaskDeckShared.completeTask(id: overflow.id, at: url, now: date(15, 10), calendar: calendar)
            preconditionFailure("An out-of-range deadline discarded the repeat")
        } catch let error as TaskDatabaseError {
            precondition(error.operation == "Repeat task")
        }
        let afterFailure = TaskStore(databaseURL: url, calendar: calendar)
        precondition(afterFailure.tasks.count == 5 && afterFailure.pendingTasks.contains { $0.id == overflow.id })
        precondition(FocusStore(databaseURL: url).active?.taskID == overflow.id)
    }

    @MainActor
    private static func checkCustomReminders() throws {
        let root = temporaryRoot("TaskDeckCustomReminders")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        func date(_ stamp: String) -> Date { ISO8601DateFormatter().date(from: stamp)! }
        let first = date("2026-11-01T08:30:41Z")
        let second = date("2026-11-01T09:30:41Z")
        // Inspect requests only. Never register a notification or ask for access.
        func requested(_ item: TaskItem, now: Date) -> Date? {
            guard let request = TaskDeckShared.reminderRequest(for: item, language: .english, now: now) else {
                return nil
            }
            let trigger = request.trigger as! UNCalendarNotificationTrigger
            let components = trigger.dateComponents
            precondition(request.identifier == item.id.uuidString && !trigger.repeats)
            precondition(components.calendar?.identifier == .gregorian && components.timeZone?.secondsFromGMT() == 0)
            return components.date
        }

        let inbox = store.add(direction: "", title: "No plan", estimatedMinutes: 15, dueAt: nil,
                              reminderEnabled: true, reminderAt: second)!
        precondition(inbox.effectiveReminderAt == second && requested(inbox, now: first) == second)
        precondition(requested(inbox, now: second) == nil && calendar.component(.second, from: second) == 41)
        let scheduled = store.reschedule(inbox, to: first)!
        precondition(scheduled.reminderAt == second && requested(scheduled, now: first) == second)
        let moved = store.reschedule(scheduled, to: nil)!
        precondition(moved.reminderAt == second && moved.reminderEnabled && moved.dueAt == nil)
        var draft = moved
        draft.dueAt = second
        draft.reminderAt = first
        precondition(requested(draft, now: first) == nil)
        draft.reminderAt = nil
        let automatic = store.update(draft)!
        precondition(automatic.effectiveReminderAt == second && requested(automatic, now: first) == second)
        precondition(store.reschedule(automatic, to: nil)?.reminderEnabled == false)
        draft.reminderAt = second
        draft.reminderEnabled = false
        precondition(store.update(draft)?.reminderAt == nil && requested(draft, now: first) == nil)
        draft = inbox
        draft.deletedAt = first
        precondition(requested(draft, now: first) == nil)
        draft.deletedAt = nil
        draft.completedAt = first
        precondition(requested(draft, now: first) == nil)
        let unplanned = TaskItem(direction: "", title: "Legacy", estimatedMinutes: 5, reminderEnabled: true)
        precondition(!unplanned.reminderEnabled && unplanned.effectiveReminderAt == nil)
        let off = TaskItem(direction: "", title: "Disabled", estimatedMinutes: 5, reminderAt: second)
        precondition(off.reminderAt == nil && !off.reminderEnabled)

        // Move a 02:30 reminder into the spring gap. Skip must reject stale reminder changes.
        let march = date("2026-03-07T17:00:00Z")
        let repeatTask = store.add(direction: "", title: "Morning", estimatedMinutes: 25,
                                   dueAt: march, reminderEnabled: true, recurrence: .daily,
                                   reminderAt: date("2026-03-07T10:30:00Z"))!
        var revision = repeatTask
        revision.reminderAt = date("2026-03-07T10:30:41Z")
        let revised = store.update(revision)!
        precondition(store.skipOccurrence(repeatTask, now: march) == nil)
        let skipped = store.skipOccurrence(revised, now: march)!
        precondition(skipped.dueAt == date("2026-03-08T16:00:00Z"))
        precondition(skipped.reminderAt == date("2026-03-08T10:30:41Z"))
        let repeated = store.toggle(skipped, now: skipped.dueAt!)!
        precondition(repeated.reminderAt == date("2026-03-09T10:30:41Z"))
        let unscheduled = store.reschedule(repeated, to: nil)!
        precondition(unscheduled.reminderAt == repeated.reminderAt && unscheduled.recurrence == .none)
        let reloaded = TaskStore(databaseURL: url).tasks.first { $0.id == unscheduled.id }!
        precondition(reloaded.reminderEnabled && reloaded.effectiveReminderAt == unscheduled.reminderAt)

        let autumn = date("2026-10-31T16:00:00Z")
        let widgetTask = store.add(direction: "", title: "Widget", estimatedMinutes: 5, dueAt: autumn,
                               reminderEnabled: true, recurrence: .daily, deadlineDay: "2026-11-02",
                               reminderAt: date("2026-10-31T08:30:41Z"))!
        precondition(focus.beginOrToggle(widgetTask, now: autumn.addingTimeInterval(-30)))
        let completion = try TaskDeckShared.completeTask(id: widgetTask.id, at: url, now: autumn, calendar: calendar)!
        let successor = completion.nextTask!
        precondition(successor.dueAt == date("2026-11-01T17:00:00Z") && successor.deadlineDay == "2026-11-03")
        precondition(successor.reminderAt == first && requested(successor, now: autumn) == first)
        focus.refreshFromDatabase()
        precondition(focus.active == nil && focus.seconds(for: widgetTask.id) == 30)
        var early = successor
        early.reminderAt = second
        early.recurrenceFromCompletion = true
        precondition(early.nextOccurrence(after: autumn, calendar: calendar)?.reminderAt == second)

        let outside = Date(timeIntervalSince1970: 253_402_300_800)
        early.reminderAt = outside
        precondition(store.update(early) == nil && requested(early, now: autumn) == nil)
        precondition(store.add(direction: "", title: "Invalid", estimatedMinutes: 5, dueAt: nil,
                               reminderEnabled: true, reminderAt: outside) == nil)
        let overflow = store.add(direction: "", title: "Overflow", estimatedMinutes: 5, dueAt: march,
                                 reminderEnabled: true, recurrence: .daily,
                                 reminderAt: outside.addingTimeInterval(-1))!
        precondition(store.skipOccurrence(overflow, now: march) == nil)
        precondition(focus.beginOrToggle(overflow, now: march))
        do {
            _ = try TaskDeckShared.completeTask(id: overflow.id, at: url, now: march.addingTimeInterval(5), calendar: calendar)
            preconditionFailure("Invalid reminder shift completed a task")
        } catch let error as TaskDatabaseError {
            precondition(error.operation == "Repeat task")
        }
        let persisted = TaskStore(databaseURL: url).tasks.first { $0.id == overflow.id }!
        precondition(!persisted.isCompleted && persisted.generatedNextTaskID == nil && persisted.dueAt == march)
        precondition(FocusStore(databaseURL: url).active?.taskID == overflow.id)
        let utc = DayStamp.gregorian(.gmt)
        let earliest = date("1583-01-01T00:00:00Z")
        precondition(DayStamp.supportsReminder(earliest) && !DayStamp.supportsReminder(earliest.addingTimeInterval(-1)))
        precondition(DayStamp.shiftedReminder(earliest, from: outside.addingTimeInterval(-1),
                                             to: march, calendar: utc) == nil)
        for boundary in [earliest, second.addingTimeInterval(0.75), outside.addingTimeInterval(-1)] {
            let item = TaskItem(direction: "", title: "Boundary", estimatedMinutes: 5,
                                reminderEnabled: true, reminderAt: boundary)
            let json = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [item], focusSessions: [], activeFocus: nil))
            guard case .archive(let result) = try TaskDeckArchiveCodec.decode(json) else {
                preconditionFailure("Reminder failed to round-trip")
            }
            precondition(result.tasks[0].reminderAt?.timeIntervalSince1970 == boundary.timeIntervalSince1970.rounded(.down))
        }
    }

    private static func checkPlannerCalendar() {
        let la = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
        let spring = date("2026-03-08T08:00:00Z")
        let fall = date("2026-11-01T07:00:00Z")
        let week = Planner.days(containing: spring.addingTimeInterval(50_000), week: true, calendar: la)
        precondition(week.count == 7 && week.first == date("2026-03-02T08:00:00Z") && week.last == spring)
        precondition(Planner.days(containing: fall.addingTimeInterval(89_999), week: false, calendar: la) == [fall])
        for invalid in [-1, 120, 150, 179, 1_440, Int.max] {
            precondition(Planner.slot(on: spring, minute: invalid, calendar: la) == nil)
        }
        precondition(Planner.slot(on: spring, minute: 119, calendar: la) == date("2026-03-08T09:59:00Z"))
        precondition(Planner.slot(on: spring, minute: 180, calendar: la) == date("2026-03-08T10:00:00Z"))
        precondition(Planner.slot(on: fall, minute: 90, calendar: la) == date("2026-11-01T08:30:00Z"))
        precondition(Planner.slot(on: fall, minute: 1_439, calendar: la) == date("2026-11-02T07:59:00Z"))
        let brazil = DayStamp.gregorian(TimeZone(identifier: "America/Sao_Paulo")!)
        let lateStart = date("2018-11-04T03:00:00Z")
        precondition(Planner.slot(on: lateStart, minute: 0, calendar: brazil) == nil)
        precondition(Planner.slot(on: lateStart, minute: 60, calendar: brazil) == lateStart)
        let apia = DayStamp.gregorian(TimeZone(identifier: "Pacific/Apia")!)
        let newYear = date("2011-12-31T20:00:00Z")
        let skipped = Planner.days(containing: newYear, week: true, calendar: apia)
        precondition(skipped.map { DayStamp.string($0, calendar: apia) } == [
            "2011-12-26", "2011-12-27", "2011-12-28", "2011-12-29", "2011-12-31", "2012-01-01"
        ])

        for (start, hours, zone) in [(spring, 23, la), (fall, 25, la), (lateStart, 23, brazil)] {
            let long = TaskItem(direction: "", title: "Overnight", estimatedMinutes: 3_600,
                                dueAt: start.addingTimeInterval(-1_800))
            let slice = Planner.blocks(tasks: [long], on: start, calendar: zone)[0]
            precondition(slice.start == start && slice.end.timeIntervalSince(start) == Double(hours * 3_600))
            let following = Planner.blocks(tasks: [long], on: slice.end, calendar: zone)[0]
            let last = Planner.blocks(tasks: [long], on: following.end, calendar: zone)[0]
            precondition(following.start == slice.end && last.start == following.end)
            precondition(last.end.timeIntervalSince(long.dueAt!) == 3_600 * 60)
        }

        let minute = TaskItem(direction: "", title: "Boundary", estimatedMinutes: 1)
        let upper = Date(timeIntervalSince1970: 253_402_300_800)
        let last = upper.addingTimeInterval(-60)
        let east = DayStamp.gregorian(TimeZone(secondsFromGMT: 14 * 3_600)!)
        let utc = DayStamp.gregorian(.gmt)
        let lower = date("1583-01-01T00:00:00Z")
        precondition(Planner.days(containing: lower, week: true, calendar: utc).count == 2)
        precondition(Planner.days(containing: last, week: true, calendar: utc).count == 5)
        precondition(Planner.days(containing: upper, week: false, calendar: utc).isEmpty)
        precondition(Planner.canPlace(minute, at: last, calendar: la))
        precondition(!Planner.canPlace(minute, at: last, calendar: east))
        precondition(!Planner.canPlace(minute, at: last.addingTimeInterval(1), calendar: la))
        precondition(!Planner.canPlace(minute, at: date("1583-01-01T00:00:00Z"), calendar: la))
        precondition(!Planner.canPlace(minute, at: Date(timeIntervalSince1970: .nan)))
    }

    private static func checkSnapshotTimer() throws {
        let root = temporaryRoot("SnapshotTimer")
        defer { try? FileManager.default.removeItem(at: root) }
        let start = Date(timeIntervalSince1970: 1_700_006_000)
        let task = TaskItem(direction: "Work", title: "Read", estimatedMinutes: 60, createdAt: start)
        let active = ActiveFocus(taskID: task.id, taskTitle: task.title, direction: task.direction,
            initiatedAt: start, estimatedMinutes: 60, runningSince: start, accumulatedSeconds: 0)
        let archive = TaskDeckArchive(exportedAt: start.addingTimeInterval(600), tasks: [task],
                                      focusSessions: [], activeFocus: active, focusGoalSeconds: 1800)
        let bytes = try TaskDeckArchiveCodec.encode(archive)
        let db = try TaskDatabase(url: root.appendingPathComponent("import.sqlite3"))
        let preview = try db.previewImport(bytes)
        let paused = try preview.resolvingTimer(.pause, now: start.addingTimeInterval(172800))
        precondition(paused.after.active?.isPaused == true && paused.after.active?.accumulatedSeconds == 600)
        precondition(paused.after.sessions.map { $0.durationSeconds } == [600])
        let kept = try preview.resolvingTimer(.keepRunning, now: start.addingTimeInterval(172800))
        precondition(kept.after.active == active && kept.after.sessions.isEmpty)
        try db.applyImport(preview)
        let saved = try db.loadFocusState()
        precondition(saved.active == paused.after.active && saved.sessions.count == 1)
        let missing = TimerSnapshot(active: active, capturedAt: nil, now: Date())
        do { _ = try missing.resolve(.pause); preconditionFailure("Missing timestamp accepted") }
        catch TaskDeckImportError.stalePreview {}
        let savedOnly = try missing.resolve(.savedOnly)
        precondition(savedOnly.0.isPaused && savedOnly.1 == nil)

        var raw = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
        raw.removeValue(forKey: "exportedAt")
        let unsafe = try db.previewImport(JSONSerialization.data(withJSONObject: raw))
        precondition((try? unsafe.resolvingTimer(.pause)) == nil)

        let recent = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 90)
        var live = active
        live.runningSince = recent
        try db.replaceAll(tasks: [task], sessions: [], active: live, reason: "initial")
        try db.replaceAll(tasks: [task], sessions: [], active: nil, reason: "snapshot")
        let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("-snapshot-") }!
        precondition(backup.timer == live)
        try db.restoreBackup(at: backup.url, reviewed: backup)
        let restored = try db.loadFocusState()
        precondition(restored.active?.isPaused == true && restored.sessions.count == 1)
        precondition(abs(restored.active!.accumulatedSeconds - backup.createdAt.timeIntervalSince(recent)) < 0.001)
    }

    private static func checkPlannerBlocks() {
        let calendar = DayStamp.gregorian(.gmt)
        let day = ISO8601DateFormatter().date(from: "2026-01-05T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        func item(_ number: Int, _ start: Int, _ length: Int) -> TaskItem {
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
            return TaskItem(id: id, direction: "", title: String(number), estimatedMinutes: length,
                            originalEstimatedMinutes: 1, dueAt: at(start))
        }
        let tasks = [
            item(5, 540, 60), item(2, 540, 90), item(3, 570, 15), item(1, 540, 90),
            item(4, 600, 60), item(6, 630, 60), item(7, 690, 30)
        ]
        var closed = item(21, 540, 10)
        closed.completedAt = day
        var deleted = item(22, 540, 10)
        deleted.deletedAt = day
        var inbox = item(23, 540, 10)
        inbox.dueAt = nil
        var invalid = item(24, 540, 10)
        invalid.estimatedMinutes = Int.max
        let all = tasks + [closed, deleted, inbox, invalid]
        let blocks = Planner.blocks(tasks: all, on: day, calendar: calendar)
        precondition(blocks == Planner.blocks(tasks: all.reversed(), on: day, calendar: calendar))
        precondition(blocks.map(\.task.title) == ["1", "2", "5", "3", "4", "6", "7"])
        precondition(blocks.map(\.column) == [0, 1, 2, 3, 2, 0, 0])
        precondition(blocks.map(\.columnCount) == [4, 4, 4, 4, 4, 4, 1])
        precondition(blocks[2].conflicts.map(\.title) == ["1", "2", "3"])
        precondition(blocks[4].conflicts.map(\.title) == ["1", "2", "6"])
        precondition(blocks.last!.conflicts.isEmpty)
        precondition(Planner.conflicts(for: inbox, at: at(540), tasks: all).map(\.title) == ["1", "2", "5"])

        // Sort by visible span for display. Confirmation uses the full original intervals.
        let overnight = item(8, -120, 180)
        let crossing = [overnight, item(9, -60, 240), item(10, 0, 120), item(11, -180, 180), item(12, 1_440, 10)]
        let visible = Planner.blocks(tasks: crossing, on: at(700), calendar: calendar)
        precondition(visible.map(\.task.title) == ["9", "10", "8"] && visible.allSatisfy { $0.start == day })
        precondition(visible[2].conflicts.map(\.title) == ["9", "10"])
        let trueConflicts = Planner.conflicts(for: overnight, at: overnight.dueAt!, tasks: crossing)
        precondition(trueConflicts.map(\.title) == ["11", "9", "10"])

        // Compare a mixed sweep against a direct overlap test, including holes
        // left in the occupied columns when a shorter task finishes early.
        let mixed = (0..<120).map { i in item(i + 30, (i * 263 % 1_500) - 30, 1 + i * 41 % 170) }
        let result = Planner.blocks(tasks: mixed, on: day, calendar: calendar)
        for (i, block) in result.enumerated() {
            let overlaps = result.filter { $0.id != block.id && $0.start < block.end && block.start < $0.end }
            precondition(block.conflicts == overlaps.map(\.task) && block.hasConflicts == !overlaps.isEmpty)
            let occupied = Set(result.prefix(i).filter { $0.end > block.start }.map(\.column))
            let expected = (0...occupied.count).first { !occupied.contains($0) }
            precondition(block.column == expected && block.column < block.columnCount)
            precondition(overlaps.allSatisfy { $0.column != block.column && $0.columnCount == block.columnCount })
        }
        let dense = (0..<2_000).map { item($0 + 1, 540, 30) }
        let packed = Planner.blocks(tasks: dense, on: day, calendar: calendar)
        precondition(packed.count == dense.count && packed.last?.column == dense.count - 1)
        precondition(packed.allSatisfy { $0.hasConflicts && $0.columnCount == dense.count })
        precondition(packed[0].conflicts.count == dense.count - 1)
    }

    @MainActor
    private static func checkPlannerMoves() throws {
        let root = temporaryRoot("TaskDeckPlannerMoves")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(.gmt)
        let first = TaskStore(databaseURL: url, calendar: calendar)
        let second = TaskStore(databaseURL: url, calendar: calendar)
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        let day = ISO8601DateFormatter().date(from: "2026-01-05T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let step = Subtask(title: "Draft", createdAt: Date(timeIntervalSinceReferenceDate: 0.123456789))
        let task = first.add(direction: "Work", title: "Long task", estimatedMinutes: 120,
                             dueAt: at(-300), reminderEnabled: true, recurrence: .daily, subtasks: [step],
                             deadlineDay: "2026-01-10", recurrenceInterval: 3, recurrenceFromCompletion: true,
                             reminderAt: at(-310))!
        let target = at(1_410)
        let one = first.add(direction: "", title: "Evening", estimatedMinutes: 15,
                            dueAt: at(1_420), reminderEnabled: true)!
        let two = first.add(direction: "", title: "Tomorrow", estimatedMinutes: 15,
                            dueAt: at(1_460), reminderEnabled: false)!
        let adjacent = first.add(direction: "", title: "Adjacent", estimatedMinutes: 5,
                                 dueAt: at(1_530), reminderEnabled: false)!
        precondition(first.moveBlock(task, to: target) == nil)
        precondition(first.moveBlock(task, to: target, accepting: [one]) == nil)
        precondition(first.moveBlock(task, to: target, accepting: [one, one]) == nil)
        precondition(first.moveBlock(task, to: target, accepting: [one, two, adjacent]) == nil)

        // A confirmation in one window cannot approve newer snapshots or an extra conflict.
        var draft = one
        draft.notes = "Edited in the second window"
        let revised = second.update(draft)!
        precondition(first.moveBlock(task, to: target, accepting: [one, two]) == nil)
        let extra = second.moveBlock(adjacent, to: at(1_500))!
        precondition(first.moveBlock(task, to: target, accepting: [revised, two]) == nil)
        precondition(second.moveBlock(extra, to: at(1_530)) != nil)
        precondition(first.moveBlock(task, to: target, accepting: [revised, two, extra]) == nil)
        var stale = task
        stale.subtasks[0].title = "Different step"
        precondition(first.moveBlock(stale, to: target, accepting: [revised, two]) == nil)
        precondition(first.tasks.first { $0.id == task.id }?.dueAt == at(-300))
        precondition(focus.beginOrToggle(task, now: at(500)))
        focus.pause(now: at(510))
        let before = focus.sessions
        let moved = first.moveBlock(task, to: target, accepting: [two, revised])!
        precondition(moved.id == task.id && moved.dueAt == target && moved.effectiveReminderAt == task.reminderAt)
        precondition(moved.deadlineDay == task.deadlineDay && moved.recurrence == .daily)
        precondition(moved.recurrenceInterval == 3 && moved.recurrenceFromCompletion)
        precondition(moved.subtasks[0].title == step.title && moved.originalEstimatedMinutes == 120)
        let daily = first.dailyPlan(on: day, budgetMinutes: 150)
        precondition(daily.budgetMinutes == 150 && daily.plannedMinutes == 135)
        let reloaded = FocusStore(databaseURL: url)
        precondition(reloaded.sessions == before && reloaded.active == focus.active)
        let backups = try first.listBackups().map(\.id)
        precondition(first.moveBlock(moved, to: target, accepting: [revised, two]) == nil)
        let unchanged = try first.listBackups().map(\.id)
        precondition(Set(unchanged) == Set(backups))
        precondition(first.moveBlock(task, to: at(100)) == nil)
        precondition(first.moveBlock(revised, to: at(100))?.effectiveReminderAt == at(100))
        let inbox = first.add(direction: "", title: "Inbox", estimatedMinutes: 10, dueAt: nil,
                              reminderEnabled: true, reminderAt: at(1))!
        let planned = first.moveBlock(inbox, to: at(600))!
        precondition(planned.dueAt == at(600) && planned.effectiveReminderAt == at(1))
        _ = second.toggle(planned, now: at(601))
        precondition(first.moveBlock(planned, to: at(700)) == nil)
        second.delete(two)
        precondition(first.moveBlock(two, to: at(700)) == nil)
        precondition(first.moveBlock(moved, to: Date(timeIntervalSince1970: .infinity)) == nil)
        let persisted = try TaskDatabase(url: url).loadTasks()
        precondition(persisted.first { $0.id == task.id } == moved)
    }

    private static func checkOvernightWarnings() throws {
        for zone in ["Asia/Shanghai", "America/Los_Angeles", "Australia/Lord_Howe", "Pacific/Apia"] {
            let calendar = DayStamp.gregorian(TimeZone(identifier: zone)!)
            let target = calendar.startOfDay(for: DayStamp.date("2027-03-13", calendar: calendar)!)
            let midnight = calendar.date(byAdding: .day, value: 1, to: target)!
            let source = calendar.date(byAdding: .day, value: -1, to: target)!
            let exact = TaskItem(direction: "", title: "Exact", estimatedMinutes: 60,
                                 dueAt: source.addingTimeInterval(23 * 3600), deadlineDay: "2027-03-13")
            let late = TaskItem(direction: "", title: "Overnight", estimatedMinutes: 60,
                                dueAt: source.addingTimeInterval(23.5 * 3600), deadlineDay: "2027-03-13")
            let state = TaskDatabase.ScheduleState(tasks: [exact, late], sessions: [], active: nil, workspace: nil)
            let edit = try BatchEdit(state: state, ids: [exact.id, late.id], action: .reschedule(target), calendar: calendar)
            precondition(edit.afterDeadline == [late.id])
            precondition(edit.changed.first?.deadlineReference == midnight.addingTimeInterval(-1))
            precondition(edit.changed.last?.deadlineReference == midnight.addingTimeInterval(1799))
            precondition(edit.changed.last?.reviewPlanReference == midnight.addingTimeInterval(-1800))
            precondition(edit.calendarBounds == DateInterval(start: midnight.addingTimeInterval(-3600),
                                                               end: midnight.addingTimeInterval(1800)))
            precondition(edit.calendarOverlaps(in: [DateInterval(start: midnight, duration: 120)]) == [late.id])
            precondition(edit.calendarOverlaps(in: [DateInterval(start: midnight.addingTimeInterval(1800), duration: 120)]).isEmpty)
            let rename = try BatchEdit(state: state, ids: [late.id], action: .direction("Work"), calendar: calendar)
            precondition(rename.calendarBounds == nil && rename.calendarOverlaps(in: [edit.calendarBounds!]).isEmpty)
        }
        let pacific = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        // March 14 has 23 local hours. A full 24 hours no longer fits that day.
        let start = pacific.startOfDay(for: DayStamp.date("2027-03-14", calendar: pacific)!)
        let task = TaskItem(direction: "", title: "Spring", estimatedMinutes: 1440, dueAt: start, deadlineDay: "2027-03-14")
        precondition(task.runsPastDeadline(startingAt: start, calendar: pacific))
        precondition(DayStamp.string(task.deadlineReference!, calendar: pacific) == "2027-03-15")
    }

    private static func checkCalendarExchange() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        func at(_ minute: Int) -> Date { date.addingTimeInterval(Double(minute * 60)) }
        let bounds = DateInterval(start: date, end: at(120))
        let spans = [DateInterval(start: at(25), end: at(40)), DateInterval(start: at(-5), end: at(25)),
                     DateInterval(start: at(105), end: at(165)), DateInterval(start: at(120), end: at(150))]
        let busy = CalendarExchange.busy(spans, within: bounds)
        precondition(busy == [DateInterval(start: date, end: at(40)), DateInterval(start: at(105), end: at(120))])
        let title = "Demo; task, with \\ slash\nBEGIN:VEVENT" + String(repeating: "😀", count: 20)
        let task = TaskItem(direction: "Private", title: title, notes: "Secret", estimatedMinutes: 45,
                            dueAt: at(-10), plannedBlocks: [ScheduledPart(startAt: at(-10), minutes: 15),
                                                          ScheduledPart(startAt: at(90), minutes: 30)])
        var done = TaskItem(direction: "", title: "Done", estimatedMinutes: 5, dueAt: date)
        done.completedAt = date
        precondition(CalendarExchange.export(tasks: [done], within: bounds, titles: false) == nil)
        let text = CalendarExchange.export(tasks: [task,done], within: bounds, titles: false, now: date)!
        precondition(!text.contains("Demo") && !text.contains(task.id.uuidString))
        precondition(text.components(separatedBy: "SUMMARY:TaskDeck\r\n").count == 3)
        precondition(text.contains("DTSTART:20270115T075000Z") && text.contains("DTEND:20270115T080500Z"))
        let named = CalendarExchange.export(tasks: [task], within: bounds, titles: true, now: date)!
        precondition(named.components(separatedBy: "\r\n").allSatisfy { $0.utf8.count <= 75 })
        precondition(!named.contains("Private") && !named.contains("Secret"))
        precondition(named.contains("Demo\\; task\\, with \\\\ slash\\nBEGIN:VEVENT"))
    }

    @MainActor
    private static func checkSplitSchedule() throws {
        let root = temporaryRoot("TaskDeckSplit")
        defer { try? FileManager.default.removeItem(at: root) }
        let calendar = DayStamp.gregorian(.gmt)
        let day = ISO8601DateFormatter().date(from: "2026-01-09T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let url = root.appendingPathComponent("test.sqlite3")
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let lock = store.add(direction: "", title: "Locked", estimatedMinutes: 30,
                             dueAt: at(540), reminderEnabled: false)!
        try store.toggleScheduleLock(lock)
        let task = store.add(direction: "", title: "One task", estimatedMinutes: 150,
                             dueAt: nil, reminderEnabled: false)!
        let options = ScheduleOptions(days: 4, weekdaysOnly: true, lunch: true, lunchStart: 600,
                                      lunchEnd: 630, split: true, minimum: 30, maximum: 60,
                                      busy: [DateInterval(start: at(690), end: at(720))])
        let plan = try store.previewSchedule(ids: [task.id], day: day, startMinute: 540, endMinute: 720,
                                            budgetMinutes: 90, now: day, options: options)
        let parts = [ScheduledPart(startAt: at(570), minutes: 30), ScheduledPart(startAt: at(630), minutes: 60),
                     ScheduledPart(startAt: at(3 * 1440 + 540), minutes: 60)]
        precondition(plan.moves.first?.plannedBlocks == parts && plan.otherDays.first?.plan.plannedMinutes == 60)
        precondition(plan.budget.excessMinutes == 30)
        try store.applySchedule(plan, now: day)
        let saved = try TaskDatabase(url: url).loadScheduleState().tasks
        precondition(saved.count == 2 && saved.contains { $0.id == lock.id && $0.scheduleLocked })
        let split = saved.first { $0.id == task.id }!
        let monday = at(3 * 1440 + 480)
        let review = DailyReview(tasks: [split], sessions: [], active: nil, now: monday, calendar: calendar)
        precondition(review.carryover.isEmpty && review.plan.tasks.count == 1 && review.plan.plannedMinutes == 60)
        precondition(review.tomorrowIDs == [split.id] && split.visibleStart(on: monday, calendar: calendar) == parts[2].startAt)
        precondition(!store.tasks(for: .overdue, reference: monday).contains { $0.id == split.id })
        precondition(store.tasks(for: .overdue, reference: at(4 * 1440 + 480)).contains { $0.id == split.id })
        let friday = DailyReview(tasks: [split], sessions: [], active: nil, now: day, calendar: calendar)
        precondition(friday.tomorrowIDs.isEmpty && friday.plan.plannedMinutes == 90 && friday.plan.tasks.count == 1)
        let widget = LocalWidgetSnapshot(tasks: [split], language: .english, now: day, calendar: calendar)
        precondition(widget.day(at: day, calendar: calendar)?.rows.first?.estimatedMinutes == 90)
        precondition(split.deadlineReference == parts[2].end.addingTimeInterval(-1))
        precondition(split.plannedBlocks == parts && split.estimatedMinutes == 150)
        precondition(Planner.blocks(tasks: saved, on: day, calendar: calendar).count == 3)
        precondition(!Planner.canPlace(split, at: at(700), calendar: calendar))
        precondition(Planner.conflicts(for: task, at: at(3 * 1440 + 550), tasks: [split]).isEmpty)
        precondition(Planner.conflicts(for: lock, at: at(3 * 1440 + 550), tasks: [split]) == [split])
        var invalid = split
        invalid.plannedBlocks[1] = parts[0]
        precondition(!invalid.hasValidSchedule)
        try store.undoSchedule()
        let restored = try TaskDatabase(url: url).loadScheduleState().tasks
        precondition(restored.first { $0.id == task.id }?.scheduleParts.isEmpty == true)
        let session = FocusSession(taskID: task.id, taskTitle: task.title, direction: "",
                                   startedAt: at(-100), endedAt: day, durationSeconds: 4_859)
        let partial = SmartSchedule.preview(tasks: [task], ids: [task.id], day: day,
                                            startMinute: 540, endMinute: 720, now: day, calendar: calendar,
                                            options: ScheduleOptions(remaining: true, split: true, minimum: 30, maximum: 60),
                                            sessions: [session])
        precondition(partial[0].plannedBlocks.map(\.minutes) == [40, 30])
        var urgent = task
        urgent.estimatedMinutes = 60
        urgent.priority = .urgent
        var small = lock
        small.dueAt = at(555)
        let retried = SmartSchedule.preview(tasks: [urgent, small], ids: [urgent.id, small.id], day: day,
                                            startMinute: 540, endMinute: 630, now: day, calendar: calendar)
        precondition(retried.map(\.start) == [at(570), at(540)])
    }

    @MainActor
    private static func checkDeadlineRescue() throws {
        let calendar = DayStamp.gregorian(.gmt)
        let day = ISO8601DateFormatter().date(from: "2027-03-01T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let now = at(480)
        var options = ScheduleOptions(days: 2, protectDeadlines: true)
        func plan(_ tasks: [TaskItem], _ settings: ScheduleOptions, end: Int = 600) -> [SmartPlacement] {
            SmartSchedule.preview(tasks: tasks, ids: Set(tasks.map(\.id)), day: day,
                                  startMinute: 540, endMinute: end, now: now, calendar: calendar, options: settings)
        }
        var urgent = TaskItem(direction: "", title: "Urgent", estimatedMinutes: 60, priority: .urgent)
        var due = TaskItem(direction: "", title: "Deadline", estimatedMinutes: 60, deadlineDay: "2027-03-01")
        let legacy = plan([urgent, due], ScheduleOptions(days: 2))
        precondition(legacy.first?.id == urgent.id && legacy.last?.start == at(1980))
        let rescue = plan([urgent, due], options)
        precondition(rescue.first?.id == due.id && rescue.first?.start == at(540) && rescue.last?.start == at(1980))
        urgent.dueAt = at(540)
        due.dueAt = at(1980)
        let swap = plan([urgent, due], options)
        precondition(swap.filter(\.moves).count == 2 && swap.first?.id == due.id && swap.first?.start == at(540))
        let stable = TaskItem(direction: "", title: "Keep", estimatedMinutes: 15, dueAt: at(585))
        precondition(plan([stable], options).first?.moves == false)
        let tooBig = TaskItem(direction: "", title: "Cannot fit", estimatedMinutes: 90, dueAt: at(540))
        let constrained = plan([tooBig, due], ScheduleOptions(protectDeadlines: true))
        precondition(constrained.allSatisfy { !$0.moves }, "A failed swap must leave every original booking intact")
        let split = TaskItem(direction: "", title: "Started", estimatedMinutes: 60, dueAt: at(470),
                             plannedBlocks: [ScheduledPart(startAt: at(470), minutes: 30),
                                             ScheduledPart(startAt: at(540), minutes: 30)])
        let inbox = TaskItem(direction: "", title: "Waiting", estimatedMinutes: 30)
        let active = plan([split, inbox], options)
        precondition(active.first { $0.id == split.id }?.held == true && active.first { $0.id == inbox.id }?.start == at(570))
        let locked = TaskItem(direction: "", title: "Fixed", estimatedMinutes: 30, dueAt: at(540), scheduleLocked: true)
        let meeting = TaskItem(direction: "", title: "Meeting", estimatedMinutes: 15, dueAt: at(600))
        let timer = TaskItem(direction: "", title: "Timer", estimatedMinutes: 30, dueAt: at(600))
        options.busy = [DateInterval(start: at(585), end: at(600))]
        let affected = SmartSchedule.affected(tasks: [urgent, due, stable, split, locked, meeting, timer, inbox],
                                             activeID: timer.id, day: day, now: now, calendar: calendar, options: options)
        precondition(affected == [urgent.id, due.id, stable.id, split.id, meeting.id])
        let daily = TaskItem(direction: "", title: "Daily", estimatedMinutes: 30, dueAt: at(540), recurrence: .daily)
        options.reserveRepeats = false
        options.busy = [DateInterval(start: at(570), end: at(600))]
        let repeats = plan([daily, inbox], options)
        precondition(repeats.first { $0.id == daily.id }?.held == true)
        precondition(repeats.first { $0.id == inbox.id }?.start == at(2010))
        let root = temporaryRoot("TaskDeckDeadlineRescue")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TaskStore(databaseURL: root.appendingPathComponent("rescue.sqlite3"), calendar: calendar)
        let task = store.add(direction: "", title: "Conflict", estimatedMinutes: 30, dueAt: at(570), reminderEnabled: false)!
        let preview = try store.previewSchedule(ids: [task.id], day: day, startMinute: 540, endMinute: 600,
                                               budgetMinutes: 90, now: now, options: options)
        precondition(preview.moves.first?.start == at(540) && store.tasks.first?.dueAt == at(570))
        do {
            try store.applySchedule(preview, now: now, currentBusy: [])
            preconditionFailure("Changed busy times must invalidate a guarded preview")
        } catch SmartScheduleError.stale {}
        do {
            try store.applySchedule(preview, now: at(541), currentBusy: options.busy)
            preconditionFailure("Never apply after the proposed booking started")
        } catch SmartScheduleError.stale {}
        try store.applySchedule(preview, now: now, currentBusy: options.busy)
        do {
            try store.undoSchedule(now: now, currentBusy: [])
            preconditionFailure("Changed calendar must block undo")
        } catch SmartScheduleError.cannotUndo {}
        do {
            try store.undoSchedule(now: at(540), currentBusy: options.busy)
            preconditionFailure("Never restore over a started booking")
        } catch SmartScheduleError.cannotUndo {}
        try store.undoSchedule(now: now, currentBusy: options.busy)
        precondition(store.tasks.first?.dueAt == at(570))

        let history = ScheduledPart(startAt: at(-900), minutes: 30)
        let conflict = ScheduledPart(startAt: at(540), minutes: 60)
        let future = ScheduledPart(startAt: at(600), minutes: 60)
        let review = TaskItem(direction: "", title: "Two-day review", estimatedMinutes: 90,
                              dueAt: history.startAt, createdAt: at(-920), plannedBlocks: [history, conflict])
        let optionsForRepair = ScheduleOptions(protectDeadlines: true, busy: [DateInterval(start: at(540), end: at(600))])
        func affectedIDs(_ task: TaskItem, activeID: UUID? = nil) -> Set<UUID> {
            SmartSchedule.affected(tasks: [task], activeID: activeID, day: day, now: now, calendar: calendar,
                                   options: optionsForRepair)
        }
        precondition(affectedIDs(review) == [review.id] && affectedIDs(review, activeID: review.id).isEmpty)
        var fixed = review
        fixed.scheduleLocked = true
        precondition(affectedIDs(fixed).isEmpty)
        var plain = optionsForRepair
        plain.protectDeadlines = false
        precondition(plan([review], plain, end: 660).first?.plannedBlocks == [history, future])
        precondition(plan([review], ScheduleOptions(), end: 660).first?.held == true)
        let full = plan([review], optionsForRepair, end: 645).first
        precondition(full?.moves == false && full?.affectedParts == [conflict] && full?.held == false)
        var ongoing = review
        ongoing.dueAt = at(470)
        ongoing.plannedBlocks[0] = ScheduledPart(startAt: at(470), minutes: 30)
        precondition(plan([ongoing], optionsForRepair, end: 660).first?.plannedBlocks == [ongoing.plannedBlocks[0], future])
        let dbURL = root.appendingPathComponent("split.sqlite3")
        let db = try TaskDatabase(url: dbURL)
        try db.replaceTasks([review], reason: "partial-plan")
        let repairs = TaskStore(databaseURL: dbURL, calendar: calendar)
        let changes = try repairs.previewSchedule(ids: [review.id], day: day, startMinute: 540, endMinute: 660,
                                                budgetMinutes: 180, now: now, options: optionsForRepair)
        precondition(changes.moves.first?.affectedParts == [conflict])
        precondition(changes.moves.first?.plannedBlocks == [history, future])
        do {
            try repairs.applySchedule(changes, now: at(540), currentBusy: optionsForRepair.busy)
            preconditionFailure("The affected block has already started")
        } catch SmartScheduleError.stale {}
        try repairs.applySchedule(changes, now: now, currentBusy: optionsForRepair.busy)
        precondition(repairs.tasks.first?.plannedBlocks == [history, future])
        let saved = try db.loadFocusSessions()
        precondition(saved.isEmpty)
        do {
            try repairs.undoSchedule(now: now, currentBusy: [])
            preconditionFailure("Changed availability must block the whole undo")
        } catch SmartScheduleError.cannotUndo {}
        do {
            try repairs.undoSchedule(now: at(540), currentBusy: optionsForRepair.busy)
            preconditionFailure("Never restore an elapsed block")
        } catch SmartScheduleError.cannotUndo {}
        try repairs.undoSchedule(now: now, currentBusy: optionsForRepair.busy)
        precondition(repairs.tasks.first == review)

        // A wait inside a future block may invalidate its start. Preserve past work
        // and later unaffected bookings, including during apply and undo.
        let tail = ScheduledPart(startAt: at(720), minutes: 30)
        var waiting = review
        waiting.availableAt = at(607)
        waiting.estimatedMinutes = 120
        let beforeArrival = ScheduledPart(startAt: at(570), minutes: 60)
        waiting.plannedBlocks = [history, beforeArrival, tail]
        try db.replaceTasks([waiting], reason: "availability-blocks")
        let limited = ScheduleOptions(protectDeadlines: true)
        let waitingIDs = SmartSchedule.affected(tasks: [waiting], activeID: nil, day: day, now: now,
                                              calendar: calendar, options: limited)
        precondition(waitingIDs == [waiting.id])
        let narrowed = try repairs.previewSchedule(ids: waitingIDs, day: day, startMinute: 540, endMinute: 660,
                                                  budgetMinutes: 180, now: now, options: limited)
        precondition(narrowed.moves.isEmpty)
        let enough = try repairs.previewSchedule(ids: waitingIDs, day: day, startMinute: 540, endMinute: 750,
                                                budgetMinutes: 180, now: now, options: limited)
        let relocated = ScheduledPart(startAt: at(615), minutes: 60)
        precondition(enough.moves.first?.affectedParts == [beforeArrival])
        precondition(enough.moves.first?.plannedBlocks == [history, relocated, tail])
        try repairs.applySchedule(enough, now: now)
        precondition(repairs.tasks.first?.plannedBlocks == [history, relocated, tail])
        try repairs.undoSchedule(now: now)
        precondition(repairs.tasks.first == waiting)
    }

    private static func checkWorkHours() throws {
        let day = ISO8601DateFormatter().date(from: "2027-03-01T00:00:00Z")!
        let cal = DayStamp.gregorian(.gmt)
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute*60)) }
        var task = TaskItem(direction: "Writing", title: "Draft", estimatedMinutes: 45)
        var options = ScheduleOptions()
        func plan() -> SmartPlacement {
            SmartSchedule.preview(tasks: [task], ids: [task.id], day: day, startMinute: 540, endMinute: 1080,
                                  now: day, calendar: cal, options: options)[0]
        }
        precondition(plan().start == at(540))
        options.workHours.days[0] = "09:00-10:00, 14:00-16:00"
        options.workHours.preferred["Writing"] = "14:30-15:30"
        let saved = try JSONEncoder().encode(options.workHours)
        precondition(WorkHours.load(saved) == options.workHours && plan().start == at(870))
        options.busy = [DateInterval(start: at(870), duration: 3600)]
        precondition(plan().start == at(540))
        options.workHours.preferred = [:]
        options.workHours.buffer = 15
        options.busy = [DateInterval(start: at(510), duration: 2100)]
        precondition(plan().start == at(840))
        options.busy = []
        task.estimatedMinutes = 150
        precondition(plan().start == nil)
        options.split = true
        precondition(plan().plannedBlocks.map(\.startAt) == [at(540), at(840)])
        options.workHours.days[0] = "-"
        precondition(plan().start == nil)
        options.days = 2
        precondition(plan().start == at(1440+540))
        task.dueAt = at(540)
        precondition(SmartSchedule.affected(tasks: [task], activeID: nil, day: day, now: day,
                                           calendar: cal, options: options) == [task.id])
        for bad in ["09:00-09:00", "08:14-12:30", "09:00-12:00,11:00-12:15", "22:00-01:00", "10:00-24:15"] {
            options.workHours.days[0] = bad
            precondition(!options.valid)
        }
    }

    private static func checkSmartScheduleSlots() {
        let calendar = DayStamp.gregorian(.gmt)
        let day = ISO8601DateFormatter().date(from: "2026-01-05T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        func item(_ n: Int, _ length: Int, _ due: Int? = nil, priority: TaskPriority = .normal,
                  deadline: String? = nil) -> TaskItem {
            let id = UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
            return TaskItem(id: id, direction: "Test", title: String(n), estimatedMinutes: length,
                            originalEstimatedMinutes: 1, priority: priority, dueAt: due.map(at), deadlineDay: deadline)
        }
        func slots(_ chosen: [TaskItem], blockers: [TaskItem] = [], end: Int = 630,
                   now: Date? = nil) -> [SmartPlacement] {
            SmartSchedule.preview(tasks: chosen + blockers, ids: Set(chosen.map(\.id)), day: day,
                                  startMinute: 540, endMinute: end, now: now ?? day, calendar: calendar)
        }
        let shifted = slots([item(98, 60, priority: .urgent), item(99, 30, 555)])
        precondition(shifted.map(\.start) == [at(570), at(540)])
        let january = ISO8601DateFormatter().date(from: "2027-01-31T09:00:00Z")!
        var monthly = TaskItem(direction: "", title: "Monthly", estimatedMinutes: 30, dueAt: january, recurrence: .monthly)
        let february = monthly.nextOccurrence(after: january, calendar: calendar)!.dueAt
        monthly.dueAt = february
        monthly.recurrenceAnchorDay = 31
        let march = monthly.nextOccurrence(after: february, calendar: calendar)!.dueAt
        precondition(calendar.component(.day, from: february) == 28 && calendar.component(.day, from: march) == 31)
        let urgent = item(9, 15, priority: .urgent)
        let today = item(8, 15, deadline: "2026-01-05")
        let tomorrow = item(7, 15, deadline: "2026-01-06")
        let dated = item(6, 15, -90)
        let earlier = item(5, 15, -100)
        let ordered = slots([item(2, 15), tomorrow, dated, today, earlier, item(1, 15), urgent])
        precondition(ordered.map(\.task.title) == ["9", "8", "7", "5", "6", "1", "2"])
        precondition(ordered.map(\.start) == [at(540), at(555), at(570), at(585), at(600), at(615), nil])
        let early = item(3, 20, 540)
        let move = item(4, 15, 585, priority: .important)
        let booked = slots([early, move, item(5, 15, 720)])
        precondition(booked[0].start == at(570) && booked[1].start == at(540) && !booked[1].moves)
        precondition(booked[2].start == at(585), "A successful move frees its original slot")
        let held = slots([item(6, 91, 555, priority: .urgent), item(7, 20)])
        precondition(held.allSatisfy { $0.start == nil }, "An unplaced task keeps its original booking")
        var done = item(11, 90, 540)
        done.completedAt = at(545)
        var trash = item(12, 90, 540)
        trash.deletedAt = at(545)
        let overnight = item(10, 614, -60)
        let gap = slots([done, trash, urgent], blockers: [overnight], now: at(540).addingTimeInterval(1))
        precondition(gap.count == 1 && gap[0].start == at(555))
        precondition(slots([urgent], now: at(615)).first?.start == at(615))
        precondition(slots([urgent], now: at(615).addingTimeInterval(1)).first?.start == nil)
        precondition(slots([urgent], end: 557).first?.start == nil)
        precondition(slots([urgent], end: 1_440, now: at(1_425)).first?.start == at(1_425))
        let la = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        let spring = ISO8601DateFormatter().date(from: "2026-03-08T08:00:00Z")!
        let skipped = SmartSchedule.preview(tasks: [urgent], ids: [urgent.id], day: spring, startMinute: 120,
                                            endMinute: 195, now: spring, calendar: la)
        precondition(skipped.first?.start == spring.addingTimeInterval(7_200))
    }

    @MainActor
    private static func checkSmartScheduleTransactions() throws {
        let root = temporaryRoot("TaskDeckSmartSchedule")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(.gmt)
        let day = ISO8601DateFormatter().date(from: "2026-01-05T00:00:00Z")!
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let db = try TaskDatabase(url: url)
        let first = store.add(direction: "Test", title: "Repeat", estimatedMinutes: 25, priority: .urgent,
                              dueAt: at(-90), reminderEnabled: true, recurrence: .weekly,
                              deadlineDay: "2026-01-04", recurrenceInterval: 3, recurrenceFromCompletion: true,
                              reminderAt: at(-95))!
        let inbox = store.add(direction: "", title: "Inbox", estimatedMinutes: 15, dueAt: nil, reminderEnabled: false)!
        let other = store.add(direction: "", title: "Planned reminder", estimatedMinutes: 10,
                              dueAt: at(-40), reminderEnabled: true)!
        let ids: Set<UUID> = [first.id, inbox.id, other.id]
        func review() throws -> SmartSchedulePreview {
            try store.previewSchedule(ids: ids, day: day, startMinute: 540, endMinute: 600, budgetMinutes: 30, now: day)
        }
        let stale = try review()
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        precondition(focus.beginOrToggle(inbox, now: day))
        do {
            try store.applySchedule(stale, now: day)
            preconditionFailure("A new timer must invalidate the preview")
        } catch SmartScheduleError.stale {}
        focus.pause(now: at(5))
        do {
            _ = try review()
            preconditionFailure("A paused task must be excluded")
        } catch SmartScheduleError.invalidSelection {}
        _ = focus.finish(now: at(5))
        let firstReview = try review()
        let second = TaskStore(databaseURL: url, calendar: calendar)
        let blocker = second.add(direction: "", title: "Blocker", estimatedMinutes: 15,
                                 dueAt: at(540), reminderEnabled: false)!
        do {
            try store.applySchedule(firstReview, now: day)
            preconditionFailure("A second window changed the schedule")
        } catch SmartScheduleError.stale {}
        second.delete(blocker)
        let reviewed = try review()
        precondition(reviewed.moves.count == 3 && reviewed.budget.plannedMinutes == 50 && reviewed.budget.excessMinutes == 20)
        do {
            try store.applySchedule(reviewed, now: at(541))
            preconditionFailure("Do not apply elapsed slots")
        } catch SmartScheduleError.stale {}
        let original = try db.loadScheduleState()
        // Fail a later update after the first statement has run.
        try executeRawSQLite(at: url, sql: """
            CREATE TRIGGER stop_batch BEFORE UPDATE OF due_at ON tasks WHEN OLD.id = '\(other.id.uuidString)'
            BEGIN SELECT RAISE(ABORT, 'Synthetic rollback'); END;
            """)
        do {
            try store.applySchedule(reviewed, now: day)
            preconditionFailure("The partial batch must roll back")
        } catch is TaskDatabaseError {}
        try executeRawSQLite(at: url, sql: "DROP TRIGGER stop_batch;")
        let rollback = try db.loadScheduleState()
        precondition(rollback == original && !store.canUndoSchedule)
        let count = try store.listBackups().count
        try store.applySchedule(reviewed, now: day)
        let after = try store.listBackups().count
        precondition(after == count + 1 && store.canUndoSchedule)
        let moved = store.tasks.first { $0.id == first.id }!
        precondition(moved.dueAt == at(540) && moved.effectiveReminderAt == at(-95))
        precondition(moved.recurrence == .weekly && moved.recurrenceInterval == 3 && moved.recurrenceFromCompletion)
        precondition(moved.deadlineDay == first.deadlineDay && moved.originalEstimatedMinutes == first.originalEstimatedMinutes)
        precondition(store.tasks.first { $0.id == other.id }?.effectiveReminderAt == at(570))
        precondition(store.tasks.first { $0.id == inbox.id }?.dueAt == at(585))
        let obstacle = second.add(direction: "", title: "New overlap", estimatedMinutes: 5,
                                  dueAt: at(-75), reminderEnabled: false)!
        do {
            try store.undoSchedule()
            preconditionFailure("An undo must not introduce a new conflict")
        } catch SmartScheduleError.cannotUndo {}
        second.delete(obstacle)
        try store.undoSchedule()
        precondition(!store.canUndoSchedule && store.tasks.first { $0.id == inbox.id }?.dueAt == nil)
        precondition(store.tasks.first { $0.id == other.id }?.effectiveReminderAt == at(-40))
        precondition(store.tasks.first { $0.id == first.id }?.dueAt == at(-90))
        try store.applySchedule(review(), now: day)
        var changed = store.tasks.first { $0.id == inbox.id }!
        changed.notes = "New note"
        precondition(second.update(changed) != nil)
        do {
            try store.undoSchedule()
            preconditionFailure("Do not undo an edited task")
        } catch SmartScheduleError.cannotUndo {}
        let replacement = try db.loadTasks()
        try db.replaceAll(tasks: replacement, sessions: focus.sessions, active: nil)
        do {
            try store.undoSchedule()
            preconditionFailure("Do not undo across a workspace replacement")
        } catch SmartScheduleError.cannotUndo {}
        precondition(!store.canUndoSchedule)
    }

    private static func checkDailyReview() throws {
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        let day = ISO8601DateFormatter().date(from: "2026-03-08T08:00:00Z")!
        let next = calendar.date(byAdding: .day, value: 1, to: day)!
        precondition(next.timeIntervalSince(day) == 23 * 3_600)
        let now = day.addingTimeInterval(42_000)
        let yesterday = day.addingTimeInterval(-90)
        let today = DayStamp.string(day, calendar: calendar)
        let early = TaskItem(direction: "", title: "Previous week", estimatedMinutes: 40,
                             dueAt: day.addingTimeInterval(-259_200))
        let late = TaskItem(direction: "", title: "Yesterday", estimatedMinutes: 15, dueAt: yesterday,
                            deadlineDay: today)
        let open = TaskItem(direction: "", title: "Open", estimatedMinutes: 45,
                            originalEstimatedMinutes: 20, dueAt: now)
        let live = TaskItem(direction: "", title: "Timer", estimatedMinutes: 15, dueAt: day)
        let inbox = TaskItem(direction: "", title: "Inbox", estimatedMinutes: 10, deadlineDay: today)
        let future = TaskItem(direction: "", title: "Next day", estimatedMinutes: 30, dueAt: next)
        let done = TaskItem(direction: "", title: "Prior plan", estimatedMinutes: 12,
                            originalEstimatedMinutes: 5, dueAt: yesterday, completedAt: day)
        let point = TaskItem(direction: "", title: "Recorded zero", estimatedMinutes: 5,
                             dueAt: now, completedAt: now)
        let untracked = TaskItem(direction: "", title: "Untracked", estimatedMinutes: 25, completedAt: now)
        let removed = TaskItem(direction: "", title: "Trash", estimatedMinutes: 10, dueAt: day,
                               completedAt: now, deletedAt: now)
        let tomorrow = TaskItem(direction: "", title: "Later", estimatedMinutes: 10, completedAt: next)
        let tasks = [early, late, open, live, inbox, future, done, point, untracked, removed, tomorrow]
        let missing = UUID()
        let sessions = [
            FocusSession(taskID: done.id, taskTitle: done.title, direction: "", startedAt: yesterday,
                         endedAt: day.addingTimeInterval(30), durationSeconds: 120),
            FocusSession(taskID: point.id, taskTitle: point.title, direction: "",
                         startedAt: now, endedAt: now, durationSeconds: 0),
            FocusSession(taskID: missing, taskTitle: "Historical title", direction: "",
                         startedAt: day, endedAt: day.addingTimeInterval(40), durationSeconds: 40),
            FocusSession(taskID: live.id, taskTitle: live.title, direction: "",
                         startedAt: day, endedAt: day.addingTimeInterval(100), durationSeconds: 100),
            FocusSession(taskID: open.id, taskTitle: open.title, direction: "",
                         startedAt: next, endedAt: next.addingTimeInterval(12), durationSeconds: 12)
        ]
        var timer = ActiveFocus(taskID: live.id, taskTitle: live.title, direction: "", initiatedAt: day,
                                estimatedMinutes: 15, runningSince: now.addingTimeInterval(-30), accumulatedSeconds: 100)
        let review = DailyReview(tasks: tasks, sessions: sessions, active: timer, now: now, calendar: calendar,
                                 topIDs: [open.id, done.id, removed.id], budgetMinutes: 60)
        precondition(Set(review.carryover.map(\.id)) == [early.id, late.id])
        precondition(Set(review.dueToday.map(\.id)) == [inbox.id, late.id])
        precondition(review.plan.tasks.count == 3 && review.plan.plannedMinutes == 65 && review.plan.excessMinutes == 5)
        precondition(review.tomorrowIDs == [early.id, late.id, open.id])
        precondition(review.top.map(\.id) == [open.id, done.id] && review.topCompleted == 1)
        precondition(Set(review.completed.map(\.id)) == [done.id, point.id, untracked.id])
        precondition(review.completedRows.first { $0.id == done.id }?.seconds == 30)
        precondition(review.completedRows.first { $0.id == done.id }?.estimatedMinutes == 12)
        precondition(review.completedRows.first { $0.id == point.id }?.seconds == 0)
        precondition(review.completedRows.first { $0.id == untracked.id }?.seconds == nil)
        precondition(review.focusSeconds == 200 && review.otherFocus.count == 2)
        precondition(review.otherFocus.first?.id == live.id && review.otherFocus.first?.seconds == 130)
        precondition(review.otherFocus.last?.title == "Historical title" && review.otherFocus.last?.estimatedMinutes == nil)
        timer.runningSince = nil
        let paused = DailyReview(tasks: tasks, sessions: sessions, active: timer, now: now, calendar: calendar)
        precondition(paused.tomorrowIDs == review.tomorrowIDs && paused.focusSeconds == 170)

        let suite = "TaskDeckDailyReviewCheck-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let root = temporaryRoot("TaskDeckDailyReview")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try TaskDatabase(url: root.appendingPathComponent("taskdeck.sqlite3"))
        try db.replaceTasks(tasks)
        let original = try db.loadScheduleState()
        var picks = DailyTopPicks(day: today, workspace: original.workspace, tasks: tasks, defaults: defaults)
        precondition(!picks.toggle(done, defaults: defaults) && !picks.toggle(removed, defaults: defaults))
        precondition(picks.toggle(open, defaults: defaults) && picks.toggle(late, defaults: defaults))
        precondition(picks.toggle(inbox, defaults: defaults) && !picks.toggle(early, defaults: defaults))
        let after = try db.loadScheduleState()
        precondition(after == original)
        var finished = open
        finished.completedAt = now
        let reloaded = [finished, late, inbox]
        var saved = DailyTopPicks(day: today, workspace: original.workspace, tasks: reloaded, defaults: defaults)
        precondition(saved.ids == [open.id, late.id, inbox.id])
        precondition(saved.toggle(finished, defaults: defaults) && !saved.toggle(finished, defaults: defaults))
        let nextDay = DailyTopPicks(day: DayStamp.string(next, calendar: calendar), workspace: original.workspace,
                                   tasks: tasks, defaults: defaults)
        precondition(nextDay.ids.isEmpty)
        precondition(!saved.toggleCarry(early, defaults: defaults, calendar: calendar))
        precondition(saved.toggleCarry(late, defaults: defaults, calendar: calendar))
        precondition(saved.toggleCarry(inbox, defaults: defaults, calendar: calendar))
        precondition(saved.toggleCarry(late, defaults: defaults, calendar: calendar))
        let carried = DailyTopPicks(day: DayStamp.string(next, calendar: calendar), workspace: original.workspace,
                                    tasks: tasks, defaults: defaults, calendar: calendar)
        precondition(carried.ids == [inbox.id] && carried.tomorrow == nil)
        let widget = LocalWidgetSnapshot(tasks: tasks, language: .english, now: now, calendar: calendar,
                                         workspace: original.workspace, defaults: defaults)
        precondition(widget.day(at: day, calendar: calendar)?.rows.map(\.id) == [late.id, inbox.id])
        precondition(widget.day(at: next, calendar: calendar)?.isTop == true)
        precondition(widget.day(at: next, calendar: calendar)?.rows.map(\.id) == [inbox.id])
        let afterCarry = try db.loadScheduleState()
        precondition(original == afterCarry)
        let pausedTasks = TaskDatabase.ScheduleState(tasks: tasks, sessions: original.sessions, active: timer, workspace: original.workspace)
        var locked = open
        locked.scheduleLocked = true
        let lockedState = TaskDatabase.ScheduleState(tasks: [locked], sessions: [], active: nil, workspace: original.workspace)
        precondition((try? BatchEdit(state: lockedState, ids: [locked.id], action: .reschedule(next), calendar: calendar)) == nil)
        for excluded in [live.id, done.id, removed.id, UUID()] {
            precondition((try? BatchEdit(state: pausedTasks, ids: [inbox.id, excluded],
                                         action: .priority(.urgent), calendar: calendar)) == nil)
        }
        let ids: Set<UUID> = [inbox.id, open.id]
        let batch = try BatchEdit(state: original, ids: ids, action: .reschedule(next), calendar: calendar)
        precondition(batch.changed.count == 2 && batch.afterDeadline == [inbox.id])
        precondition(batch.changed.first { $0.id == inbox.id }?.dueAt == next.addingTimeInterval(9 * 3_600))
        let priority = try BatchEdit(state: original, ids: ids, action: .priority(.urgent), calendar: calendar)
        let applied = try db.applyBatch(expected: original, replacements: priority.changed)
        precondition(applied.filter { ids.contains($0.id) }.allSatisfy { $0.priority == .urgent })
        precondition((try? db.applyBatch(expected: original, replacements: batch.changed)) == nil)
        let latest = try db.loadScheduleState()
        precondition(latest.tasks == applied)
        let direction = try BatchEdit(state: latest, ids: ids, action: .direction(" Work "), calendar: calendar)
        let moved = try db.applyBatch(expected: latest, replacements: direction.changed)
        precondition(moved.filter { ids.contains($0.id) }.allSatisfy { $0.direction == "Work" && $0.priority == .urgent })

        let imported = try db.previewImport(encodeLegacyTasks(tasks))
        try db.applyImport(imported)
        let replaced = try db.loadScheduleState()
        precondition(DailyTopPicks(day: today, workspace: replaced.workspace, tasks: tasks, defaults: defaults).ids.isEmpty)
        let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("-legacy-json-import-") }!
        try db.restoreBackup(at: backup.url)
        let restored = try db.loadScheduleState()
        precondition(restored.workspace != replaced.workspace)
        precondition(DailyTopPicks(day: today, workspace: restored.workspace, tasks: tasks, defaults: defaults).ids.isEmpty)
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
        let meeting = parse("明天下午三点开项目会议 1小时 提前15分钟提醒")
        precondition(meeting.title == "开项目会议" && meeting.estimatedMinutes == 60)
        precondition(meeting.dueAt == date(2026, 3, 8, 15) && meeting.reminderAt == date(2026, 3, 8, 14, 45))
        let report = parse("每周五下午四点写周报 30分钟")
        precondition(report.title == "写周报" && report.recurrence == .weekly && report.estimatedMinutes == 30)
        precondition(report.dueAt == date(2026, 3, 13, 16))
        let milestone = parse("下周三之前完成论文初稿 6小时 高优先级")
        precondition(milestone.deadlineDay == "2026-03-11" && milestone.dueAt == nil && milestone.isInbox)
        precondition(milestone.title == "完成论文初稿" && milestone.estimatedMinutes == 360 && milestone.priority == .important)
        precondition(parse("By next Wednesday finish paper 6 hours high priority").deadlineDay == milestone.deadlineDay)
        precondition(parse("Every Friday at 4pm write report 30 minutes").dueAt == report.dueAt)
        precondition(parse("Tomorrow 3pm review 1 hour remind me 15 min before").reminderAt == meeting.reminderAt)
        precondition(parse("每个工作日上午九点半整理邮件").dueAt == date(2026, 3, 9, 9, 30))
        for phrase in ["明天下午三点或四点开会", "Tomorrow 3pm or 5pm review", "明天凌晨两点半开会", "明天下午十三点开会", "明天 @today 开会", "明天10点写作 1小时 30m",
                       "明天 开会 1小时 30分钟", "每周五下午四点 30分钟", "Review 2 hours 30m", "Today tomorrow call",
                       "Call tomorrow at 2:30am", "Every Friday and Monday plan", "Write high priority !1"] {
            precondition(parse(phrase) == QuickEntry(title: phrase), "Ambiguous entry changed: " + phrase)
        }
        let wait = parse("明天下午三点后才能开始 写稿 #工作 30m !2")
        precondition(wait.title == "写稿" && wait.dueAt == nil && wait.isInbox && wait.priority == .important)
        precondition(wait.availableAt == date(2026, 3, 8, 15) && wait.direction == "工作")
        let englishWait = parse("Draft available tomorrow at 3pm")
        precondition(englishWait.title == "Draft" && englishWait.availableAt == wait.availableAt && englishWait.dueAt == nil)
        let plan = wait.correctingTime(.plan)
        precondition(plan.dueAt == wait.availableAt && plan.availableAt == nil && !plan.isInbox)
        let cleared = plan.correctingTime(.clear)
        precondition(!cleared.hasTime && cleared.isInbox && cleared.estimatedMinutes == 30 && cleared.direction == "工作")
        let noAlert = meeting.correctingTime(.noReminder)
        precondition(noAlert.dueAt == meeting.dueAt && noAlert.reminderAt == nil)
        for phrase in ["明天下午三点前交稿", "明天后天开会", "Draft available tomorrow at 2:30am",
                       "Draft available tomorrow @today", "Every Friday after 5pm review", "Tomorrow after 4pm call"] {
            precondition(parse(phrase) == QuickEntry(title: phrase))
        }
        let reusable = QuickEntry.templates(["  ", "明天开会", " 明天开会 ", String(repeating: "a", count: 1025)])
        precondition(reusable == ["明天开会"])
        precondition(QuickEntry.templates((0..<30).map(String.init)).count == 20)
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

    private static func checkProjectLoad() {
        let local = DayStamp.gregorian(.gmt)
        let day = local.startOfDay(for: DayStamp.date("2027-03-05", calendar: local)!)
        func at(_ h: Int, _ m: Int = 0) -> Date { day.addingTimeInterval(Double(h * 60 + m) * 60) }
        var items = ["A", "B"].map { name -> TaskItem in
            var task = TaskItem(direction: "", title: name, estimatedMinutes: 90, createdAt: day)
            task.project = DeliveryProject(id: UUID(), name: name, deadlineAt: at(11), requires: [])
            return task
        }
        let ids = Set(items.compactMap { $0.project?.id })
        var rules = ScheduleOptions()
        rules.split = true
        func check(_ busy: [DateInterval] = []) -> [ProjectLoad] {
            ProjectLoad.compare(tasks: items, sessions: [], active: nil, ids: ids, now: at(8), startMinute: 540,
                                endMinute: 720, busy: busy, calendar: local, rules: rules, focusUntil: nil)
        }
        let trio: [TaskItem] = ["A","B","C"].enumerated().map { i, name in
            var t = TaskItem(direction: "", title: name, estimatedMinutes: i == 0 ? 30 : 60, createdAt: day)
            t.availableAt = at(9, i == 0 ? 30 : 0)
            t.project = DeliveryProject(id: UUID(), name: name, deadlineAt: at(10, 30 + i * 30), requires: [])
            return t
        }
        func orders(_ first: UUID? = nil) -> [ProjectLoad] {
            var single = ScheduleOptions()
            single.split = false
            return ProjectLoad.compare(tasks: trio, sessions: [], active: nil, ids: Set(trio.compactMap { $0.project?.id }),
                now: at(8), startMinute: 540, endMinute: 780, busy: [], calendar: local, rules: single,
                focusUntil: nil, first: first)
        }
        let all = orders()
        precondition(all.first?.shortage == 30 && all.last?.shortage == 0 && all.last?.attempts == 6)
        precondition(all.last?.rows.map { $0.project.name } == ["B","A","C"])
        precondition(orders(trio[2].project?.id).last?.rows.first?.project.name == "C")
        let plans = check()
        precondition(plans.count == 2 && plans[0].rows.first?.id != plans[1].rows.first?.id)
        precondition(plans.allSatisfy { $0.shortage == 60 && $0.rows.map(\.finish) == [at(10,30),at(12)] })
        items[0].dueAt = at(9)
        items[1].dueAt = at(9)
        precondition(check().first?.shortage == 60)
        items[0].scheduleLocked = true
        precondition(check().allSatisfy { option in
            option.rows.first { $0.id == items[0].project?.id }?.finish == at(10,30)
        })
        items[0].scheduleLocked = false
        items.append(TaskItem(direction: "", title: "External", estimatedMinutes: 15, dueAt: at(9), createdAt: day))
        precondition(check().first?.shortage == 75)
        items.removeLast()
        rules.workHours.buffer = 15
        precondition(check([DateInterval(start: at(9), end: at(9,15))]).first?.shortage == 90)
        rules.workHours.days[4] = "-"
        precondition(check().first?.shortage == 180)
        items[0].project?.requires = [UUID()]
        precondition(check().allSatisfy { $0.shortage == nil && $0.reason == "blocked" && $0.rows.isEmpty })

        // Preserve a started project's independent sibling from the first trial.
        items[0].project?.requires = []
        items[0].dueAt = nil
        items[1].project?.deadlineAt = at(12)
        items[1].estimatedMinutes = 60
        items[1].dueAt = at(7)
        items[1].plannedBlocks = [ScheduledPart(startAt: at(7), minutes: 30), ScheduledPart(startAt: at(9), minutes: 30)]
        var sibling = TaskItem(direction: "", title: "Independent", estimatedMinutes: 30, dueAt: at(10), createdAt: day)
        sibling.project = items[1].project
        var next = TaskItem(direction: "", title: "Successor", estimatedMinutes: 15, dueAt: at(9,30), createdAt: day)
        next.project = items[1].project
        next.project?.requires = [items[1].id]
        items += [sibling, next]
        let session = FocusSession(taskID: items[1].id, taskTitle: "", direction: "",
                                   startedAt: at(7), endedAt: at(7,30), durationSeconds: 1800)
        let repairs = ProjectLoad.compare(tasks: items, sessions: [session], active: nil, ids: ids,
                                          now: at(8), startMinute: 540, endMinute: 720, busy: [],
                                          calendar: local, rules: ScheduleOptions(split: true), focusUntil: nil)
        precondition(repairs.count == 2 && repairs[0].shortage == 0 && repairs[1].shortage == 45)
        precondition(repairs[0].rows.map(\.finish) == [at(11),at(11,45)])
        precondition(repairs[1].rows.map(\.finish) == [at(10,30),at(11,45)])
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
    private static func checkProjectReadiness() throws {
        let now = ISO8601DateFormatter().date(from: "2027-03-01T08:00:00Z")!
        let local = DayStamp.gregorian(.gmt)
        var first = TaskItem(direction: "", title: "Draft", estimatedMinutes: 30, dueAt: now)
        var last = TaskItem(direction: "", title: "Proofread", estimatedMinutes: 15, priority: .urgent,
                            dueAt: now.addingTimeInterval(1800), reminderEnabled: true)
        let project = UUID()
        let deadline = now.addingTimeInterval(7200)
        first.project = DeliveryProject(id: project, name: "Brief", deadlineAt: deadline, requires: [])
        last.project = DeliveryProject(id: project, name: "Brief", deadlineAt: deadline, requires: [first.id])
        let both = [first, last]
        precondition(TaskItem.nextProjectStep(in: both, now: now)?.id == first.id)
        precondition(!last.readyForFocus(in: [last], at: now))
        let suggestions = SlotSuggestion.matches(tasks: both, sessions: [], activeID: nil, minutes: 30, now: now, calendar: local)
        precondition(suggestions.map(\.task.id) == [first.id])
        let snapshot = LocalWidgetSnapshot(tasks: both, language: .english, now: now, calendar: local)
        let day = snapshot.day(at: now, calendar: local)!
        precondition(day.totalCount == 2 && day.completedCount == 0 && day.blockedCount == 1)
        precondition(day.rows.map(\.id) == [first.id])
        let text = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        precondition(!text.contains("Brief") && !text.contains("Proofread"))
        first.completedAt = now
        let released = [first,last]
        let filtered = SlotSuggestion.matches(tasks: [last], sessions: [], activeID: nil, minutes: 30, now: now,
                                              calendar: local, workspace: released)
        precondition(filtered.map(\.task.id) == [last.id])
        precondition(TaskItem.nextProjectStep(in: released, now: now)?.id == last.id)
        let allowed = NotificationManager.reminderChanges(tasks: released, pending: [], language: .english, now: now)
        precondition(allowed.schedule.map(\.identifier) == [last.id.uuidString])
        let locked = NotificationManager.reminderChanges(tasks: both,
            pending: allowed.schedule.map(NotificationManager.PendingReminder.init), language: .english, now: now)
        precondition(locked.cancel == [last.id.uuidString] && locked.schedule.isEmpty)
        let ready = LocalWidgetSnapshot(tasks: released, language: .english, now: now, calendar: local).day(at: now, calendar: local)!
        precondition(ready.completedCount == 1 && ready.rows.map(\.id) == [last.id])
        first.deletedAt = now
        precondition(!last.readyForFocus(in: [first,last], at: now))
        last.availableAt = deadline
        precondition(!last.readyForFocus(in: released, at: now))
    }

    private static func checkLocalWidgetSnapshot() throws {
        let root = temporaryRoot("TaskDeckWidgetSnapshot")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("widget", isDirectory: true)
        let url = folder.appendingPathComponent("plan.json")
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
        for (start, midnight) in [
            (date("2026-03-08T08:00:00Z"), date("2026-03-09T07:00:00Z")),
            (date("2026-11-01T07:00:00Z"), date("2026-11-02T08:00:00Z"))
        ] {
            let last = midnight.addingTimeInterval(-1)
            let later = midnight.addingTimeInterval(86_400)
            var pending: [TaskItem] = []
            for index in 1...7 {
                let title = index == 6 ? "Private overflow" : "Plan \(index)"
                let priority: TaskPriority = index == 7 ? .urgent : .normal
                let dueAt = start.addingTimeInterval(TimeInterval(index))
                pending.append(TaskItem(
                    direction: "Work", title: title, notes: "Private notes",
                    estimatedMinutes: 10 + index, originalEstimatedMinutes: 5,
                    priority: priority, dueAt: dueAt, subtasks: [Subtask(title: "Private step")]
                ))
            }
            let tomorrow = TaskItem(direction: "Work", title: "Next day", estimatedMinutes: 20, dueAt: midnight)
            let tasks = pending + [
                tomorrow,
                TaskItem(direction: "", title: "Private completed", estimatedMinutes: 5, dueAt: start, completedAt: start),
                TaskItem(direction: "", title: "Private deleted", estimatedMinutes: 5, dueAt: start, deletedAt: start),
                TaskItem(direction: "", title: "Private inbox", estimatedMinutes: 5),
                TaskItem(direction: "", title: "Private future", estimatedMinutes: 5, dueAt: later)
            ]
            // Adding 24 hours to these instants would skip or repeat a local date.
            let now = midnight.timeIntervalSince(start) < 86_400 ? last : start
            let snapshot = LocalWidgetSnapshot(tasks: tasks, language: .english, now: now, calendar: calendar)
            try snapshot.write(to: url)
            let saved = try LocalWidgetSnapshot.read(from: url)
            let data = try Data(contentsOf: url)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            precondition(attributes[.posixPermissions] as? Int == 0o600)
            precondition(data.range(of: Data("Private".utf8)) == nil)
            precondition(saved.languageCode == AppLanguage.english.rawValue)
            let today = saved.day(at: last, calendar: calendar)!
            precondition(today.totalCount == 8 && today.completedCount == 1)
            precondition(today.rows.map(\.id) == [6, 0, 1, 2, 3, 4].map { pending[$0].id })
            let first = today.rows[0]
            precondition(first.title == "Plan 7" && first.direction == "Work" && first.estimatedMinutes == 17)
            let next = saved.day(at: midnight, calendar: calendar)!
            precondition(next.totalCount == 1 && next.completedCount == 0 && next.rows.map(\.id) == [tomorrow.id])
            precondition(saved.day(at: start.addingTimeInterval(-1), calendar: calendar) == nil)
            precondition(saved.day(at: later, calendar: calendar) == nil)

            try LocalWidgetSnapshot(tasks: [], language: .simplifiedChinese, now: midnight, calendar: calendar).write(to: url)
            let cleared = try LocalWidgetSnapshot.read(from: url)
            precondition(cleared.languageCode == AppLanguage.simplifiedChinese.rawValue)
            precondition(cleared.day(at: last, calendar: calendar) == nil)
            precondition(cleared.day(at: midnight, calendar: calendar)?.totalCount == 0)
            let replacement = try Data(contentsOf: url)
            precondition(replacement.range(of: Data("Next day".utf8)) == nil)
        }
        // A midnight jump starts this day at 01:00, but the next day starts at 00:00.
        let brazil = DayStamp.gregorian(TimeZone(identifier: "America/Sao_Paulo")!)
        let jump = date("2018-11-04T03:00:00Z")
        let next = date("2018-11-05T02:00:00Z")
        let snapshot = LocalWidgetSnapshot(tasks: [], language: .english, now: jump, calendar: brazil)
        precondition(snapshot.day(at: next, calendar: brazil)?.start == next)
        try Data("{}".utf8).write(to: url)
        precondition((try? LocalWidgetSnapshot.read(from: url)) == nil)
        try FileManager.default.removeItem(at: url)
        precondition((try? LocalWidgetSnapshot.read(from: url)) == nil)
        precondition(!FileManager.default.fileExists(atPath: url.path))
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
        let deferred = store.reschedule(added, to: TaskSchedule.tomorrowMorning(after: now, calendar: calendar))!
        let reopened = TaskStore(databaseURL: url, calendar: calendar)
        precondition(reopened.dailyPlan(on: now).progress == 1)
        precondition(reopened.tasks(for: .inbox, reference: now).count == 7)
        precondition(reopened.tasks(for: .tomorrow, reference: now).map(\.id) == [added.id])
        precondition(reopened.dailyPlan(on: tomorrow).plannedMinutes == 90)
        precondition(reopened.reschedule(added, to: nil) == nil)
        precondition(reopened.tasks(for: .tomorrow, reference: now).map(\.id) == [deferred.id])
        guard let returned = reopened.reschedule(deferred, to: nil) else { preconditionFailure("Current plan rejected") }
        precondition(returned.dueAt == nil)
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
        precondition(schemaVersion == 12)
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
        guard let backup = try store.listBackups().first(where: { $0.url.lastPathComponent.contains("before-schema-v12") }) else {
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

    private static func checkScheduleMigration() throws {
        let root = temporaryRoot("TaskDeckScheduleMigration")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let date = Date(timeIntervalSince1970: 1_788_500_000)
        let task = TaskItem(direction: "", title: "Before upgrade", estimatedMinutes: 42,
                            dueAt: date, recurrence: .weekly, createdAt: date)
        try TaskDatabase(url: url).replaceTasks([task])
        try executeRawSQLite(at: url, sql: """
            ALTER TABLE tasks DROP COLUMN deadline_day;
            ALTER TABLE tasks DROP COLUMN recurrence_interval;
            ALTER TABLE tasks DROP COLUMN recurrence_from_completion;
            ALTER TABLE tasks DROP COLUMN reminder_at;
            UPDATE tasks SET original_estimated_minutes = NULL;
            PRAGMA user_version = 4;
            CREATE TRIGGER block_upgrade BEFORE UPDATE ON tasks
            BEGIN SELECT RAISE(ABORT, 'Interrupted upgrade'); END;
            """)
        let original = try Data(contentsOf: url)
        let legacy = try TaskDatabase(url: url, readOnly: true).loadTasks()
        let afterRead = try Data(contentsOf: url)
        precondition(legacy == [task] && afterRead == original)
        do {
            _ = try TaskDatabase(url: url)
            preconditionFailure("Interrupted upgrade committed")
        } catch let error as TaskDatabaseError {
            precondition(error.message.contains("Interrupted upgrade"))
        }
        let oldVersion = try scalarRawSQLite(at: url, sql: "PRAGMA user_version")
        let columns = try scalarRawSQLite(at: url, sql: """
            SELECT COUNT(*) FROM pragma_table_info('tasks')
            WHERE name IN ('deadline_day','recurrence_interval','recurrence_from_completion','reminder_at')
            """)
        precondition(oldVersion == 4 && columns == 0)
        try executeRawSQLite(at: url, sql: "DROP TRIGGER block_upgrade")
        let cleanLegacyBytes = try Data(contentsOf: url)
        let database = try TaskDatabase(url: url)
        let upgraded = try database.loadTasks()
        let version = try scalarRawSQLite(at: url, sql: "PRAGMA user_version")
        precondition(upgraded == [task] && version == 12)
        let backup = try database.listBackups().first { $0.url.lastPathComponent.contains("before-schema-v12") }!
        let backupVersion = try scalarRawSQLite(at: backup.url, sql: "PRAGMA user_version")
        precondition(backupVersion == 4)
        var edited = task
        edited.deadlineDay = "2028-02-29"
        edited.recurrenceInterval = 99
        edited.recurrenceFromCompletion = true
        try database.replaceTasks([edited])
        let reopened = try TaskDatabase(url: url).loadTasks()
        precondition(reopened == [edited])
        let json = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: reopened, focusSessions: [], activeFocus: nil))
        guard case .archive(let archive) = try TaskDeckArchiveCodec.decode(json) else {
            preconditionFailure("Expected a full archive after migrating")
        }
        precondition(archive.tasks == [edited] && archive.schemaVersion == 5)
        let before = try Data(contentsOf: url)
        for (index, field) in [
            "deadline_day = '2026-02-29'", "deadline_day = '2026-01-01' || char(0) || 'x'",
            "recurrence_interval = 0", "recurrence_interval = 100", "recurrence_interval = 1.5",
            "recurrence_from_completion = 2", "reminder_at = 'bad'", "reminder_at = 1e999",
            "reminder_at = 253402300800", "reminder_at = -20000000000"
        ].enumerated() {
            let bad = database.backupDirectory.appendingPathComponent("bad-day-\(index).sqlite3")
            try FileManager.default.copyItem(at: url, to: bad)
            try executeRawSQLite(at: bad, sql: "UPDATE tasks SET \(field)")
            do {
                try database.restoreBackup(at: bad)
                preconditionFailure("Malformed schedule replaced valid data: \(field)")
            } catch let error as TaskDatabaseError {
                precondition(error.operation == "Read task")
            }
            let after = try Data(contentsOf: url)
            precondition(before == after)
        }
        let cleanBackup = database.backupDirectory.appendingPathComponent("legacy-v4.sqlite3")
        try cleanLegacyBytes.write(to: cleanBackup)
        try database.restoreBackup(at: cleanBackup)
        let restored = try database.loadTasks()
        let legacyBytes = try Data(contentsOf: cleanBackup)
        precondition(restored == [task] && legacyBytes == cleanLegacyBytes)
    }

    private static func checkReminderMigration() throws {
        let root = temporaryRoot("TaskDeckReminderMigration")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let date = Date(timeIntervalSince1970: 1_788_000_015)
        let task = TaskItem(direction: "Test", title: "Existing reminder", estimatedMinutes: 10,
                            dueAt: date, reminderEnabled: true, createdAt: date)
        let active = ActiveFocus(taskID: task.id, taskTitle: task.title, direction: task.direction,
                                 initiatedAt: date, estimatedMinutes: 10, runningSince: date, accumulatedSeconds: 0)
        try TaskDatabase(url: url).replaceAll(tasks: [task], sessions: [], active: active)
        try executeRawSQLite(at: url, sql: "ALTER TABLE tasks DROP COLUMN reminder_at; PRAGMA user_version = 5;")
        let before = try Data(contentsOf: url)
        let legacy = try TaskDatabase(url: url, readOnly: true).loadTasks()
        let unchanged = try Data(contentsOf: url)
        precondition(legacy == [task] && legacy[0].effectiveReminderAt == date && before == unchanged)
        let db = try TaskDatabase(url: url)
        let version = try scalarRawSQLite(at: url, sql: "PRAGMA user_version")
        let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("before-schema-v12") }!
        let oldVersion = try scalarRawSQLite(at: backup.url, sql: "PRAGMA user_version")
        let afterUpgrade = try db.loadTasks()
        precondition(version == 12 && oldVersion == 5 && afterUpgrade == [task])
        var custom = task
        custom.reminderAt = date.addingTimeInterval(-123)
        let inbox = TaskItem(direction: "", title: "Inbox", estimatedMinutes: 5, reminderEnabled: true,
                             createdAt: date.addingTimeInterval(1), reminderAt: date)
        try db.replaceTasks([custom, inbox])
        // Older builds write only known columns. The new column must survive their UPDATEs.
        try executeRawSQLite(at: url, sql: "UPDATE tasks SET title = title; PRAGMA user_version = 5;")
        for _ in 0..<2 {
            let loaded = try TaskDatabase(url: url).loadTasks()
            precondition(loaded == [custom, inbox])
        }
        let json = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [custom, inbox],
                                                                  focusSessions: [], activeFocus: active))
        guard case .archive(let archive) = try TaskDeckArchiveCodec.decode(json) else {
            preconditionFailure("Expected reminder archive")
        }
        precondition(archive.schemaVersion == 5 && archive.tasks == [custom, inbox] && archive.activeFocus == active)
        let defaultEncoded = try JSONEncoder().encode(inbox)
        let defaultDecoded = try JSONDecoder().decode(TaskItem.self, from: defaultEncoded)
        precondition(defaultDecoded == inbox)
        let noCustom = Data(#"[{"title":"Off","reminderAt":"2026-11-01T09:30:41Z"},{"title":"None","reminderEnabled":true,"reminderAt":null}]"#.utf8)
        let disabled = try TaskDeckArchiveCodec.decodeLegacyTasks(noCustom)
        precondition(disabled.allSatisfy { !$0.reminderEnabled && $0.reminderAt == nil })
        for field in [
            #"123"#, #"true"#, #""""#, #""2026-02-29T00:00:00Z""#, #""2026-03-07T24:00:00Z""#,
            #""2026-03-07T08:30:00.250Z""#, #""2026-03-07T08:30:00+00:00""#, #""1582-12-31T23:59:59Z""#
        ] {
            let bad = Data("[{\"title\":\"Invalid\",\"reminderEnabled\":false,\"reminderAt\":\(field)}]".utf8)
            do {
                _ = try TaskDeckArchiveCodec.decode(bad)
                preconditionFailure("Invalid reminder was accepted: \(field)")
            } catch is DecodingError {}
        }
        try db.restoreBackup(at: backup.url)
        let restored = try db.loadTasks()
        let runtime = try db.loadActiveFocus()
        let restoredVersion = try scalarRawSQLite(at: url, sql: "PRAGMA user_version")
        precondition(restoredVersion == 12 && restored == [task] && runtime == active)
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
    private static func checkFocusBarPin() {
        let bar = FocusHUDPresentationState(delay: 0.025)
        func waitForIdle() { RunLoop.main.run(until: Date().addingTimeInterval(0.12)) }
        bar.apply(mode: .onHover)
        bar.hoverChanged(true)
        waitForIdle()
        precondition(bar.isExpanded)
        bar.hoverChanged(false)
        waitForIdle()
        precondition(!bar.isExpanded)
        bar.hoverChanged(true)
        bar.hoverChanged(false)
        bar.apply(mode: .always)
        waitForIdle()
        precondition(bar.isExpanded)
        bar.apply(mode: .onHover)
        bar.isInteracting = { true }
        waitForIdle()
        precondition(bar.isExpanded)
        bar.isInteracting = { false }
        waitForIdle()
        precondition(!bar.isExpanded)
        bar.apply(mode: .hidden)
        bar.revealTemporarily()
        precondition(!bar.isExpanded)
    }

    @MainActor
    private static func checkBlockBackup() throws {
        let root = temporaryRoot("TaskDeckBlockBackup")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let suite = "TaskDeckBlockBackup-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let db = try TaskDatabase(url: url)
        let first = ScheduledPart(startAt: Date(timeIntervalSince1970: 1_772_445_600), minutes: 30)
        let last = ScheduledPart(startAt: first.startAt.addingTimeInterval(7200), minutes: 60)
        let draft = TaskItem(direction: "", title: "Draft", estimatedMinutes: 90, dueAt: first.startAt,
                             createdAt: first.startAt, plannedBlocks: [first, last])
        try db.replaceTasks([draft])
        let store = TaskStore(databaseURL: url)
        let focus = FocusStore(databaseURL: url, goalDefaults: defaults)
        let paused = last.startAt.addingTimeInterval(600)
        precondition(focus.startBlock(draft, part: last, now: last.startAt))
        focus.pause(now: paused)
        // The active preferences of an older installation migrate on first open.
        try executeRawSQLite(at: url, sql: "DELETE FROM metadata WHERE key = 'focus_goal_v1'")
        let migrated = FocusStore(databaseURL: url, goalDefaults: defaults)
        precondition(migrated.activeBlock?.number == 2)
        try db.replaceTasks([draft], reason: "block-backup")
        let backup = try store.listBackups().first { $0.url.lastPathComponent.contains("-block-backup-") }!
        precondition(backup.goal?.block?.number == 2 && backup.goal?.seconds == 3600)
        precondition(focus.extendBlock(at: paused, busy: []))
        precondition(!migrated.extendBlock(at: paused, busy: []))
        _ = focus.finish(now: paused)
        let extended = try store.listBackups().first { $0.goal?.seconds == 3900 }
        precondition(extended?.goal?.block?.part == last)
        try store.restoreBackup(backup, focusStore: focus)
        let fresh = FocusStore(databaseURL: url)
        for timer in [focus, fresh] {
            precondition(timer.active?.isPaused == true && timer.activeBlock?.part == last)
            precondition(timer.portableGoalSeconds == 3600 && timer.elapsed(at: paused) == 600)
            precondition(timer.sessions.count == 1 && timer.sessions[0].durationSeconds == 600)
        }
        _ = focus.finish(now: paused)
        // Reject stale preview metadata, degrade changed blocks to seconds and keep old backups readable.
        try executeRawSQLite(at: backup.url, sql: """
            UPDATE metadata SET value = json_set(value, '$.block.number', 1) WHERE key = 'focus_goal_v1'
            """)
        do {
            try store.restoreBackup(backup, focusStore: focus)
            preconditionFailure("Restored a stale block preview")
        } catch TaskDeckImportError.stalePreview {}
        let changed = try store.listBackups().first { $0.url == backup.url }!
        try store.restoreBackup(changed, focusStore: focus)
        precondition(focus.activeBlock == nil && focus.portableGoalSeconds == 3600)
        _ = focus.finish(now: paused)
        try executeRawSQLite(at: backup.url, sql: "DELETE FROM metadata WHERE key = 'focus_goal_v1'")
        let old = try store.listBackups().first { $0.url == backup.url }!
        try store.restoreBackup(old, focusStore: focus)
        precondition(focus.activeBlock == nil && focus.portableGoalSeconds == nil)
        precondition(focus.goalSeconds(for: focus.active!) == 5400 && focus.elapsed(at: paused) == 600)
    }

    @MainActor
    private static func checkRemainingEstimate() throws {
        let root = temporaryRoot("TaskDeckRemaining")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let db = try TaskDatabase(url: url)
        let calendar = DayStamp.gregorian(TimeZone(secondsFromGMT: 0)!)
        let day = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_772_445_600))
        func at(_ minutes: Int) -> Date { day.addingTimeInterval(Double(minutes * 60)) }
        let task = TaskItem(direction: "Work", title: "Overrun", estimatedMinutes: 30, createdAt: day)
        let booked = TaskItem(direction: "", title: "Locked", estimatedMinutes: 30, dueAt: at(840),
                              createdAt: day, scheduleLocked: true)
        try db.replaceTasks([task, booked])
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        let store = TaskStore(databaseURL: url, calendar: calendar)
        precondition(focus.beginOrToggle(task, now: at(360)))
        focus.pause(now: at(370))
        focus.resume(now: at(380))
        _ = focus.finish(note: "Continue", now: at(405), remainingMinutes: 20)
        let state = try db.loadScheduleState()
        let revised = state.tasks.first { $0.id == task.id }!
        precondition(state.active == nil && state.sessions.count == 2 && focus.seconds(for: task.id) == 2100)
        precondition(revised.estimatedMinutes == 55 && revised.originalEstimatedMinutes == 30)
        let plan = try store.previewSchedule(ids: [task.id], day: day, startMinute: 540, endMinute: 720,
                                             budgetMinutes: 90, now: at(480), options: ScheduleOptions(remaining: true))
        precondition(plan.moves.first?.plannedBlocks.map(\.minutes) == [20])
        let stale = try BatchEdit(state: state, ids: [task.id], action: .remaining(30), calendar: calendar)
        precondition(focus.beginOrToggle(revised, now: at(410)))
        _ = focus.finish(now: at(415))
        let choices = SlotSuggestion.matches(tasks: [revised], sessions: focus.sessions, activeID: nil,
                                             minutes: 15, now: at(480))
        precondition(choices.first?.remainingSeconds == 900)
        do {
            try store.applyBatch(stale)
            preconditionFailure("Replaced a more recent time entry")
        } catch {}
        let later = try db.loadScheduleState()
        try store.applyBatch(BatchEdit(state: later, ids: [task.id], action: .remaining(30), calendar: calendar))
        precondition(store.tasks.first { $0.id == task.id }?.estimatedMinutes == 70)
        precondition(focus.beginOrToggle(booked, now: at(840)))
        _ = focus.finish(now: at(841), remainingMinutes: 5)
        let refused = try db.loadScheduleState()
        precondition(refused.active != nil && refused.sessions == later.sessions && refused.tasks.contains(booked))
        _ = focus.finish(now: at(841).addingTimeInterval(1), remainingMinutes: 40)
        let saved = try db.loadScheduleState()
        let locked = saved.tasks.first { $0.id == booked.id }!
        precondition(locked.scheduleLocked && locked.scheduleParts == booked.scheduleParts)
        precondition(locked.estimatedMinutes == 42 && locked.originalEstimatedMinutes == 30)
        precondition(focus.seconds(for: booked.id) == 61)
        let data = try store.previewImport(TaskStore(databaseURL: url).exportArchive(focusStore: focus))
        precondition(data.after.tasks.contains(locked))
    }

    @MainActor
    private static func checkScheduledBlockFocus() throws {
        let root = temporaryRoot("TaskDeckBlockGoal")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let suite = "TaskDeckBlockCheck-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Missing preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }
        let base = Date(timeIntervalSince1970: 1_788_200_000)
        func at(_ seconds: Int) -> Date { base.addingTimeInterval(Double(seconds)) }
        let first = ScheduledPart(startAt: base, minutes: 30)
        let last = ScheduledPart(startAt: at(86400), minutes: 90)
        let draft = TaskItem(direction: "Work", title: "Draft", estimatedMinutes: 120, dueAt: base,
                             createdAt: at(-90), plannedBlocks: [first,last], scheduleLocked: true)
        let note = TaskItem(direction: "", title: "Interruption", estimatedMinutes: 10)
        let db = try TaskDatabase(url: url)
        try db.replaceTasks([draft, note], reason: "block-test")
        func open() -> FocusStore { FocusStore(databaseURL: url, goalDefaults: defaults) }
        let focus = open()
        var stale = draft
        stale.title = "Changed"
        precondition(!focus.startBlock(stale, part: first, now: base))
        precondition(!focus.startBlock(draft, part: ScheduledPart(startAt: base, minutes: 15), now: base))
        precondition(focus.startBlock(draft, part: first, now: base))
        precondition(focus.portableGoalSeconds == 1800 && focus.activeBlock?.number == 1)
        precondition(!focus.startBlock(draft, part: last, now: at(1)))
        focus.pause(now: at(120))
        let restored = open()
        precondition(restored.activeBlock?.count == 2 && restored.active?.isPaused == true)
        precondition(!restored.extendBlock(at: at(180), busy: nil))
        precondition(!restored.extendBlock(at: at(180), busy: [DateInterval(start: at(2000), end: at(3000))]))
        precondition(restored.extendBlock(at: at(180), busy: [DateInterval(start: at(2160), end: at(3000))]))
        precondition(restored.portableGoalSeconds == 2100 && restored.elapsed(at: at(180)) == 120)
        let store = TaskStore(databaseURL: url)
        let ordinary = try store.exportArchive(focusStore: restored)
        let handoff = try store.exportArchive(focusStore: restored, includeCurrentBlock: true)
        let plain = try store.previewImport(ordinary)
        let preview = try store.previewImport(handoff)
        precondition(plain.focusBlock == nil && plain.focusGoalSeconds == 2100)
        precondition(preview.focusBlock?.goalSeconds == 2100 && preview.focusBlock?.minutes == 30)
        precondition(preview.focusBlock?.number == 1 && preview.focusBlock?.count == 2)
        var moved = draft
        moved.plannedBlocks[0] = ScheduledPart(startAt: at(60), minutes: first.minutes)
        moved.dueAt = at(60)
        precondition(restored.transferableBlock(tasks: [moved]) == nil)
        let revised = TaskDeckArchive(tasks: [moved], focusSessions: restored.sessions, activeFocus: restored.active,
                                      focusGoalSeconds: 2100, focusBlock: preview.focusBlock)
        precondition(revised.focusBlock == nil && revised.focusGoalSeconds == 2100)
        let transferURL = root.appendingPathComponent("handoff.sqlite3")
        let target = TaskStore(databaseURL: transferURL)
        let receiver = FocusStore(databaseURL: transferURL)
        try target.importArchive(handoff, focusStore: receiver)
        precondition(receiver.active?.isPaused == true && receiver.activeBlock?.part == first)
        precondition(receiver.portableGoalSeconds == 2100 && receiver.elapsed(at: at(240)) == 120)
        precondition(receiver.extendBlock(at: at(240), busy: []))
        precondition(receiver.portableGoalSeconds == 2400 && receiver.active?.isPaused == true)
        restored.resume(now: at(180))
        precondition(restored.switchTo(note, now: at(360)))
        precondition(restored.portableGoalSeconds == nil && restored.activeBlock == nil)
        _ = restored.finish(now: at(390))
        let next = open()
        precondition(next.remainingBlockSeconds(draft, part: first) == 1800)
        precondition(next.startBlock(draft, part: first, now: at(400)))
        precondition(next.portableGoalSeconds == 1800)
        precondition(next.extendBlock(at: at(2300), busy: [], approved: false))
        precondition(next.portableGoalSeconds == 2200)
        _ = next.finish(now: at(2400))
        precondition(next.seconds(for: draft.id) == 2300)
        let tasks = try db.loadTasks()
        precondition(tasks.contains(draft))
        precondition(next.startBlock(draft, part: last, now: at(86400)))
        precondition(next.portableGoalSeconds == 5400 && next.activeBlock?.number == 2)
        _ = next.finish(now: at(86460))

        // The local booking is just as binding as a calendar event. A temporary
        // reservation affects the solver without changing either original task.
        let zone = DayStamp.gregorian(.current)
        let nine = zone.startOfDay(for: at(86400 * 3)).addingTimeInterval(9 * 3600)
        func slot(_ minutes: Int) -> Date { nine.addingTimeInterval(Double(minutes * 60)) }
        let work = TaskItem(direction: "", title: "Build", estimatedMinutes: 60, dueAt: nine, createdAt: nine)
        var meeting = TaskItem(direction: "", title: "Sync", estimatedMinutes: 15, dueAt: slot(60), createdAt: nine, scheduleLocked: true)
        let follow = TaskItem(direction: "", title: "Review", estimatedMinutes: 30)
        try db.replaceTasks([work, meeting, follow], reason: "extension-test")
        let timer = open()
        precondition(timer.startBlock(work, part: work.scheduleParts[0], now: nine))
        let review = timer.extensionWarning(at: slot(58), busy: [])
        precondition(review?.source == .task(meeting) && review?.overlapMinutes == 5 && review?.cappedSeconds == nil)
        precondition(!timer.extendBlock(at: slot(58), busy: []))
        precondition(timer.runningGoalEnd == slot(60))
        precondition(timer.extendBlock(at: slot(58), busy: [], approved: true))
        precondition(timer.runningGoalEnd == slot(65))
        func suggestion() -> Date? {
            SmartSchedule.preview(tasks: [work, follow], ids: [follow.id], day: nine, startMinute: 540, endMinute: 720,
                                  now: slot(58), calendar: zone, options: ScheduleOptions(focusUntil: timer.runningGoalEnd)).first?.start
        }
        precondition(suggestion() == slot(75))
        timer.pause(now: slot(58))
        precondition(timer.runningGoalEnd == nil && suggestion() == slot(60))
        timer.resume(now: slot(59))
        precondition(timer.runningGoalEnd == slot(66))
        _ = timer.finish(now: slot(60))
        precondition(timer.runningGoalEnd == nil)
        meeting.dueAt = slot(62)
        try db.replaceTasks([work, meeting, follow], reason: "extension-cap-test")
        let capped = open()
        precondition(capped.startBlock(work, part: work.scheduleParts[0], now: nine))
        let nextMeeting = capped.extensionWarning(at: slot(58), busy: [])
        precondition(nextMeeting?.overlapMinutes == 3 && nextMeeting?.cappedSeconds == 62 * 60)
        precondition(capped.extendBlock(at: slot(58), busy: [], cap: nextMeeting?.cappedSeconds))
        precondition(capped.runningGoalEnd == slot(62))
        _ = capped.finish(now: slot(59))
        let untouched = try db.loadTasks()
        precondition(untouched.contains(work) && untouched.contains(meeting))
    }

    @MainActor
    private static func checkSlotFocusGoal() throws {
        let root = temporaryRoot("TaskDeckSlotGoal")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let suite = "TaskDeckSlotGoalCheck-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { preconditionFailure("Missing isolated preferences") }
        defer { defaults.removePersistentDomain(forName: suite) }

        let base = Date(timeIntervalSince1970: 1_788_200_000.125)
        func at(_ seconds: Int) -> Date { base.addingTimeInterval(Double(seconds)) }
        let draft = TaskItem(direction: "Writing", title: "Draft", estimatedMinutes: 60)
        let note = TaskItem(direction: "Writing", title: "Note", estimatedMinutes: 1)
        let database = try TaskDatabase(url: url)
        try database.replaceTasks([draft, note], reason: "slot-goal")
        let focus = FocusStore(databaseURL: url, goalDefaults: defaults)
        precondition(focus.beginOrToggle(draft, now: at(0)))
        precondition(focus.finish(now: at(3_019))?.durationSeconds == 3_019)
        precondition(focus.beginOrToggle(note, now: at(3_020)))
        precondition(focus.finish(now: at(3_073))?.durationSeconds == 53)

        let slots = SlotSuggestion.matches(tasks: [draft, note], sessions: focus.sessions,
                                           activeID: nil, minutes: 15, now: at(3_100))
        precondition(slots.count == 2 && slots[0].remainingSeconds == 581 && slots[1].remainingSeconds == 7)
        precondition(focus.switchTo(slots[0], now: at(3_100)))
        precondition(focus.active?.estimatedMinutes == 60 && focus.goalSeconds(for: focus.active!) == 581)
        focus.pause(now: at(3_220))
        let resumed = FocusStore(databaseURL: url, goalDefaults: defaults)
        precondition(resumed.active?.isPaused == true && resumed.goalSeconds(for: resumed.active!) == 581)
        precondition(resumed.elapsed(at: at(3_300)) == 120)
        let transferURL = root.appendingPathComponent("new-workspace.sqlite3")
        let nextSuite = suite + "-transfer"
        guard let isolated = UserDefaults(suiteName: nextSuite) else { preconditionFailure("Missing preferences") }
        defer { isolated.removePersistentDomain(forName: nextSuite) }
        let portable = try TaskStore(databaseURL: url).exportArchive(focusStore: resumed)
        let destination = TaskStore(databaseURL: transferURL)
        let imported = FocusStore(databaseURL: transferURL, goalDefaults: isolated)
        try destination.importArchive(portable, focusStore: imported)
        let restored = FocusStore(databaseURL: transferURL, goalDefaults: isolated)
        precondition(restored.active?.isPaused == true && restored.portableGoalSeconds == 581)
        precondition(restored.elapsed(at: at(3_300)) == 120)
        resumed.resume(now: at(3_300))
        let running = FocusStore(databaseURL: url, goalDefaults: defaults)
        precondition(running.goalSeconds(for: running.active!) == 581 && running.elapsed(at: at(3_765)) == 585)
        precondition(running.switchTo(slots[1], now: at(3_765)))
        precondition(running.seconds(for: draft.id) == 3_604)
        precondition(running.goalSeconds(for: running.active!) == 7 && running.active?.estimatedMinutes == 1)
        precondition(!running.switchTo(slots[0], now: at(3_766)))
        precondition(running.switchTo(draft, now: at(3_770)))
        precondition(running.goalSeconds(for: running.active!) == 3_600 && running.seconds(for: note.id) == 58)
        _ = running.finish(now: at(3_800))
        precondition(running.beginOrToggle(note, now: at(3_801)))
        precondition(running.goalSeconds(for: running.active!) == 60)
        running.discardActive()

        let last = SlotSuggestion(task: note, remainingSeconds: 2)
        precondition(running.switchTo(last, now: at(3_810)))
        precondition(running.goalSeconds(for: running.active!) == 2)
        try database.replaceFocus(sessions: running.sessions, active: running.active)
        running.refreshFromDatabase()
        precondition(running.goalSeconds(for: running.active!) == 60)
        let tasks = try database.loadTasks()
        precondition(tasks.first { $0.id == draft.id }?.estimatedMinutes == 60)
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
    private static func expectRecordError(_ expected: FocusRecordError, _ action: () throws -> Void) throws {
        do {
            try action()
            preconditionFailure("Expected focus history error: \(expected.rawValue)")
        } catch let error as FocusRecordError {
            precondition(error == expected, "Unexpected focus history error: \(error.rawValue)")
        }
    }

    @MainActor
    private static func checkFocusRecordEditing() throws {
        let root = temporaryRoot("TaskDeckRecords")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let db = try TaskDatabase(url: url)
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        let base = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1, minute: 59, second: 59))!
        func at(_ offset: Double) -> Date { base.addingTimeInterval(offset) }
        let task = TaskItem(direction: "Client", title: "Current", estimatedMinutes: 20, completedAt: at(50))
        let open = TaskItem(direction: "", title: "Inbox", estimatedMinutes: 10)
        let trash = TaskItem(direction: "", title: "Removed", estimatedMinutes: 10, deletedAt: at(2))
        try db.replaceTasks([task, open, trash])
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        func add(_ item: TaskItem, _ start: Double, _ end: Double, note: String = "") throws {
            try focus.addRecord(taskID: item.id, start: at(start), end: at(end), note: note, now: at(100))
        }

        let backupCount = try db.listBackups().count
        try expectRecordError(.missingTask) { try add(trash, 1, 2) }
        try expectRecordError(.duration) { try add(open, 1, 1.999) }
        try expectRecordError(.duration) { try add(open, 3, 2) }
        try expectRecordError(.tooLong) { try add(open, -Double(Int32.max), 1) }
        try expectRecordError(.future) { try add(open, 90, 100.25) }
        try expectRecordError(.invalidDates) { try add(open, .nan, 1) }
        try expectRecordError(.invalidDates) { try add(open, -20_000_000_000, 1) }
        let utcBoundary = DayStamp.gregorian(.gmt).date(from: DateComponents(year: 1583, month: 1, day: 1))!
        try expectRecordError(.invalidDates) {
            try focus.addRecord(taskID: open.id, start: utcBoundary, end: utcBoundary.addingTimeInterval(1),
                                note: "", now: base)
        }
        try expectRecordError(.invalidNote) { try add(open, 1, 2, note: "invalid\0suffix") }
        precondition(!focus.canUndoRecordChange && focus.sessions.isEmpty)
        let afterInvalid = try db.listBackups().count
        precondition(afterInvalid == backupCount)
        try add(open, -Double(Int32.max), 0)
        precondition(focus.sessions.first?.durationSeconds == Int(Int32.max))
        try focus.undoLastRecordChange()
        try expectRecordError(.undoUnavailable) { try focus.undoLastRecordChange() }

        // The local clock jumps from 01:59:59 to 03:00:00 in one elapsed second.
        try add(task, 0.25, 1.75, note: "  Processed  ")
        let original = focus.sessions[0]
        precondition(original.startedAt == base && original.endedAt == at(1) && original.durationSeconds == 1)
        precondition(original.taskTitle == task.title && original.direction == task.direction && original.note == "Processed")
        try expectRecordError(.overlap) { try add(open, -1, 1) }
        try add(open, 1, 5)
        try expectRecordError(.overlap) {
            try focus.editRecord(expected: original, end: at(2), note: "Rejected", now: at(100))
        }
        try focus.undoLastRecordChange()
        precondition(focus.sessions == [original])
        try focus.editRecord(expected: original, start: at(-10.5), end: at(2.75), note: " ", now: at(100))
        let edited = focus.sessions[0]
        precondition(edited.id == original.id && edited.taskID == task.id && edited.note == nil)
        precondition(edited.startedAt == at(-11) && edited.durationSeconds == 13)
        try focus.editRecord(expected: edited, note: "")
        try focus.undoLastRecordChange()
        precondition(focus.sessions == [original])

        // Preserve measured time, the task snapshot and prior overlaps from older timers.
        let legacy = FocusSession(taskID: task.id, taskTitle: "Earlier", direction: "Original",
                                  startedAt: at(-2.25), endedAt: at(0.75), durationSeconds: 0)
        let point = FocusSession(taskID: UUID(), taskTitle: "Gone", direction: "Old",
                                 startedAt: at(3), endedAt: at(3), durationSeconds: 0)
        try db.replaceFocus(sessions: [legacy, original, point], active: nil)
        focus.refreshFromDatabase()
        let clipped = legacy.clipped(to: DateInterval(start: at(-1), end: base))!
        try expectRecordError(.stale) { try focus.editRecord(expected: clipped, note: "Partial") }
        try focus.editRecord(expected: legacy, start: legacy.startedAt, end: legacy.endedAt, note: "Keep", now: at(-5))
        let annotated = legacy.withNote("Keep")
        let reopened = FocusStore(databaseURL: url)
        precondition(reopened.sessions.contains(annotated) && reopened.seconds(for: task.id) == 1)
        try focus.undoLastRecordChange()
        precondition(focus.sessions.contains(legacy))
        try focus.deleteRecord(expected: legacy)
        try reopened.editRecord(expected: original, start: at(-1), note: "Longer", now: at(10))
        try expectRecordError(.overlap) { try focus.undoLastRecordChange() }
        try reopened.undoLastRecordChange()
        try focus.undoLastRecordChange()
        precondition(focus.sessions.contains(legacy))
        try focus.editRecord(expected: legacy, start: at(-10), end: at(-4), note: "Move", now: at(10))
        let moved = focus.sessions.first { $0.id == legacy.id }!
        precondition(moved.taskTitle == legacy.taskTitle && moved.direction == legacy.direction)
        try focus.undoLastRecordChange()
        precondition(focus.sessions.contains(legacy))
        try focus.editRecord(expected: point, note: "Still here", now: at(0))
        precondition(focus.sessions.contains(point.withNote("Still here")))
        try add(open, 2, 4)
        precondition(focus.sessions.count == 4)
        focus.clearRecordUndo()
        precondition(!focus.canUndoRecordChange)
    }

    @MainActor
    private static func checkFocusRecordCoordination() throws {
        let root = temporaryRoot("TaskDeckRecordCoordination")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let db = try TaskDatabase(url: url)
        let task = TaskItem(direction: "Writing", title: "Draft", estimatedMinutes: 30)
        let other = TaskItem(direction: "Review", title: "Read", estimatedMinutes: 20)
        try db.replaceTasks([task, other])
        let first = FocusStore(databaseURL: url)
        let second = FocusStore(databaseURL: url)
        func at(_ offset: Double) -> Date { Date(timeIntervalSince1970: 1_788_200_000 + offset) }
        func add(_ store: FocusStore, _ start: Double, _ end: Double) throws {
            try store.addRecord(taskID: other.id, start: at(start), end: at(end), note: "", now: at(300))
        }

        try add(first, 0, 10)
        let original = first.sessions[0]
        try second.editRecord(expected: original, note: "Changed")
        try expectRecordError(.stale) { try first.deleteRecord(expected: original) }
        try expectRecordError(.stale) { try first.editRecord(expected: original, note: "Stale") }
        try expectRecordError(.stale) { try first.undoLastRecordChange() }
        precondition(first.sessions == [original.withNote("Changed")])
        try second.undoLastRecordChange()
        try first.deleteRecord(expected: original)
        try add(second, 5, 15)
        try expectRecordError(.overlap) { try first.undoLastRecordChange() }
        try second.undoLastRecordChange()
        try first.undoLastRecordChange()

        // The editor was opened before another window started this timer.
        precondition(second.beginOrToggle(task, now: at(20)))
        try expectRecordError(.protected) { try add(first, 20, 25) }
        try expectRecordError(.protected) {
            try first.editRecord(expected: original, end: at(21), note: "Unsafe", now: at(40))
        }
        try add(first, 10, 20)
        let review = second.pauseForIdleReview(idleStartedAt: at(30), now: at(50))!
        let paused = second.sessions.first { $0.taskID == task.id }!
        try expectRecordError(.protected) { try first.deleteRecord(expected: paused) }
        try expectRecordError(.protected) { try first.editRecord(expected: paused, note: "Unsafe") }
        try expectRecordError(.protected) { try add(first, 40, 50) }
        precondition(second.includeIdleReview(review))
        second.discardActive()
        first.refreshFromDatabase()
        precondition(first.active == nil && first.sessions.count == 2 && first.seconds(for: other.id) == 20)
        try first.undoLastRecordChange()
        precondition(first.sessions == [original])

        try add(first, 25, 30)
        precondition(second.beginOrToggle(task, now: at(20)))
        try expectRecordError(.protected) { try first.undoLastRecordChange() }
        second.discardActive()
        try first.undoLastRecordChange()
        precondition(first.sessions == [original])

        try first.editRecord(expected: original, note: "Rollback")
        try executeRawSQLite(at: url, sql: """
        CREATE TRIGGER block_record AFTER UPDATE ON focus_sessions
        BEGIN SELECT RAISE(ABORT, 'synthetic error'); END;
        """)
        do {
            try first.undoLastRecordChange()
            preconditionFailure("Expected a rolled back undo")
        } catch is TaskDatabaseError {}
        precondition(first.sessions == [original.withNote("Rollback")] && first.canUndoRecordChange)
        try executeRawSQLite(at: url, sql: "DROP TRIGGER block_record")
        try first.undoLastRecordChange()
        precondition(first.sessions == [original])

        // A replaced workspace can also have no matching ID. Do not resurrect a stale deletion.
        let hasMarker = try db.hasMigrationMarker("focus_workspace")
        precondition(!hasMarker)
        try first.deleteRecord(expected: original)
        try db.replaceTasks([task, other], reason: "legacy-json-import", replacingWorkspace: true)
        try expectRecordError(.stale) { try first.undoLastRecordChange() }
        precondition(!first.canUndoRecordChange && first.sessions.isEmpty)
        try add(first, 0, 10)
        try first.deleteRecord(expected: first.sessions[0])
        try db.replaceAll(tasks: [task, other], sessions: [], active: nil)
        try expectRecordError(.stale) { try first.undoLastRecordChange() }
        precondition(!first.canUndoRecordChange && first.sessions.isEmpty)
        try add(first, 0, 10)
        try first.deleteRecord(expected: first.sessions[0])
        let backup = db.backupDirectory.appendingPathComponent("empty.sqlite3")
        try FileManager.default.copyItem(at: url, to: backup)
        try db.restoreBackup(at: backup)
        try expectRecordError(.stale) { try first.undoLastRecordChange() }
        precondition(!first.canUndoRecordChange && first.sessions.isEmpty)

        let atStart = FocusSession(taskID: other.id, taskTitle: other.title, direction: other.direction,
                                   startedAt: at(20), endedAt: at(20), durationSeconds: 0)
        try db.replaceFocus(sessions: [atStart], active: nil)
        precondition(second.beginOrToggle(task, now: at(20)))
        try expectRecordError(.protected) { try first.deleteRecord(expected: atStart) }
        second.discardActive()
        try first.deleteRecord(expected: atStart)
        precondition(first.sessions.isEmpty)
    }

    // Exercise the instant between acquiring the write lock and opening the
    // read-only backup source without timing sleeps or another process.
    private final class BackupProbe: FileManager, @unchecked Sendable {
        var onDirectory: ((URL) throws -> Void)?

        override func createDirectory(
            at url: URL, withIntermediateDirectories createIntermediates: Bool,
            attributes: [FileAttributeKey: Any]? = nil
        ) throws {
            try super.createDirectory(at: url, withIntermediateDirectories: createIntermediates, attributes: attributes)
            try onDirectory?(url)
        }
    }

    @MainActor
    private static func checkFocusRecordBackup() throws {
        let root = temporaryRoot("TaskDeckRecordBackup")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let parked = root.appendingPathComponent("parked.sqlite3")
        let manager = BackupProbe()
        let db = try TaskDatabase(url: url, fileManager: manager)
        let backupDirectory = db.backupDirectory
        let task = TaskItem(direction: "Writing", title: "Draft", estimatedMinutes: 30)
        try db.replaceTasks([task])
        let end = Date(timeIntervalSince1970: 1_788_200_000)
        let request = FocusRecordRequest.add(taskID: task.id, start: end.addingTimeInterval(-10), end: end, note: "")
        manager.onDirectory = { directory in
            guard directory == backupDirectory else { return }
            var connection: OpaquePointer?
            precondition(sqlite3_open(url.path, &connection) == SQLITE_OK)
            defer { sqlite3_close(connection) }
            precondition(sqlite3_exec(connection, "SELECT COUNT(*) FROM focus_sessions", nil, nil, nil) == SQLITE_OK)
            precondition(sqlite3_exec(connection, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_BUSY)
            try FileManager.default.moveItem(at: url, to: parked)
        }
        do {
            _ = try db.applyRecord(request, now: end, calendar: .current)
            preconditionFailure("A missing backup source must abort the edit")
        } catch let error as TaskDatabaseError {
            precondition(error.operation == "Open SQLite")
        }
        manager.onDirectory = nil
        precondition(!FileManager.default.fileExists(atPath: url.path))
        try FileManager.default.moveItem(at: parked, to: url)
        let unchanged = try db.loadFocusSessions()
        precondition(unchanged.isEmpty)
        let saved = try db.applyRecord(request, now: end, calendar: .current)
        precondition(saved.sessions.count == 1 && saved.sessions.first?.durationSeconds == 10)
        let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("focus-record") }
        precondition(backup?.taskCount == 1 && backup?.focusSessionCount == 0)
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
    private static func checkImportPreviewAndRecovery() throws {
        let root = temporaryRoot("TaskDeckImportPreview")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let db = try TaskDatabase(url: url)
        let now = Date(timeIntervalSince1970: 1_788_200_000)
        let task = TaskItem(direction: "Review", title: "Local", estimatedMinutes: 30, createdAt: now)
        let trash = TaskItem(direction: "", title: "Removed", estimatedMinutes: 10,
                             createdAt: now.addingTimeInterval(1), deletedAt: now.addingTimeInterval(2))
        let record = FocusSession(taskID: task.id, taskTitle: task.title, direction: task.direction,
                                  startedAt: now.addingTimeInterval(-30), endedAt: now, durationSeconds: 30)
        try db.replaceAll(tasks: [task, trash], sessions: [record], active: nil, reason: "seed")
        let store = TaskStore(databaseURL: url)
        let focus = FocusStore(databaseURL: url)
        let legacy = Data(#"[{"title":"Imported"}]"#.utf8)
        let backups = try store.listBackups().count
        let list = try store.previewImport(legacy)
        precondition(list.isLegacy && list.before.taskCount == 1 && list.before.trashCount == 1)
        precondition(list.after.taskCount == 1 && list.after.trashCount == 0 && list.after.sessions == [record])
        let countAfterPreview = try store.listBackups().count
        precondition(backups == countAfterPreview && store.tasks == [task, trash])

        // Another window starts a timer while the confirmation is open.
        var localTimer = ActiveFocus(taskID: task.id, taskTitle: task.title, direction: task.direction,
                                     initiatedAt: now, estimatedMinutes: 30, runningSince: now, accumulatedSeconds: 0)
        for running in [true, false] {
            localTimer.runningSince = running ? now : nil
            try db.replaceFocus(sessions: [record], active: localTimer)
            let beforeCount = try db.listBackups().count
            do {
                try store.importArchive(list, focusStore: focus)
                preconditionFailure("A timer started after preview must block a legacy import")
            } catch TaskDeckImportError.destinationTimer {}
            do {
                try store.importArchive(legacy, focusStore: focus)
                preconditionFailure("Legacy import displaced an active timer")
            } catch TaskDeckImportError.destinationTimer {}
            let active = try db.loadActiveFocus()
            let afterCount = try db.listBackups().count
            precondition(active == localTimer && beforeCount == afterCount)
        }

        let incoming = TaskItem(direction: "Test", title: "New", estimatedMinutes: 20, createdAt: now)
        let timer = ActiveFocus(taskID: incoming.id, taskTitle: incoming.title, direction: incoming.direction,
                                initiatedAt: now, estimatedMinutes: 20, runningSince: now, accumulatedSeconds: 0)
        var completed = incoming
        completed.completedAt = now
        var removed = incoming
        removed.deletedAt = now
        for invalid in [[], [completed], [removed]] {
            let bad = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: invalid, focusSessions: [], activeFocus: timer))
            do {
                _ = try store.previewImport(bad)
                preconditionFailure("A backup timer must refer to an open task")
            } catch TaskDeckImportError.invalidTimerTask {}
        }
        let full = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [incoming], focusSessions: [], activeFocus: timer))
        do {
            try store.importArchive(full, focusStore: focus)
            preconditionFailure("A full import must not replace a paused timer")
        } catch TaskDeckImportError.destinationTimer {}
        try db.replaceFocus(sessions: [record], active: nil)
        let previous = try store.previewImport(full)
        precondition(!previous.isLegacy && previous.before.active == nil && previous.after.active == timer)
        precondition(previous.before.sessions == [record] && previous.after.sessions.isEmpty)
        var edited = task
        edited.title = "Changed after preview"
        try db.replaceTasks([edited, trash])
        do {
            try store.importArchive(previous, focusStore: focus)
            preconditionFailure("An edit with unchanged counts must invalidate an import preview")
        } catch TaskDeckImportError.stalePreview {}

        // A file occupying the backup directory must abort before any replacement.
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let unwritable = try TaskDatabase(url: url, backupDirectory: blocked)
        let reviewed = try store.previewImport(full)
        do {
            try unwritable.applyImport(reviewed)
            preconditionFailure("No backup means no import")
        } catch TaskDeckImportError.backupFailed {}
        let preserved = try store.previewImport(full)
        precondition(preserved.before == reviewed.before && preserved.before.tasks == [edited, trash])
        try store.importArchive(reviewed.resolvingTimer(.keepRunning), focusStore: focus)
        precondition(store.tasks == [incoming] && focus.active == timer && focus.sessions.isEmpty)
        let backup = try store.listBackups().first { $0.url.lastPathComponent.contains("-json-import-") }!
        precondition(backup.isValid)
        do {
            try store.restoreBackup(backup, focusStore: focus)
            preconditionFailure("Database restore displaced an active timer")
        } catch TaskDeckImportError.destinationTimer {}
        _ = focus.finish(now: now.addingTimeInterval(60))
        try store.restoreBackup(backup, focusStore: focus)
        precondition(store.tasks == [edited, trash] && focus.active == nil && focus.sessions == [record])

        let confirmed = try store.previewImport(legacy)
        try store.importArchive(confirmed, focusStore: focus)
        precondition(store.tasks.map(\.id) == confirmed.after.tasks.map(\.id))
        precondition(focus.sessions == [record] && focus.active == nil)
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


extension LogicCheck {
    private static func checkWeeklyReview() {
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func stamp(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        let now = stamp(8, 15)
        let earlier = stamp(1, 23, 59)
        let aged = calendar.date(byAdding: .day, value: -14, to: now)!
        func task(_ title: String, _ day: Date? = nil) -> TaskItem {
            TaskItem(direction: "Work", title: title, estimatedMinutes: 20, dueAt: day, createdAt: aged)
        }
        let a = task("Inbox"), b = task("Old"), c = task("Next", stamp(9)), paused = task("Paused")
        var done = task("Done", stamp(3))
        done.completedAt = stamp(4)
        let tasks = [a, b, c, paused, done]
        let sessions = [
            FocusSession(taskID: done.id, taskTitle: done.title, direction: "Work", startedAt: stamp(3, 11, 50),
                         endedAt: stamp(3, 12, 10), durationSeconds: 600),
            FocusSession(taskID: b.id, taskTitle: b.title, direction: "Other", startedAt: earlier,
                         endedAt: stamp(2, 0, 1), durationSeconds: 120),
            FocusSession(taskID: b.id, taskTitle: b.title, direction: "Work", startedAt: stamp(8, 1, 30),
                         endedAt: stamp(8, 6, 30), durationSeconds: 14400)
        ]
        let review = WeeklyReview(tasks: tasks, sessions: sessions, activeID: paused.id, now: now, calendar: calendar)
        let split = TaskItem(direction: "Work", title: "Across weeks", estimatedMinutes: 45,
            dueAt: stamp(8, 10), plannedBlocks: [ScheduledPart(startAt: stamp(8, 10), minutes: 30),
                                                 ScheduledPart(startAt: stamp(9, 10), minutes: 15)])
        let current = WeeklyReview(tasks: [split], sessions: [], activeID: nil, now: now, calendar: calendar)
        let upcoming = WeeklyReview(tasks: [split], sessions: [], activeID: nil, now: stamp(9), calendar: calendar)
        precondition(current.directions.first?.plannedMinutes == 30 && upcoming.directions.first?.plannedMinutes == 15)
        precondition(review.week == "2026-03-02" && review.trends.count == 4)
        precondition(review.periods == [12660, 2100, 300, 0])
        precondition(review.directions.map(\.plannedMinutes) == [20, 0])
        precondition(review.directions.map(\.focusSeconds) == [15000, 60])
        precondition(review.stale.map(\.id) == [a.id])
        precondition(review.trends.last?.delta == -50 && review.trends.last?.late == 1)
        precondition(review.trends[0].delta == nil && review.trends[0].dated == 0)
        let suite = "TaskDeckWeeklyCheck-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func load(_ day: Date, workspace: String = "fixture") -> WeeklyGoals {
            WeeklyGoals(now: day, workspace: workspace, tasks: tasks, defaults: defaults, calendar: calendar)
        }
        var goals = load(now)
        precondition(!goals.toggle(done, carry: false, defaults: defaults))
        for item in [a, b, c] { precondition(goals.toggle(item, carry: false, defaults: defaults)) }
        precondition(!goals.toggle(paused, carry: false, defaults: defaults))
        precondition(goals.toggle(b, carry: true, defaults: defaults))
        precondition(load(now) == goals && load(now, workspace: "other").current.isEmpty)
        let following = load(stamp(9))
        precondition(following.current == [b.id] && following.unfinished == [a.id, c.id])
        precondition(load(stamp(23)).picks.isEmpty)
    }

    private static func checkManualReviews() throws {
        let cal = DayStamp.gregorian(.gmt)
        let start = ISO8601DateFormatter().date(from: "2027-03-01T09:00:00Z")!
        let now = start.addingTimeInterval(58 * 60)
        let target = start.addingTimeInterval(3600)
        let until = target.addingTimeInterval(300)
        let writing = TaskItem(direction: "", title: "Writing", estimatedMinutes: 60, dueAt: start)
        let follow = TaskItem(direction: "", title: "Follow up", estimatedMinutes: 20, dueAt: target.addingTimeInterval(-86400))
        let tasks = [writing, follow]
        let plan = Planner.repeatReview(for: follow, at: target, tasks: tasks, now: now, calendar: cal,
                                        activeID: writing.id, focusUntil: until)
        precondition(plan.requiresApproval && plan.alternative == target.addingTimeInterval(900))
        precondition(plan.details == [.init(source: .focus(writing.id,until), minutes: 5)])
        let active = ActiveFocus(taskID: writing.id, taskTitle: writing.title, direction: "", initiatedAt: start,
                                 estimatedMinutes: 60, runningSince: start, accumulatedSeconds: 0)
        let state = TaskDatabase.ScheduleState(tasks: tasks, sessions: [], active: active, workspace: nil)
        let batch = try BatchEdit(state: state, ids: [follow.id], action: .reschedule(target),
                                  calendar: cal, now: now, focusUntil: until)
        precondition(batch.reviews[follow.id] == plan)
        let boundary = Planner.repeatReview(for: follow, at: until, tasks: tasks, now: now, calendar: cal,
                                            activeID: writing.id, focusUntil: until)
        precondition(!boundary.requiresApproval)
        let paused = Planner.repeatReview(for: follow, at: target, tasks: tasks, now: now, calendar: cal,
                                          activeID: writing.id)
        precondition(!paused.requiresApproval)
        let own = Planner.repeatReview(for: writing, at: target, tasks: tasks, now: now, calendar: cal,
                                       activeID: writing.id, focusUntil: until)
        precondition(!own.requiresApproval)
        let busy = [DateInterval(start: target, duration: 600), DateInterval(start: until, duration: 900)]
        let calendar = Planner.repeatReview(for: follow, at: target, tasks: tasks, busy: busy, now: now, calendar: cal)
        precondition(calendar.details == [.init(source: .calendar, minutes: 20)])
        precondition(calendar.alternative == target.addingTimeInterval(1800))
    }

    private static func checkRepeatMoves() throws {
        let now = ISO8601DateFormatter().date(from: "2027-03-01T08:00:00Z")!
        let cal = DayStamp.gregorian(.gmt)
        let today = now.addingTimeInterval(3600)
        let next = today.addingTimeInterval(86400)
        var series = TaskItem(direction:"",title:"Daily", estimatedMinutes:60, dueAt:today, recurrence:.daily)
        let task = TaskItem(direction:"",title:"Inbox",estimatedMinutes:60)
        let clash = Planner.repeatReview(for:task,at:next,tasks:[series,task],now:now,calendar:cal)
        precondition(clash.firm.first?.task.id == series.id && clash.alternative == next.addingTimeInterval(3600))
        let busy = [DateInterval(start:next.addingTimeInterval(3600),duration:1800)]
        let later = Planner.repeatReview(for:task,at:next,tasks:[series,task],busy:busy,now:now,calendar:cal)
        precondition(later.alternative == next.addingTimeInterval(5400))
        var waiting = task
        waiting.availableAt = next.addingTimeInterval(5_700)
        let available = Planner.repeatReview(for: waiting, at: next, tasks: [series, waiting], busy: busy,
                                             now: now, calendar: cal)
        precondition(available.alternative == next.addingTimeInterval(6_300))
        waiting.availableAt = next.addingTimeInterval(86_400)
        let unavailable = Planner.repeatReview(for: waiting, at: next, tasks: [series, waiting], now: now, calendar: cal)
        precondition(unavailable.alternative == nil && unavailable.hits == clash.hits)
        let state = TaskDatabase.ScheduleState(tasks:[series,task],sessions:[],active:nil,workspace:nil)
        let batch = try BatchEdit(state:state, ids:[task.id], action:.reschedule(next), calendar:cal, now:now)
        precondition(batch.repeatHits[task.id] == clash.hits && batch.overlaps.isEmpty)
        precondition(Planner.repeatReview(for:series,at:next,tasks:[series],now:now,calendar:cal).hits.isEmpty)
        series.recurrenceFromCompletion = true
        let estimate = Planner.repeatReview(for:task,at:next,tasks:[series],now:now,calendar:cal)
        precondition(estimate.hits.count == 1 && estimate.firm.isEmpty && estimate.alternative == nil)
    }

    private static func checkAvailabilityMigration() throws {
        let root = temporaryRoot("TaskDeckAvailabilityMigration")
        defer { try? FileManager.default.removeItem(at: root) }
        let original = Date(timeIntervalSince1970: 1_800_000_000)
        for version in [8, 9] {
            let url = root.appendingPathComponent("v\(version)/taskdeck.sqlite3")
            let task = TaskItem(direction: "Test", title: "Recurring", estimatedMinutes: 25,
                                dueAt: original.addingTimeInterval(3600), reminderEnabled: true, recurrence: .daily,
                                createdAt: original, reminderAt: original.addingTimeInterval(-900),
                                recurrenceOriginAt: version == 9 ? original : nil)
            try TaskDatabase(url: url).replaceTasks([task])
            let dropOrigin = version == 8 ? "ALTER TABLE tasks DROP COLUMN recurrence_origin_at;" : ""
            try executeRawSQLite(at: url, sql: "ALTER TABLE tasks DROP COLUMN available_at; \(dropOrigin) PRAGMA user_version = \(version);")
            let before = try Data(contentsOf: url)
            let legacy = try TaskDatabase(url: url, readOnly: true).loadTasks()
            let unchanged = try Data(contentsOf: url)
            precondition(legacy == [task] && before == unchanged)
            let db = try TaskDatabase(url: url)
            let migrated = try db.loadTasks()
            let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("before-schema-v12") }!
            let oldVersion = try scalarRawSQLite(at: backup.url, sql: "PRAGMA user_version")
            precondition(oldVersion == version && migrated == [task])

            var incoming = task
            incoming.availableAt = original
            incoming.notes = "Revised"
            let bytes = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [incoming], focusSessions: [], activeFocus: nil))
            let preview = try TaskDeckFileMerge(data: bytes, preview: db.previewImport(bytes))
            let row = preview.conflicts[0]
            precondition(row.parts == [.notes, .plan])
            let mixed = try preview.resolve([row.choiceID(.notes): .local, row.choiceID(.plan): .file])
            try db.applyImport(mixed)
            let result = try db.loadTasks()
            incoming.notes = task.notes
            precondition(result == [incoming])
        }
    }

    @MainActor
    private static func checkAvailability() throws {
        let root = temporaryRoot("TaskDeckAvailability")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour, minute: minute))!
        }
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let now = at(7, 7), earliest = at(7, 10, 7)
        let task = store.add(direction: "Design", title: "Waiting for materials", estimatedMinutes: 30,
                             dueAt: nil, reminderEnabled: true, deadlineDay: "2026-03-06",
                             reminderAt: at(7, 8), availableAt: earliest)!
        precondition(task.deadlineBeforeAvailability(calendar: calendar))
        precondition(store.tasks(for: .allTasks, dateFilter: .waiting, reference: now).map(\.id) == [task.id])
        precondition(store.tasks(for: .today, searchText: "materials", dateFilter: .pastDeadline, reference: now).count == 1)
        precondition(store.tasks(for: .allTasks, dateFilter: .waiting, reference: earliest).isEmpty)
        func matches(_ stamp: Date) -> [SlotSuggestion] {
            SlotSuggestion.matches(tasks: [task], sessions: [], activeID: nil, minutes: 30, now: stamp, calendar: calendar)
        }
        precondition(matches(earliest.addingTimeInterval(-1)).isEmpty && matches(earliest).count == 1)
        let empty = try store.previewSchedule(ids: [task.id], day: now, startMinute: 540, endMinute: 600,
                                              budgetMinutes: 90, now: now)
        precondition(empty.moves.isEmpty)
        let plan = try store.previewSchedule(ids: [task.id], day: now, startMinute: 540, endMinute: 660,
                                             budgetMinutes: 90, now: now)
        precondition(plan.moves.first?.start == at(7, 10, 15))
        var later = task
        later.availableAt = at(7, 12)
        let changed = store.update(later)!
        let focus = FocusStore(databaseURL: url, calendar: calendar)
        precondition(!focus.switchTo(matches(earliest)[0], now: earliest))
        do {
            try store.applySchedule(plan, now: now)
            preconditionFailure("Stale schedule ignored a later start")
        } catch SmartScheduleError.stale {}
        precondition(store.reschedule(task, to: at(7, 11)) == nil)
        let reloaded = TaskStore(databaseURL: url, calendar: calendar).tasks.first!
        precondition(reloaded.availableAt == later.availableAt && reloaded.reminderAt == task.reminderAt)
        var clear = changed
        clear.availableAt = nil
        precondition(store.update(clear) != nil && !store.tasks[0].isWaiting(at: now))
        let repeating = store.add(direction: "", title: "Daily", estimatedMinutes: 30, dueAt: at(7, 11),
                                  reminderEnabled: true, recurrence: .daily, availableAt: earliest)!
        let moved = store.moveBlock(repeating, to: at(7, 12))!
        precondition(moved.availableAt == earliest)
        let next = store.skipOccurrence(moved, now: at(7, 13))!
        precondition(next.availableAt == at(8, 10, 7) && next.dueAt == at(8, 11))
        let successor = store.toggle(next, now: at(8, 12))!
        precondition(successor.availableAt == at(9, 10, 7))
    }

    @MainActor
    private static func checkOccurrenceMoves() throws {
        let root = temporaryRoot("TaskDeckOccurrence")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("taskdeck.sqlite3")
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func at(_ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
        }
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let initial = store.add(direction: "", title: "Standup", estimatedMinutes: 25, dueAt: at(3, 7),
                                reminderEnabled: true, recurrence: .daily, deadlineDay: "2026-03-07",
                                reminderAt: at(3, 7, 8))!
        var moved = initial
        moved.moveOccurrence(to: at(3, 8, 12), calendar: calendar)
        moved.deadlineDay = "2026-03-08"
        moved.reminderEnabled = false
        moved.availableAt = at(3, 8, 8)
        moved.preserveTiming(of: initial, onlyThis: true)
        let shadow = TaskStore(databaseURL: root.appendingPathComponent("shadow/taskdeck.sqlite3"), calendar: calendar)
        let sample = shadow.add(direction: "", title: "Timing", estimatedMinutes: 25, dueAt: initial.dueAt, reminderEnabled: false, recurrence: .daily)!
        var draft = sample
        draft.moveOccurrence(to: moved.dueAt)
        draft.seriesTiming = moved.seriesTiming
        draft.availableAt = moved.availableAt
        draft.deadlineDay = moved.deadlineDay
        let stored = shadow.update(draft)!
        let restored = shadow.skipOccurrence(stored, now: at(3, 8, 13))!
        precondition(restored.reminderEnabled && restored.reminderAt == at(3, 9, 8) && restored.availableAt == nil)
        precondition(restored.deadlineDay == "2026-03-09" && restored.seriesTiming == nil)
        let first = store.moveBlock(initial, to: at(3, 7, 11))!
        precondition(first.recurrenceOriginAt == initial.dueAt && first.reminderAt == initial.reminderAt)
        let reloaded = TaskStore(databaseURL: url, calendar: calendar).tasks.first!
        precondition(reloaded.recurrenceOriginAt == initial.dueAt)
        let plan = try store.previewSchedule(ids: [first.id], day: at(3, 7), startMinute: 720, endMinute: 840,
                                             budgetMinutes: 60, now: at(3, 7, 7))
        try store.applySchedule(plan, now: at(3, 7, 7))
        precondition(store.tasks.first?.recurrenceOriginAt == initial.dueAt)
        try store.undoSchedule()
        precondition(store.tasks.first?.planToken == first.planToken)
        let skipped = store.skipOccurrence(first, now: at(3, 7, 12))!
        precondition(skipped.dueAt == at(3, 8) && skipped.reminderAt == at(3, 8, 8))
        precondition(skipped.deadlineDay == "2026-03-08" && skipped.recurrenceOriginAt == nil)
        let all = store.moveBlock(skipped, to: at(3, 8, 11), onlyThis: false)!
        precondition(all.recurrenceOriginAt == nil && all.nextOccurrence(after: at(3, 8, 12), calendar: calendar)?.dueAt == at(3, 9, 11))
        let month = store.add(direction: "", title: "Close", estimatedMinutes: 15, dueAt: at(1, 31),
                              reminderEnabled: true, recurrence: .monthly)!
        let late = store.moveBlock(month, to: at(2, 2, 11))!
        let dates = late.recurrence.previewDates(start: late.dueAt!, interval: 1, fromCompletion: false,
                                                origin: late.recurrenceOriginAt, calendar: calendar)
        precondition(dates == [at(2, 28), at(3, 31), at(4, 30)])
        let upcoming = store.toggle(late, now: at(2, 2, 12))!
        precondition(upcoming.dueAt == at(2, 28) && upcoming.recurrenceAnchorDay == 31 && upcoming.recurrenceOriginAt == nil)
        precondition(upcoming.effectiveReminderAt == upcoming.dueAt)
        var exception = upcoming
        exception.moveOccurrence(to: at(3, 1), calendar: calendar)
        exception.moveOccurrence(to: at(2, 28, 11), onlyThis: false, calendar: calendar)
        precondition(exception.recurrenceAnchorDay == 31 && exception.recurrenceOriginAt == nil)

        // A projected collision still needs approval when the moving task has
        // its own cadence. Batch and editor changes preserve the original clock.
        let recurring = store.add(direction: "", title: "Weekly", estimatedMinutes: 15,
                                  dueAt: at(3, 8), reminderEnabled: false, recurrence: .weekly)!
        let now = at(3, 8, 7)
        let target = at(3, 9, 11)
        let conflict = Planner.repeatReview(for: recurring, at: target, tasks: store.tasks, now: now, calendar: calendar)
        precondition(conflict.firm.first?.task.id == all.id)
        precondition(store.moveBlock(recurring, to: target, now: now) == nil)
        let approved = store.moveBlock(recurring, to: target, repeats: conflict.firm, now: now)!
        precondition(approved.recurrenceOriginAt == at(3, 8))
        let state = try store.batchState()
        let batch = try BatchEdit(state: state, ids: [approved.id], action: .reschedule(at(3, 10)),
                                  calendar: calendar, now: now)
        precondition(batch.repeatHits[approved.id]?.first?.task.id == all.id)
        try store.applyBatch(batch)
        var edited = store.tasks.first { $0.id == approved.id }!
        precondition(edited.dueAt == at(3, 10, 11) && edited.recurrenceOriginAt == at(3, 8))
        let clash = Planner.repeatReview(for: all, at: at(3, 15), tasks: store.tasks, now: now, calendar: calendar)
        precondition(clash.firm.first?.task.id == approved.id)
        edited.title = "Weekly review"
        let saved = store.update(edited, expectedPlan: edited.planToken)!
        precondition(saved.nextOccurrence(after: at(3, 10, 12), calendar: calendar)?.dueAt == at(3, 15))
    }

    private static func checkProjectedRepeats() {
        let cal = DayStamp.gregorian(.gmt)
        let now = ISO8601DateFormatter().date(from: "2027-03-01T08:00:00Z")!
        let next = now.addingTimeInterval(86400)
        var regular = TaskItem(direction: "", title: "Daily", estimatedMinutes: 60, dueAt: now.addingTimeInterval(3600), recurrence: .daily)
        let task = TaskItem(direction: "", title: "Other", estimatedMinutes: 60)
        func proposed(_ reserve: Bool) -> Date? {
            SmartSchedule.preview(tasks: [regular,task], ids: [task.id], day: next, startMinute: 540,
                                  endMinute: 660, now: now, calendar: cal,
                                  options: ScheduleOptions(reserveRepeats: reserve)).first?.start
        }
        precondition(proposed(true) == next.addingTimeInterval(7200))
        precondition(proposed(false) == next.addingTimeInterval(3600))
        let own = SmartSchedule.preview(tasks:[regular], ids:[regular.id], day:next, startMinute:540,
                                        endMinute:600, now:now, calendar:cal)
        precondition(own.first?.start == next.addingTimeInterval(3600))
        regular.priority = .urgent
        regular.dueAt = now.addingTimeInterval(10800)
        let moved = SmartSchedule.preview(tasks:[regular,task], ids:[regular.id,task.id], day:now, startMinute:540,
                                          endMinute:600, now:now, calendar:cal, options: ScheduleOptions(days:2))
        precondition(moved.first?.start == now.addingTimeInterval(3600) && moved.last?.start == next.addingTimeInterval(3600))
        let meeting = DateInterval(start: next.addingTimeInterval(3600), duration: 3600)
        let later = SmartSchedule.preview(tasks:[regular], ids:[regular.id], day:now, startMinute:540,
                                         endMinute:660, now:now, calendar:cal, options: ScheduleOptions(days:2, busy:[meeting]))
        precondition(later.first?.start == now.addingTimeInterval(3600))
        regular.dueAt = now.addingTimeInterval(3600)
        var long = regular
        long.estimatedMinutes = 120
        let split = SmartSchedule.preview(tasks:[long], ids:[long.id], day:now, startMinute:540,
                                         endMinute:600, now:now, calendar:cal,
                                         options: ScheduleOptions(days:2, split:true, minimum:30, maximum:60))
        precondition(split.first?.start == nil)
        regular.recurrenceFromCompletion = true
        precondition(proposed(true) == next.addingTimeInterval(3600))
        regular.generatedNextTaskID = UUID()
        let bounds = cal.dateInterval(of: .day,for: next)!
        precondition(Planner.repeats([regular], in: bounds, now: now, calendar: cal).isEmpty)
    }
}

extension LogicCheck {
    @MainActor
    private static func checkCaptureAndSearchScope() throws {
        let root = temporaryRoot("TaskDeckCapture")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("capture.sqlite3")
        let calendar = DayStamp.gregorian(.gmt)
        let now = ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z")!
        let db = try TaskDatabase(url: url)
        let a = TaskItem(direction: "Work", title: "Refund", estimatedMinutes: 20, createdAt: now)
        let b = TaskItem(direction: "Home", title: "Trip", notes: "Costs", estimatedMinutes: 40,
                         priority: .important, dueAt: now, reminderEnabled: true, recurrence: .weekly,
                         createdAt: now, subtasks: [Subtask(title: "Refund packing", createdAt: now, completedAt: now)])
        try db.replaceTasks([a,b])
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let all = store.tasks(for: .inbox, direction: "Work", searchText: "refund", reference: now)
        let local = store.tasks(for: .inbox, direction: "Work", searchText: "refund", limitToList: true, reference: now)
        precondition(Set(all.map(\.id)) == [a.id,b.id] && local.map(\.id) == [a.id])
        let old = SavedTaskView(name: "Old", list: .inbox, direction: "Work", query: "refund", priority: .all, date: .all)
        let scoped = SavedTaskView(name: "Scoped", list: .inbox, direction: "Work", query: "refund",
                                   priority: .all, date: .all, limitToList: true)
        let restored = SavedTaskView.read(try JSONEncoder().encode([old,scoped]))
        precondition(restored?.first?.limitToList == nil && restored?.last?.limitToList == true)
        func plan(_ text: String, template: UUID? = nil) throws -> CapturePreview {
            try CapturePreview(state: store.batchState(), text: text, direction: "Work",
                               templateID: template, now: now, calendar: calendar)
        }
        let draft = try plan("Refund\r\nTomorrow at 3pm Review 1h\n\nReview\nOutline")
        precondition(draft.rows.map(\.duplicate) == [false,false,false,false])
        precondition(draft.rows.map(\.sameTitle) == [true,false,true,false])
        let schedule = try plan("Today at 9am Review\nTomorrow at 3pm Review\nToday at 9am Review")
        precondition(schedule.rows.map(\.duplicate) == [false,false,true])
        precondition(schedule.rows.map(\.sameTitle) == [false,true,true])
        let different = try plan("Refund 20m\nRefund 20m #Home\nRefund 20m !1\nRefund 20m #Home")
        precondition(different.rows.map(\.duplicate) == [true,false,false,true])
        let reviewIDs = Set(schedule.rows.filter { !$0.duplicate }.map(\.id))
        precondition(reviewIDs.count == 2)
        try store.applyCapture(schedule, ids: reviewIDs)
        precondition(store.undoCaptureCount == 2)
        try store.undoCapture(now: now)
        let current = try plan("Refund\r\nTomorrow at 3pm Review 1h\n\nReview\nOutline")
        precondition(current.rows.map(\.duplicate) == [false,false,false,false])
        let review = current.rows[1].task
        precondition(review.estimatedMinutes == 60 && review.direction == "Work" && review.dueAt != nil)
        let ids: Set<UUID> = [review.id, current.rows[3].id]
        try store.applyCapture(current, ids: ids)
        precondition(store.undoCaptureCount == 2 && store.activeTasks.count == 4)
        precondition((try? store.applyCapture(current, ids: ids)) == nil)
        let unrelated = TaskItem(direction: "Other", title: "Other", estimatedMinutes: 10, createdAt: now)
        try db.mutateTasks(reason: "other") { $0.append(unrelated); return true }
        try store.undoCapture(now: now)
        precondition(store.activeTasks.count == 3 && store.undoCaptureCount == 0)
        precondition(store.tasks.filter { ids.contains($0.id) }.allSatisfy(\.isDeleted))
        precondition((try? plan(String(repeating: "Line\n", count: 101))) == nil)
        let copy = try plan("New trip", template: b.id)
        let copied = copy.rows[0].task
        precondition(copied.title == "New trip" && copied.notes == "Costs" && copied.priority == .important)
        precondition(copied.dueAt == nil && copied.recurrence == .none && !copied.reminderEnabled)
        precondition(!copied.subtasks[0].isCompleted && copied.subtasks[0].id != b.subtasks[0].id)
        try store.applyCapture(copy, ids: [copied.id])
        let focus = FocusStore(databaseURL: url)
        precondition(focus.switchTo(copied, now: now))
        precondition((try? store.undoCapture(now: now)) == nil)
        focus.finish(now: now.addingTimeInterval(60))
        precondition((try? store.undoCapture(now: now.addingTimeInterval(61))) == nil)
        let fresh = try plan("One\nTwo")
        let added = Set(fresh.rows.map(\.id))
        try store.applyCapture(fresh, ids: added)
        try db.mutateTasks(reason: "changed") {
            $0[$0.firstIndex(where: { $0.id == fresh.rows[0].id })!].notes = "Edited"
            return true
        }
        precondition((try? store.undoCapture(now: now)) == nil)
        let latest = try db.loadTasks()
        precondition(latest.filter { added.contains($0.id) && !$0.isDeleted }.count == 2)
    }
}

extension LogicCheck {
    private static func checkWeeklyEffort(now: Date, calendar: Calendar) {
        var planned = TaskItem(direction: "A", title: "One", estimatedMinutes: 60, dueAt: now)
        let incoming = TaskItem(direction: "B", title: "One", estimatedMinutes: 60)
        let saved = WeeklyCommitment(tasks: [planned], now: now, calendar: calendar)
        let session = FocusSession(taskID: incoming.id, taskTitle: "Private old name", direction: "Work",
                                   startedAt: now, endedAt: now.addingTimeInterval(3600), durationSeconds: 3600)
        func compare(_ history: [WeeklyCommitment], _ tasks: [TaskItem]) -> WeeklyComparison {
            WeeklyComparison(weekStart: saved.start, history: history, tasks: tasks, sessions: [session], calendar: calendar)
        }
        let unsaved = compare([], [planned, incoming])
        precondition(unsaved.actual == 3600 && unsaved.breakdown == nil && unsaved.markdown(in: .english) == nil)
        planned.completedAt = now
        planned.title = "Revised [name]\n**x**"
        let report = compare([saved], [planned, incoming])
        precondition(saved.minutes == 60 && report.latest == 60 && report.actual == 3600)
        precondition(report.added == 0 && report.changes.isEmpty)
        let effort = report.breakdown!
        precondition(effort.committedSeconds == 0 && effort.incidentalSeconds == 3600 && effort.rows.count == 2)
        precondition(effort.rows[0].id == planned.id && effort.rows[0].seconds == nil)
        precondition(effort.rows[1].id == incoming.id && effort.rows[1].seconds == 3600)
        let english = report.markdown(in: .english)!
        precondition(english.contains("Revised \\[name\\] \\*\\*x\\*\\*"))
        precondition(english.contains("Untracked · Completed") && english.contains("Incidental · Recorded 1h · Open"))
        let hidden = compare([saved], [planned])
        precondition(hidden.breakdown?.incidentalSeconds == 3600 && hidden.breakdown?.rows.last?.task == nil)
        let translated = hidden.markdown(in: .simplifiedChinese)!
        precondition(translated.contains("未计时 · 已完成") && translated.contains("任务已删除或不可用"))
        precondition(!translated.contains("Private old name"))
    }

    private static func checkWeeklyRoutines(calendar: Calendar, now: Date) throws {
        func day(_ i: Int) -> Date { calendar.date(byAdding: .day, value: i, to: now)! }
        var first = TaskItem(direction: "", title: "Private", estimatedMinutes: 30,
                             dueAt: now, recurrence: .daily, createdAt: day(-1))
        var tentative = TaskItem(direction: "", title: "After completion", estimatedMinutes: 10,
                                 dueAt: now, recurrence: .daily, createdAt: day(-1))
        tentative.recurrenceFromCompletion = true
        let tasks = [first, tentative]
        let plan = WeeklyCommitment(tasks: tasks, now: now, calendar: calendar)
        precondition(plan.routines?.count == 6 && plan.routineMinutes == 180 && plan.minutes == 220)
        let legacy = WeeklyCommitment(tasks: tasks, now: now, calendar: calendar, includeRoutines: false)
        let encoded = String(decoding: try JSONEncoder().encode([plan]), as: UTF8.self)
        let reloaded = try WeeklyCommitment.decode(encoded)
        precondition(!encoded.contains("Private") && reloaded == [plan])
        var next = TaskItem(direction: "", title: "Revised", estimatedMinutes: 45,
                            dueAt: day(8), recurrence: .daily, createdAt: now)
        next.recurrenceOriginAt = day(1)
        first.generatedNextTaskID = next.id
        first.completedAt = now
        let later = TaskItem(direction: "", title: "Revised", estimatedMinutes: 30,
                             dueAt: day(3), recurrence: .daily, createdAt: day(1))
        next.generatedNextTaskID = later.id
        next.completedAt = day(1)
        let extra = TaskItem(direction: "", title: "Revised", estimatedMinutes: 30, dueAt: day(1))
        func tracked(_ task: TaskItem, _ i: Int) -> FocusSession {
            FocusSession(taskID: task.id, taskTitle: task.title, direction: "",
                         startedAt: day(i), endedAt: day(i).addingTimeInterval(1800), durationSeconds: 1800)
        }
        func compare(_ saved: [WeeklyCommitment]) -> WeeklyComparison {
            WeeklyComparison(weekStart: plan.start, history: saved, tasks: [first, tentative, next, later, extra],
                             sessions: [tracked(next, 1), tracked(later, 3), tracked(extra, 1)], calendar: calendar)
        }
        let report = compare(reloaded)
        precondition(report.breakdown?.routineSeconds == 3600 && report.breakdown?.incidentalSeconds == 1800)
        precondition(report.actual == 5400 && report.added == 1)
        precondition(report.breakdown?.rows.first { $0.id == next.id }?.committedMinutes == 30)
        precondition(report.markdown(in: .english)!.contains("Recorded on routines 1h"))
        precondition(report.markdown(in: .simplifiedChinese)!.contains("例行已记录"))
        precondition(compare([legacy]).breakdown?.incidentalSeconds == 5400)
        // A skipped original still has its committed ID. Never count it twice.
        first.dueAt = day(1)
        precondition(plan.matchedRoutines([first])[first.id] == nil)
    }

    private static func checkProjectWeeks() throws {
        let local = DayStamp.gregorian(.gmt)
        let day = local.startOfDay(for: DayStamp.date("2027-03-01", calendar: local)!)
        func at(_ hour: Int) -> Date { day.addingTimeInterval(Double(hour) * 3600) }
        var task = TaskItem(direction: "", title: "Draft", estimatedMinutes: 60, dueAt: at(9), createdAt: day)
        let id = UUID()
        task.project = DeliveryProject(id: id, name: "Private", deadlineAt: at(10), requires: [])
        let saved = WeeklyCommitment(tasks: [task], now: at(8), calendar: local)
        let raw = String(decoding: try JSONEncoder().encode([saved]), as: UTF8.self)
        let history = try WeeklyCommitment.decode(raw)
        precondition(!raw.contains("Private") && history == [saved])
        let zero = FocusSession(taskID: task.id, taskTitle: "", direction: "",
                                startedAt: at(7), endedAt: at(7), durationSeconds: 0)
        let logged = FocusSession(taskID: task.id, taskTitle: "", direction: "",
                                  startedAt: at(6), endedAt: at(7), durationSeconds: 900)
        func report(_ sessions: [FocusSession] = []) -> WeeklyComparison {
            WeeklyComparison(weekStart: saved.start, history: history, tasks: [task], sessions: sessions,
                             calendar: local, now: at(8))
        }
        precondition(report().projects.first?.actual == nil)
        task.project?.deadlineAt = at(13)
        task.dueAt = at(11)
        let changed = report([zero])
        let row = changed.projects[0]
        precondition(row.committed == 60 && row.latest == 60 && row.actual == 0 && row.unbooked == 0)
        precondition(row.promised == at(10) && row.deadline == at(13) && row.finish == at(12) && row.late)
        precondition(changed.markdown(in: .english)!.contains("After promise"))
        precondition(changed.markdown(in: .simplifiedChinese)!.contains("晚于承诺"))
        precondition(row.promiseSeconds == 7200 && row.deadlineSeconds == -3600 && !row.currentLate)
        precondition(changed.markdown(in: .english)!.contains("Before current deadline by "))
        let revised = WeeklyCommitment(tasks: [task], now: at(8), calendar: local)
        task.project?.deadlineAt = at(10)
        func earlier(_ tasks: [TaskItem], plans: [WeeklyCommitment]) -> WeeklyComparison {
            WeeklyComparison(weekStart: saved.start, history: plans, tasks: tasks, sessions: [zero],
                             calendar: local, now: at(8))
        }
        let advanced = earlier([task], plans: [revised])
        let risk = advanced.projects[0]
        precondition(risk.promiseSeconds == -3600 && risk.deadlineSeconds == 7200 && risk.currentLate && !risk.late)
        precondition(risk.attention && advanced.markdown(in: .simplifiedChinese)!.contains("晚于当前期限"))
        let unsaved = earlier([task], plans: []).projects[0]
        precondition(unsaved.promiseSeconds == nil && unsaved.currentLate)
        var other = TaskItem(direction: "", title: "Open", estimatedMinutes: 60, dueAt: at(9), createdAt: day)
        other.project = DeliveryProject(id: UUID(), name: "Other", deadlineAt: at(9), requires: [])
        precondition(earlier([other, task], plans: []).projects.first?.id == id)
        var done = task
        done.completedAt = at(11)
        let ordered = earlier([done, other], plans: [revised]).projects
        precondition(ordered.last?.completed == true && ordered.last?.deadlineSeconds == 3600)
        precondition(ordered.last?.promiseSeconds == -7200)
        task.dueAt = at(3)
        let past = report([logged]).projects[0]
        precondition(past.latest == 60 && past.unbooked == 45 && past.finish == nil)
        precondition(past.deadlineSeconds == nil && past.promiseSeconds == nil)
        task.dueAt = nil
        let unplanned = report([logged]).projects[0]
        precondition(unplanned.latest == 0 && unplanned.actual == 900 && unplanned.unbooked == 45)
        task.project?.id = UUID()
        let moved = report([logged]).projects
        precondition(moved.count == 2 && moved.first { $0.id == id }?.actual == 900)
        precondition(moved.first { $0.id == id }?.deadlineSeconds == nil)
        precondition(moved.first { $0.id != id }?.actual == nil && moved.first { $0.id != id }?.committed == nil)
        let older = WeeklyComparison(weekStart: saved.start, history: [], tasks: [task], sessions: [],
                                     calendar: local, now: at(8))
        precondition(older.projects[0].committed == nil && older.projects[0].promised == nil)
    }

    private static func checkWeeklyCommitments() throws {
        let root = temporaryRoot("WeeklyCommitmentCheck")
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try TaskDatabase(url: root.appendingPathComponent("taskdeck.sqlite3"))
        let calendar = DayStamp.gregorian(TimeZone(identifier: "America/Los_Angeles")!)
        func stamp(_ day: Int, _ hour: Int = 8) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour))!
        }
        func load() throws -> [WeeklyCommitment] {
            let fresh = try TaskDatabase(url: db.url, readOnly: true)
            return try WeeklyCommitment.decode(fresh.weeklyCommitmentData())
        }
        let now = stamp(2)
        let draft = TaskItem(direction: "Private direction", title: "Private title", notes:"Private notes",
                            estimatedMinutes: 120, dueAt: stamp(2, 10), createdAt: stamp(1))
        var later = draft
        later.dueAt = stamp(9)
        let split = TaskItem(direction: "Work", title: "Split", estimatedMinutes: 45, dueAt: stamp(8,10),
                             plannedBlocks: [ScheduledPart(startAt: stamp(8,10), minutes: 30),
                                             ScheduledPart(startAt: stamp(9,10), minutes: 15)])
        try db.replaceTasks([draft, split], reason: "commitment-fixture")
        let state = try db.loadScheduleState()
        let snapshot = WeeklyCommitment(tasks: state.tasks, now: now, calendar: calendar)
        precondition(snapshot.minutes == 150 && snapshot.interval.duration == 167 * 3600)
        func rejected(_ candidate: WeeklyCommitment, _ day: Date, _ workspace: String?) throws {
            do {
                try candidate.save(to: db, workspace: workspace, now: day, calendar: calendar)
                preconditionFailure("A stale or duplicate commitment was written")
            } catch TaskDeckImportError.stalePreview {}
        }
        func rejectImport(_ preview: TaskDeckImportPreview) throws {
            do {
                try db.applyImport(preview)
                preconditionFailure("A stale workspace preview was accepted")
            } catch TaskDeckImportError.stalePreview {}
        }
        let fixtureData = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: state.tasks, focusSessions: [], activeFocus: nil))
        let previewBeforeSave = try db.previewImport(fixtureData)
        let backupsBeforeSave = try db.listBackups().count
        try rejected(snapshot, stamp(9), state.workspace)
        try rejected(snapshot, now, "different")
        try rejected(WeeklyCommitment(tasks: [later,split], now: now, calendar: calendar), now, state.workspace)
        try snapshot.save(to: db, workspace: state.workspace, now: now, calendar: calendar)
        try rejected(snapshot, now, state.workspace)
        try rejectImport(previewBeforeSave)
        let backupsAfterSave = try db.listBackups().count
        precondition(backupsAfterSave == backupsBeforeSave + 1)
        let unchanged = try TaskDeckFileMerge(data: fixtureData, preview: db.previewImport(fixtureData)).resolve([:])
        precondition(unchanged.before == unchanged.after)
        try db.applyImport(unchanged)
        let raw = try db.weeklyCommitmentData()!
        precondition(!raw.contains("Private") && !raw.contains("Split"))
        try db.replaceTasks([later,split], reason: "shift")
        let records = try load()
        precondition(records == [snapshot])
        let comparison = WeeklyComparison(weekStart: snapshot.start, history: records, tasks: [later,split],
                                          sessions: [], calendar: calendar)
        precondition(comparison.saved?.minutes == 150 && comparison.latest == 30 && comparison.actual == nil)
        precondition(comparison.changes.count == 1 && comparison.changes.first?.id == draft.id)
        let point = FocusSession(taskID: draft.id, taskTitle: "Old", direction: "Work",
                                  startedAt: now, endedAt: now, durationSeconds: 0)
        let missing = WeeklyComparison(weekStart: snapshot.start, history: records, tasks: [split],
                                      sessions: [point], calendar: calendar)
        precondition(missing.changes.first?.task == nil && missing.actual == 0)
        let pointRow = missing.breakdown?.rows.first { $0.id == draft.id }
        precondition(pointRow?.task == nil && pointRow?.seconds == 0)
        precondition(missing.breakdown?.rows.first { $0.id == split.id }?.seconds == nil)
        precondition(!missing.markdown(in: .english)!.contains("Old"))
        let laterWeek = WeeklyCommitment(tasks: [later,split], now: stamp(9), calendar: calendar)
        try laterWeek.save(to: db, workspace: state.workspace, now: stamp(9), calendar: calendar)
        let crossed = FocusSession(taskID: split.id, taskTitle: "Cross", direction: "Work",
                                   startedAt: stamp(8,23), endedAt: stamp(9,1), durationSeconds: 7200)
        let next = WeeklyComparison(weekStart: laterWeek.start, history: try load(), tasks: [later,split],
                                    sessions: [crossed], calendar: calendar)
        precondition(next.actual == 3600 && next.saved?.minutes == 135)
        precondition(next.breakdown?.committedSeconds == 3600 && next.breakdown?.incidentalSeconds == 0)
        checkWeeklyEffort(now: now, calendar: calendar)
        try checkWeeklyRoutines(calendar: calendar, now: now)
        precondition(next.changes.count == 2 && next.changes.allSatisfy { $0.weeks == 2 })
        for day in [16,23,30] {
            let empty = WeeklyCommitment(tasks: [later,split], now: stamp(day), calendar: calendar)
            try empty.save(to: db, workspace: state.workspace, now: stamp(day), calendar: calendar)
        }
        let retained = try load()
        precondition(retained.count == 4 && !retained.contains(snapshot) && retained.first?.minutes == 0)
        let extra = TaskItem(direction: "Work", title: "From another workspace", estimatedMinutes: 25)
        let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [extra], focusSessions: [], activeFocus: nil))
        precondition(!String(decoding: data, as: UTF8.self).contains("commitment"))
        let merge = try TaskDeckFileMerge(data:data, preview:db.previewImport(data))
        try db.applyImport(merge.resolve([:]))
        let preserved = try load()
        let merged = try db.loadScheduleState()
        precondition(preserved == retained && merged.tasks.count == 3)
        try db.applyImport(db.previewImport(data))
        let afterImport = try load()
        precondition(afterImport.isEmpty)
        let backup = try db.listBackups().first { $0.url.lastPathComponent.contains("json-import") }!
        try db.restoreBackup(at: backup.url)
        let afterRestore = try load()
        precondition(afterRestore == retained)
        // Replacing with identical contents still rotates the local workspace.
        try db.applyImport(db.previewImport(data))
        let staleMerge = try TaskDeckFileMerge(data: fixtureData, preview: db.previewImport(fixtureData)).resolve([:])
        try db.applyImport(db.previewImport(data))
        try rejectImport(staleMerge)
        let current = try db.loadScheduleState()
        precondition(current.tasks.map(\.id) == [extra.id])
    }

    @MainActor
    private static func checkDeliveryStorage() throws {
        let root = temporaryRoot("TaskDeckDelivery")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("db.sqlite3")
        let zone = DayStamp.gregorian(.gmt)
        let day = zone.startOfDay(for: DayStamp.date("2026-03-13", calendar: zone)!)
        func at(_ hour: Int, _ minutes: Int = 0) -> Date { day.addingTimeInterval(Double(hour * 60 + minutes) * 60) }
        let db = try TaskDatabase(url: url)
        let first = TaskItem(direction: "", title: "Outline", estimatedMinutes: 30, createdAt: at(1))
        let second = TaskItem(direction: "", title: "Draft", estimatedMinutes: 90, createdAt: at(2))
        let last = TaskItem(direction: "", title: "Proof", estimatedMinutes: 30, createdAt: at(3))
        let other = TaskItem(direction: "", title: "Material", estimatedMinutes: 30, dueAt: at(10,30), createdAt: at(4))
        let original = [first,second,last,other]
        try db.replaceTasks(original)
        try executeRawSQLite(at: url, sql: "ALTER TABLE tasks DROP COLUMN delivery_project; ALTER TABLE tasks DROP COLUMN series_timing; PRAGMA user_version = 10;")
        let store = TaskStore(databaseURL: url, calendar: zone)
        precondition(store.tasks == original)
        let id = UUID(), deadline = at(11,30)
        let links = [first.id:[], second.id:[first.id], last.id:[second.id]]
        var cycle = links
        cycle[first.id] = [last.id]
        do {
            try store.saveProject(id: id, name: "Article", deadlineAt: deadline, members: cycle, expected: store.tasks)
            preconditionFailure("Accepted cycle")
        } catch SmartScheduleError.invalidSelection {}
        try store.saveProject(id: id, name: "Article", deadlineAt: deadline, members: links, expected: store.tasks)
        let saved = store.tasks
        let reopened = TaskStore(databaseURL: url, calendar: zone)
        precondition(saved == reopened.tasks && saved[1].isBlocked(in: saved))
        let preview = try store.previewDelivery(id: id, startMinute: 540, endMinute: 720, busy: [], focusUntil: nil, now: at(8))
        precondition(preview.options.count == 2 && store.tasks == saved)
        do {
            _ = try store.applyDelivery(preview, index: 1, busy: [DateInterval(start:at(9),end:at(10))], focusUntil: nil, now: at(8))
            preconditionFailure("Accepted stale preview")
        } catch SmartScheduleError.stale {}
        let undo = try store.applyDelivery(preview, index: 1, busy: [], focusUntil: nil, now: at(8))
        let moved = try db.loadTasks()
        precondition(moved.map(\.dueAt) == [at(9),at(9,30),at(11),at(11,30)])
        precondition(moved[3].plannedBlocks.isEmpty)
        do {
            try store.undoDelivery(undo, busy: [], focusUntil: nil, now: at(9,5))
            preconditionFailure("Restored a project after work started")
        } catch SmartScheduleError.cannotUndo {}
        try store.undoDelivery(undo, busy: [], focusUntil: nil, now: at(8,20))
        precondition(store.tasks == saved)
        store.delete(saved[2])
        var reduced = links
        reduced.removeValue(forKey: last.id)
        let exact = deadline.addingTimeInterval(15)
        try store.saveProject(id: id, name: "Release", deadlineAt: exact, members: reduced, expected: store.tasks)
        let restored = store.restore(store.tasks[2])!
        precondition(restored.project?.name == "Release" && restored.project?.requires == [second.id])
        precondition(restored.project?.deadlineAt == exact && restored.isBlocked(in: store.tasks))
    }

    @MainActor
    private static func checkDeliveryRepair() throws {
        let root = temporaryRoot("TaskDeckDeliveryRepair")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("db.sqlite3")
        let zone = DayStamp.gregorian(.gmt)
        let day = zone.startOfDay(for: DayStamp.date("2027-03-05", calendar: zone)!)
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        func part(_ start: Int, _ minutes: Int = 30) -> ScheduledPart { ScheduledPart(startAt: at(start), minutes: minutes) }
        let id = UUID()
        func step(_ name: String, _ estimate: Int, _ start: Int, _ requires: [UUID] = []) -> TaskItem {
            var item = TaskItem(direction: "", title: name, estimatedMinutes: estimate, dueAt: at(start), createdAt: day)
            item.project = DeliveryProject(id: id, name: "Issue", deadlineAt: at(810), requires: requires)
            return item
        }
        var work = step("Draft", 60, 540)
        work.plannedBlocks = [part(540),part(600)]
        let proof = step("Proof", 30, 630, [work.id])
        let other = step("Separate task", 30, 720)
        let rules = ScheduleOptions(split: true, minimum: 15)
        let busy = [DateInterval(start: at(570), end: at(630))]
        func session(_ start: Int, _ minutes: Int) -> FocusSession {
            FocusSession(taskID: work.id, taskTitle: work.title, direction: "", startedAt: at(start),
                         endedAt: at(start + minutes), durationSeconds: minutes * 60)
        }
        func plan(_ now: Int, _ tracked: Int, _ events: [DateInterval]) -> DeliveryOption {
            DeliveryPlanner.forecast(tasks: [work,proof,other], sessions: [session(540,tracked)], active: nil,
                                     id: id, now: at(now), startMinute: 540, endMinute: 1020, busy: events,
                                     calendar: zone, rules: rules)[0]
        }
        precondition(plan(580,20,busy).reason == "review")
        precondition(plan(555,10,busy).reason == "review")
        precondition(plan(555,15,busy).parts[work.id] == [part(540),part(630)])
        precondition(plan(590,47,busy).parts[work.id] == [part(540),part(630,13)])
        work.plannedBlocks = []
        precondition(plan(555,15,[]).parts[proof.id] == [part(600)])
        let live = DeliveryPlanner.forecast(tasks: [work], sessions: [session(540,15)], active: nil, id: id,
                                            now: at(555), startMinute: 540, endMinute: 1020, busy: [], calendar: zone)[0]
        precondition(live.finish == at(600) && live.latestStart == nil)
        work.plannedBlocks = [part(540),part(600)]
        work.scheduleLocked = true
        precondition(plan(580,30,busy).reason == "locked")
        precondition(plan(580,30,[]).parts[work.id] == work.plannedBlocks)
        work.scheduleLocked = false

        let db = try TaskDatabase(url: url)
        let first = session(540,30), second = session(581,5)
        let original = [work,proof,other]
        try db.replaceTasks(original)
        try db.replaceFocus(sessions: [first], active: nil)
        let store = TaskStore(databaseURL: url, calendar: zone)
        let preview = try store.previewDelivery(id: id, startMinute: 540, endMinute: 1020, busy: busy,
                                                focusUntil: nil, now: at(580), rules: rules)
        precondition(preview.options.count == 1 && store.tasks == original)
        let choice = preview.options[0]
        precondition(choice.parts[work.id] == [part(540),part(630)] && choice.shortage == 0)
        precondition(choice.parts[proof.id] == [part(660)] && choice.parts[other.id] == [part(720)])
        let undo = try store.applyDelivery(preview, index: 0, busy: busy, focusUntil: nil, now: at(580))
        let moved = try db.loadTasks()
        precondition(moved[0].dueAt == at(540) && moved[0].plannedBlocks == [part(540),part(630)])
        do {
            try store.undoDelivery(undo, busy: busy, focusUntil: nil, now: at(640))
            preconditionFailure("Restored elapsed project work")
        } catch SmartScheduleError.cannotUndo {}
        let timer = ActiveFocus(taskID: work.id, taskTitle: work.title, direction: "", initiatedAt: at(581),
                                estimatedMinutes: 60, runningSince: at(581), accumulatedSeconds: 0)
        try db.saveActiveFocus(timer, matching: nil, reason: "repair-focus")
        try db.finishFocus(second, matching: timer)
        try store.undoDelivery(undo, busy: busy, focusUntil: nil, now: at(587))
        let sessions = try db.loadFocusSessions()
        precondition(store.tasks == original && sessions.count == 2 && sessions.contains(first) && sessions.contains(second))
    }

    private static func checkDeliveryHours() {
        let zone = DayStamp.gregorian(.gmt)
        let day = zone.startOfDay(for: DayStamp.date("2027-03-05", calendar: zone)!)
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let id = UUID()
        var work = TaskItem(direction: "", title: "Work", estimatedMinutes: 120, createdAt: day)
        var rules = ScheduleOptions(split: true, minimum: 30)
        work.project = DeliveryProject(id: id, name: "Release", deadlineAt: at(1440 + 660), requires: [])
        func plan(_ now: Int, _ busy: [DateInterval] = []) -> DeliveryOption {
            DeliveryPlanner.forecast(tasks: [work], sessions: [], active: nil, id: id, now: at(now),
                                     startMinute: 540, endMinute: 1020, busy: busy, calendar: zone, rules: rules)[0]
        }
        rules.weekdaysOnly = true
        rules.workHours.days[0] = "10:00-11:00,14:00-17:00"
        let friday = plan(960)
        precondition(friday.finish == at(3 * 1440 + 660) && friday.shortage == 60)
        rules.workHours.days[5] = "09:00-10:00"
        precondition(plan(960).finish == at(1440 + 600))
        work.estimatedMinutes = 60
        rules.lunch = true
        rules.workHours.buffer = 15
        precondition(plan(690, [DateInterval(start: at(690), end: at(780))]).finish == at(855))
        precondition(plan(690).parts[work.id]?.map(\.startAt) == [at(690),at(780)])
        rules.workHours.buffer = 0
        let busy = [DateInterval(start: at(541), end: at(571))]
        precondition(plan(480, busy).parts[work.id] == [ScheduledPart(startAt: at(571), minutes: 60)])
        let tail = [DateInterval(start: at(590), end: at(630))]
        precondition(plan(480, tail).parts[work.id]?.map(\.minutes) == [30,30])
        rules.split = false
        precondition(plan(480, tail).parts[work.id] == [ScheduledPart(startAt: at(630), minutes: 60)])
    }

    private static func checkDeliveryForecast() {
        let zone = DayStamp.gregorian(.gmt)
        let day = zone.startOfDay(for: DayStamp.date("2026-03-13", calendar: zone)!)
        func at(_ hour: Int, _ minutes: Int = 0) -> Date { day.addingTimeInterval(Double(hour * 60 + minutes) * 60) }
        let id = UUID()
        func step(_ name: String, _ minutes: Int, after: [UUID] = []) -> TaskItem {
            var item = TaskItem(direction: "", title: name, estimatedMinutes: minutes, createdAt: day)
            item.project = DeliveryProject(id: id, name: "Article", deadlineAt: at(11,30), requires: after)
            return item
        }
        var first = step("Outline", 30)
        var draft = step("Draft", 90, after: [first.id])
        var proof = step("Proofread", 30, after: [draft.id])
        var other = TaskItem(direction: "", title: "Sort material", estimatedMinutes: 30,
                             dueAt: at(10,30), createdAt: day)
        func forecast(_ records: [FocusSession] = [], busy: [DateInterval] = []) -> [DeliveryOption] {
            DeliveryPlanner.forecast(tasks: [proof, draft, other, first], sessions: records, active: nil, id: id,
                                     now: at(8), startMinute: 540, endMinute: 720, busy: busy, calendar: zone)
        }
        let result = forecast()
        precondition(result.count == 2 && result[0].finish == at(12) && result[0].latestStart == nil)
        precondition(result[0].shortage == 30 && result[0].parts[draft.id]?.map(\.minutes) == [60, 30])
        precondition(result[1].finish == at(11,30) && result[1].latestStart == at(9) && result[1].shortage == 0)
        precondition(result[1].moved == other.id && result[1].parts[other.id]?.first?.startAt == at(11,30))
        precondition(result[1].parts[proof.id]?.first?.startAt == at(11))
        first.project?.requires = [proof.id]
        precondition(forecast().first?.reason == "blocked")
        first.project?.requires = []
        first.deletedAt = at(7)
        precondition(forecast().first?.reason == "blocked")
        first.deletedAt = nil
        first.completedAt = at(8)
        other.scheduleLocked = true
        draft.availableAt = at(9,15)
        let records = [FocusSession(taskID: draft.id, taskTitle: draft.title, direction: "",
                                    startedAt: at(7), endedAt: at(7,45), durationSeconds: 2700)]
        let meeting = [DateInterval(start: at(10), end: at(10,30))]
        proof.dueAt = at(11)
        proof.scheduleLocked = true
        let locked = forecast(records, busy: meeting)
        precondition(locked.count == 1 && locked[0].finish == at(11,30) && locked[0].latestStart == at(9,15))
        precondition(locked[0].parts[first.id] == nil && locked[0].parts[draft.id]?.first?.minutes == 45)
        precondition(forecast(records + records).first?.reason == "estimate")
        draft.availableAt = at(9,16)
        precondition(forecast(records, busy: meeting).first?.reason == "capacity")
        proof.dueAt = at(10)
        precondition(forecast(records, busy: meeting).first?.reason == "locked")
    }

}

extension LogicCheck {
    @MainActor private static func checkProjectOrder() throws {
        let calendar = DayStamp.gregorian(.gmt)
        let day = calendar.startOfDay(for: DayStamp.date("2027-03-05", calendar: calendar)!)
        func at(_ minute: Int) -> Date { day.addingTimeInterval(Double(minute * 60)) }
        let id = UUID()
        var draft = TaskItem(direction: "", title: "Draft", estimatedMinutes: 30, dueAt: at(540))
        var proof = TaskItem(direction: "", title: "Proof", estimatedMinutes: 15, priority: .urgent, dueAt: at(570))
        draft.project = DeliveryProject(id: id, name: "Launch", deadlineAt: at(630), requires: [])
        proof.project = DeliveryProject(id: id, name: "Launch", deadlineAt: at(630), requires: [draft.id])
        let tasks = [draft, proof]
        func preview(_ ids: Set<UUID>, _ options: ScheduleOptions = ScheduleOptions()) -> [SmartPlacement] {
            SmartSchedule.preview(tasks: tasks, ids: ids, day: day, startMinute: 540, endMinute: 720,
                                  now: at(480), calendar: calendar, options: options)
        }
        precondition(preview([proof.id])[0].start == at(570))
        precondition(Planner.repeatReview(for: proof, at: at(510), tasks: tasks, now: at(480),
                                          calendar: calendar).violatesOrder)
        for protect in [false,true] {
            var options = ScheduleOptions()
            options.protectDeadlines = protect
            options.remaining = protect
            options.busy = [DateInterval(start: at(540), end: at(585))]
            let result = preview([draft.id,proof.id], options)
            precondition(result.first { $0.id == draft.id }?.start == at(585))
            precondition(result.first { $0.id == proof.id }?.start == at(615))
            precondition(preview([draft.id], options)[0].start == nil)
        }
        let root = temporaryRoot("OrderGuard")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("store.sqlite3")
        try TaskDatabase(url: url).replaceTasks(tasks)
        let store = TaskStore(databaseURL: url, calendar: calendar)
        let pending = try store.previewSchedule(ids: [proof.id], day: day, startMinute: 600, endMinute: 720,
                                                budgetMinutes: 480, now: at(560))
        precondition(pending.moves.first?.start == at(600))
        do {
            try store.applySchedule(pending, now: at(575))
            preconditionFailure("Accepted a preview after a prerequisite expired")
        } catch SmartScheduleError.stale {}
        let other = TaskItem(direction: "", title: "Other", estimatedMinutes: 60, priority: .urgent)
        var delivery = TaskItem(direction: "", title: "Delivery", estimatedMinutes: 45)
        delivery.project = DeliveryProject(id: id, name: "Launch", deadlineAt: at(600), requires: [])
        for protect in [false, true] {
            var options = ScheduleOptions()
            options.protectDeadlines = protect
            let plan = SmartSchedule.preview(tasks: [other, delivery], ids: [delivery.id, other.id], day: day,
                                             startMinute: 540, endMinute: 720, now: at(480), calendar: calendar, options: options)
            precondition(plan.first { $0.id == delivery.id }?.start == at(540))
        }
        for minute in [555,556] {
            let review = Planner.repeatReview(for: delivery, at: at(minute), tasks: [delivery], now: at(480), calendar: calendar)
            precondition(review.requiresApproval == (minute == 556))
        }
    }
}
