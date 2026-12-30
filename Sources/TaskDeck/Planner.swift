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

    private static func end(of task: TaskItem, starting start: Date) -> Date? {
        guard !task.isDeleted, !task.isCompleted, start.timeIntervalSince1970.isFinite,
              (TaskItem.minimumEstimatedMinutes...TaskItem.maximumEstimatedMinutes).contains(task.estimatedMinutes)
        else { return nil }
        return start.addingTimeInterval(TimeInterval(task.estimatedMinutes) * 60)
    }
}
