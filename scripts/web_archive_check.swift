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
        case "planning":
            try verifyPlanning(zone: arguments[2])
        case "records":
            try verifyRecords(URL(fileURLWithPath: arguments[2]))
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
            var dueAt, reminderAt: Date?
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
