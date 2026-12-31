import Foundation

fileprivate struct PlanSlice: Equatable, Sendable {
    let task: TaskItem
    let start: Date
    let end: Date
}

struct PlanBlock: Identifiable, Equatable, Sendable {
    var id: UUID { task.id }
    var renderID: String { "\(task.id)@\(start.timeIntervalSince1970)" }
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

struct RepeatReservation: Identifiable, Equatable {
    let task: TaskItem
    let start: Date
    let end: Date
    var id: String { "\(task.id)@\(start.timeIntervalSince1970)" }
}

enum Planner {
    static func repeats(_ tasks: [TaskItem], in bounds: DateInterval, now: Date, calendar: Calendar) -> [RepeatReservation] {
        var result = [RepeatReservation]()
        for task in tasks where !task.isCompleted && !task.isDeleted && task.generatedNextTaskID == nil && task.recurrence != .none {
            guard let due = task.dueAt else { continue }
            let duration = Double(task.estimatedMinutes) * 60
            var after = max(now,due)
            if !task.recurrenceFromCompletion { after = max(after,bounds.start.addingTimeInterval(-duration)) }
            while after < bounds.end, let next = task.nextOccurrence(after: after, calendar: calendar),
                  next.dueAt > after, next.dueAt < bounds.end {
                let end = next.dueAt.addingTimeInterval(duration)
                if end > bounds.start {
                    result.append(RepeatReservation(task: task,start: next.dueAt,end: end))
                }
                if task.recurrenceFromCompletion { break }
                after = next.dueAt
            }
        }
        return result
    }

    struct Overlap: Equatable {
        enum Source: Equatable {
            case task(UUID, String)
            case calendar
            case focus(UUID, Date)
        }
        let source: Source
        let minutes: Int
    }

    struct RepeatReview: Equatable {
        let hits: [RepeatReservation]
        var alternative: Date?
        var details: [Overlap] = []
        var waiting = false
        var violatesOrder = false
        var deliveryRisk: DeliveryProject?
        var calendarUnavailable = false
        var proposed: DateInterval?
        var calendarSpans: [DateInterval] = []
        var firm: [RepeatReservation] { hits.filter { !$0.task.recurrenceFromCompletion } }
        var requiresApproval: Bool { !firm.isEmpty || !details.isEmpty || waiting || violatesOrder || deliveryRisk != nil || calendarUnavailable }

        func minutes(for hit: RepeatReservation) -> Int {
            guard let proposed else { return 0 }
            return Int(ceil(min(hit.end, proposed.end).timeIntervalSince(max(hit.start, proposed.start)) / 60))
        }
    }

    // Suggestions and warnings use the same half-open intervals. Only the
    // remaining time of another running countdown reserves an extra span.
    static func repeatReview(for task: TaskItem, at start: Date, tasks: [TaskItem], busy: [DateInterval] = [],
                             now: Date = Date(), calendar: Calendar = .current, activeID: UUID? = nil,
                             focusUntil: Date? = nil) -> RepeatReview {
        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
        let dayEnd = calendar.dateInterval(of: .day, for: start)?.end ?? end
        let bounds = DateInterval(start: start, end: max(end, dayEnd))
        let others = tasks.filter { $0.id != task.id && !$0.isDeleted && !$0.isCompleted }
        let holds = repeats(others, in: bounds, now: now, calendar: calendar)
        let hits = holds.filter { $0.start < end && $0.end > start }
        var review = RepeatReview(hits: hits, waiting: task.isWaiting(at: start), proposed: DateInterval(start: start, end: end))
        let limits = SmartSchedule.dependencies(task, tasks, moving: [], now: now) { $0.scheduleParts }
        review.violatesOrder = start < limits.earliest || end > limits.latest
        if let project = task.project, end > project.deadlineAt { review.deliveryRisk = project }
        func overlap(_ from: Date, _ to: Date) -> TimeInterval {
            max(0, min(end, to).timeIntervalSince(max(start, from)))
        }
        func record(_ source: Overlap.Source, _ seconds: TimeInterval) {
            guard seconds > 0 else { return }
            review.details.append(Overlap(source: source, minutes: Int(ceil(seconds / 60))))
        }
        var obstacles = busy
        for other in others {
            var seconds: TimeInterval = 0
            for part in other.scheduleParts where part.end > start && part.startAt < bounds.end {
                obstacles.append(DateInterval(start: part.startAt, end: part.end))
                seconds += overlap(part.startAt, part.end)
            }
            record(.task(other.id, other.title), seconds)
        }
        var cursor = start, occupied: TimeInterval = 0
        for span in busy.sorted(by: { $0.start < $1.start }) where span.start < end && span.end > start {
            occupied += overlap(max(cursor,span.start),span.end)
            cursor = max(cursor,span.end)
            review.calendarSpans.append(span)
        }
        record(.calendar, occupied)
        if let activeID, activeID != task.id, let focusUntil, focusUntil > now {
            obstacles.append(DateInterval(start: now, end: focusUntil))
            record(.focus(activeID, focusUntil), overlap(now,focusUntil))
        }
        guard review.requiresApproval, end <= dayEnd else { return review }
        for hold in holds where !hold.task.recurrenceFromCompletion {
            obstacles.append(DateInterval(start: hold.start, end: hold.end))
        }
        for minute in stride(from: 0, to: 1440, by: 15) {
            guard let candidate = slot(on: start, minute: minute, calendar: calendar),
                  candidate > start, candidate >= now, !task.isWaiting(at: candidate) else { continue }
            let finish = candidate.addingTimeInterval(Double(task.estimatedMinutes) * 60)
            guard finish <= dayEnd && finish <= limits.latest && finish <= (task.project?.deadlineAt ?? .distantFuture) else { break }
            if candidate < limits.earliest { continue }
            if !obstacles.contains(where: { $0.start < finish && $0.end > candidate }) {
                review.alternative = candidate
                break
            }
        }
        return review
    }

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
        guard !task.scheduleLocked, task.plannedBlocks.isEmpty, TaskItem.hasTitle(task.title), task.hasValidScheduleFields,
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
        let slices = tasks.flatMap { task -> [PlanSlice] in
            guard !task.isDeleted, !task.isCompleted else { return [] }
            return task.scheduleParts.compactMap { part in
                guard part.startAt < bounds.end, part.end > bounds.start else { return nil }
                return PlanSlice(task: task, start: max(part.startAt, bounds.start), end: min(part.end, bounds.end))
            }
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
        let proposed = start == task.dueAt ? task.scheduleParts : [ScheduledPart(startAt: start, minutes: task.estimatedMinutes)]
        guard finish > start else { return [] }
        return tasks.filter { other in
            guard other.id != task.id, !other.isDeleted, !other.isCompleted else { return false }
            return other.scheduleParts.contains { part in
                proposed.contains { $0.startAt < part.end && part.startAt < $0.end }
            }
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
    var start: Date?
    var id: UUID { task.id }
    var plannedBlocks: [ScheduledPart] = []
    var fullyTracked = false
    var held = false
    var affectedParts: [ScheduledPart] = []

    func changesAreFuture(at now: Date) -> Bool {
        let changed = Set(task.scheduleParts).symmetricDifference(projected.scheduleParts)
        return changed.allSatisfy { $0.startAt > now }
    }

    var moves: Bool { start != nil && (start != task.dueAt || plannedBlocks != task.plannedBlocks) }
    var projected: TaskItem {
        guard let start else { return task }
        var result = task
        result.moveOccurrence(to: start)
        result.plannedBlocks = plannedBlocks
        return result
    }
}

// Device-only settings. Day zero is Monday. A blank inherits the existing
// shared hours, while a single dash closes the day.
struct WorkHours: Codable, Equatable, Sendable {
    static let key = "TaskDeck.workHours.v1"
    var days = Array(repeating: "", count: 7)
    var preferred: [String: String] = [:]
    var buffer = 0

    static func parse(_ raw: String, allowClosed: Bool = true) -> [Range<Int>]? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || (allowClosed && value == "-") { return [] }
        guard value.utf8.count <= 256 else { return nil }
        func clock(_ token: Substring) -> Int? {
            let components = token.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
            guard components.count == 2, (1...2).contains(components[0].count), components[1].count == 2,
                  components.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
                  let h = Int(components[0]), let m = Int(components[1]), m < 60 else { return nil }
            return h * 60 + m
        }
        let normalized = value.replacingOccurrences(of: "，", with: ",").replacingOccurrences(of: "：", with: ":")
            .replacingOccurrences(of: "–", with: "-")
        var result = [Range<Int>]()
        for pair in normalized.split(separator: ",", omittingEmptySubsequences: false) {
            let points = pair.split(separator: "-", omittingEmptySubsequences: false)
            guard points.count == 2, let a = clock(points[0]), let b = clock(points[1]),
                  SmartSchedule.validHours(start: a, end: b), a >= result.last?.upperBound ?? 0 else { return nil }
            if let previous = result.last, previous.upperBound == a { result[result.count-1] = previous.lowerBound..<b }
            else { result.append(a..<b) }
        }
        return result
    }

    var valid: Bool {
        days.count == 7 && days.allSatisfy { Self.parse($0) != nil }
            && preferred.allSatisfy { !$0.key.isEmpty && Self.parse($0.value, allowClosed: false) != nil }
            && (0...60).contains(buffer)
    }

    func windows(on day: Date, calendar: Calendar) -> [Range<Int>]? {
        let index = (calendar.component(.weekday, from: day) + 5) % 7
        let raw = days[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : Self.parse(raw)
    }

    func outside(_ part: ScheduledPart, calendar: Calendar) -> Bool {
        guard let ranges = windows(on: part.startAt, calendar: calendar) else { return false }
        return !ranges.contains { range in
            guard let start = Planner.slot(on: part.startAt, minute: range.lowerBound, calendar: calendar),
                  let end = Self.end(range, on: part.startAt, calendar: calendar) else { return false }
            return part.startAt >= start && part.end <= end
        }
    }

    static func end(_ range: Range<Int>, on day: Date, calendar: Calendar) -> Date? {
        range.upperBound == 1440 ? calendar.dateInterval(of: .day, for: day)?.end
            : Planner.slot(on: day, minute: range.upperBound, calendar: calendar)
    }

    static func load(_ data: Data) -> WorkHours {
        guard let value = try? JSONDecoder().decode(Self.self, from: data), value.valid else { return WorkHours() }
        return value
    }
}

struct ScheduleOptions: Equatable, Sendable {
    var days = 1
    var weekdaysOnly = false
    var lunch = false
    var lunchStart = 720
    var lunchEnd = 780
    var remaining = false
    var split = false
    var minimum = 15
    var maximum = 120
    var reserveRepeats = true
    var protectDeadlines = false
    var busy: [DateInterval] = []
    var focusUntil: Date?
    var workHours = WorkHours()

    func occupied(at now: Date) -> [DateInterval] {
        let padding = Double(workHours.buffer) * 60
        let calendarBusy = busy.map { DateInterval(start: $0.start, end: $0.end.addingTimeInterval(padding)) }
        guard let focusUntil, focusUntil > now else { return calendarBusy }
        return calendarBusy + [DateInterval(start: now, end: focusUntil)]
    }

    var valid: Bool {
        workHours.valid && (1...14).contains(days) && (!lunch || SmartSchedule.validHours(start: lunchStart, end: lunchEnd))
            && (!split || (minimum >= 15 && minimum <= maximum && maximum <= 1_440
                && minimum % 15 == 0 && maximum % 15 == 0))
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
        carryover = open.filter { ($0.lastPlanStart ?? .distantFuture) < interval.start }
        pastDeadline = open.filter { ($0.deadlineDay ?? "9999-12-31") < today }
        dueToday = open.filter { $0.deadlineDay == today }
        tomorrowIDs = Set(open.compactMap { task in
            guard !task.scheduleLocked, task.id != active?.taskID, let date = task.lastPlanStart, date < interval.end else { return nil }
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

    // A started split plan must never be rebuilt from the full estimate.
    private static func held(_ task: TaskItem, now: Date, options: ScheduleOptions) -> Bool {
        guard task.dueAt != nil else { return false }
        if task.plannedBlocks.count > 1, task.plannedBlocks[0].startAt <= now { return true }
        if options.protectDeadlines {
            return task.scheduleParts.contains { $0.startAt <= now }
                || (task.recurrence != .none && !task.recurrenceFromCompletion && task.generatedNextTaskID == nil)
        }
        return task.scheduleParts.contains { $0.startAt <= now && $0.end > now }
    }

    private static func bookingLimit(_ task: TaskItem, calendar: Calendar) -> Date {
        let dayEnd = task.deadlineDay.flatMap { DayStamp.date($0, calendar: calendar) }
            .flatMap { calendar.dateInterval(of: .day, for: $0)?.end }
        return min(task.project?.deadlineAt ?? .distantFuture, dayEnd ?? .distantFuture)
    }

    private static func late(_ task: TaskItem, calendar: Calendar) -> Bool {
        guard task.project != nil || task.deadlineDay != nil else { return false }
        guard let end = task.scheduleParts.last?.end else { return true }
        return end > bookingLimit(task, calendar: calendar)
    }

    static func affected(tasks: [TaskItem], activeID: UUID?, day: Date, now: Date, calendar: Calendar,
                         options: ScheduleOptions) -> Set<UUID> {
        let local = DayStamp.gregorian(calendar.timeZone)
        let start = local.startOfDay(for: day)
        guard options.valid, let end = local.date(byAdding: .day, value: options.days, to: start) else { return [] }
        let bounds = DateInterval(start: start, end: end)
        let open = tasks.filter { !$0.isDeleted && !$0.isCompleted && $0.dueAt != nil }
        let holds = Planner.repeats(open, in: bounds, now: now, calendar: local)
            .filter { !$0.task.recurrenceFromCompletion }.map { DateInterval(start: $0.start, end: $0.end) }
        let busy = options.occupied(at: now) + holds
        var safe = options
        safe.protectDeadlines = true
        // Sweep once. At each overlap the earlier intervals are already marked,
        // except for the longest one when it has not yet hit a neighbour.
        var affected = Set<UUID>()
        var eligible = Set<UUID>()
        var spans = [(id: UUID, part: ScheduledPart)]()
        for task in open {
            let parts = task.scheduleParts.filter { $0.startAt < end && $0.end > start }
            guard !parts.isEmpty else { continue }
            spans.append(contentsOf: parts.map { (task.id, $0) })
            let future = parts.filter { $0.startAt > now }
            let repairable = task.plannedBlocks.count > 1 && task.recurrence == .none
            guard !future.isEmpty, task.id != activeID, !task.scheduleLocked,
                  repairable || !held(task, now: now, options: safe) else { continue }
            eligible.insert(task.id)
            if (future.last == task.scheduleParts.last && late(task, calendar: local)) || future.contains(where: { part in
                task.isWaiting(at: part.startAt) || options.workHours.outside(part, calendar: local) || busy.contains { $0.start < min(end, part.end) && $0.end > max(start, part.startAt) }
            }) { affected.insert(task.id) }
        }
        var longest: (id: UUID, part: ScheduledPart)?
        for span in spans.sorted(by: { $0.part.startAt < $1.part.startAt }) {
            if let previous = longest, span.id != previous.id, span.part.startAt < previous.part.end {
                if previous.part.startAt > now { affected.insert(previous.id) }
                if span.part.startAt > now { affected.insert(span.id) }
            }
            if longest == nil || span.part.end > longest!.part.end { longest = span }
        }
        return affected.intersection(eligible)
    }

    static func dependencies(_ task: TaskItem, _ tasks: [TaskItem], moving: Set<UUID>, now: Date,
                             parts: (TaskItem) -> [ScheduledPart]) -> (earliest: Date, latest: Date) {
        var earliest = Date.distantPast, latest = Date.distantFuture
        guard let project = task.project else { return (earliest,latest) }
        for id in project.requires {
            guard let prior = tasks.first(where: { $0.id == id && $0.project?.id == project.id && !$0.isDeleted }) else {
                return (.distantFuture,latest)
            }
            if prior.isCompleted { continue }
            guard let end = parts(prior).last?.end, end > now else { return (.distantFuture,latest) }
            earliest = max(earliest,end)
        }
        for item in tasks where !item.isDeleted && !item.isCompleted && item.project?.id == project.id
            && item.project?.requires.contains(task.id) == true && !moving.contains(item.id) {
            if let start = parts(item).first?.startAt { latest = min(latest,start) }
        }
        return (earliest, latest)
    }

    private static func prerequisiteOrder(_ rows: [SmartPlacement]) -> [SmartPlacement] {
        let byID = Dictionary(uniqueKeysWithValues: rows.map { ($0.id,$0) })
        var seen = Set<UUID>(), result = [SmartPlacement]()
        func append(_ row: SmartPlacement) {
            guard seen.insert(row.id).inserted else { return }
            for id in row.task.project?.requires ?? [] {
                if let prior = byID[id] { append(prior) }
            }
            result.append(row)
        }
        for row in rows { append(row) }
        return result
    }

    static func preview(tasks: [TaskItem], ids: Set<UUID>, day: Date, startMinute: Int, endMinute: Int,
                        now: Date, calendar: Calendar, options: ScheduleOptions = ScheduleOptions(),
                        sessions: [FocusSession] = []) -> [SmartPlacement] {
        let open = tasks.filter { !$0.isDeleted && !$0.isCompleted }
        let selected = open.filter { ids.contains($0.id) && !$0.scheduleLocked }.sorted(by: ordered)
        var rows = selected.map { SmartPlacement(task: $0, start: nil, held: held($0, now: now, options: options)) }
        guard !rows.isEmpty, options.valid, validHours(start: startMinute, end: endMinute),
              day.timeIntervalSince1970.isFinite else { return rows }
        let local = DayStamp.gregorian(calendar.timeZone)
        var slots = [DateInterval]()
        var blocked = options.occupied(at: now)
        // Walk civil dates, not 24-hour offsets. Never cross a break or a local day boundary.
        for offset in 0..<options.days {
            guard let target = local.date(byAdding: .day, value: offset, to: local.startOfDay(for: day)),
                  let bounds = local.dateInterval(of: .day, for: target) else { continue }
            let custom = options.workHours.windows(on: target, calendar: local)
            if custom == nil && options.weekdaysOnly && !(2...6).contains(local.component(.weekday, from: target)) { continue }
            if options.lunch {
                guard let from = Planner.slot(on: target, minute: options.lunchStart, calendar: local),
                      let to = options.lunchEnd == 1440 ? bounds.end : Planner.slot(on: target, minute: options.lunchEnd, calendar: local),
                      to > from else { continue }
                blocked.append(DateInterval(start: from, end: to))
            }
            for window in custom ?? [startMinute..<endMinute] {
                guard let end = WorkHours.end(window, on: target, calendar: local) else { continue }
                for minute in stride(from: window.lowerBound, to: window.upperBound, by: 15) {
                    guard let start = Planner.slot(on: target, minute: minute, calendar: local),
                          start >= now, (!options.protectDeadlines || start > now), start < end else { continue }
                    slots.append(DateInterval(start: start, end: end))
                }
            }
        }
        var seconds = [UUID: Int]()
        if options.remaining || options.protectDeadlines {
            for session in sessions { seconds[session.taskID, default: 0] += session.durationSeconds }
        }
        func reservations(_ task: TaskItem) -> [ScheduledPart] {
            guard options.reserveRepeats || options.protectDeadlines, !task.recurrenceFromCompletion, let first = slots.first,
                  let last = slots.last else { return [] }
            let bounds = DateInterval(start: first.start, end: last.end)
            return Planner.repeats([task], in: bounds, now: now, calendar: local).map {
                ScheduledPart(startAt: $0.start, minutes: task.estimatedMinutes)
            }
        }
        var bookings = [UUID: [ScheduledPart]]()
        for task in open where task.dueAt != nil { bookings[task.id] = task.scheduleParts + reservations(task) }
        let rangeStart = local.startOfDay(for: day)
        guard let rangeEnd = local.date(byAdding: .day, value: options.days, to: rangeStart) else { return rows }
        // Detect each affected part in the original plan before considering any swaps.
        // Only a real focus record counts against the estimate.
        for index in rows.indices {
            let task = rows[index].task
            guard task.plannedBlocks.count > 1, task.recurrence == .none else { continue }
            let affected = task.plannedBlocks.filter { part in
                guard part.startAt > now, part.startAt < rangeEnd, part.end > rangeStart else { return false }
                if task.isWaiting(at: part.startAt) || options.workHours.outside(part, calendar: local) { return true }
                if options.protectDeadlines, part.end > bookingLimit(task, calendar: local) { return true }
                let from = max(rangeStart, part.startAt), to = min(rangeEnd, part.end)
                if blocked.contains(where: { $0.start < to && $0.end > from }) { return true }
                return bookings.contains { id, parts in
                    id != task.id && parts.contains { $0.startAt < to && $0.end > from }
                }
            }
            if !affected.isEmpty {
                rows[index].held = false
                rows[index].affectedParts = affected
            }
        }
        let slotEnds = Dictionary(slots.map { ($0.start, $0.end) }, uniquingKeysWith: max)
        func remaining(_ task: TaskItem) -> Int { task.estimatedMinutes - (seconds[task.id] ?? 0) / 60 }
        func fitsOriginal(_ parts: [ScheduledPart], minutes: Int, busy: [DateInterval]) -> Bool {
            guard !parts.isEmpty, parts.reduce(0, { $0 + $1.minutes }) == minutes,
                  options.split || parts.count == 1 else { return false }
            return parts.allSatisfy { part in
                guard let end = slotEnds[part.startAt], part.end <= end,
                      !options.split || (min(options.minimum, minutes)...options.maximum).contains(part.minutes)
                else { return false }
                return !busy.contains { $0.start < part.end && $0.end > part.startAt }
            }
        }

        // Preserve the task's original chronology, including all prior and unaffected
        // blocks. Commit a repair only when every affected block still fits in full.
        func repair(_ row: SmartPlacement, slots: [DateInterval], busy: [DateInterval]) -> [ScheduledPart]? {
            let affected = Set(row.affectedParts)
            var result = row.task.plannedBlocks
            for index in result.indices where affected.contains(result[index]) {
                let old = result[index]
                let earliest = index > 0 ? result[index - 1].end : now
                let latest = result[(index + 1)...].first { !affected.contains($0) }?.startAt ?? .distantFuture
                let duration = Double(old.minutes) * 60
                let candidates = slots.filter {
                    $0.start > now && $0.start >= earliest && $0.start.addingTimeInterval(duration) <= latest
                }
                guard let replacement = fit(minutes: old.minutes, slots: candidates, busy: busy,
                                            options: ScheduleOptions()).first,
                      DayStamp.supportsPlan(replacement.lastOccupiedSecond) else { return nil }
                result[index] = replacement
            }
            return result
        }

        // A preference may move work within a day but never into a later day.
        // Keep the chronological fallback for conflicts, large tasks and time limits.
        func preferred(_ task: TaskItem, slots: [DateInterval], through date: Date) -> [DateInterval] {
            guard let value = options.workHours.preferred[task.direction],
                  let ranges = WorkHours.parse(value), !ranges.isEmpty,
                  let last = local.dateInterval(of: .day, for: date)?.end else { return [] }
            return slots.compactMap { slot in
                guard slot.start < last else { return nil }
                let clock = local.component(.hour, from: slot.start) * 60 + local.component(.minute, from: slot.start)
                guard let range = ranges.first(where: { $0.contains(clock) }),
                      let end = WorkHours.end(range, on: slot.start, calendar: local), end > slot.start else { return nil }
                return DateInterval(start: slot.start, end: min(end,slot.end))
            }
        }

        // Solve in isolation. A speculative swap is accepted only when every
        // booking released up front can be replaced, including all split parts.
        func solve(_ orderedRows: [SmartPlacement], keep: Bool, swap: Bool = false, prefer: Bool = true) -> [SmartPlacement]? {
            var result = prerequisiteOrder(orderedRows)
            let moving = Set(result.filter { !$0.held && remaining($0.task) > 0 }.map(\.id))
            var placed = Set<UUID>()
            var occupied = bookings
            if swap {
                for row in result where !row.held && row.affectedParts.isEmpty && remaining(row.task) > 0 {
                    occupied.removeValue(forKey: row.id)
                }
            }
            for _ in 0..<result.count {
                var released = false
                for index in result.indices where result[index].start == nil && !result[index].held {
                    let task = result[index].task
                    let minutes = remaining(task)
                    guard minutes > 0 else { result[index].fullyTracked = true; continue }
                    var busy = blocked
                    for (id, parts) in occupied where id != task.id {
                        busy.append(contentsOf: parts.map { DateInterval(start: $0.startAt, end: $0.end) })
                    }
                    let limits = dependencies(task, tasks, moving: moving, now: now) { prior in
                        if moving.contains(prior.id) && !placed.contains(prior.id) { return [] }
                        return occupied[prior.id] ?? []
                    }
                    let begin = max(task.availableAt ?? .distantPast,limits.earliest)
                    guard limits.latest > begin else { continue }
                    var candidates = slots.compactMap { slot -> DateInterval? in
                        guard slot.start >= begin, slot.start < limits.latest else { return nil }
                        return DateInterval(start: slot.start, end: min(slot.end,limits.latest))
                    }
                    if !result[index].affectedParts.isEmpty {
                        if let repaired = repair(result[index], slots: candidates, busy: busy),
                           let first = repaired.first, let last = repaired.last,
                           first.startAt >= limits.earliest, last.end <= limits.latest {
                            placed.insert(task.id)
                            released = released || repaired != task.plannedBlocks
                            occupied[task.id] = repaired
                            result[index].start = repaired.first?.startAt
                            result[index].plannedBlocks = repaired
                        }
                        continue
                    }
                    if keep, let original = task.dueAt, original >= begin,
                       let end = task.scheduleParts.last?.end, end <= limits.latest,
                       fitsOriginal(task.scheduleParts, minutes: minutes, busy: busy) {
                        placed.insert(task.id)
                        result[index].start = task.dueAt
                        result[index].plannedBlocks = task.plannedBlocks
                        continue
                    }
                    // Retry later starts if this series would collide with a future booking.
                    while !candidates.isEmpty {
                        let earliest = fit(minutes: minutes, slots: candidates, busy: busy, options: options)
                        guard let firstSlot = earliest.first, let lastSlot = earliest.last,
                              task.hasValidScheduleFields, TaskItem.hasTitle(task.title),
                              DayStamp.supportsPlan(lastSlot.lastOccupiedSecond) else { break }
                        var parts = earliest
                        if prefer, options.workHours.preferred[task.direction] != nil {
                            let choices = preferred(task, slots: candidates, through: lastSlot.lastOccupiedSecond)
                            let matching = fit(minutes: minutes, slots: choices, busy: busy, options: options)
                            if !matching.isEmpty { parts = matching }
                        }
                        func projection(_ parts: [ScheduledPart]) -> [ScheduledPart]? {
                            var candidate = task
                            candidate.moveOccurrence(to: parts[0].startAt)
                            let projected = reservations(candidate)
                            if projected.contains(where: { hold in
                                parts.contains { $0.startAt < hold.end && hold.startAt < $0.end } ||
                                (candidate.dueAt != task.dueAt && busy.contains { $0.start < hold.end && hold.startAt < $0.end })
                            }) { return nil }
                            return projected
                        }
                        var holds = projection(parts)
                        if holds == nil && parts != earliest { parts = earliest; holds = projection(parts) }
                        guard let projected = holds, let first = parts.first else {
                            candidates.removeAll { $0.start <= firstSlot.startAt }
                            continue
                        }
                        if task.dueAt != nil && parts != task.scheduleParts { released = true }
                        placed.insert(task.id)
                        occupied[task.id] = parts + projected
                        result[index].start = first.startAt
                        result[index].plannedBlocks = parts.count == 1 && minutes == task.estimatedMinutes ? [] : parts
                        break
                    }
                }
                if !released || swap { break }
            }
            if swap && result.contains(where: { $0.task.dueAt != nil && !$0.held && !$0.fullyTracked && $0.start == nil }) {
                return nil
            }
            // A selected successor may have kept its old booking after a failed move.
            for row in result where row.task.project != nil && row.moves {
                let bounds = dependencies(row.task, tasks, moving: [], now: now) { occupied[$0.id] ?? [] }
                guard let parts = occupied[row.id], let first = parts.first, let last = parts.last,
                      first.startAt >= bounds.earliest, last.end <= bounds.latest else { return nil }
            }
            return result
        }

        guard options.protectDeadlines || rows.contains(where: { $0.task.project != nil }) else {
            let normal = solve(rows, keep: false) ?? rows
            if !options.workHours.preferred.isEmpty,
               let fallback = solve(rows, keep: false, prefer: false),
               fallback.filter({ $0.start != nil }).count > normal.filter({ $0.start != nil }).count { return fallback }
            return normal
        }
        let byDeadline = rows.sorted { a, b in
            let lhs = bookingLimit(a.task, calendar: local), rhs = bookingLimit(b.task, calendar: local)
            if lhs != rhs { return lhs < rhs }
            return ordered(a.task, b.task)
        }
        func score(_ plan: [SmartPlacement]) -> (Int, Int, TimeInterval, Int) {
            var delay: TimeInterval = 0
            var lateCount = 0, unplaced = 0, moved = 0
            for row in plan where !row.held && !row.fullyTracked {
                if late(row.projected, calendar: local) { lateCount += 1 }
                if let deadline = row.task.project?.deadlineAt, let end = row.projected.scheduleParts.last?.end {
                    delay += max(0, end.timeIntervalSince(deadline))
                }
                if row.start == nil { unplaced += 1 }
                if options.protectDeadlines && row.moves && row.task.dueAt != nil { moved += 1 }
            }
            return (lateCount, unplaced, delay, moved)
        }
        var best = solve(rows, keep: options.protectDeadlines) ?? rows
        var bestScore = score(best)
        func compare(_ candidate: [SmartPlacement]?) {
            guard let candidate else { return }
            let value = score(candidate)
            if value < bestScore { best = candidate; bestScore = value }
        }
        if bestScore != (0, 0, 0, 0) {
            if !options.workHours.preferred.isEmpty {
                compare(solve(rows, keep: true, prefer: false))
                compare(solve(byDeadline, keep: false, prefer: false))
            }
            compare(solve(rows, keep: false))
            if options.protectDeadlines { compare(solve(byDeadline, keep: true)) }
            compare(solve(byDeadline, keep: false))
            if rows.contains(where: { !$0.held && $0.task.dueAt != nil }) {
                compare(solve(byDeadline, keep: false, swap: true))
            }
        }
        // A deadline swap can pull unrelated tasks forward. Restore each
        // original booking that still fits without losing an on-time finish.
        if bestScore.3 > 0 {
            var occupied = bookings
            for row in best where row.moves { occupied[row.id] = row.projected.scheduleParts }
            for index in best.indices where best[index].moves && best[index].affectedParts.isEmpty {
                let row = best[index], task = row.task
                guard task.project == nil, task.dueAt != nil, !late(task, calendar: local) || late(row.projected, calendar: local) else { continue }
                var busy = blocked
                for (id, parts) in occupied where id != task.id {
                    busy.append(contentsOf: parts.map { DateInterval(start: $0.startAt, end: $0.end) })
                }
                if let original = task.dueAt, !task.isWaiting(at: original),
                   fitsOriginal(task.scheduleParts, minutes: remaining(task), busy: busy) {
                    occupied[task.id] = task.scheduleParts
                    best[index].start = task.dueAt
                    best[index].plannedBlocks = task.plannedBlocks
                }
            }
        }
        return best
    }

    private static func fit(minutes: Int, slots: [DateInterval], busy: [DateInterval],
                            options: ScheduleOptions) -> [ScheduledPart] {
        let minimum = options.split ? min(minutes, options.minimum) : minutes
        let maximum = options.split ? options.maximum : minutes
        let reservations = busy.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var free = [ScheduledPart]()
        var cursor = 0
        for slot in slots {
            while cursor < reservations.count && reservations[cursor].end <= slot.start { cursor += 1 }
            let end = cursor < reservations.count ? min(slot.end, reservations[cursor].start) : slot.end
            let capacity = min(maximum, Int(end.timeIntervalSince(slot.start) / 60))
            guard capacity >= minimum else { continue }
            if !options.split { return [ScheduledPart(startAt: slot.start, minutes: minutes)] }
            free.append(ScheduledPart(startAt: slot.start, minutes: capacity))
        }
        // Bound each suffix by the union of all remaining free minutes. A
        // short tail can be redistributed, but a partial task is never booked.
        var capacity = [Int](repeating: 0, count: free.count + 1)
        for i in free.indices.reversed() {
            let gap = i + 1 == free.count ? maximum : Int(free[i + 1].startAt.timeIntervalSince(free[i].startAt) / 60)
            capacity[i] = capacity[i + 1] + min(free[i].minutes, gap)
        }
        var failed = Set<Int>()
        var result = [ScheduledPart]()
        func fill(_ index: Int, _ left: Int) -> Bool {
            if left == 0 { return true }
            guard capacity[index] >= left, ((left + maximum - 1) / maximum) * minimum <= left else { return false }
            let key = index * (minutes + 1) + left
            guard failed.insert(key).inserted else { return false }
            for i in index..<free.count {
                if capacity[i] < left { break }
                let slot = free[i]
                let length = slot.minutes >= left ? left : min(slot.minutes, left - minimum)
                guard length >= minimum else { continue }
                // A shorter part is useful only when it admits an earlier
                // subsequent quarter hour or avoids a sub-minimum final part.
                var size = length
                while size >= minimum {
                    let part = ScheduledPart(startAt: slot.startAt, minutes: size)
                    var next = i + 1
                    while next < free.count && free[next].startAt < part.end { next += 1 }
                    result.append(part)
                    if fill(next, left - size) { return true }
                    result.removeLast()
                    size = ((size - 1) / 15) * 15
                }
            }
            return false
        }
        return fill(0, minutes) ? result : []
    }
}

// External events are reduced to anonymous half-open intervals. They never
// enter the task store, archive, notification queue or widget.
enum CalendarExchange {
    static func busy(_ spans: [DateInterval], within bounds: DateInterval) -> [DateInterval] {
        var result = [DateInterval]()
        for span in spans.sorted(by: { $0.start < $1.start }) {
            let start = max(bounds.start, span.start)
            let end = min(bounds.end, span.end)
            guard start < end else { continue }
            if let last = result.last, last.end >= start {
                result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, end))
            } else {
                result.append(DateInterval(start: start, end: end))
            }
        }
        return result
    }

    // Export a whole booking once even if it crosses midnight. Event UIDs
    // contain neither task identifiers nor calendar identifiers.
    static func export(tasks: [TaskItem], within bounds: DateInterval, titles: Bool,
                       now: Date = Date()) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = DayStamp.gregorian(.gmt)
        formatter.timeZone = .gmt
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let stamp = formatter.string(from: now)
        var lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//TaskDeck//Plan//EN", "CALSCALE:GREGORIAN"]
        var count = 0
        for task in tasks where !task.isCompleted && !task.isDeleted {
            for part in task.scheduleParts where part.startAt < bounds.end && part.end > bounds.start {
                guard DayStamp.supportsReminder(part.startAt), DayStamp.supportsReminder(part.end) else { continue }
                count += 1
                let title = titles ? escape(task.title) : "TaskDeck"
                lines += ["BEGIN:VEVENT", "UID:\(UUID().uuidString)@taskdeck.local", "DTSTAMP:\(stamp)",
                          "DTSTART:\(formatter.string(from: part.startAt))",
                          "DTEND:\(formatter.string(from: part.end))",
                          "SUMMARY:\(title)", "END:VEVENT"]
            }
        }
        guard count > 0 else { return nil }
        lines.append("END:VCALENDAR")
        return lines.map(fold).joined(separator: "\r\n") + "\r\n"
    }

    private static func escape(_ value: String) -> String {
        let text = value.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": result += "\\n"
            case "\\", ";", ",": result += "\\" + String(scalar)
            default:
                if !CharacterSet.controlCharacters.contains(scalar) { result.unicodeScalars.append(scalar) }
            }
        }
        return result
    }

    private static func fold(_ line: String) -> String {
        var result = ""
        var octets = 0
        for scalar in line.unicodeScalars {
            let length = scalar.utf8.count
            if octets + length > 75 {
                result += "\r\n "
                octets = 1
            }
            result.unicodeScalars.append(scalar)
            octets += length
        }
        return result
    }
}

/// Monday-aligned local weeks. Only the previous, current and next selections
/// live on this device. Picking a goal does not write to a task or its plan.
struct WeeklyGoals: Codable, Equatable, Sendable {
    static let key = "TaskDeck.weeklyGoals.v1"
    static let didChange = Notification.Name("TaskDeck.weeklyGoalsDidChange")
    static let limit = 3
    let workspace: String?
    let week: String
    let next: String
    private(set) var picks: [String: [UUID]] = [:]

    static func monday(_ now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        let offset = (calendar.component(.weekday, from: today) + 5) % 7
        return calendar.startOfDay(for: calendar.date(byAdding: .day, value: -offset, to: today) ?? today)
    }

    init(now: Date, workspace: String?, tasks: [TaskItem], defaults: UserDefaults = .standard,
         calendar: Calendar = .current) {
        self.workspace = workspace
        let local = DayStamp.gregorian(calendar.timeZone)
        let start = Self.monday(now, calendar: local)
        week = DayStamp.string(start, calendar: local)
        next = DayStamp.string(local.date(byAdding: .day, value: 7, to: start) ?? start, calendar: local)
        guard let data = defaults.data(forKey: Self.key),
              let prior = try? JSONDecoder().decode(Self.self, from: data),
              prior.workspace == workspace else { return }
        let byID = Dictionary(uniqueKeysWithValues: tasks.filter { !$0.isDeleted }.map { ($0.id, $0) })
        for offset in [-7, 0, 7] {
            guard let date = local.date(byAdding: .day, value: offset, to: start) else { continue }
            let day = DayStamp.string(date, calendar: local)
            guard let values = prior.picks[day], values.count <= Self.limit, Set(values).count == values.count else { continue }
            let visible = values.filter { id in
                guard let task = byID[id] else { return false }
                if let done = task.completedAt { return offset == 0 && done >= start }
                return true
            }
            if !visible.isEmpty { picks[day] = visible }
        }
    }

    var current: [UUID] { picks[week] ?? [] }
    var upcoming: [UUID] { picks[next] ?? [] }
    var unfinished: [UUID] {
        picks.first(where: { $0.key < week })?.value.filter { !current.contains($0) } ?? []
    }

    @discardableResult
    mutating func toggle(_ task: TaskItem, carry: Bool, defaults: UserDefaults = .standard) -> Bool {
        guard !task.isDeleted, !carry || current.contains(task.id) else { return false }
        let target = carry ? next : week
        var updated = self
        var ids = picks[target] ?? []
        if ids.contains(task.id) {
            ids.removeAll { $0 == task.id }
            if !carry {
                let remaining = upcoming.filter { $0 != task.id }
                updated.picks[next] = remaining.isEmpty ? nil : remaining
            }
        } else {
            guard ids.count < Self.limit, !task.isCompleted else { return false }
            ids.append(task.id)
        }
        updated.picks[target] = ids.isEmpty ? nil : ids
        guard let data = try? JSONEncoder().encode(updated) else { return false }
        defaults.set(data, forKey: Self.key)
        self = updated
        if defaults === UserDefaults.standard { NotificationCenter.default.post(name: Self.didChange, object: nil) }
        return true
    }
}

struct WeeklyReview: Sendable {
    struct Direction: Identifiable, Sendable {
        let id: String
        var plannedMinutes = 0
        var focusSeconds = 0
    }
    struct Trend: Identifiable, Sendable {
        let id: String
        var tracked = 0
        var originalSeconds = 0
        var actualSeconds = 0
        var dated = 0
        var late = 0
        var delta: Int? {
            guard originalSeconds > 0 else { return nil }
            return Int((Double(actualSeconds - originalSeconds) * 100 / Double(originalSeconds)).rounded())
        }
    }
    let week: String
    let directions: [Direction]
    let periods: [Int]
    let trends: [Trend]
    let stale: [TaskItem]

    static func plannedMinutes(_ task: TaskItem, in interval: DateInterval) -> Int {
        task.scheduleParts.reduce(0) { sum, part in
            sum + (part.startAt >= interval.start && part.startAt < interval.end ? part.minutes : 0)
        }
    }

    init(tasks: [TaskItem], sessions: [FocusSession], activeID: UUID?, now: Date, calendar: Calendar = .current) {
        let local = DayStamp.gregorian(calendar.timeZone)
        let monday = WeeklyGoals.monday(now, calendar: local)
        func offset(_ days: Int) -> Date {
            local.startOfDay(for: local.date(byAdding: .day, value: days, to: monday) ?? monday)
        }
        let interval = DateInterval(start: monday, end: offset(7))
        week = DayStamp.string(monday, calendar: local)
        let boundaries = (0...7).map(offset)
        let bands: [(Int, DateInterval)] = (0..<7).flatMap { day -> [(Int, DateInterval)] in
            let start = boundaries[day]
            let markers = [start] + [6, 12, 18].map {
                local.date(bySettingHour: $0, minute: 0, second: 0, of: start) ?? start
            } + [boundaries[day + 1]]
            return (0..<4).compactMap { index in
                guard markers[index] < markers[index + 1] else { return nil }
                return (index, DateInterval(start: markers[index], end: markers[index + 1]))
            }
        }
        var totals = [Int](repeating: 0, count: 4)
        var groups: [String: Direction] = [:]
        var recorded: [UUID: Int] = [:], last: [UUID: Date] = [:]
        for session in sessions {
            recorded[session.taskID, default: 0] += session.durationSeconds
            if session.durationSeconds > 0 {
                last[session.taskID] = max(session.endedAt, last[session.taskID] ?? .distantPast)
            }
            let seconds = session.seconds(in: interval)
            guard seconds > 0 else { continue }
            let name = session.direction.isEmpty ? TaskItem.uncategorizedDirection : session.direction
            groups[name, default: Direction(id: name)].focusSeconds += seconds
            for (index, band) in bands { totals[index] += session.seconds(in: band) }
        }
        let visible = tasks.filter { !$0.isDeleted }
        for item in visible {
            let minutes = Self.plannedMinutes(item, in: interval)
            guard minutes > 0 else { continue }
            let name = item.normalizedDirection
            groups[name, default: Direction(id: name)].plannedMinutes += minutes
        }
        periods = totals
        directions = groups.values.sorted { a, b in
            if a.plannedMinutes != b.plannedMinutes { return a.plannedMinutes > b.plannedMinutes }
            if a.focusSeconds != b.focusSeconds { return a.focusSeconds > b.focusSeconds }
            return a.id < b.id
        }
        trends = (-3...0).map { number in
            let start = offset(number * 7), end = offset(number * 7 + 7)
            var row = Trend(id: DayStamp.string(start, calendar: local))
            for item in visible {
                guard let completed = item.completedAt, completed >= start, completed < end else { continue }
                if let seconds = recorded[item.id] {
                    row.tracked += 1
                    row.originalSeconds += item.originalEstimatedMinutes * 60
                    row.actualSeconds += seconds
                }
                if let target = item.deadlineDay ?? item.reviewPlanReference.map({ DayStamp.string($0, calendar: local) }) {
                    row.dated += 1
                    if DayStamp.string(completed, calendar: local) > target { row.late += 1 }
                }
            }
            return row
        }
        let today = local.startOfDay(for: now)
        let cutoff = local.date(byAdding: .day, value: -13, to: today) ?? today
        let tomorrow = local.date(byAdding: .day, value: 1, to: today) ?? today
        stale = visible.filter {
            !$0.isCompleted && $0.id != activeID && $0.createdAt < cutoff &&
                (last[$0.id] ?? .distantPast) < cutoff && ($0.lastPlanStart ?? .distantPast) < tomorrow
        }.sorted(by: TaskItem.displayOrder)
    }
}

// Store only dates, week boundaries, IDs and minutes in the local workspace.
// No task titles, notes, calendar events or personal direction labels are copied.
struct WeeklyCommitment: Codable, Equatable, Identifiable, Sendable {
    static let didChange = Notification.Name("TaskDeck.weeklyCommitmentsDidChange")

    struct Item: Codable, Equatable, Sendable {
        let id: UUID
        let minutes: Int
    }

    var id: String { week }
    let week: String
    let savedDay: String
    let start: Date
    let end: Date
    // Keep an occurrence's original local day as absolute boundaries. Saving
    // titles, future task IDs or the current time zone is unnecessary.
    struct Routine: Codable, Equatable, Sendable {
        let id: UUID
        let start: Date
        let end: Date
        let minutes: Int
    }
    let items: [Item]
    // The confirmation stores identifiers and deadlines only. Project names
    // remain in the workspace and older snapshots need no backfill.
    struct Baseline: Codable, Equatable, Sendable {
        let id: UUID
        let deadlineAt: Date
        let members: [UUID]
    }
    let projects: [Baseline]?

    private static func capture(_ tasks: [TaskItem], window: DateInterval) -> [Baseline]? {
        let grouped = Dictionary(grouping: tasks.filter { !$0.isDeleted && $0.project != nil }) { $0.project!.id }
        let rows = grouped.compactMap { id, members -> Baseline? in
            guard let project = members.first?.project, members.contains(where: {
                !$0.isCompleted || WeeklyReview.plannedMinutes($0, in: window) > 0 ||
                    ($0.completedAt.map { $0 >= window.start && $0 < window.end } ?? false)
            }) else { return nil }
            return Baseline(id: id, deadlineAt: project.deadlineAt,
                            members: members.map(\.id).sorted { $0.uuidString < $1.uuidString })
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        return rows.isEmpty ? nil : rows
    }

    private var validProjects: Bool {
        var seen = Set<UUID>(), assigned = Set<UUID>()
        for row in projects ?? [] {
            guard seen.insert(row.id).inserted, DayStamp.supportsReminder(row.deadlineAt),
                  (1...128).contains(row.members.count), row.members.allSatisfy({ assigned.insert($0).inserted }) else {
                return false
            }
        }
        return true
    }

    let routines: [Routine]?
    var routineMinutes: Int { (routines ?? []).reduce(0) { $0 + $1.minutes } }
    var minutes: Int { items.reduce(routineMinutes) { $0 + $1.minutes } }
    var interval: DateInterval { DateInterval(start: start, end: end) }

    static func weeks(at now: Date, calendar: Calendar = .current) -> [Date] {
        let local = DayStamp.gregorian(calendar.timeZone)
        let monday = WeeklyGoals.monday(now, calendar: local)
        return (0..<4).compactMap { index in
            local.date(byAdding: .day, value: -index * 7, to: monday).map { local.startOfDay(for: $0) }
        }
    }

    static func plan(_ tasks: [TaskItem], in interval: DateInterval) -> [Item] {
        tasks.compactMap { task -> Item? in
            guard !task.isDeleted else { return nil }
            let minutes = WeeklyReview.plannedMinutes(task, in: interval)
            return minutes > 0 ? Item(id: task.id, minutes: minutes) : nil
        }.sorted { $0.id.uuidString < $1.id.uuidString }
    }

    init(tasks: [TaskItem], now: Date, calendar: Calendar = .current, includeRoutines: Bool = true) {
        let local = DayStamp.gregorian(calendar.timeZone)
        let start = WeeklyGoals.monday(now, calendar: local)
        let end = local.startOfDay(for: local.date(byAdding: .day, value: 7, to: start) ?? start)
        week = DayStamp.string(start, calendar: local)
        savedDay = DayStamp.string(now, calendar: local)
        self.start = start
        self.end = end
        let window = DateInterval(start: start, end: end)
        items = Self.plan(tasks, in: window)
        projects = Self.capture(tasks, window: window)
        guard includeRoutines else { routines = nil; return }
        routines = Planner.repeats(tasks, in: window, now: now, calendar: local).compactMap { hold -> Routine? in
            guard !hold.task.recurrenceFromCompletion, hold.start >= start,
                  let day = local.dateInterval(of: .day, for: hold.start) else { return nil }
            return Routine(id: hold.task.id, start: day.start, end: day.end, minutes: hold.task.estimatedMinutes)
        }.sorted { a, b in a.start == b.start ? a.id.uuidString < b.id.uuidString : a.start < b.start }
    }

    // Walk only known successor links. A same-named ad hoc task cannot inherit
    // a forecast. One-off moves keep their original date, and skipped occurrences
    // create no work. Never classify an already committed ID a second time.
    func matchedRoutines(_ tasks: [TaskItem]) -> [UUID: Int] {
        guard let routines, !routines.isEmpty else { return [:] }
        let byID = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) })
        let original = Set(items.map(\.id))
        let groups = Dictionary(grouping: routines, by: \.id)
        var result = [UUID: Int]()
        var visited = Set<UUID>()
        for (root, slots) in groups {
            var remaining = slots
            var next: UUID? = root
            while let id = next, let task = byID[id], visited.insert(id).inserted {
                next = task.generatedNextTaskID
                if let successor = next, groups[successor] != nil { next = nil }
                guard !original.contains(id), let date = task.recurrenceOriginAt ?? task.dueAt,
                      let index = remaining.firstIndex(where: { $0.start <= date && date < $0.end }) else { continue }
                result[id] = remaining.remove(at: index).minutes
                if remaining.isEmpty { break }
            }
        }
        return result
    }

    private var validRoutines: Bool {
        var dates = [UUID: Set<Date>]()
        for row in routines ?? [] {
            guard start <= row.start, row.start < row.end, row.end <= end,
                  (1...TaskItem.maximumEstimatedMinutes).contains(row.minutes),
                  dates[row.id, default: []].insert(row.start).inserted else { return false }
        }
        return true
    }

    static func decode(_ raw: String?) throws -> [Self] {
        guard let raw else { return [] }
        let history = try JSONDecoder().decode([Self].self, from: Data(raw.utf8))
        guard history.count <= 4, Set(history.map(\.week)).count == history.count,
              history.allSatisfy({ snapshot in
                  snapshot.validProjects && snapshot.validRoutines && DayStamp.isValid(snapshot.week) && DayStamp.isValid(snapshot.savedDay)
                  && (518400.0...691200.0).contains(snapshot.end.timeIntervalSince(snapshot.start))
                  && Set(snapshot.items.map(\.id)).count == snapshot.items.count
                  && snapshot.items.allSatisfy { (1...TaskItem.maximumEstimatedMinutes).contains($0.minutes) }
              }) else { throw TaskDeckImportError.stalePreview }
        return history
    }

    func save(to db: TaskDatabase, workspace: String?, now: Date, calendar: Calendar = .current) throws {
        try db.updateWeeklyCommitments(workspace: workspace) { raw, tasks in
            let prior = try Self.decode(raw)
            guard !prior.contains(where: { $0.week == week }),
                  self == Self(tasks: tasks, now: now, calendar: calendar, includeRoutines: routines != nil) else {
                throw TaskDeckImportError.stalePreview
            }
            let keys = Self.weeks(at: now, calendar: calendar).map { DayStamp.string($0, calendar: calendar) }
            let history = [self] + prior.filter { keys.contains($0.week) }
            return String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

// Weekly amounts use the selected week's boundaries. The outlook below is
// deliberately live: only time still available in existing bookings counts.
struct ProjectWeek: Identifiable, Sendable {
    let id: UUID
    let name: String?
    let promised: Date?
    let deadline: Date?
    let committed: Int?
    let latest: Int
    let actual: Int?
    let unbooked: Int?
    let finish: Date?
    let completed: Bool
    let needsEstimate: Bool
    let reviewBookings: Bool
    // Positive values mean a delay. No target or no reliable finish means unknown.
    private func difference(from target: Date?) -> Int? {
        guard let target, let finish else { return nil }
        return Int(finish.timeIntervalSince(target).rounded(.awayFromZero))
    }
    var promiseSeconds: Int? { difference(from: promised) }
    var deadlineSeconds: Int? { difference(from: deadline) }
    var late: Bool { (promiseSeconds ?? 0) > 0 }
    var currentLate: Bool { (deadlineSeconds ?? 0) > 0 }
    private var activeDelay: Int { completed ? 0 : max(0, deadlineSeconds ?? 0) }
    var attention: Bool {
        currentLate || late || actual == nil || needsEstimate || reviewBookings ||
            (name != nil && !completed && (latest == 0 || (unbooked ?? 0) > 0))
    }

    static func rows(tasks: [TaskItem], sessions: [FocusSession], saved: WeeklyCommitment?,
                     current: [WeeklyCommitment.Item], seconds: [UUID: Int], interval: DateInterval, now: Date) -> [Self] {
        let groups = Dictionary(grouping: tasks.filter { !$0.isDeleted && $0.project != nil }) { $0.project!.id }
        let baselines = Dictionary(uniqueKeysWithValues: (saved?.projects ?? []).map { ($0.id, $0) })
        guard !groups.isEmpty || !baselines.isEmpty else { return [] }
        let original = Dictionary(uniqueKeysWithValues: (saved?.items ?? []).map { ($0.id, $0.minutes) })
        let latest = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0.minutes) })
        let assigned = Set(baselines.values.flatMap(\.members))
        var logged = [UUID: Int]()
        for record in sessions { logged[record.taskID, default: 0] += record.durationSeconds }

        // A double booking cannot justify a predicted completion time.
        var overlaps = Set<UUID>(), previous: (UUID, Date)?
        let spans = tasks.filter { !$0.isDeleted && !$0.isCompleted }.flatMap { task in
            task.scheduleParts.filter { $0.end > now }.map { (task.id, $0) }
        }.sorted { $0.1.startAt < $1.1.startAt }
        for (id, part) in spans {
            if let prior = previous, prior.1 > part.startAt {
                overlaps.insert(prior.0)
                overlaps.insert(id)
            }
            if previous == nil || part.end > previous!.1 { previous = (id, part.end) }
        }

        let ids = Set(groups.keys).union(baselines.keys)
        return ids.compactMap { id -> Self? in
            let group = groups[id] ?? [], plan = baselines[id]
            let project = group.first?.project
            let initial = plan.map { $0.members.reduce(0) { $0 + (original[$1] ?? 0) } }
            let booked = group.reduce(0) { $0 + (latest[$1.id] ?? 0) }
            // A moved task's sessions belong to its original project just once.
            let members = (plan?.members ?? []) + group.map(\.id).filter { !assigned.contains($0) }
            let records = members.compactMap { seconds[$0] }
            let active = group.filter { !$0.isCompleted }
            let lastDone = group.compactMap(\.completedAt).max()
            guard plan != nil || booked > 0 || !records.isEmpty ||
                  (!active.isEmpty && interval.start <= now && now < interval.end) ||
                  (lastDone.map { $0 >= interval.start && $0 < interval.end } ?? false) else { return nil }

            var uncovered = 0, revise = false, conflict = false
            var finish: Date?
            let steps = Dictionary(uniqueKeysWithValues: group.map { ($0.id, $0) })
            for task in active {
                let left = task.estimatedMinutes - (logged[task.id] ?? 0) / 60
                if left <= 0 { revise = true }
                let future = task.scheduleParts.filter { $0.end > now }
                let reserved = future.reduce(0.0) { $0 + $1.end.timeIntervalSince(max(now, $1.startAt)) }
                uncovered += max(0, left - Int(reserved / 60))
                if overlaps.contains(task.id) { conflict = true }
                guard let first = future.first, let last = future.last else { continue }
                if let from = task.availableAt, from > first.startAt { conflict = true }
                for predecessor in task.project?.requires ?? [] {
                    guard let other = steps[predecessor] else { conflict = true; continue }
                    if !other.isCompleted && (other.scheduleParts.last?.end ?? .distantFuture) > first.startAt {
                        conflict = true
                    }
                }
                finish = max(finish ?? last.end, last.end)
            }
            if uncovered > 0 || revise || conflict { finish = nil }
            if active.isEmpty { finish = lastDone }
            return Self(id: id, name: project?.name, promised: plan?.deadlineAt, deadline: project?.deadlineAt,
                        committed: initial, latest: booked, actual: records.isEmpty ? nil : records.reduce(0, +),
                        unbooked: project == nil ? nil : uncovered, finish: finish,
                        completed: project != nil && active.isEmpty, needsEstimate: revise, reviewBookings: conflict)
        }.sorted { a, b in
            if a.activeDelay != b.activeDelay { return a.activeDelay > b.activeDelay }
            if a.attention != b.attention { return a.attention }
            return a.id.uuidString < b.id.uuidString
        }
    }

    func labels(in language: AppLanguage) -> (title: String, effort: String, outlook: String) {
        let cn = language == .simplifiedChinese
        func stamp(_ date: Date) -> String {
            let calendar = DayStamp.gregorian(.current)
            return DayStamp.string(date, calendar: calendar) + String(format: " %02d:%02d",
                calendar.component(.hour, from: date), calendar.component(.minute, from: date))
        }
        let title = name ?? (cn ? "原项目 " : "Former project ") + String(id.uuidString.prefix(8))
        let initial = committed.map { DailyPlan.duration($0) } ?? (cn ? "未记录" : "Not saved")
        let effort = [(cn ? "周承诺 " : "Committed ") + initial,
                      latest == 0 ? (cn ? "该周未安排" : "No bookings for the week") :
                        (cn ? "最新安排 " : "Latest ") + DailyPlan.duration(latest),
                      (cn ? "实际专注 " : "Actual ") + WeeklyComparison.duration(actual, in: language)].joined(separator: " · ")
        var parts = [String]()
        if let promised { parts.append((cn ? "承诺交付 " : "Promised ") + stamp(promised)) }
        if let deadline, deadline != promised { parts.append((cn ? "当前期限 " : "Current deadline ") + stamp(deadline)) }
        if let finish {
            let label = completed ? (cn ? "已完成 " : "Completed ") : (cn ? "预计 " : "Forecast ")
            parts.append(label + stamp(finish))
            func comparison(_ seconds: Int, promise: Bool) -> String {
                let target = promise ? (cn ? "承诺" : "promise") : (cn ? "当前期限" : "current deadline")
                if seconds == 0 { return (cn ? "准时达到" : "On ") + target }
                let amount = WeeklyComparison.duration(abs(seconds), in: language)
                if cn { return (seconds > 0 ? "晚于" : "早于") + target + " " + amount }
                return (seconds > 0 ? "After " : "Before ") + target + " by " + amount
            }
            if let deadlineSeconds { parts.append(comparison(deadlineSeconds, promise: false)) }
            if let promiseSeconds { parts.append(comparison(promiseSeconds, promise: true)) }
        } else if name != nil { parts.append(cn ? "暂无法预测" : "No forecast yet") }
        if let unbooked, !completed, !needsEstimate || unbooked > 0 {
            parts.append((cn ? "剩余未排 " : "Unbooked ") + DailyPlan.duration(unbooked))
        }
        if needsEstimate { parts.append(cn ? "请更新估时" : "Update estimate") }
        if reviewBookings { parts.append(cn ? "请核对时段或依赖" : "Check bookings or dependencies") }
        return (title, effort, parts.joined(separator: " · "))
    }
}

struct WeeklyComparison: Sendable {
    struct Change: Identifiable, Sendable {
        let id: UUID
        let task: TaskItem?
        let original: Int
        let current: Int
        let weeks: Int
    }
    struct Effort: Identifiable, Sendable {
        let id: UUID
        let task: TaskItem?
        let committedMinutes: Int?
        let seconds: Int?
        var routine: Bool = false

        func label(in language: AppLanguage) -> (title: String, detail: String) {
            let cn = language == .simplifiedChinese
            let category = routine ? (cn ? "预计例行 " : "Routine ") : (cn ? "已承诺 " : "Committed ")
            let group = committedMinutes.map { category + DailyPlan.duration($0) }
                ?? (cn ? "临时投入" : "Incidental")
            let prefix = seconds == nil ? "" : (cn ? "已记录 " : "Recorded ")
            let tracked = prefix + WeeklyComparison.duration(seconds, in: language)
            guard let task else {
                return (cn ? "任务已删除或不可用" : "Deleted or unavailable task", group + " · " + tracked)
            }
            let status = task.isCompleted ? (cn ? "已完成" : "Completed") : (cn ? "未完成" : "Open")
            return (task.title, [group, tracked, status].joined(separator: " · "))
        }
    }

    struct Breakdown: Sendable {
        let committedSeconds: Int
        let routineSeconds: Int
        let incidentalSeconds: Int
        let rows: [Effort]
    }

    static func duration(_ seconds: Int?, in language: AppLanguage) -> String {
        guard let seconds else { return language == .simplifiedChinese ? "未计时" : "Untracked" }
        if seconds < 60 { return "\(seconds)s" }
        return DailyPlan.duration(seconds / 60) + (seconds % 60 == 0 ? "" : " \(seconds % 60)s")
    }

    func markdown(in language: AppLanguage) -> String? {
        guard let saved, let breakdown else { return nil }
        let cn = language == .simplifiedChinese
        let title = cn ? "周计划对照" : "Weekly plan comparison"
        let metrics = [
            (cn ? "已确认 " : "Saved ") + saved.savedDay,
            (cn ? "已承诺 " : "Committed ") + DailyPlan.duration(saved.minutes),
            (cn ? "最新安排 " : "Latest ") + DailyPlan.duration(latest),
            (cn ? "实际专注 " : "Actual ") + Self.duration(actual, in: language)
        ]
        var totals = [
            (cn ? "承诺内已记录 " : "Recorded on commitments ") + Self.duration(breakdown.committedSeconds, in: language),
            (cn ? "临时投入 " : "Incidental ") + Self.duration(breakdown.incidentalSeconds, in: language)
        ]
        if saved.routineMinutes > 0 {
            totals[0] = (cn ? "原任务已记录 " : "Recorded on original tasks ") + Self.duration(breakdown.committedSeconds, in: language)
            totals.insert((cn ? "预计例行 " : "Projected routine ") + DailyPlan.duration(saved.routineMinutes), at: 1)
            totals.insert((cn ? "例行已记录 " : "Recorded on routines ") + Self.duration(breakdown.routineSeconds, in: language), at: 2)
        }
        let note = cn ? "按保存时的任务归类，显示当前完成状态。" : "Grouped by the saved plan. Status is current."
        var lines = breakdown.rows.map { row in
            let label = row.label(in: language)
            let plain = label.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let escaped = plain.map { "\\`*_{}[]()<>|~&".contains($0) ? "\\\($0)" : String($0) }.joined()
            return "- " + escaped + " — " + label.detail
        }
        if !projects.isEmpty {
            lines += ["", cn ? "## 项目周复盘" : "## Project review", ""]
            for project in projects {
                let labels = project.labels(in: language)
                let plain = labels.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                let escaped = plain.map { "\\`*_{}[]()<>|~&".contains($0) ? "\\\($0)" : String($0) }.joined()
                lines.append("- " + escaped + " — " + labels.effort + " · " + labels.outlook)
            }
        }
        return (["# TaskDeck · \(title) · \(saved.week)", "", metrics.joined(separator: " · "), "",
                 totals.joined(separator: " · "), "", note, ""] + lines).joined(separator: "\n")
    }

    let breakdown: Breakdown?
    let projects: [ProjectWeek]
    let saved: WeeklyCommitment?
    let latest: Int
    let actual: Int?
    let changes: [Change]
    let added: Int

    init(weekStart: Date, history: [WeeklyCommitment], tasks: [TaskItem], sessions: [FocusSession],
         calendar: Calendar = .current, now: Date = Date()) {
        let local = DayStamp.gregorian(calendar.timeZone)
        let week = DayStamp.string(weekStart, calendar: local)
        let snapshot = history.first { $0.week == week }
        saved = snapshot
        // Compare with the same instants after travel or a time zone change.
        let end = local.startOfDay(for: local.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart)
        let interval = snapshot?.interval ?? DateInterval(start: weekStart, end: end)
        let current = WeeklyCommitment.plan(tasks, in: interval)
        latest = current.reduce(0) { $0 + $1.minutes }
        var secondsByID: [UUID: Int] = [:]
        for record in sessions {
            guard let slice = record.clipped(to: interval) else { continue }
            secondsByID[record.taskID, default: 0] += slice.durationSeconds
        }
        actual = secondsByID.isEmpty ? nil : secondsByID.values.reduce(0, +)
        projects = ProjectWeek.rows(tasks: tasks, sessions: sessions, saved: snapshot, current: current,
                                    seconds: secondsByID, interval: interval, now: now)
        guard let snapshot else { breakdown = nil; changes = []; added = 0; return }
        let original = Set(snapshot.items.map(\.id))
        let matched = snapshot.matchedRoutines(tasks)
        added = current.filter { !original.contains($0.id) && matched[$0.id] == nil }.count
        let currentByID = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0.minutes) })
        let available = Dictionary(uniqueKeysWithValues: tasks.filter { !$0.isDeleted }.map { ($0.id, $0) })
        // Classify by saved identity, even after a rename, reschedule or deletion.
        let committed = snapshot.items.map { item in
            Effort(id: item.id, task: available[item.id], committedMinutes: item.minutes, seconds: secondsByID[item.id])
        }
        let routines = matched.map { id, minutes in
            Effort(id: id, task: available[id], committedMinutes: minutes, seconds: secondsByID[id], routine: true)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        let incidental = secondsByID.compactMap { id, seconds -> Effort? in
            guard !original.contains(id), matched[id] == nil else { return nil }
            return Effort(id: id, task: available[id], committedMinutes: nil, seconds: seconds)
        }.sorted { $0.id.uuidString < $1.id.uuidString }
        breakdown = Breakdown(committedSeconds: committed.compactMap(\.seconds).reduce(0, +),
                              routineSeconds: routines.compactMap(\.seconds).reduce(0, +),
                              incidentalSeconds: incidental.compactMap(\.seconds).reduce(0, +),
                              rows: committed + routines + incidental)
        var counts: [UUID: Int] = [:]
        for row in history where row.week <= week {
            for item in row.items { counts[item.id, default: 0] += 1 }
        }
        changes = snapshot.items.compactMap { item -> Change? in
            let task = available[item.id]
            let minutes = currentByID[item.id] ?? 0
            let weeks = counts[item.id] ?? 1
            guard minutes != item.minutes || (weeks > 1 && task?.isCompleted == false) else { return nil }
            return Change(id: item.id, task: task, original: item.minutes, current: minutes, weeks: weeks)
        }.sorted { $0.current != $1.current ? $0.current < $1.current : $0.id.uuidString < $1.id.uuidString }
    }
}

// Compare two provisional orders, with a single shared pool of minutes.
// A trial is a value copy. No proposed time is written to the user's tasks.
struct ProjectLoad {
    struct Row: Identifiable {
        var id: UUID { project.id }
        let project: DeliveryProject
        let finish: Date
        let shortage: Int
    }

    let rows: [Row]
    let failed: DeliveryProject?
    let reason: String?
    var attempts = 1
    var shortage: Int? { failed == nil ? rows.reduce(0) { $0 + $1.shortage } : nil }

    static func compare(tasks: [TaskItem], sessions: [FocusSession], active: ActiveFocus?, ids: Set<UUID>,
                        now: Date, startMinute: Int, endMinute: Int, busy: [DateInterval],
                        calendar: Calendar, rules: ScheduleOptions, focusUntil: Date?, first: UUID? = nil) -> [Self] {
        var seen = Set<UUID>()
        let order = tasks.compactMap { task -> DeliveryProject? in
            guard !task.isCompleted, !task.isDeleted, let project = task.project, ids.contains(project.id),
                  seen.insert(project.id).inserted else { return nil }
            return project
        }.sorted { a, b in
            a.deadlineAt == b.deadlineAt ? a.id.uuidString < b.id.uuidString : a.deadlineAt < b.deadlineAt
        }
        guard order.count >= 2, seen == ids else { return [] }

        let recorded = Set(sessions.map(\.taskID))
        var preserved = Set<UUID>()
        for project in order {
            let pending = tasks.filter { !$0.isDeleted && !$0.isCompleted && $0.project?.id == project.id }
            let targets = DeliveryPlanner.repairTargets(pending, now: now, recorded: recorded.contains)
            if !targets.isEmpty {
                for task in pending where !targets.contains(task.id) { preserved.insert(task.id) }
            }
        }

        func trial(_ sequence: [DeliveryProject]) -> Self {
            var simulated = tasks
            // Release only movable future reservations for selected projects.
            // Unselected work and locks stay in the forecast from the start.
            for i in simulated.indices {
                let task = simulated[i]
                guard let project = task.project, ids.contains(project.id), !task.scheduleLocked,
                      !preserved.contains(task.id), !task.isCompleted, !task.isDeleted,
                      active?.taskID != task.id else { continue }
                let kept = task.scheduleParts.filter { $0.startAt < now }
                simulated[i].dueAt = kept.first?.startAt
                simulated[i].plannedBlocks = kept
            }
            var rows = [Row]()
            for project in sequence {
                // Restore this project's original plan for its own forecast,
                // including the exact duration of any work already in progress.
                for i in simulated.indices where tasks[i].project?.id == project.id { simulated[i] = tasks[i] }
                let choice = DeliveryPlanner.forecast(tasks: simulated, sessions: sessions, active: active, id: project.id,
                                                     now: now, startMinute: startMinute, endMinute: endMinute, busy: busy,
                                                     calendar: calendar, rules: rules, focusUntil: focusUntil, baseOnly: true).first
                guard let choice, let finish = choice.finish, choice.reason == nil else {
                    return Self(rows: [], failed: project, reason: choice?.reason ?? "capacity")
                }
                rows.append(Row(project: project, finish: finish, shortage: choice.shortage))
                for i in simulated.indices {
                    if let parts = choice.parts[simulated[i].id], let first = parts.first {
                        simulated[i].dueAt = first.startAt
                        simulated[i].plannedBlocks = parts
                    }
                }
            }
            return Self(rows: rows, failed: nil, reason: nil)
        }

        let base = trial(order)
        let delayed = base.rows.filter { $0.shortage > 0 }.max { $0.shortage < $1.shortage }?.project
        let lead = [base.failed, delayed].compactMap { $0 }.first { $0.id != order[0].id } ?? order[order.count - 1]
        // Retain deadline order. Limit search work on large decks.
        let budget = max(2, min(order.count <= 5 ? 120 : 12, 6000 / max(1, tasks.count * order.count)))
        var tried: Set<[UUID]> = [order.map(\.id)]
        var other: Self?
        func consider(_ sequence: [DeliveryProject]) {
            guard tried.count < budget, tried.insert(sequence.map(\.id)).inserted else { return }
            let candidate = trial(sequence)
            if other == nil || (candidate.shortage ?? Int.max) < (other?.shortage ?? Int.max) {
                other = candidate
            }
        }
        func promote(_ project: DeliveryProject) {
            consider([project] + order.filter { $0.id != project.id })
        }
        if let first {
            guard let p = order.first(where: { $0.id == first }) else { return [] }
            promote(p)
        } else {
            promote(lead)
            for p in order.dropFirst() where tried.count < budget { promote(p) }
        }
        func visit(_ prefix: [DeliveryProject], _ rest: [DeliveryProject]) {
            if rest.isEmpty { consider(prefix); return }
            for p in rest {
                if tried.count >= budget { break }
                if prefix.isEmpty, let first, first != p.id { continue }
                visit(prefix + [p], rest.filter { $0.id != p.id })
            }
        }
        if order.count <= 5 { visit([], order) }
        var results = [base] + [other].compactMap { $0 }
        for i in results.indices { results[i].attempts = tried.count }
        return results
    }
}

struct DeliveryOption: Equatable {
    let parts: [UUID: [ScheduledPart]]
    let finish: Date?
    let latestStart: Date?
    let shortage: Int
    let moved: UUID?
    let reason: String?

    fileprivate static func failure(_ reason: String) -> Self {
        Self(parts: [:], finish: nil, latestStart: nil, shortage: 0, moved: nil, reason: reason)
    }
}

// Calendar buffers apply to calendar events only, not the separate running timer hold.
enum DeliveryPlanner {
    // Both the shared pool and each forecast must reserve independent
    // siblings from the outset. Only started steps and their successors move.
    fileprivate static func repairTargets(_ pending: [TaskItem], now: Date,
                                          recorded: (UUID) -> Bool) -> Set<UUID> {
        let started = pending.filter { ($0.dueAt ?? .distantFuture) < now }
        guard started.contains(where: {
            !$0.plannedBlocks.isEmpty || recorded($0.id) || ($0.scheduleParts.first?.end ?? .distantPast) > now
        }) else { return [] }
        var successors = [UUID: [UUID]]()
        for task in pending {
            for prior in task.project?.requires ?? [] { successors[prior, default: []].append(task.id) }
        }
        var stack = started.map(\.id)
        var affected = Set(stack)
        while let id = stack.popLast() {
            for next in successors[id] ?? [] where affected.insert(next).inserted { stack.append(next) }
        }
        return affected
    }

    private struct Step {
        let id: UUID
        let requires: [UUID]
        let minutes: Int
        let earliest: Date
        let fixed: [ScheduledPart]
        let limit: Date
    }

    private struct Hold {
        let owner: UUID?
        let span: DateInterval
    }

    private struct Trial {
        var parts: [UUID: [ScheduledPart]]
        var free: [DateInterval]
        let finish: Date
    }

    private static func nextMinute(_ date: Date) -> Date {
        Date(timeIntervalSince1970: ceil(date.timeIntervalSince1970 / 60) * 60)
    }

    // Remove all holds from sorted work windows. Touching endpoints do not overlap.
    private static func gaps(_ windows: [DateInterval], excluding holds: [DateInterval]) -> [DateInterval] {
        let ordered = holds.sorted { $0.start < $1.start }
        var result = [DateInterval]()
        var index = 0
        for window in windows {
            var cursor = window.start
            while index < ordered.count && ordered[index].end <= cursor { index += 1 }
            var i = index
            while i < ordered.count && ordered[i].start < window.end {
                let hold = ordered[i]
                if hold.start > cursor { result.append(DateInterval(start: cursor, end: hold.start)) }
                cursor = max(cursor, hold.end)
                if cursor >= window.end { break }
                i += 1
            }
            if cursor < window.end { result.append(DateInterval(start: cursor, end: window.end)) }
        }
        return result
    }

    // Once the best K gaps in a prefix hold the task, it can finish there.
    // K is the maximum number of blocks allowed by the minimum. Reserve room
    // for the last block so a one-minute tail never slips through.
    private static func allocate(_ minutes: Int, after: Date, before: Date, free: [DateInterval],
                                 minimum: Int) -> [ScheduledPart] {
        let floor = min(minutes, minimum)
        let count = minutes / floor
        var selected = [ScheduledPart](), capacity = 0
        for gap in free {
            let start = nextMinute(max(gap.start, after))
            let size = min(minutes, Int(min(gap.end, before).timeIntervalSince(start) / 60))
            guard size >= floor else { continue }
            if selected.count == count {
                guard let index = selected.indices.reversed().min(by: { selected[$0].minutes < selected[$1].minutes }),
                      size > selected[index].minutes else { continue }
                capacity -= selected.remove(at: index).minutes
            }
            selected.append(ScheduledPart(startAt: start, minutes: size))
            capacity += size
            if capacity >= minutes {
                var remaining = minutes
                return selected.enumerated().map { index, part in
                    let length = min(part.minutes, remaining - (selected.count - index - 1) * floor)
                    remaining -= length
                    return ScheduledPart(startAt: part.startAt, minutes: length)
                }
            }
        }
        return []
    }

    static func windows(now: Date, startMinute: Int, endMinute: Int, rules: ScheduleOptions? = nil,
                        calendar: Calendar = .current) -> [DateInterval] {
        guard startMinute >= 0, startMinute < endMinute, endMinute <= 1440,
              rules?.valid != false else { return [] }
        let local = DayStamp.gregorian(calendar.timeZone)
        var cursor = local.startOfDay(for: now)
        var result = [DateInterval]()
        for _ in 0..<14 {
            guard let bounds = local.dateInterval(of: .day, for: cursor), bounds.end > cursor else { return [] }
            let day = bounds.start
            cursor = bounds.end
            let custom = rules?.workHours.windows(on: day, calendar: local)
            if custom == nil && rules?.weekdaysOnly == true && !(2...6).contains(local.component(.weekday, from: day)) { continue }
            func point(_ minute: Int) -> Date? {
                if minute == 0 { return bounds.start }
                if minute == 1440 { return bounds.end }
                return Planner.slot(on: day, minute: minute, calendar: local)
            }
            var lunch = [DateInterval]()
            if let rules, rules.lunch {
                guard let from = point(rules.lunchStart), let to = point(rules.lunchEnd), to > from else { continue }
                lunch.append(DateInterval(start: from, end: to))
            }
            for range in custom ?? [startMinute..<endMinute] {
                guard let start = point(range.lowerBound), let end = point(range.upperBound),
                      end > max(now, start) else { continue }
                result += gaps([DateInterval(start: max(now, start), end: end)], excluding: lunch)
            }
        }
        return result
    }

    private static func spans(_ parts: [ScheduledPart]) -> [DateInterval] {
        parts.map { DateInterval(start: $0.startAt, end: $0.end) }
    }

    private static func place(_ steps: [Step], fixed: [UUID: [ScheduledPart]], free: [DateInterval],
                              after: Date, minimum: Int) -> Trial? {
        var result = fixed, gapsLeft = free
        for step in steps {
            var start = max(step.earliest, after)
            for id in step.requires {
                guard let end = result[id]?.last?.end else { return nil }
                start = max(start, end)
            }
            let parts = allocate(step.minutes, after: start, before: step.limit, free: gapsLeft, minimum: minimum)
            guard !parts.isEmpty else { return nil }
            result[step.id] = parts
            gapsLeft = gaps(gapsLeft, excluding: spans(parts))
        }
        guard let finish = result.values.compactMap({ $0.last?.end }).max() else { return nil }
        return Trial(parts: result, free: gapsLeft, finish: finish)
    }

    static func forecast(tasks: [TaskItem], sessions: [FocusSession], active: ActiveFocus?, id: UUID,
                         now: Date, startMinute: Int, endMinute: Int, busy: [DateInterval],
                         calendar: Calendar = .current, rules: ScheduleOptions? = nil,
                         focusUntil: Date? = nil, baseOnly: Bool = false) -> [DeliveryOption] {
        let local = DayStamp.gregorian(calendar.timeZone)
        let members = tasks.filter { !$0.isDeleted && $0.project?.id == id }
        let pending = members.filter { !$0.isCompleted }
        guard let project = pending.first?.project, members.allSatisfy({ $0.project?.deadlineAt == project.deadlineAt }),
              pending.allSatisfy({ $0.recurrence == .none && $0.hasValidSchedule }) else { return [.failure("blocked")] }
        // Follow real calendar days across skipped dates and daylight saving changes.
        var horizon = local.startOfDay(for: now)
        for _ in 0..<14 {
            guard let day = local.dateInterval(of: .day, for: horizon), day.end > horizon else { return [.failure("bounds")] }
            horizon = day.end
        }
        guard startMinute >= 0, startMinute < endMinute, endMinute <= 1440, pending.count <= 128,
              project.deadlineAt <= horizon, rules?.valid != false else { return [.failure("bounds")] }
        if pending.contains(where: { $0.id == active?.taskID }) { return [.failure("active")] }
        let deadline = project.deadlineAt
        let windows = windows(now: now, startMinute: startMinute, endMinute: endMinute, rules: rules, calendar: local)
        let minimum = rules.map { $0.split ? $0.minimum : Int.max } ?? 1
        var seconds = [UUID: Int]()
        for record in sessions { seconds[record.taskID, default: 0] += record.durationSeconds }
        var unsorted = pending.sorted { $0.id.uuidString < $1.id.uuidString }
        var ready = Set(members.filter(\.isCompleted).map(\.id))
        let ids = Set(pending.map(\.id))
        // A missed standalone start can be moved. A split, a live booking or
        // recorded work needs a repair that retains the original time line.
        let affected = repairTargets(pending, now: now) { seconds[$0] != nil }
        let repairing = !affected.isEmpty
        var history = [UUID: [ScheduledPart]]()
        var ongoing = [ScheduledPart]()
        var ordered = [Step]()
        while !unsorted.isEmpty {
            guard let index = unsorted.firstIndex(where: { ready.isSuperset(of: $0.project!.requires) }) else {
                return [.failure("blocked")]
            }
            let task = unsorted.remove(at: index)
            let recorded = seconds[task.id] ?? 0
            guard task.estimatedMinutes > recorded / 60 else { return [.failure("estimate")] }
            let bookings = task.scheduleParts
            let requires = task.project!.requires.filter(ids.contains)
            var prefix = repairing ? bookings.filter { $0.startAt < now } : []
            let future = Array(bookings.dropFirst(prefix.count))
            let current = prefix.last.flatMap { $0.end > now ? $0 : nil }
            // Elapsed reservations are not proof of work. Only the remaining
            // whole minutes in a live block can cover unrecorded effort.
            let liveMinutes = current.map { Int($0.end.timeIntervalSince(now) / 60) } ?? 0
            if let current { ongoing.append(current) }
            let elapsed = prefix.reduce(0) { $0 + $1.minutes } - liveMinutes
            guard elapsed <= recorded / 60, prefix.isEmpty || requires.isEmpty else { return [.failure("review")] }
            let keep = task.scheduleLocked || (repairing && !affected.contains(task.id) && !future.isEmpty)
            let work = task.estimatedMinutes - recorded / 60 - liveMinutes
            if task.scheduleLocked && future.isEmpty && work > 0 { return [.failure("locked")] }
            var limit = horizon
            if let stamp = task.deadlineDay {
                guard let day = DayStamp.date(stamp, calendar: local),
                      let end = local.dateInterval(of: .day, for: day)?.end else { return [.failure("bounds")] }
                limit = min(end, horizon)
            }
            if let current, work <= 0 {
                // A live final block still determines when successors may begin.
                guard !task.scheduleLocked || future.isEmpty else { return [.failure("locked")] }
                prefix.removeLast()
                ordered.append(Step(id: task.id, requires: [], minutes: current.minutes, earliest: current.startAt,
                                    fixed: [current], limit: limit))
            } else {
                ordered.append(Step(id: task.id, requires: requires, minutes: work,
                                    earliest: max(current?.end ?? now, task.availableAt ?? now),
                                    fixed: keep ? future : [], limit: limit))
            }
            if !prefix.isEmpty { history[task.id] = prefix }
            ready.insert(task.id)
        }

        // Propagate the latest permitted endpoints backward, including locked
        // successors. Break equal deadlines in topological order.
        var limits = [UUID: Date](), pinned = [UUID: [ScheduledPart]]()
        var flexible = [Step]()
        for step in ordered.reversed() {
            let bound = min(step.limit, limits[step.id] ?? horizon)
            if let first = step.fixed.first {
                guard first.startAt >= step.earliest, step.fixed.last!.end <= bound,
                      step.fixed.reduce(0, { $0 + $1.minutes }) >= step.minutes else { return [.failure("locked")] }
                pinned[step.id] = step.fixed
            } else {
                flexible.append(Step(id: step.id, requires: step.requires, minutes: step.minutes,
                                     earliest: step.earliest, fixed: [], limit: bound))
            }
            for prior in step.requires {
                limits[prior] = min(limits[prior] ?? horizon, step.fixed.first?.startAt ?? bound)
            }
        }
        flexible = flexible.reversed().sorted { $0.limit < $1.limit }
        let outside = tasks.filter { !$0.isCompleted && !$0.isDeleted && $0.project?.id != id }
        var settings = rules ?? ScheduleOptions()
        settings.busy = busy.filter { $0.duration > 0 }
        settings.focusUntil = active?.runningSince == nil ? nil : focusUntil
        var holds = settings.occupied(at: now).map { Hold(owner: nil, span: $0) }
        let bounds = DateInterval(start: now, end: horizon)
        for hold in Planner.repeats(outside, in: bounds, now: now, calendar: local) where !hold.task.recurrenceFromCompletion {
            holds.append(Hold(owner: nil, span: DateInterval(start: hold.start, end: hold.end)))
        }
        for item in outside {
            for span in spans(item.scheduleParts) where span.end > now && span.start < horizon {
                holds.append(Hold(owner: item.id, span: span))
            }
        }
        holds += spans(ongoing).map { Hold(owner: nil, span: $0) }
        let locks = pinned.values.flatMap(spans).filter { $0.start >= now }

        func evaluate(moving item: TaskItem?, computeLatest: Bool) -> DeliveryOption {
            let omitted = item?.id
            let blocked = holds.compactMap { omitted != nil && $0.owner == omitted ? nil : $0.span }
            var free = gaps(windows, excluding: blocked)
            for lock in locks {
                guard free.contains(where: { $0.start <= lock.start && lock.end <= $0.end }) else { return .failure("locked") }
                free = gaps(free, excluding: [lock])
            }
            guard var trial = place(flexible, fixed: pinned, free: free, after: now, minimum: minimum) else { return .failure("capacity") }
            if let item, let old = item.dueAt {
                guard let day = local.dateInterval(of: .day, for: old),
                      item.deadlineDay.map({ $0 >= DayStamp.string(old, calendar: local) }) ?? true else {
                    return .failure("capacity")
                }
                let after = max(old.addingTimeInterval(1), item.availableAt ?? old)
                let replacement = allocate(item.estimatedMinutes, after: after, before: day.end, free: trial.free, minimum: item.estimatedMinutes)
                guard !replacement.isEmpty else { return .failure("capacity") }
                trial.parts[item.id] = replacement
                free = gaps(free, excluding: spans(replacement))
            }
            var shortage = 0
            for step in ordered {
                let covered = trial.parts[step.id, default: []].reduce(0) { total, part in
                    total + max(0, Int(min(part.end, deadline).timeIntervalSince(part.startAt) / 60))
                }
                shortage += max(0, step.minutes - covered)
            }
            var latest: Date?
            if computeLatest, !flexible.isEmpty || !locks.isEmpty, trial.finish <= deadline {
                // Find the last feasible first minute without moving the chosen
                // alternative again. Locked work bounds the search.
                var low = Int(floor(now.timeIntervalSince1970 / 60))
                var high = Int(floor((locks.map(\.start).min() ?? deadline).timeIntervalSince1970 / 60))
                while low < high {
                    let mid = low + (high - low + 1) / 2
                    let start = Date(timeIntervalSince1970: Double(mid) * 60)
                    if let test = place(flexible, fixed: pinned, free: free, after: start, minimum: minimum), test.finish <= deadline {
                        low = mid
                    } else { high = mid - 1 }
                }
                latest = Date(timeIntervalSince1970: Double(low) * 60)
            }
            // Historical minutes belong in the write-back but not in the
            // remaining-work total or the capacity available before delivery.
            for (key, prefix) in history {
                if let live = prefix.last, live.end > now {
                    shortage += max(0, Int(ceil(live.end.timeIntervalSince(max(deadline, live.startAt)) / 60)))
                }
                trial.parts[key] = prefix + (trial.parts[key] ?? [])
            }
            return DeliveryOption(parts: trial.parts, finish: trial.finish, latestStart: latest, shortage: shortage,
                                  moved: omitted, reason: nil)
        }

        let base = evaluate(moving: nil, computeLatest: !baseOnly)
        if baseOnly || repairing { return [base] }
        if let end = base.finish, end <= deadline { return [base] }
        // Try a bounded set of same-day deferrals, never another project, a
        // repeat, a running task, a custom reminder, a split or a lock.
        let candidates = outside.filter { task in
            guard let start = task.dueAt, start >= now, start < deadline else { return false }
            return task.project == nil && task.id != active?.taskID && task.recurrence == .none
                && !task.scheduleLocked && task.plannedBlocks.isEmpty && task.reminderAt == nil
        }.sorted { a, b in
            if a.dueAt != b.dueAt { return a.dueAt! < b.dueAt! }
            return a.id.uuidString < b.id.uuidString
        }
        var best = base.finish ?? .distantFuture, winner: TaskItem?
        for candidate in candidates.prefix(32) {
            if let end = evaluate(moving: candidate, computeLatest: false).finish, end < best {
                best = end
                winner = candidate
            }
        }
        guard let winner else { return [base] }
        return [base, evaluate(moving: winner, computeLatest: true)]
    }
}
