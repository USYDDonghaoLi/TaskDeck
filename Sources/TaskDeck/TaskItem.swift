import Foundation

struct Subtask: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var position: Int
    let createdAt: Date
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        title: String,
        position: Int = 0,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.position = max(0, position)
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    var isCompleted: Bool { completedAt != nil }
}

enum TaskPriority: String, Codable, CaseIterable, Identifiable, Sendable {
    case normal
    case important
    case urgent

    var id: String { rawValue }

    var title: String {
        title(in: .simplifiedChinese)
    }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .normal: return language == .simplifiedChinese ? "普通" : "Normal"
        case .important: return language == .simplifiedChinese ? "重要" : "Important"
        case .urgent: return language == .simplifiedChinese ? "紧急" : "Urgent"
        }
    }

    var symbol: String {
        switch self {
        case .normal: return "minus"
        case .important: return "exclamationmark"
        case .urgent: return "bolt.fill"
        }
    }

    var sortOrder: Int {
        switch self {
        case .normal: return 0
        case .important: return 1
        case .urgent: return 2
        }
    }
}

/// A civil deadline does not identify an instant. Encode only its Gregorian
/// day, using UTC for validation and arithmetic independent of daylight saving.
enum DayStamp {
    static func gregorian(_ timeZone: TimeZone) -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = timeZone
        return result
    }

    fileprivate static let utc = gregorian(.gmt)

    fileprivate static func civilDay(_ date: Date, calendar: Calendar) -> Date? {
        utc.date(from: calendar.dateComponents([.year, .month, .day], from: date))
    }

    static func string(_ date: Date, calendar: Calendar = .current) -> String {
        let fields = gregorian(calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", fields.year ?? 0, fields.month ?? 0, fields.day ?? 0)
    }

    static func date(_ day: String, calendar: Calendar = .current) -> Date? {
        guard day.utf8.count == 10 else { return nil }
        let fields = day.split(separator: "-", omittingEmptySubsequences: false)
        guard fields.map(\.utf8.count) == [4, 2, 2],
              let year = Int(fields[0]), (1583...9999).contains(year),
              let month = Int(fields[1]), let number = Int(fields[2]) else { return nil }
        let local = gregorian(calendar.timeZone)
        let components = DateComponents(year: year, month: month, day: number, hour: 12)
        guard let date = local.date(from: components), string(date, calendar: local) == day else { return nil }
        return date
    }

    static func isValid(_ day: String) -> Bool {
        date(day, calendar: utc) != nil
    }

    static func supportsPlan(_ date: Date?) -> Bool {
        guard let date else { return true }
        // The shared ISO archive uses four-digit UTC years.
        return date.timeIntervalSince1970.isFinite && date.timeIntervalSince1970 < 253_402_300_800
            && utc.component(.era, from: date) == 1
    }

    static func supportsReminder(_ date: Date?) -> Bool {
        guard let date else { return true }
        return supportsPlan(date) && utc.component(.year, from: date) >= 1583
    }

    private static func movedDay(_ day: Date, from old: Date, to new: Date, calendar: Calendar) -> Date? {
        let local = gregorian(calendar.timeZone)
        guard let base = civilDay(old, calendar: local), let next = civilDay(new, calendar: local),
              let delta = utc.dateComponents([.day], from: base, to: next).day,
              let moved = utc.date(byAdding: .day, value: delta, to: day),
              utc.component(.era, from: moved) == 1 else { return nil }
        return moved
    }

    static func shifted(_ day: String, from old: Date, to new: Date, calendar: Calendar) -> String? {
        guard let deadline = date(day, calendar: utc),
              let moved = movedDay(deadline, from: old, to: new, calendar: calendar),
              (1583...9999).contains(utc.component(.year, from: moved)) else { return nil }
        return string(moved, calendar: utc)
    }

    static func shiftedReminder(_ date: Date, from old: Date, to new: Date, calendar: Calendar) -> Date? {
        let local = gregorian(calendar.timeZone)
        guard supportsReminder(date), let original = civilDay(date, calendar: local),
              let moved = movedDay(original, from: old, to: new, calendar: local) else { return nil }
        // A zero-day shift must preserve even the second occurrence of a repeated local hour.
        if moved == original { return date }
        var target = utc.dateComponents([.year, .month, .day], from: moved)
        let clock = local.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        target.hour = clock.hour
        target.minute = clock.minute
        target.second = clock.second
        target.nanosecond = clock.nanosecond
        guard let result = local.date(from: target), supportsReminder(result) else { return nil }
        return result
    }
}

enum TaskRecurrence: RawRepresentable, Hashable, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case daily
    case weekdays
    case weekly
    case monthly
    case selectedDays(Int)
    case lastWeekday

    static let allCases: [Self] = [.none, .daily, .weekdays, .weekly, .monthly, .selectedDays(31), .lastWeekday]

    init?(rawValue: String) {
        switch rawValue {
        case "none": self = .none
        case "daily": self = .daily
        case "weekdays": self = .weekdays
        case "weekly": self = .weekly
        case "monthly": self = .monthly
        case "lastWeekday": self = .lastWeekday
        default:
            guard rawValue.hasPrefix("days-"), let mask = Int(rawValue.dropFirst(5)),
                  (1...127).contains(mask), rawValue == "days-\(mask)" else { return nil }
            self = .selectedDays(mask)
        }
    }

    var rawValue: String {
        switch self {
        case .none: return "none"
        case .daily: return "daily"
        case .weekdays: return "weekdays"
        case .weekly: return "weekly"
        case .monthly: return "monthly"
        case .lastWeekday: return "lastWeekday"
        case .selectedDays(let mask): return "days-\(mask)"
        }
    }

    var id: String { rawValue }

    var title: String {
        title(in: .simplifiedChinese)
    }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .none: return language == .simplifiedChinese ? "不重复" : "Never"
        case .daily: return language == .simplifiedChinese ? "每天" : "Daily"
        case .weekdays: return language == .simplifiedChinese ? "工作日" : "Weekdays"
        case .weekly: return language == .simplifiedChinese ? "每周" : "Weekly"
        case .monthly: return language == .simplifiedChinese ? "每月" : "Monthly"
        case .selectedDays: return language == .simplifiedChinese ? "指定星期" : "Selected days"
        case .lastWeekday: return language == .simplifiedChinese ? "每月最后工作日" : "Last weekday"
        }
    }

    var symbol: String { self == .none ? "arrow.right" : "repeat" }
    var supportsInterval: Bool { self == .daily || self == .weekly || self == .monthly }

    private func matches(_ day: Date, in calendar: Calendar) -> Bool {
        let weekday = calendar.component(.weekday, from: day)
        switch self {
        case .weekdays: return (2...6).contains(weekday)
        case .selectedDays(let mask): return mask & (1 << ((weekday + 5) % 7)) != 0
        case .lastWeekday:
            guard (2...6).contains(weekday), let days = calendar.range(of: .day, in: .month, for: day) else { return false }
            let left = days.count - calendar.component(.day, from: day)
            return left == 0 || weekday == 6 && left <= 2
        default: return true
        }
    }

    func previewDates(start: Date, interval: Int, fromCompletion: Bool, anchor: Int? = nil, origin: Date? = nil,
                      calendar: Calendar = .current) -> [Date] {
        var cursor = start
        var result: [Date] = []
        let original = anchor ?? DayStamp.gregorian(calendar.timeZone).component(.day, from: origin ?? start)
        for _ in 0..<3 {
            guard let next = nextDate(after: origin ?? start, completedAt: cursor, calendar: calendar, interval: interval,
                                      fromCompletion: fromCompletion, anchorDay: original) else { break }
            result.append(next)
            cursor = next
        }
        return result
    }

    /// Compute each candidate from the same anchor. A missed February must
    /// not permanently shorten a January 31 schedule while catching up.
    func nextDate(
        after date: Date?, completedAt: Date, calendar: Calendar,
        interval: Int = 1, fromCompletion: Bool = false, anchorDay: Int? = nil
    ) -> Date? {
        guard let date, self != .none, (1...99).contains(interval) else { return nil }
        let local = DayStamp.gregorian(calendar.timeZone)
        // Advance the local day labels in UTC, then apply the scheduled clock
        // in the local zone. This also handles zones that skipped a whole day.
        let civil = DayStamp.utc
        guard let anchor = DayStamp.civilDay(fromCompletion ? completedAt : date, calendar: local),
              let end = DayStamp.civilDay(completedAt, calendar: local) else { return nil }
        let clock = local.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        let unit: Calendar.Component = self == .monthly ? .month : .day
        let stride = supportsInterval ? interval * (self == .weekly ? 7 : 1) : 1
        let elapsed = civil.dateComponents([unit], from: anchor, to: end).value(for: unit) ?? 0
        var step = max(1, elapsed / stride) * stride
        while let day = civil.date(byAdding: unit, value: step, to: anchor) {
            var candidate = civil.dateComponents([.year, .month, .day], from: day)
            if self == .monthly, let anchorDay, !fromCompletion,
               let days = civil.range(of: .day, in: .month, for: day) {
                candidate.day = min(anchorDay, days.count)
            }
            candidate.hour = clock.hour
            candidate.minute = clock.minute
            candidate.second = clock.second
            candidate.nanosecond = clock.nanosecond
            guard let next = local.date(from: candidate),
                  local.component(.year, from: next) <= 9999,
                  civil.component(.year, from: next) <= 9999 else { return nil }
            if next > completedAt && matches(next, in: local) { return next }
            step += stride
        }
        return nil
    }
}

enum TaskSchedule {
    static func today(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let proposed = now.addingTimeInterval(3_600)
        guard let day = calendar.dateInterval(of: .day, for: now) else { return now }
        return max(now, min(proposed, day.end.addingTimeInterval(-1)))
    }

    static func tomorrowMorning(after now: Date = Date(), calendar: Calendar = .current) -> Date {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    static func nextMondayMorning(after now: Date, calendar: Calendar = .current) -> Date {
        let days = (8 - calendar.component(.weekday, from: now)) % 7 + 1
        let monday = calendar.date(byAdding: .day, value: days, to: now) ?? now.addingTimeInterval(604_800)
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: monday) ?? monday
    }
}

struct ScheduledPart: Codable, Equatable, Sendable, Hashable {
    let startAt: Date
    let minutes: Int
    var end: Date { startAt.addingTimeInterval(Double(minutes) * 60) }
    var lastOccupiedSecond: Date { end.addingTimeInterval(-1) }

    init(startAt: Date, minutes: Int) {
        self.startAt = startAt
        self.minutes = minutes
    }

    private enum CodingKeys: CodingKey { case startAt, minutes }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        startAt = try fields.decode(Date.self, forKey: .startAt)
        minutes = try fields.decode(Int.self, forKey: .minutes)
        if let stamp = try? fields.decode(String.self, forKey: .startAt), stamp != startAt.ISO8601Format() {
            throw DecodingError.dataCorruptedError(forKey: .startAt, in: fields,
                                                   debugDescription: "Expected a UTC date with whole seconds")
        }
    }
}

// Absent fields within a saved series mean "off", even when the occurrence has a value.
struct SeriesTiming: Codable, Equatable, Sendable {
    let reminderEnabled: Bool
    let reminderAt: Date?
    let availableAt: Date?
    let deadlineDay: String?

    init(_ item: TaskItem) {
        reminderEnabled = item.reminderEnabled
        reminderAt = item.reminderAt
        availableAt = item.availableAt
        deadlineDay = item.deadlineDay
    }

    var valid: Bool {
        (reminderEnabled || reminderAt == nil) && DayStamp.supportsReminder(reminderAt)
            && DayStamp.supportsReminder(availableAt) && (deadlineDay.map(DayStamp.isValid) ?? true)
    }
}

struct TaskItem: Identifiable, Codable, Equatable, Sendable {
    static let minimumEstimatedMinutes = 1
    static let maximumEstimatedMinutes = 60 * 60

    static func hasTitle(_ value: String) -> Bool {
        let blank = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200B}\u{FEFF}"))
        return value.rangeOfCharacter(from: blank.inverted) != nil
    }

    let id: UUID
    var direction: String
    var title: String
    var notes: String
    var estimatedMinutes: Int
    let originalEstimatedMinutes: Int
    var priority: TaskPriority
    var dueAt: Date? {
        didSet {
            if let oldValue, let dueAt, Calendar.current.isDate(oldValue, inSameDayAs: dueAt) { return }
            recurrenceAnchorDay = nil
        }
    }
    var plannedBlocks: [ScheduledPart]
    var scheduleLocked: Bool
    var reminderEnabled: Bool {
        didSet { if !reminderEnabled { reminderAt = nil } }
    }
    var reminderAt: Date?
    var recurrence: TaskRecurrence
    let createdAt: Date
    var completedAt: Date?
    var generatedNextTaskID: UUID?
    var deletedAt: Date?
    var subtasks: [Subtask]
    var deadlineDay: String?
    var recurrenceInterval: Int
    var recurrenceFromCompletion: Bool
    var recurrenceAnchorDay: Int?
    var recurrenceOriginAt: Date?
    var seriesTiming: SeriesTiming?
    var project: DeliveryProject?
    var availableAt: Date?

    func isWaiting(at now: Date) -> Bool {
        !isCompleted && !isDeleted && availableAt.map { $0 > now } == true
    }

    func deadlineBeforeAvailability(calendar: Calendar = .current) -> Bool {
        guard let availableAt, let deadlineDay else { return false }
        return deadlineDay < DayStamp.string(availableAt, calendar: calendar)
    }


    // A temporary move changes the booked slot, never the clock or phase of the series.
    mutating func moveOccurrence(to date: Date?, onlyThis: Bool = true, calendar: Calendar = .current) {
        let origin = recurrenceOriginAt ?? dueAt
        let anchor = recurrenceAnchorDay
        let unchanged = date == dueAt
        dueAt = date
        guard date != nil, recurrence != .none, onlyThis else {
            // Moving an exception back to its original civil day retains the
            // monthly anchor even if the interim booking was on another day.
            if let origin, let date, calendar.isDate(origin, inSameDayAs: date) {
                recurrenceAnchorDay = anchor
            } else {
                recurrenceAnchorDay = nil
            }
            recurrenceOriginAt = nil
            seriesTiming = nil
            return
        }
        if unchanged { return }
        recurrenceAnchorDay = anchor
        recurrenceOriginAt = origin == date ? nil : origin
    }

    func monthlyAnchor(_ calendar: Calendar) -> Int? {
        guard recurrence == .monthly, !recurrenceFromCompletion, let dueAt = recurrenceOriginAt ?? dueAt else { return nil }
        return recurrenceAnchorDay ?? DayStamp.gregorian(calendar.timeZone).component(.day, from: dueAt)
    }

    init(
        id: UUID = UUID(),
        direction: String,
        title: String,
        notes: String = "",
        estimatedMinutes: Int,
        originalEstimatedMinutes: Int? = nil,
        priority: TaskPriority = .normal,
        dueAt: Date? = nil,
        reminderEnabled: Bool = false,
        recurrence: TaskRecurrence = .none,
        createdAt: Date = Date(),
        completedAt: Date? = nil,
        generatedNextTaskID: UUID? = nil,
        deletedAt: Date? = nil,
        subtasks: [Subtask] = [],
        deadlineDay: String? = nil,
        recurrenceInterval: Int = 1,
        recurrenceFromCompletion: Bool = false,
        reminderAt: Date? = nil,
        recurrenceAnchorDay: Int? = nil,
        recurrenceOriginAt: Date? = nil,
        availableAt: Date? = nil,
        plannedBlocks: [ScheduledPart] = [],
        scheduleLocked: Bool = false
    ) {
        self.id = id
        self.direction = direction.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        self.estimatedMinutes = Self.normalizedEstimatedMinutes(estimatedMinutes)
        self.originalEstimatedMinutes = Self.validOriginalEstimate(originalEstimatedMinutes) ?? self.estimatedMinutes
        self.priority = priority
        self.dueAt = dueAt
        self.plannedBlocks = plannedBlocks
        self.scheduleLocked = scheduleLocked
        self.reminderEnabled = reminderEnabled && (dueAt != nil || reminderAt != nil)
        self.reminderAt = reminderEnabled ? reminderAt : nil
        self.recurrence = dueAt == nil ? .none : recurrence
        self.recurrenceAnchorDay = recurrenceAnchorDay
        self.recurrenceOriginAt = recurrenceOriginAt
        self.availableAt = availableAt
        self.deadlineDay = deadlineDay
        self.recurrenceInterval = self.recurrence.supportsInterval ? recurrenceInterval : 1
        self.recurrenceFromCompletion = self.recurrence != .none && recurrenceFromCompletion
        self.createdAt = createdAt
        self.completedAt = completedAt
        self.generatedNextTaskID = generatedNextTaskID
        self.deletedAt = deletedAt
        self.subtasks = subtasks.sorted { $0.position < $1.position }
    }

    var isCompleted: Bool { completedAt != nil }
    var isDeleted: Bool { deletedAt != nil }
    var effectiveReminderAt: Date? { reminderEnabled ? (reminderAt ?? dueAt) : nil }

    // Skip moves a repeating task in place. An old widget must not finish its next occurrence.
    var planToken: String {
        let stamp = dueAt.map { String($0.timeIntervalSince1970) } ?? "unscheduled"
        let origin = recurrenceOriginAt.map { "#origin=\($0.timeIntervalSince1970)" } ?? ""
        let start = availableAt.map { "#available=\($0.timeIntervalSince1970)" } ?? ""
        return stamp + origin + start + (scheduleLocked ? "#locked" : "")
            + plannedBlocks.map { "#\($0.startAt.timeIntervalSince1970):\($0.minutes)" }.joined()
    }

    // A single full-length booking stays compatible with the original dueAt model.
    var scheduleParts: [ScheduledPart] {
        if !plannedBlocks.isEmpty { return plannedBlocks }
        guard let dueAt, dueAt.timeIntervalSince1970.isFinite,
              (Self.minimumEstimatedMinutes...Self.maximumEstimatedMinutes).contains(estimatedMinutes) else { return [] }
        return [ScheduledPart(startAt: dueAt, minutes: estimatedMinutes)]
    }

    var hasValidBlocks: Bool {
        guard !scheduleLocked || dueAt != nil else { return false }
        guard let first = plannedBlocks.first else { return true }
        guard first.startAt == dueAt else { return false }
        var earliest = first.startAt
        var remaining = estimatedMinutes
        for part in plannedBlocks {
            guard part.startAt >= earliest, part.minutes > 0, part.minutes <= remaining,
                  DayStamp.supportsReminder(part.startAt),
                  DayStamp.supportsPlan(part.end.addingTimeInterval(-1)) else { return false }
            earliest = part.end
            remaining -= part.minutes
        }
        return true
    }

    var lastPlanStart: Date? { plannedBlocks.last?.startAt ?? dueAt }
    // Occupancy is half-open. An end exactly at midnight still fits the previous day.
    var deadlineReference: Date? { scheduleParts.last?.lastOccupiedSecond }

    // Reporting on completed work retains the preexisting plan-day convention.
    var reviewPlanReference: Date? { plannedBlocks.isEmpty ? dueAt : deadlineReference }

    func runsPastDeadline(startingAt start: Date, calendar: Calendar) -> Bool {
        guard let deadlineDay else { return false }
        let last = ScheduledPart(startAt: start, minutes: estimatedMinutes).lastOccupiedSecond
        return DayStamp.string(last, calendar: calendar) > deadlineDay
    }

    // Labels prefer the first block on the displayed day, then the next booking.
    // Only tasks with no remaining bookings display their final past start.
    func visibleStart(on day: Date, calendar: Calendar = .current) -> Date? {
        guard !plannedBlocks.isEmpty else { return dueAt }
        let lower = calendar.startOfDay(for: day)
        return plannedBlocks.first { $0.startAt >= lower }?.startAt ?? lastPlanStart
    }

    func displayMinutes(on day: Date, calendar: Calendar = .current) -> Int {
        guard !plannedBlocks.isEmpty else { return estimatedMinutes }
        let minutes = plannedMinutes(on: day, calendar: calendar)
        return minutes > 0 ? minutes : estimatedMinutes
    }

    func plannedMinutes(on day: Date, calendar: Calendar) -> Int {
        scheduleParts.reduce(0) { $0 + (calendar.isDate($1.startAt, inSameDayAs: day) ? $1.minutes : 0) }
    }

    var hasValidSchedule: Bool {
        DayStamp.supportsPlan(dueAt) && hasValidScheduleFields
    }

    // SQLite can retain legacy plan instants outside the shared JSON range.
    var hasValidScheduleFields: Bool {
        hasValidBlocks && hasValidOrigin && DayStamp.supportsReminder(availableAt) && (deadlineDay.map(DayStamp.isValid) ?? true)
            && (recurrenceAnchorDay.map { (1...31).contains($0) && recurrence == .monthly && !recurrenceFromCompletion } ?? true)
            && (1...99).contains(recurrenceInterval)
            && (recurrence.supportsInterval || recurrenceInterval == 1)
            && (recurrence != .none || !recurrenceFromCompletion)
            && (dueAt != nil || recurrence == .none)
            && DayStamp.supportsReminder(reminderAt)
            && (reminderEnabled ? effectiveReminderAt != nil : reminderAt == nil)
    }

    var hasValidOrigin: Bool {
        (project == nil || recurrence == .none) && (seriesTiming == nil || (dueAt != nil && recurrence != .none && seriesTiming?.valid == true))
            && (recurrenceOriginAt == nil || (dueAt != nil && recurrence != .none && DayStamp.supportsReminder(recurrenceOriginAt)))
    }

    mutating func preserveTiming(of previous: TaskItem, onlyThis: Bool) {
        guard onlyThis, recurrence != .none, previous.recurrence == recurrence,
              previous.recurrenceInterval == recurrenceInterval,
              previous.recurrenceFromCompletion == recurrenceFromCompletion else { seriesTiming = nil; return }
        let baseline = previous.seriesTiming ?? SeriesTiming(previous)
        seriesTiming = baseline == SeriesTiming(self) ? nil : baseline
    }

    func nextOccurrence(
        after now: Date, calendar: Calendar, skipping: Bool = false
    ) -> (dueAt: Date, deadlineDay: String?, reminderAt: Date?, availableAt: Date?)? {
        guard let dueAt else { return nil }
        let origin = recurrenceOriginAt ?? dueAt
        let reference = recurrenceOriginAt != nil && (!recurrenceFromCompletion || skipping) ? max(now, dueAt) : now
        guard let next = recurrence.nextDate(
            after: origin, completedAt: reference, calendar: calendar,
            interval: recurrenceInterval, fromCompletion: recurrenceFromCompletion && !skipping,
            anchorDay: monthlyAnchor(calendar)
        ) else { return nil }
        let timing = seriesTiming ?? SeriesTiming(self)
        let deadlineDay = timing.deadlineDay, reminderAt = timing.reminderAt, availableAt = timing.availableAt
        let deadline = deadlineDay.flatMap { DayStamp.shifted($0, from: origin, to: next, calendar: calendar) }
        let reminder = reminderAt.flatMap { DayStamp.shiftedReminder($0, from: origin, to: next, calendar: calendar) }
        let available = availableAt.flatMap { DayStamp.shiftedReminder($0, from: origin, to: next, calendar: calendar) }
        guard deadlineDay == nil || deadline != nil, reminderAt == nil || reminder != nil,
              availableAt == nil || available != nil else { return nil }
        return (next, deadline, reminder, available)
    }

    /// A day's plan counts only work scheduled for that day. Completing a
    /// different day's task still contributes to reports on the day it was done.
    func isPlanned(on day: Date, calendar: Calendar = .current) -> Bool {
        guard !isDeleted, plannedMinutes(on: day, calendar: calendar) > 0 else { return false }
        return completedAt.map { calendar.isDate($0, inSameDayAs: day) } ?? true
    }

    func matchesCompletion(of other: TaskItem) -> Bool {
        // SQLite stores seconds since 1970, while Date uses a different epoch.
        switch (completedAt, other.completedAt) {
        case (nil, nil): return true
        case let (a?, b?): return abs(a.timeIntervalSince(b)) < 0.000_001
        default: return false
        }
    }
    var completedSubtaskCount: Int { subtasks.filter(\.isCompleted).count }

    static let uncategorizedDirection = "未分类"

    var normalizedDirection: String {
        direction.isEmpty ? Self.uncategorizedDirection : direction
    }

    func displayDirection(in language: AppLanguage) -> String {
        direction.isEmpty && language == .english ? "Uncategorized" : normalizedDirection
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case direction
        case title
        case notes
        case estimatedMinutes
        case originalEstimatedMinutes
        case priority
        case dueAt
        case plannedBlocks
        case scheduleLocked
        case reminderEnabled
        case reminderAt
        case recurrence
        case deadlineDay
        case recurrenceInterval
        case recurrenceFromCompletion
        case recurrenceAnchorDay
        case seriesTiming
        case project
        case recurrenceOriginAt
        case availableAt
        case createdAt
        case completedAt
        case generatedNextTaskID
        case deletedAt
        case subtasks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        direction = try container.decodeIfPresent(String.self, forKey: .direction)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = try container.decodeIfPresent(String.self, forKey: .title)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        notes = try container.decodeIfPresent(String.self, forKey: .notes)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        estimatedMinutes = Self.normalizedEstimatedMinutes(
            try container.decodeIfPresent(Int.self, forKey: .estimatedMinutes) ?? 25
        )
        let original = try? container.decode(Int.self, forKey: .originalEstimatedMinutes)
        originalEstimatedMinutes = Self.validOriginalEstimate(original) ?? estimatedMinutes
        priority = try container.decodeIfPresent(TaskPriority.self, forKey: .priority) ?? .normal
        dueAt = try container.decodeIfPresent(Date.self, forKey: .dueAt)
        plannedBlocks = try container.decodeIfPresent([ScheduledPart].self, forKey: .plannedBlocks) ?? []
        scheduleLocked = try container.decodeIfPresent(Bool.self, forKey: .scheduleLocked) ?? false
        let custom = try container.decodeIfPresent(Date.self, forKey: .reminderAt)
        if let custom {
            // Archive decoding requires an ISO string. Check its spelling, too, since a
            // lenient decoder can roll a nonexistent date into the following month.
            // Other Codable clients may use the default numeric Date representation.
            let stamp = try? container.decode(String.self, forKey: .reminderAt)
            guard DayStamp.supportsReminder(custom), stamp == nil || custom.ISO8601Format() == stamp else {
                throw DecodingError.dataCorruptedError(forKey: .reminderAt, in: container,
                                                       debugDescription: "Expected a UTC reminder in YYYY-MM-DDTHH:mm:ssZ format")
            }
        }
        let enabled = try container.decodeIfPresent(Bool.self, forKey: .reminderEnabled) ?? false
        reminderEnabled = enabled && (dueAt != nil || custom != nil)
        reminderAt = enabled ? custom : nil
        recurrence = dueAt == nil
            ? .none
            : try container.decodeIfPresent(TaskRecurrence.self, forKey: .recurrence) ?? .none
        deadlineDay = try container.decodeIfPresent(String.self, forKey: .deadlineDay)
        if let deadlineDay, !DayStamp.isValid(deadlineDay) {
            throw DecodingError.dataCorruptedError(forKey: .deadlineDay, in: container,
                                                   debugDescription: "Expected a valid YYYY-MM-DD deadline")
        }
        let interval = try container.decodeIfPresent(Int.self, forKey: .recurrenceInterval) ?? 1
        guard (1...99).contains(interval) else {
            throw DecodingError.dataCorruptedError(forKey: .recurrenceInterval, in: container,
                                                   debugDescription: "Expected an interval from 1 to 99")
        }
        let fromCompletion = try container.decodeIfPresent(Bool.self, forKey: .recurrenceFromCompletion) ?? false
        recurrenceInterval = recurrence.supportsInterval ? interval : 1
        recurrenceFromCompletion = recurrence != .none && fromCompletion
        recurrenceAnchorDay = try container.decodeIfPresent(Int.self, forKey: .recurrenceAnchorDay)
        seriesTiming = try container.decodeIfPresent(SeriesTiming.self, forKey: .seriesTiming)
        project = try container.decodeIfPresent(DeliveryProject.self, forKey: .project)
        recurrenceOriginAt = try container.decodeIfPresent(Date.self, forKey: .recurrenceOriginAt)
        availableAt = try container.decodeIfPresent(Date.self, forKey: .availableAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        completedAt = try container.decodeIfPresent(Date.self, forKey: .completedAt)
        generatedNextTaskID = try container.decodeIfPresent(UUID.self, forKey: .generatedNextTaskID)
        deletedAt = try container.decodeIfPresent(Date.self, forKey: .deletedAt)
        subtasks = (try container.decodeIfPresent([Subtask].self, forKey: .subtasks) ?? [])
            .sorted { $0.position < $1.position }
        guard hasValidBlocks && hasValidOrigin && DayStamp.supportsReminder(availableAt) else {
            throw DecodingError.dataCorruptedError(forKey: .plannedBlocks, in: container,
                                                   debugDescription: "Invalid task schedule")
        }
    }

    // Scheduled tasks remain visible. Recommendations require both a released
    // start time and completion of every prerequisite in this workspace.
    func readyForFocus(in tasks: [TaskItem], at now: Date = Date()) -> Bool {
        !isCompleted && !isDeleted && !isWaiting(at: now) && !isBlocked(in: tasks)
    }

    static func nextProjectStep(in tasks: [TaskItem], now: Date = Date()) -> TaskItem? {
        tasks.filter { $0.project != nil && $0.readyForFocus(in: tasks, at: now) }.min { left, right in
            let a = left.project?.deadlineAt ?? .distantFuture
            let b = right.project?.deadlineAt ?? .distantFuture
            return a == b ? displayOrder(left, right) : a < b
        }
    }

    static func displayOrder(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
        if lhs.priority != rhs.priority { return lhs.priority.sortOrder > rhs.priority.sortOrder }
        switch (lhs.dueAt, rhs.dueAt) {
        case let (left?, right?) where left != right: return left < right
        case (_?, nil): return true
        case (nil, _?): return false
        default: return lhs.createdAt > rhs.createdAt
        }
    }

    static func normalizedEstimatedMinutes(_ value: Int) -> Int {
        min(maximumEstimatedMinutes, max(minimumEstimatedMinutes, value))
    }

    private static func validOriginalEstimate(_ value: Int?) -> Int? {
        guard let value, (minimumEstimatedMinutes...maximumEstimatedMinutes).contains(value) else { return nil }
        return value
    }
}

enum TaskPriorityFilter: String, CaseIterable, Identifiable, Sendable, Codable {
    case all
    case normal
    case important
    case urgent

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .all: return language == .simplifiedChinese ? "全部优先级" : "All Priorities"
        case .normal: return TaskPriority.normal.title(in: language)
        case .important: return TaskPriority.important.title(in: language)
        case .urgent: return TaskPriority.urgent.title(in: language)
        }
    }

    var priority: TaskPriority? { self == .all ? nil : TaskPriority(rawValue: rawValue) }
}

enum TaskDateFilter: String, CaseIterable, Identifiable, Sendable, Codable {
    case all
    case overdue
    case today
    case upcoming
    case unscheduled
    case waiting
    case hasDeadline
    case deadlineToday
    case pastDeadline

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .all: return language == .simplifiedChinese ? "全部日期" : "All Dates"
        case .overdue: return language == .simplifiedChinese ? "已过计划时间" : "Past plan time"
        case .today: return language == .simplifiedChinese ? "今天" : "Today"
        case .upcoming: return language == .simplifiedChinese ? "未来计划" : "Upcoming"
        case .unscheduled: return language == .simplifiedChinese ? "未安排" : "Unscheduled"
        case .waiting: return language == .simplifiedChinese ? "等待开始" : "Waiting to start"
        case .hasDeadline: return language == .simplifiedChinese ? "有截止日期" : "Has deadline"
        case .deadlineToday: return language == .simplifiedChinese ? "今天截止" : "Deadline today"
        case .pastDeadline: return language == .simplifiedChinese ? "已过截止日" : "Past deadline"
        }
    }
}

enum TaskFilter: String, CaseIterable, Identifiable, Sendable, Codable {
    case inbox
    case today
    case overdue
    case tomorrow
    case nextSevenDays
    case allTasks
    case completed

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .today: return language == .simplifiedChinese ? "今日任务" : "Today"
        case .inbox: return language == .simplifiedChinese ? "收件箱" : "Inbox"
        case .overdue: return language == .simplifiedChinese ? "往日未完成" : "Past days"
        case .tomorrow: return language == .simplifiedChinese ? "明天" : "Tomorrow"
        case .nextSevenDays: return language == .simplifiedChinese ? "未来 7 天" : "Next 7 Days"
        case .allTasks: return language == .simplifiedChinese ? "全部任务" : "All Tasks"
        case .completed: return language == .simplifiedChinese ? "已完成" : "Completed"
        }
    }

    var symbol: String {
        switch self {
        case .today: return "scope"
        case .inbox: return "tray"
        case .overdue: return "exclamationmark.circle"
        case .tomorrow: return "sunrise"
        case .nextSevenDays: return "calendar"
        case .allTasks: return "tray.full"
        case .completed: return "checkmark.seal"
        }
    }
}

struct DailyPlan: Sendable {
    static let budgetKey = "TaskDeck.dailyBudgetMinutes"
    static let defaultBudget = 8 * 60
    static let budgetRange = 15...(24 * 60)

    let tasks: [TaskItem]
    let budgetMinutes: Int
    let completedCount: Int
    let plannedMinutes: Int

    init(tasks: [TaskItem], on day: Date, calendar: Calendar = .current, budgetMinutes: Int = defaultBudget) {
        self.tasks = tasks.filter { $0.isPlanned(on: day, calendar: calendar) }
        self.completedCount = self.tasks.lazy.filter(\.isCompleted).count
        self.plannedMinutes = self.tasks.reduce(0) { $0 + $1.plannedMinutes(on: day, calendar: calendar) }
        self.budgetMinutes = min(Self.budgetRange.upperBound, max(Self.budgetRange.lowerBound, budgetMinutes))
    }

    static func duration(_ minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    var pending: [TaskItem] { tasks.filter { !$0.isCompleted }.sorted(by: TaskItem.displayOrder) }
    var progress: Double { tasks.isEmpty ? 0 : Double(completedCount) / Double(tasks.count) }
    var completionPercent: Int { tasks.isEmpty ? 0 : 100 * completedCount / tasks.count }
    var availableMinutes: Int { max(0, budgetMinutes - plannedMinutes) }
    var excessMinutes: Int { max(0, plannedMinutes - budgetMinutes) }
    var load: Double { Double(plannedMinutes) / Double(budgetMinutes) }
}

enum ReportPeriod: String, CaseIterable, Identifiable {
    case day
    case week
    case month

    var id: String { rawValue }

    func title(in language: AppLanguage) -> String {
        switch self {
        case .day: return language == .simplifiedChinese ? "日" : "Day"
        case .week: return language == .simplifiedChinese ? "周" : "Week"
        case .month: return language == .simplifiedChinese ? "月" : "Month"
        }
    }

    func reportTitle(in language: AppLanguage) -> String {
        switch self {
        case .day: return language == .simplifiedChinese ? "日度行动报告" : "Daily Action Report"
        case .week: return language == .simplifiedChinese ? "周度行动报告" : "Weekly Action Report"
        case .month: return language == .simplifiedChinese ? "月度行动报告" : "Monthly Action Report"
        }
    }
}

struct ReportSnapshot: Equatable {
    let interval: DateInterval
    let completed: [TaskItem]
    let createdCount: Int
    let directionCount: Int

    var completedCount: Int { completed.count }
    var estimatedMinutes: Int { completed.reduce(0) { $0 + $1.estimatedMinutes } }
}

// Keep daily choices out of task archives. Older v1 records omit tomorrow.
struct DailyTopPicks: Codable, Equatable, Sendable {
    struct Carry: Codable, Equatable, Sendable {
        let day: String
        var ids: [UUID]
    }

    static let key = "TaskDeck.dailyTopPicks.v1"
    static let didChange = Notification.Name("TaskDeck.dailyPicksDidChange")
    static let limit = 3
    let day: String
    let workspace: String?
    private(set) var ids: [UUID] = []
    private(set) var tomorrow: Carry?

    init(day: String, workspace: String?, tasks: [TaskItem], defaults: UserDefaults = .standard,
         calendar: Calendar = .current) {
        self.day = day
        self.workspace = workspace
        guard let data = defaults.data(forKey: Self.key),
              let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.workspace == workspace else { return }
        let visible = Set(tasks.lazy.filter { !$0.isDeleted }.map(\.id))
        let open = Set(tasks.lazy.filter { !$0.isDeleted && !$0.isCompleted }.map(\.id))
        let carried = saved.tomorrow?.day == day && saved.day != day
        guard saved.day == day || carried else { return }
        let selected = carried ? saved.tomorrow?.ids ?? [] : saved.ids
        for id in selected where visible.contains(id) && !ids.contains(id) {
            if carried, let done = tasks.first(where: { $0.id == id })?.completedAt,
               DayStamp.string(done, calendar: calendar) != day { continue }
            ids.append(id)
            if ids.count == Self.limit { break }
        }
        if let next = saved.tomorrow, next.day == nextDay(calendar) {
            let retained = next.ids.filter { open.contains($0) }
            if !retained.isEmpty && retained.count <= Self.limit && Set(retained).count == retained.count {
                tomorrow = Carry(day: next.day, ids: retained)
            }
        }
    }

    private func nextDay(_ calendar: Calendar) -> String? {
        guard let today = DayStamp.date(day, calendar: calendar),
              let next = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        return DayStamp.string(next, calendar: calendar)
    }

    @discardableResult
    mutating func toggle(_ task: TaskItem, defaults: UserDefaults = .standard) -> Bool {
        var next = self
        if let index = ids.firstIndex(of: task.id) {
            next.ids.remove(at: index)
            next.tomorrow?.ids.removeAll { $0 == task.id }
            if next.tomorrow?.ids.isEmpty == true { next.tomorrow = nil }
        } else {
            guard !task.isCompleted, !task.isDeleted, ids.count < Self.limit else { return false }
            next.ids.append(task.id)
        }
        return save(next, defaults: defaults)
    }

    @discardableResult
    mutating func toggleCarry(_ task: TaskItem, defaults: UserDefaults = .standard,
                              calendar: Calendar = .current) -> Bool {
        guard ids.contains(task.id), !task.isCompleted, !task.isDeleted,
              let day = nextDay(calendar) else { return false }
        var next = self
        var selected = tomorrow?.ids ?? []
        if selected.contains(task.id) { selected.removeAll { $0 == task.id } }
        else { selected.append(task.id) }
        guard selected.count <= Self.limit else { return false }
        next.tomorrow = selected.isEmpty ? nil : Carry(day: day, ids: selected)
        return save(next, defaults: defaults)
    }

    private mutating func save(_ next: Self, defaults: UserDefaults) -> Bool {
        guard let data = try? JSONEncoder().encode(next) else { return false }
        defaults.set(data, forKey: Self.key)
        self = next
        if defaults === UserDefaults.standard {
            NotificationCenter.default.post(name: Self.didChange, object: nil)
        }
        return true
    }

    func orderedTasks(in tasks: [TaskItem]) -> [TaskItem] {
        ids.compactMap { id in tasks.first { $0.id == id && !$0.isDeleted } }
    }
}

/// Project membership travels with each task, including in the recycle bin.
/// Missing prerequisites remain blocking until reviewed in the project editor.
struct DeliveryProject: Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var deadlineAt: Date
    var requires: [UUID]

    static func valid(_ tasks: [TaskItem]) -> Bool {
        var projects: [UUID: DeliveryProject] = [:]
        var records: [UUID: DeliveryProject] = [:]
        var sizes: [UUID: Int] = [:]
        for item in tasks {
            guard let p = item.project else { continue }
            guard item.recurrence == .none, TaskItem.hasTitle(p.name), p.name.utf16.count <= 120,
                  DayStamp.supportsReminder(p.deadlineAt), p.requires.count < 128,
                  Set(p.requires).count == p.requires.count, !p.requires.contains(item.id),
                  records.updateValue(p, forKey: item.id) == nil else { return false }
            if let first = projects[p.id], first.name != p.name || first.deadlineAt != p.deadlineAt { return false }
            projects[p.id] = p
            sizes[p.id, default: 0] += 1
            if sizes[p.id, default: 0] > 128 { return false }
        }
        var visiting = Set<UUID>(), done = Set<UUID>()
        func visit(_ id: UUID, _ group: UUID) -> Bool {
            guard let project = records[id], project.id == group else { return true }
            if done.contains(id) { return true }
            guard visiting.insert(id).inserted, project.requires.allSatisfy({ visit($0, group) }) else { return false }
            visiting.remove(id)
            done.insert(id)
            return true
        }
        return records.allSatisfy { visit($0.key, $0.value.id) }
    }
}

extension TaskItem {
    func isBlocked(in tasks: [TaskItem]) -> Bool {
        guard let project else { return false }
        return project.requires.contains { id in
            !tasks.contains { $0.id == id && $0.project?.id == project.id && !$0.isDeleted && $0.isCompleted }
        }
    }
}
