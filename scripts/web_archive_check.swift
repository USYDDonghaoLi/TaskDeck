import Foundation

@main
struct WebArchiveCheck {
    @MainActor
    static func main() throws {
        let arguments = CommandLine.arguments
        precondition(arguments.count == 3)
        switch arguments[1] {
        case "export":
            let archive = fixture(paused: arguments[2] == "paused")
            FileHandle.standardOutput.write(try TaskDeckArchiveCodec.encode(archive))
        case "cycle":
            let source = FileHandle.standardInput.readDataToEndOfFile()
            guard case .archive(let file) = try TaskDeckArchiveCodec.decode(source) else {
                preconditionFailure("Expected a full archive")
            }
            let db = try TaskDatabase(url: URL(fileURLWithPath: arguments[2]))
            try db.replaceTasks(file.tasks)
            let tasks = try db.loadTasks()
            precondition(tasks == file.tasks)
            let output = TaskDeckArchive(tasks: tasks, focusSessions: [], activeFocus: nil)
            precondition(output.schemaVersion == file.schemaVersion)
            FileHandle.standardOutput.write(try TaskDeckArchiveCodec.encode(output))
        case "merge":
            try verifyMerge(URL(fileURLWithPath: arguments[2], isDirectory: true))
        case "planning":
            try verifyPlanning(zone: arguments[2])
        case "records":
            try verifyRecords(URL(fileURLWithPath: arguments[2]))
        case "block-source", "block-import", "block-fallback":
            try verifyHandoff(arguments[1], databaseURL: URL(fileURLWithPath: arguments[2]))
        case "delivery":
            try verifyDelivery(zone: arguments[2])
        case "timeline":
            try verifyTimeline(zone: arguments[2])
        case "verify":
            let directory = URL(fileURLWithPath: arguments[2], isDirectory: true)
            let original = try load(directory.appendingPathComponent("native.json"))
            let copy = try load(directory.appendingPathComponent("copy.json"))
            let edited = try load(directory.appendingPathComponent("edited.json"))
            let legacy = try load(directory.appendingPathComponent("legacy.json"))
            let upgraded = try load(directory.appendingPathComponent("upgraded.json"))
            precondition(legacy.tasks.allSatisfy { $0.originalEstimatedMinutes == $0.estimatedMinutes })
            precondition(legacy.tasks.allSatisfy { $0.deadlineDay == nil && $0.recurrenceInterval == 1 && !$0.recurrenceFromCompletion })
            for older in [legacy, upgraded] {
                precondition(older.tasks[0].effectiveReminderAt == older.tasks[0].dueAt)
                precondition(older.tasks[1].effectiveReminderAt == nil)
            }
            precondition(upgraded.tasks.allSatisfy { $0.deadlineDay == nil && $0.recurrenceInterval == 1 && !$0.recurrenceFromCompletion })
            precondition(upgraded.tasks[0].originalEstimatedMinutes == 25)
            precondition(upgraded.tasks[0].estimatedMinutes == 55)
            precondition(upgraded.focusSessions.last?.durationSeconds == 0)
            precondition(copy.tasks == original.tasks, "Tasks changed during web import/export")
            precondition(copy.focusGoalSeconds == original.focusGoalSeconds)
            precondition(copy.activeFocus == original.activeFocus, "Timer changed during web import/export")
            precondition(copy.focusSessions == original.focusSessions, "Focus history changed during web import/export")
            verifyEdits(edited, original: original)
        default:
            preconditionFailure("Expected export, verify, records, planning or timeline")
        }
    }

    private struct DeliveryFixture: Decodable {
        struct Busy: Decodable { let startAt, endAt: Date }
        struct Option: Decodable {
            let parts: [String: [ScheduledPart]]
            let finish, latestStart: Date?
            let moved: UUID?
            let shortage: Int
            let reason: String?
        }
        let archive: String
        let id: UUID
        let now: Date
        let start, end: Int
        let busy: [Busy]
        let options: [Option]
    }

    private static func verifyDelivery(zone: String) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let fixtures = try decoder.decode([DeliveryFixture].self, from: input)
        let calendar = DayStamp.gregorian(TimeZone(identifier: zone)!)
        for (i, fixture) in fixtures.enumerated() {
            guard case .archive(let file) = try TaskDeckArchiveCodec.decode(Data(fixture.archive.utf8)),
                  file.schemaVersion == 10 else { preconditionFailure("Expected a project archive") }
            let actual = DeliveryPlanner.forecast(tasks: file.tasks, sessions: file.focusSessions, active: file.activeFocus,
                                                  id: fixture.id, now: fixture.now, startMinute: fixture.start,
                                                  endMinute: fixture.end, busy: fixture.busy.map {
                                                      DateInterval(start: $0.startAt, end: $0.endAt)
                                                  }, calendar: calendar)
            let expected = fixture.options.map { option in
                let parts = Dictionary(uniqueKeysWithValues: option.parts.map { (UUID(uuidString: $0.key)!, $0.value) })
                return DeliveryOption(parts: parts, finish: option.finish, latestStart: option.latestStart,
                                      shortage: option.shortage, moved: option.moved, reason: option.reason)
            }
            precondition(actual == expected, "Project schedule mismatch for (zone) fixture (i)")
            if i == 0 {
                let export = TaskDeckArchive(tasks: file.tasks, focusSessions: file.focusSessions, activeFocus: file.activeFocus)
                FileHandle.standardOutput.write(try TaskDeckArchiveCodec.encode(export))
            }
        }
    }

    private struct TimelineFixture: Decodable {
        struct Block: Decodable {
            let id: UUID
            let start, end: Date
            let conflicts: [UUID]
            let column, columnCount: Int
        }
        struct Slot: Decodable {
            let minute: Int
            let instant: Date?
        }
        let day: String
        let week: [String]
        let tasks: [TaskItem]
        struct ExpectedPlan: Decodable {
            let id: UUID
            let instant: Date?
        }
        struct Review: Decodable {
            let sessions: [FocusSession]
            let ids, done, due, prior, tomorrow, tracked: [UUID]
            let seconds, planned: Int
        }
        let daily: Review
        let smart: [ExpectedPlan]
        let workHours: WorkHours
        let custom: [ExpectedPlan]
        let slots: [Slot]
        let blocks: [Block]
        let placement: Date
        let conflicts: [UUID]
    }

    private static func verifyTimeline(zone: String) throws {
        let input = FileHandle.standardInput.readDataToEndOfFile()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let fixtures = try decoder.decode([TimelineFixture].self, from: input)
        let local = DayStamp.gregorian(TimeZone(identifier: zone)!)
        for fixture in fixtures {
            let day = DayStamp.date(fixture.day, calendar: local)!
            let week = Planner.days(containing: day, week: true, calendar: local)
            precondition(week.map { DayStamp.string($0, calendar: local) } == fixture.week,
                         "Week mismatch for \(zone) \(fixture.day)")
            for item in fixture.slots {
                let slot = Planner.slot(on: day, minute: item.minute, calendar: local)
                precondition(slot == item.instant, "Slot mismatch for \(zone) \(fixture.day) \(item.minute)")
            }
            let start = local.startOfDay(for: day)
            let expectedReview = fixture.daily
            let now = local.dateInterval(of: .day, for: day)!.end.addingTimeInterval(-1)
            let daily = DailyReview(tasks: fixture.tasks, sessions: expectedReview.sessions, active: nil,
                                    now: now, calendar: local, topIDs: expectedReview.ids)
            precondition(daily.focusSeconds == expectedReview.seconds && daily.plan.plannedMinutes == expectedReview.planned)
            precondition(daily.top.map(\.id) == expectedReview.ids)
            precondition(Set(daily.completed.map(\.id)) == Set(expectedReview.done))
            precondition(Set(daily.dueToday.map(\.id)) == Set(expectedReview.due))
            precondition(Set(daily.carryover.map(\.id)) == Set(expectedReview.prior))
            precondition(daily.tomorrowIDs == Set(expectedReview.tomorrow))
            precondition(Set(daily.otherFocus.map(\.id)) == Set(expectedReview.tracked))
            let planned = SmartSchedule.preview(tasks: fixture.tasks, ids: Set(fixture.smart.map(\.id)),
                                                day: day, startMinute: 0, endMinute: 1440,
                                                now: start.addingTimeInterval(17 * 60), calendar: local)
            precondition(planned.count == fixture.smart.count)
            for (actual, expected) in zip(planned, fixture.smart) {
                precondition(actual.task.id == expected.id && actual.start == expected.instant,
                             "Schedule mismatch for \(zone) \(fixture.day) \(actual.task.title)")
            }
            let event = DateInterval(start: start.addingTimeInterval(3 * 3600), duration: 25 * 60)
            let custom = SmartSchedule.preview(tasks: fixture.tasks, ids: Set(fixture.smart.map(\.id)),
                                               day: day, startMinute: 0, endMinute: 1440,
                                               now: start.addingTimeInterval(17 * 60), calendar: local,
                                               options: ScheduleOptions(busy: [event], workHours: fixture.workHours))
            precondition(custom.count == fixture.custom.count)
            for (actual, expected) in zip(custom, fixture.custom) {
                precondition(actual.task.id == expected.id && actual.start == expected.instant,
                             "Custom hours mismatch for \(zone) \(fixture.day) \(actual.task.title)")
            }
            let blocks = Planner.blocks(tasks: fixture.tasks, on: day, calendar: local)
            precondition(blocks.count == fixture.blocks.count, "Block count mismatch for \(zone) \(fixture.day)")
            for (actual, expected) in zip(blocks, fixture.blocks) {
                precondition(actual.task.id == expected.id && actual.start == expected.start && actual.end == expected.end,
                             "Block clipping mismatch for \(zone) \(fixture.day) \(actual.task.title)")
                precondition(actual.column == expected.column && actual.columnCount == expected.columnCount,
                             "Column mismatch for \(zone) \(fixture.day) \(actual.task.title)")
                precondition(Set(actual.conflicts.map(\.id)) == Set(expected.conflicts),
                             "Conflict mismatch for \(zone) \(fixture.day) \(actual.task.title)")
            }
            let conflicts = Planner.conflicts(for: fixture.tasks[0], at: fixture.placement, tasks: fixture.tasks)
            precondition(conflicts.map(\.id) == fixture.conflicts, "Move preview mismatch for \(zone) \(fixture.day)")
        }
    }

    @MainActor
    private static func verifyHandoff(_ mode: String, databaseURL: URL) throws {
        let suite = "TaskDeckHandoffCheck-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        if mode == "block-source" {
            let first = ScheduledPart(startAt: Date(timeIntervalSince1970: 1_772_445_600), minutes: 30)
            let last = ScheduledPart(startAt: first.startAt.addingTimeInterval(7200), minutes: 60)
            let task = TaskItem(direction: "Work", title: "Brief", estimatedMinutes: 90, dueAt: first.startAt,
                                createdAt: first.startAt, plannedBlocks: [first, last])
            try TaskDatabase(url: databaseURL).replaceTasks([task], reason: "block-handoff")
            let focus = FocusStore(databaseURL: databaseURL, goalDefaults: defaults)
            precondition(focus.startBlock(task, part: last, now: last.startAt))
            let source = TaskStore(databaseURL: databaseURL)
            let block = focus.transferableBlock(tasks: source.tasks)
            let expected = focus.active!
            let now = last.startAt.addingTimeInterval(600)
            let sent = try source.exportHandoff(focusStore: focus, expected: expected, block: block, now: now)
            let saved = try source.previewImport(sent)
            precondition(saved.after.active?.isPaused == true && saved.after.sessions.count == 1)
            precondition(saved.after.sessions.first?.id == focus.sessions.first?.id && saved.focusBlock == block)
            do {
                _ = try source.exportHandoff(focusStore: focus, expected: expected, block: block, now: now)
                preconditionFailure("Accepted a stale running timer")
            } catch TaskDeckImportError.stalePreview {}
            let retried = try source.exportHandoff(focusStore: focus, expected: focus.active!, block: block)
            let second = try source.previewImport(retried)
            precondition(saved.after.sessions == second.after.sessions)
            _ = focus.finish(now: now)
            let store = TaskStore(databaseURL: databaseURL)
            let backup = try store.listBackups().first { $0.timer?.taskID == task.id && $0.timer?.isPaused == true }!
            try store.restoreBackup(backup, focusStore: focus)
        }
        let store = TaskStore(databaseURL: databaseURL)
        let focus = FocusStore(databaseURL: databaseURL, goalDefaults: defaults)
        let isBlock = mode != "block-fallback"
        if mode != "block-source" {
            let preview = try store.previewImport(FileHandle.standardInput.readDataToEndOfFile())
            precondition((preview.focusBlock != nil) == isBlock)
            try store.importArchive(preview, focusStore: focus)
        }
        let reopened = FocusStore(databaseURL: databaseURL, goalDefaults: defaults)
        precondition(reopened.active?.isPaused == true && reopened.portableGoalSeconds == 3600)
        precondition(reopened.active?.accumulatedSeconds == 600 && reopened.sessions.count == 1)
        precondition(reopened.sessions[0].durationSeconds == 600)
        if isBlock {
            let block = reopened.activeBlock!
            precondition(block.number == 2 && block.count == 2 && block.part.minutes == 60)
            precondition(reopened.blockExtension(at: block.part.end)?.target == 3900)
        } else {
            precondition(reopened.activeBlock == nil && reopened.blockExtension(at: Date()) == nil)
        }
        let ordinary = try store.exportArchive(focusStore: reopened)
        guard case .archive(let archive) = try TaskDeckArchiveCodec.decode(ordinary) else { preconditionFailure() }
        precondition(archive.focusBlock == nil && archive.focusGoalSeconds == 3600)
        FileHandle.standardOutput.write(try store.exportHandoff(focusStore: reopened, expected: reopened.active!,
                                                               block: reopened.transferableBlock(tasks: store.tasks)))
    }

    @MainActor
    private static func verifyRecords(_ databaseURL: URL) throws {
        let store = TaskStore(databaseURL: databaseURL)
        let focus = FocusStore(databaseURL: databaseURL)
        try store.importArchive(FileHandle.standardInput.readDataToEndOfFile(), focusStore: focus)
        let task = store.tasks.first { $0.title == "Manual" }!
        let record = focus.sessions.first { $0.taskID == task.id }!
        let zero = focus.sessions.first { $0.note == "Point" }!
        precondition(record.note == "From web" && record.durationSeconds == 1_801)
        let now = record.endedAt.addingTimeInterval(9_000)
        try focus.editRecord(expected: zero, note: "Preserve zero", now: now)
        let newEnd = record.endedAt.addingTimeInterval(59)
        try focus.editRecord(expected: record, start: record.startedAt, end: newEnd, note: "From Mac", now: now)
        let revised = focus.sessions.first { $0.id == record.id }!
        precondition(revised.durationSeconds == 1_860 && revised.note == "From Mac")
        let overlap = newEnd.addingTimeInterval(-1)
        do {
            try focus.addRecord(taskID: task.id, start: overlap, end: now, note: "Duplicate", now: now)
            preconditionFailure("Overlapping history was accepted")
        } catch {
            precondition(focus.sessions.count == 2)
        }
        try focus.addRecord(taskID: task.id, start: newEnd, end: now, note: "Adjacent", now: now)
        try focus.deleteRecord(expected: revised)
        precondition(focus.sessions.count == 2)
        try focus.undoLastRecordChange()
        let reopened = FocusStore(databaseURL: databaseURL)
        precondition(reopened.sessions.count == 3 && reopened.sessions.contains(revised))
        precondition(reopened.sessions.contains { $0.id == zero.id && $0.durationSeconds == 0 && $0.note == "Preserve zero" })
        FileHandle.standardOutput.write(try store.exportArchive(focusStore: reopened))
    }

    private struct PlanningFixture: Decodable {
        struct Entry: Decodable {
            var raw, title: String
            var direction, priority, deadlineDay, recurrence: String?
            var dueAt, reminderAt, availableAt: Date?
            var estimatedMinutes: Int?
            var isInbox, hasTokens: Bool
        }
        struct Slot: Decodable {
            var minutes: Int
            var ids: [UUID]
            var remaining: [Int]
        }
        struct Occurrence: Decodable {
            var task: TaskItem
            var now: Date
            var skipping: Bool
            var plan: Date
            var deadline: String
            var reminder: Date
        }
        var occurrences: [Occurrence]
        var now: Date
        var entries: [Entry]
        var deck: TaskDeckArchive
        var slots: [Slot]
    }

    private static func verifyPlanning(zone: String) throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let data = FileHandle.standardInput.readDataToEndOfFile()
        let input = try decoder.decode(PlanningFixture.self, from: data)
        var calendar = Calendar(identifier: .gregorian)
        guard let timeZone = TimeZone(identifier: zone) else { preconditionFailure("Unknown time zone") }
        calendar.timeZone = timeZone
        for test in input.occurrences {
            let next = test.task.nextOccurrence(after: test.now, calendar: calendar, skipping: test.skipping)
            precondition(next?.dueAt == test.plan && next?.deadlineDay == test.deadline && next?.reminderAt == test.reminder,
                         "Schedule mismatch in \(zone): \(test) -> \(String(describing: next))")
        }
        for item in input.entries {
            let result = QuickEntry.parse(item.raw, now: input.now, calendar: calendar)
            guard result.title == item.title, result.direction == item.direction,
                  result.priority?.rawValue == item.priority, result.estimatedMinutes == item.estimatedMinutes,
                  result.reminderAt == item.reminderAt, result.deadlineDay == item.deadlineDay,
                  result.availableAt == item.availableAt,
                  result.recurrence.rawValue == (item.recurrence ?? "none"),
                  result.dueAt == item.dueAt, result.isInbox == item.isInbox, result.hasTokens == item.hasTokens else {
                preconditionFailure("Quick entry mismatch in \(zone): \(item.raw) -> \(result) vs \(item)")
            }
        }
        for slot in input.slots {
            let result = SlotSuggestion.matches(tasks: input.deck.tasks, sessions: input.deck.focusSessions,
                                                 activeID: input.deck.activeFocus?.taskID, minutes: slot.minutes,
                                                 now: input.now, calendar: calendar)
            precondition(result.map(\.task.id) == slot.ids && result.map(\.remainingSeconds) == slot.remaining,
                         "Time slot mismatch in \(zone) for \(slot.minutes) minutes")
        }
    }

    private static func fixture(paused: Bool) -> TaskDeckArchive {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let scheduled = TaskItem(
            direction: "Design", title: "Check colors", notes: "Light & dark\nReview contrast",
            estimatedMinutes: 25, originalEstimatedMinutes: 60,
            priority: .important, dueAt: start.addingTimeInterval(3600),
            reminderEnabled: true, recurrence: paused ? .selectedDays(5) : .weekly, createdAt: start,
            subtasks: [
                Subtask(title: "Light", createdAt: start, completedAt: start.addingTimeInterval(90)),
                Subtask(title: "Dark", position: 1, createdAt: start)
            ], deadlineDay: "2027-01-20", recurrenceInterval: paused ? 1 : 3, recurrenceFromCompletion: true,
            reminderAt: start.addingTimeInterval(1_801),
            plannedBlocks: [ScheduledPart(startAt: start.addingTimeInterval(3600), minutes: 10),
                            ScheduledPart(startAt: start.addingTimeInterval(7200), minutes: 15)], scheduleLocked: true
        )
        let inbox = TaskItem(direction: "", title: "Collect ideas", estimatedMinutes: 10,
                             reminderEnabled: true, createdAt: start,
                             deadlineDay: "2028-02-29", reminderAt: start.addingTimeInterval(6_603))
        let session = FocusSession(
            taskID: scheduled.id, taskTitle: scheduled.title, direction: scheduled.direction,
            startedAt: start, endedAt: start.addingTimeInterval(120), durationSeconds: 120,
            note: "Light theme checked"
        )
        let timer = ActiveFocus(
            taskID: scheduled.id, taskTitle: scheduled.title, direction: scheduled.direction,
            initiatedAt: start, estimatedMinutes: scheduled.estimatedMinutes,
            runningSince: paused ? nil : start.addingTimeInterval(150), accumulatedSeconds: 120.25
        )
        let measuredZero = FocusSession(
            taskID: inbox.id, taskTitle: inbox.title, direction: "Planning",
            startedAt: start, endedAt: start, durationSeconds: 0
        )
        return TaskDeckArchive(
            exportedAt: start.addingTimeInterval(180), tasks: [scheduled, inbox],
            focusSessions: [session, measuredZero], activeFocus: timer, focusGoalSeconds: paused ? 600 : nil
        )
    }

    private static func load(_ file: URL) throws -> TaskDeckArchive {
        guard case .archive(let archive) = try TaskDeckArchiveCodec.decode(Data(contentsOf: file)) else {
            preconditionFailure("Expected a full archive")
        }
        precondition(archive.schemaVersion == 5, "Unexpected archive schema")
        return archive
    }

    private static func verifyEdits(_ edited: TaskDeckArchive, original: TaskDeckArchive) {
        var expected = original.tasks
        expected[0].title = "Check contrast"
        expected[0].estimatedMinutes = 45
        expected[0].plannedBlocks = []
        expected[1].reminderAt = original.exportedAt.addingTimeInterval(300)
        precondition(expected[0].originalEstimatedMinutes == 60)
        var timer = original.activeFocus
        timer?.taskTitle = expected[0].title
        timer?.estimatedMinutes = expected[0].estimatedMinutes
        precondition(edited.activeFocus == timer, "Timer did not follow the edited task")
        precondition(edited.focusSessions == original.focusSessions, "Edits changed historical records")
        precondition(edited.tasks.count == expected.count + 1, "Expected one new task")
        precondition(expected.allSatisfy(edited.tasks.contains), "Unexpected changes to existing tasks")
        guard let added = edited.tasks.first(where: { $0.title == "Review notes" }) else {
            preconditionFailure("Web-created task missing")
        }
        precondition(added == TaskItem(
            id: added.id, direction: "Planning", title: "Review notes",
            estimatedMinutes: 15, priority: .urgent, dueAt: original.exportedAt, reminderEnabled: true,
            recurrence: original.activeFocus?.runningSince == nil ? .lastWeekday : .monthly,
            createdAt: original.exportedAt, deadlineDay: "2027-02-01", recurrenceInterval: original.activeFocus?.runningSince == nil ? 1 : 2, recurrenceFromCompletion: true,
            reminderAt: original.exportedAt.addingTimeInterval(123),
            plannedBlocks: [ScheduledPart(startAt: original.exportedAt, minutes: 10)], scheduleLocked: true
        ), "Web-created task did not import as expected")
    }
}

private extension WebArchiveCheck {
    static func verifyMerge(_ directory: URL) throws {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let db = try TaskDatabase(url: folder.appendingPathComponent("test.sqlite3"))
        let native = try load(directory.appendingPathComponent("native.json"))
        let extra = TaskItem(direction: "", title: "Mac only", estimatedMinutes: 20,
                             createdAt: native.exportedAt.addingTimeInterval(0.625))
        let local = native.tasks + [extra]
        try db.replaceAll(tasks: local, sessions: native.focusSessions, active: nil)
        func preview(_ data: Data) throws -> TaskDeckFileMerge {
            try TaskDeckFileMerge(data: data, preview: db.previewImport(data))
        }
        do {
            _ = try preview(TaskDeckArchiveCodec.encode(native))
            preconditionFailure("Imported an active or paused timer")
        } catch TaskDeckMergeError.timer {}
        let bytes = FileHandle.standardInput.readDataToEndOfFile()
        let merge = try preview(bytes)
        precondition(merge.newTasks.count == 1 && merge.newSessions.count == 1 && merge.localOnly == 1)
        precondition(merge.conflicts.count == 2 && merge.identical == 2)
        do {
            _ = try merge.resolve([:])
            preconditionFailure("Unresolved conflicts must prevent a merge")
        } catch TaskDeckMergeError.unresolved {}
        let choices = Dictionary(uniqueKeysWithValues: merge.conflicts.map { ($0.id, TaskDeckFileMerge.Choice.file) })
        let subset = try merge.resolve(choices, excludingTasks: [merge.newTasks[0].id],
                                       excludingSessions: [merge.newSessions[0].id])
        precondition(subset.after.tasks.count == local.count)
        precondition(subset.after.sessions.count == native.focusSessions.count)
        do {
            _ = try merge.sharedData(subset)
            preconditionFailure("A partial selection cannot remove records from a shared file")
        } catch TaskDeckMergeError.partialWrite {}
        let applied = try merge.resolve(choices)
        precondition(applied.after.tasks.contains(where: { $0.isDeleted && $0.id == native.tasks[1].id }))
        precondition(applied.after.sessions.contains(where: { $0.note == "Checked on web" }))
        precondition(applied.after.sessions.contains(where: { $0.durationSeconds == 0 }))
        let beforeWorkspace = try db.loadScheduleState().workspace
        try db.applyImport(applied)
        let persisted = try db.loadTasks().first { $0.title == "Web only" }
        precondition(persisted?.recurrenceAnchorDay == 31 && persisted?.scheduleLocked == true)
        precondition(persisted?.plannedBlocks.map(\.minutes) == [15,15])
        let afterWorkspace = try db.loadScheduleState().workspace
        precondition(beforeWorkspace != nil && beforeWorkspace == afterWorkspace, "Merge invalidated local goals")
        let backups = try db.listBackups()
        guard let backup = backups.first(where: { $0.url.lastPathComponent.contains("-file-merge-") }) else {
            preconditionFailure("Expected a pre-merge backup")
        }
        precondition(backup.isValid && backup.taskCount == 3 && backup.focusSessionCount == 2)
        do {
            try db.applyImport(applied)
            preconditionFailure("Stale preview accepted")
        } catch TaskDeckImportError.stalePreview {}
        let output = try merge.sharedData(applied)
        let repeatMerge = try preview(output)
        let unchanged = try repeatMerge.resolve([:])
        precondition(unchanged.before == unchanged.after && repeatMerge.identical == 7)
        precondition(unchanged.after.tasks.contains(extra), "Native timestamp precision was lost")
        try db.applyImport(unchanged)
        let repeated = try db.listBackups()
        precondition(repeated.count == backups.count, "No-op import displaced a useful backup")

        let url = folder.appendingPathComponent("shared.json")
        try bytes.write(to: url)
        do {
            try TaskDeckSharedFile.update(url, expected: output, data: output)
            preconditionFailure("Changed shared file was overwritten")
        } catch TaskDeckMergeError.changed {}
        try TaskDeckSharedFile.check(url, expected: bytes)
        try TaskDeckSharedFile.update(url, expected: bytes, data: output)
        try TaskDeckSharedFile.check(url, expected: output)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let originals = files.filter { $0.lastPathComponent.hasPrefix("TaskDeck-before-merge-") }
        precondition(originals.count == 1)
        try TaskDeckSharedFile.check(originals[0], expected: bytes)
        // A second write keeps both independent originals. A stale retry keeps all three files.
        try TaskDeckSharedFile.update(url, expected: output, data: bytes)
        let laterFiles = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        let laterOriginals = laterFiles.filter { $0.lastPathComponent.hasPrefix("TaskDeck-before-merge-") }
        precondition(laterOriginals.count == 2)
        let laterOriginal = laterOriginals.first { $0 != originals[0] }!
        do {
            try TaskDeckSharedFile.update(url, expected: output, data: output)
            preconditionFailure("A stale retry changed the shared file")
        } catch TaskDeckMergeError.changed {}
        try TaskDeckSharedFile.check(originals[0], expected: bytes)
        try TaskDeckSharedFile.check(laterOriginal, expected: output)
        try TaskDeckSharedFile.check(url, expected: bytes)
        try verifyMergeGuards(db, original: native)
        try verifyFieldMerge(db, original: native, directory: directory)
        FileHandle.standardOutput.write(output)
    }
}


private extension WebArchiveCheck {
    static func verifyFieldMerge(_ db: TaskDatabase, original: TaskDeckArchive, directory: URL) throws {
        var here = original.tasks[0]
        here.estimatedMinutes = 95
        try db.replaceAll(tasks: [here], sessions: [], active: nil)
        let data = try Data(contentsOf: directory.appendingPathComponent("merge-fields.json"))
        let preview = try TaskDeckFileMerge(data: data, preview: db.previewImport(data))
        let record = preview.conflicts[0]
        precondition(record.parts == [.title, .notes, .priority, .direction, .subtasks, .plan])
        let choices: [String: TaskDeckFileMerge.Choice] = [
            record.choiceID(.title): .file, record.choiceID(.notes): .local,
            record.choiceID(.priority): .file, record.choiceID(.direction): .local,
            record.choiceID(.subtasks): .file, record.choiceID(.plan): .local
        ]
        do {
            _ = try preview.resolve([record.choiceID(.title): .file])
            preconditionFailure("Partial field decisions accepted")
        } catch TaskDeckMergeError.unresolved {}
        do {
            _ = try preview.resolve(choices.merging([record.id: .file]) { _, new in new })
            preconditionFailure("Contradictory whole and grouped decisions accepted")
        } catch TaskDeckMergeError.unresolved {}
        let mixed = try preview.resolve(choices)
        try db.applyImport(mixed)
        let rows = try db.loadTasks()
        precondition(rows == mixed.after.tasks)
        let selected = rows[0]
        precondition(selected.estimatedMinutes == 95 && selected.title == "Reviewed title")
        precondition(selected.notes == here.notes && selected.direction == here.direction)
        precondition(selected.priority == .urgent && selected.subtasks.map(\.title) == ["Review"])
        precondition(selected.scheduleLocked && selected.plannedBlocks == here.plannedBlocks)
        precondition(selected.recurrence == here.recurrence && selected.recurrenceAnchorDay == nil)
        try preview.sharedData(mixed).write(to: directory.appendingPathComponent("merged-fields.json"))

        var deleted = selected
        deleted.deletedAt = original.exportedAt
        deleted.title = "In Trash"
        let archived = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [deleted], focusSessions: [], activeFocus: nil))
        let trash = try TaskDeckFileMerge(data: archived, preview: db.previewImport(archived))
        precondition(trash.conflicts[0].parts == [.record])
        do {
            _ = try trash.resolve([trash.conflicts[0].id + "/title": .local])
            preconditionFailure("Mixed a deleted record")
        } catch TaskDeckMergeError.unresolved {}
        var loop = selected
        loop.generatedNextTaskID = loop.id
        let bad = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [loop], focusSessions: [], activeFocus: nil))
        let cycle = try TaskDeckFileMerge(data: bad, preview: db.previewImport(bad))
        do {
            _ = try cycle.resolve([cycle.conflicts[0].id: .file])
            preconditionFailure("Accepted a repeated successor loop")
        } catch TaskDeckMergeError.invalidChain {}
    }

    static func verifyMergeGuards(_ db: TaskDatabase, original: TaskDeckArchive) throws {
        for version in 0...(TaskDeckArchiveCodec.supportedSchemas.upperBound + 1) {
            let bytes = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
                schemaVersion: version, tasks: original.tasks, focusSessions: [], activeFocus: nil
            ))
            do {
                _ = try db.previewImport(bytes)
                precondition(TaskDeckArchiveCodec.supportedSchemas.contains(version), "Unknown archive schema accepted")
            } catch TaskDeckImportError.unsupportedSchema {
                precondition(!TaskDeckArchiveCodec.supportedSchemas.contains(version), "Supported archive rejected")
            }
        }

        let date = original.exportedAt
        var parent = TaskItem(direction: "", title: "Recurring", estimatedMinutes: 10,
                              dueAt: date, recurrence: .daily, createdAt: date)
        let left = TaskItem(direction: "", title: "First next", estimatedMinutes: 10,
                            dueAt: date.addingTimeInterval(86400), recurrence: .daily, createdAt: date)
        var right = TaskItem(direction: "", title: "Second next", estimatedMinutes: 10,
                             dueAt: left.dueAt, recurrence: .daily, createdAt: date)
        var incoming = parent
        incoming.completedAt = date
        incoming.generatedNextTaskID = right.id
        func preview() throws -> TaskDeckFileMerge {
            let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
                tasks: [incoming, right], focusSessions: [], activeFocus: nil
            ))
            return try TaskDeckFileMerge(data: data, preview: db.previewImport(data))
        }
        let initial = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [parent], focusSessions: [], activeFocus: nil))
        let oldWorkspace = try db.loadScheduleState().workspace
        try db.applyImport(db.previewImport(initial))
        let newWorkspace = try db.loadScheduleState().workspace
        precondition(oldWorkspace != newWorkspace, "Replacement must invalidate local goals")
        let single = try preview()
        _ = try single.resolve([single.conflicts[0].id: .file])
        do {
            _ = try single.resolve([single.conflicts[0].id: .file], excludingTasks: [right.id])
            preconditionFailure("Discarded the selected successor")
        } catch TaskDeckMergeError.incompleteSeries {}
        let kept = try single.resolve([single.conflicts[0].id: .local], excludingTasks: [right.id])
        precondition(kept.before == kept.after)
        let past = FocusSession(taskID: parent.id, taskTitle: parent.title, direction: "",
                                startedAt: date, endedAt: date.addingTimeInterval(540), durationSeconds: 540)
        let prior = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [parent], focusSessions: [past], activeFocus: nil))
        let history = try TaskDeckFileMerge(data: prior, preview: db.previewImport(prior))
        let skipped = try history.resolve([:], excludingSessions: [past.id])
        try db.applyImport(skipped)
        let untouched = try db.loadFocusSessions()
        precondition(untouched.isEmpty, "Skipped history was restored")
        let selected = try history.resolve([:])
        precondition(selected.after.sessions.map(\.durationSeconds) == [540])
        let repeated = try TaskDeckFileMerge(data: prior, preview: TaskDeckImportPreview(data: prior, before: selected.after))
        let noChange = try repeated.resolve([:])
        precondition(noChange.after == selected.after, "Repeated restore counted the same record twice")
        precondition(repeated.historyWarnings([:]).isEmpty)
        func segment(_ offset: Int) -> FocusSession {
            FocusSession(taskID: parent.id, taskTitle: parent.title, direction: "",
                         startedAt: date.addingTimeInterval(Double(offset)),
                         endedAt: date.addingTimeInterval(Double(offset + 540)), durationSeconds: 540)
        }
        let duplicate = segment(0), overlap = segment(300), adjacent = segment(540)
        let additions = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
            tasks: [parent], focusSessions: [duplicate, overlap, adjacent], activeFocus: nil))
        let warned = try TaskDeckFileMerge(data: additions, preview: TaskDeckImportPreview(data: additions, before: selected.after))
        let warnings = warned.historyWarnings([:])
        precondition(warnings.count == 2 && warnings[duplicate.id]?.duplicate == true)
        precondition(warnings[overlap.id]?.duplicate == false && warnings[adjacent.id] == nil)
        do {
            _ = try warned.resolve([:])
            preconditionFailure("Accepted a conflicting file-only interval")
        } catch TaskDeckMergeError.overlap {}
        let onlyAdjacent = try warned.resolve([:], excludingSessions: [duplicate.id, overlap.id])
        precondition(onlyAdjacent.after.sessions.map(\.id) == [past.id, adjacent.id])
        do {
            _ = try single.resolve([single.conflicts[0].id: .local])
            preconditionFailure("Orphaned repeat branch accepted")
        } catch TaskDeckMergeError.splitSeries {}
        parent.generatedNextTaskID = left.id
        parent.completedAt = date
        try db.replaceTasks([parent, left])
        let split = try preview()
        for side in [TaskDeckFileMerge.Choice.local, .file] {
            do {
                _ = try split.resolve([split.conflicts[0].id: side])
                preconditionFailure("Two live successors accepted")
            } catch TaskDeckMergeError.splitSeries {}
        }
        right.deletedAt = date
        let corrected = try preview()
        let result = try corrected.resolve([corrected.conflicts[0].id: .local])
        precondition(result.after.tasks.count == 3)
        precondition(result.after.tasks.filter { !$0.isDeleted && !$0.isCompleted }.map(\.id) == [left.id])
    }
}
