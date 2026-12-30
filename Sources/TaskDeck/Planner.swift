import Foundation

fileprivate struct PlanSlice: Equatable, Sendable {
    let task: TaskItem
    let start: Date
    let end: Date
}

struct PlanBlock: Identifiable, Equatable, Sendable {
    var id: UUID { task.id }
    let task: TaskItem
    let start: Date
    let end: Date
    let column: Int
    let columnCount: Int
    fileprivate let group: ArraySlice<PlanSlice>

    // All blocks in a connected group share the same immutable slices.
    // A dense day need not store a separate task copy for every pair.
    var hasConflicts: Bool { group.count > 1 }
    var conflicts: [TaskItem] {
        group.compactMap { other in
            guard other.task.id != id, other.start < end, other.end > start else { return nil }
            return other.task
        }
    }
}

enum Planner {
    private static let utc = DayStamp.gregorian(.gmt)

    static func days(containing date: Date, week: Bool, calendar: Calendar = .current) -> [Date] {
        let local = DayStamp.gregorian(calendar.timeZone)
        guard supportedDay(date, in: local) else { return [] }
        guard week else { return [local.startOfDay(for: date)] }

        // Advance civil labels in UTC so a missing local day cannot duplicate
        // the next day or bring the following Monday into this week.
        let fields: Set<Calendar.Component> = [.year, .month, .day]
        let distanceFromMonday = (local.component(.weekday, from: date) + 5) % 7
        guard let anchor = utc.date(from: local.dateComponents(fields, from: date)) else { return [] }
        return (0..<7).compactMap { index in
            guard let civil = utc.date(byAdding: .day, value: index - distanceFromMonday, to: anchor) else { return nil }
            let label = utc.dateComponents(fields, from: civil)
            guard let day = local.date(from: label), supportedDay(day, in: local),
                  local.dateComponents(fields, from: day) == label else { return nil }
            return local.startOfDay(for: day)
        }
    }

    /// A wall-clock minute can be missing at a spring transition. The first
    /// occurrence of a repeated minute is the deterministic drop destination.
    static func slot(on day: Date, minute: Int, calendar: Calendar = .current) -> Date? {
        let local = DayStamp.gregorian(calendar.timeZone)
        guard supportedDay(day, in: local), (0..<1_440).contains(minute) else { return nil }
        var fields = local.dateComponents([.year, .month, .day], from: day)
        fields.hour = minute / 60
        fields.minute = minute % 60
        guard let date = local.date(from: fields), supportedDay(date, in: utc),
              local.dateComponents([.year, .month, .day, .hour, .minute], from: date) == fields else { return nil }
        return date
    }

    static func canPlace(_ task: TaskItem, at start: Date, calendar: Calendar = .current) -> Bool {
        let local = DayStamp.gregorian(calendar.timeZone)
        guard TaskItem.hasTitle(task.title), task.hasValidScheduleFields,
              task.dueAt?.timeIntervalSince1970 != start.timeIntervalSince1970,
              let end = end(of: task, starting: start) else { return false }
        let last = end.addingTimeInterval(-1)
        return supportedDay(start, in: local) && supportedDay(start, in: utc)
            && supportedDay(last, in: local) && supportedDay(last, in: utc)
    }

    /// Only visible slices participate in this day's layout. A block ending at
    /// another's start releases its column before the next block is placed.
    static func blocks(tasks: [TaskItem], on day: Date, calendar: Calendar = .current) -> [PlanBlock] {
        let local = DayStamp.gregorian(calendar.timeZone)
        guard supportedDay(day, in: local), let bounds = local.dateInterval(of: .day, for: day) else { return [] }
        let slices = tasks.compactMap { task -> PlanSlice? in
            guard let start = task.dueAt, start < bounds.end,
                  let end = end(of: task, starting: start), end > bounds.start else { return nil }
            return PlanSlice(task: task, start: max(start, bounds.start), end: min(end, bounds.end))
        }.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end > $1.end }
            return $0.task.id.uuidString < $1.task.id.uuidString
        }

        // Sweep end events alongside the sorted starts. Reuse the lowest free
        // column, then apply the group's peak width to every connected block.
        let endings = slices.indices.sorted { slices[$0].end < slices[$1].end }
        var ended = 0
        var free = IndexSet()
        var columns = [Int](repeating: 0, count: slices.count)
        var width = 0
        var blocks = [PlanBlock]()
        blocks.reserveCapacity(slices.count)
        func finishGroup(before stop: Int) {
            let group = slices[blocks.count..<stop]
            for i in group.indices {
                let slice = group[i]
                blocks.append(PlanBlock(task: slice.task, start: slice.start, end: slice.end,
                                        column: columns[i], columnCount: width, group: group))
            }
        }
        for i in slices.indices {
            while ended < i, slices[endings[ended]].end <= slices[i].start {
                free.insert(columns[endings[ended]])
                ended += 1
            }
            if ended == i {
                finishGroup(before: i)
                free.removeAll()
                width = 0
            }
            if let first = free.first {
                columns[i] = first
                free.remove(first)
            } else {
                columns[i] = width
                width += 1
            }
        }
        finishGroup(before: slices.endIndex)
        return blocks
    }

    /// Confirmation covers the entire proposed interval, including conflicts
    /// outside the day or week currently in view.
    static func conflicts(for task: TaskItem, at start: Date, tasks: [TaskItem]) -> [TaskItem] {
        guard let finish = end(of: task, starting: start) else { return [] }
        return tasks.filter { other in
            guard other.id != task.id, let from = other.dueAt, from < finish,
                  let to = end(of: other, starting: from) else { return false }
            return start < to
        }.sorted {
            if let left = $0.dueAt, let right = $1.dueAt, left != right { return left < right }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    private static func supportedDay(_ date: Date, in calendar: Calendar) -> Bool {
        date.timeIntervalSince1970.isFinite && calendar.component(.era, from: date) == 1
            && (1583...9999).contains(calendar.component(.year, from: date))
    }

    fileprivate static func end(of task: TaskItem, starting start: Date) -> Date? {
        guard !task.isDeleted, !task.isCompleted, start.timeIntervalSince1970.isFinite,
              (TaskItem.minimumEstimatedMinutes...TaskItem.maximumEstimatedMinutes).contains(task.estimatedMinutes)
        else { return nil }
        return start.addingTimeInterval(TimeInterval(task.estimatedMinutes) * 60)
    }
}

struct SmartPlacement: Identifiable, Equatable, Sendable {
    let task: TaskItem
    let start: Date?
    var id: UUID { task.id }
    var moves: Bool { start != nil && start != task.dueAt }
}

// A daily selection is local to this installation. No task fields or archive
// data change when the user chooses a priority for the day.
struct DailyTopPicks: Codable, Equatable, Sendable {
    static let key = "TaskDeck.dailyTopPicks.v1"
    static let limit = 3
    let day: String
    let workspace: String?
    private(set) var ids: [UUID] = []

    init(day: String, workspace: String?, tasks: [TaskItem], defaults: UserDefaults = .standard) {
        self.day = day
        self.workspace = workspace
        guard let data = defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.day == day, saved.workspace == workspace else { return }
        let visible = Set(tasks.lazy.filter { !$0.isDeleted }.map(\.id))
        for id in saved.ids where visible.contains(id) && !ids.contains(id) {
            ids.append(id)
            if ids.count == Self.limit { break }
        }
    }

    @discardableResult
    mutating func toggle(_ task: TaskItem, defaults: UserDefaults = .standard) -> Bool {
        var next = self
        if let index = ids.firstIndex(of: task.id) {
            next.ids.remove(at: index)
        } else {
            guard !task.isCompleted, !task.isDeleted, ids.count < Self.limit else { return false }
            next.ids.append(task.id)
        }
        guard let data = try? JSONEncoder().encode(next) else { return false }
        defaults.set(data, forKey: Self.key)
        self = next
        return true
    }
}

struct DailyReview: Sendable {
    struct FocusRow: Identifiable, Sendable {
        let id: UUID
        let title: String
        let seconds: Int?
        let estimatedMinutes: Int?
    }

    let plan: DailyPlan
    let open: [TaskItem]
    let carryover: [TaskItem]
    let pastDeadline: [TaskItem]
    let dueToday: [TaskItem]
    let top: [TaskItem]
    let completed: [TaskItem]
    let completedRows: [FocusRow]
    let otherFocus: [FocusRow]
    let focusSeconds: Int
    let tomorrowIDs: Set<UUID>

    var topCompleted: Int { top.lazy.filter(\.isCompleted).count }

    init(tasks: [TaskItem], sessions: [FocusSession], active: ActiveFocus?, now: Date, calendar: Calendar,
         topIDs: [UUID] = [], budgetMinutes: Int = DailyPlan.defaultBudget) {
        let local = DayStamp.gregorian(calendar.timeZone)
        let today = DayStamp.string(now, calendar: local)
        let start = local.startOfDay(for: now)
        let end = local.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86_400)
        let interval = local.dateInterval(of: .day, for: now) ?? DateInterval(start: start, end: end)
        plan = DailyPlan(tasks: tasks, on: now, calendar: local, budgetMinutes: budgetMinutes)
        open = tasks.filter { !$0.isCompleted && !$0.isDeleted }.sorted(by: SmartSchedule.ordered)
        carryover = open.filter { ($0.dueAt ?? .distantFuture) < interval.start }
        pastDeadline = open.filter { ($0.deadlineDay ?? "9999-12-31") < today }
        dueToday = open.filter { $0.deadlineDay == today }
        tomorrowIDs = Set(open.compactMap { task in
            guard task.id != active?.taskID, let date = task.dueAt, date < interval.end else { return nil }
            return task.id
        })
        let index = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        var seen = Set<UUID>()
        top = Array(topIDs.compactMap { id -> TaskItem? in
            guard let task = index[id], !task.isDeleted, seen.insert(id).inserted else { return nil }
            return task
        }.prefix(DailyTopPicks.limit))
        completed = tasks.filter { task in
            guard !task.isDeleted, let date = task.completedAt else { return false }
            return date >= interval.start && date < interval.end
        }.sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }

        // Measured zero and missing records have different meanings. A paused
        // timer's saved segments are already in history, so count only its live tail.
        var seconds: [UUID: Int] = [:]
        var titles: [UUID: String] = [:]
        for record in sessions {
            guard let slice = record.clipped(to: interval) else { continue }
            seconds[record.taskID, default: 0] += slice.durationSeconds
            if titles[record.taskID] == nil { titles[record.taskID] = record.taskTitle }
        }
        if let active, let running = active.runningSince, running <= now {
            seconds[active.taskID, default: 0] += Int(now.timeIntervalSince(max(interval.start, running)))
            titles[active.taskID] = active.taskTitle
        }
        focusSeconds = seconds.values.reduce(0, +)
        func row(_ id: UUID) -> FocusRow {
            FocusRow(id: id, title: index[id]?.title ?? titles[id] ?? "",
                     seconds: seconds[id], estimatedMinutes: index[id]?.estimatedMinutes)
        }
        completedRows = completed.map { row($0.id) }
        let finished = Set(completed.map(\.id))
        otherFocus = seconds.keys.filter { !finished.contains($0) }.map(row).sorted {
            if $0.seconds != $1.seconds { return ($0.seconds ?? 0) > ($1.seconds ?? 0) }
            return $0.id.uuidString < $1.id.uuidString
        }
    }
}

enum SmartSchedule {
    static let startKey = "TaskDeck.workStartMinute"
    static let endKey = "TaskDeck.workEndMinute"
    static let defaultStart = 9 * 60
    static let defaultEnd = 18 * 60

    static func ordered(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.priority != rhs.priority { return lhs.priority.sortOrder > rhs.priority.sortOrder }
        if lhs.deadlineDay != rhs.deadlineDay {
            guard let a = lhs.deadlineDay else { return false }
            guard let b = rhs.deadlineDay else { return true }
            return a < b
        }
        if lhs.dueAt != rhs.dueAt {
            guard let a = lhs.dueAt else { return false }
            guard let b = rhs.dueAt else { return true }
            return a < b
        }
        return lhs.id.uuidString.lowercased() < rhs.id.uuidString.lowercased()
    }

    static func validHours(start: Int, end: Int) -> Bool {
        start >= 0 && end <= 1_440 && start < end && start % 15 == 0 && end % 15 == 0
    }

    static func preview(tasks: [TaskItem], ids: Set<UUID>, day: Date, startMinute: Int, endMinute: Int,
                        now: Date, calendar: Calendar) -> [SmartPlacement] {
        let selected = tasks.filter { ids.contains($0.id) && !$0.isDeleted && !$0.isCompleted }.sorted(by: ordered)
        guard !selected.isEmpty else { return [] }
        let local = DayStamp.gregorian(calendar.timeZone)
        let unavailable = { selected.map { SmartPlacement(task: $0, start: nil) } }
        guard validHours(start: startMinute, end: endMinute), day.timeIntervalSince1970.isFinite,
              let bounds = local.dateInterval(of: .day, for: day),
              let limit = endMinute == 1_440 ? bounds.end : Planner.slot(on: day, minute: endMinute, calendar: local)
        else { return unavailable() }
        // Use local quarter hours, but measure the full task duration in elapsed seconds.
        let starts = stride(from: startMinute, to: endMinute, by: 15).compactMap {
            Planner.slot(on: day, minute: $0, calendar: local)
        }.filter { $0 >= now && $0 < limit }
        guard let first = starts.first else { return unavailable() }
        var occupied: [UUID: DateInterval] = [:]
        for task in tasks {
            guard let start = task.dueAt, start < limit,
                  let end = Planner.end(of: task, starting: start), end > first else { continue }
            occupied[task.id] = DateInterval(start: start, end: end)
        }
        func place(_ task: TaskItem) -> SmartPlacement {
            // Keep every original booking until its own move succeeds. A failed
            // placement must still block later choices, including overnight work.
            for start in starts {
                guard let finish = Planner.end(of: task, starting: start), finish <= limit else { break }
                if occupied.contains(where: { id, span in
                    id != task.id && span.start < finish && start < span.end
                }) { continue }
                guard start == task.dueAt || Planner.canPlace(task, at: start, calendar: local) else { continue }
                occupied[task.id] = DateInterval(start: start, end: finish)
                return SmartPlacement(task: task, start: start)
            }
            return SmartPlacement(task: task, start: nil)
        }
        var result = selected.map(place)
        // A later successful move may have freed an earlier candidate's only slot.
        while true {
            var changed = false
            for index in result.indices where result[index].start == nil {
                result[index] = place(selected[index])
                if result[index].start != nil { changed = true }
            }
            if !changed { return result }
        }
    }
}
