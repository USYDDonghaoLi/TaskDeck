import Foundation

// Included in the local package and its checks only. Never serialize TaskItem:
// the desktop needs a few display fields, not a copy of the user's database.
struct LocalWidgetSnapshot: Codable, Equatable, Sendable {
    struct Row: Codable, Equatable, Sendable {
        let id: UUID
        let title: String
        let direction: String
        let estimatedMinutes: Int
    }

    struct Day: Codable, Equatable, Sendable {
        let start: Date
        let completedCount: Int
        let totalCount: Int
        let rows: [Row]
    }

    let languageCode: String
    private let days: [Day]

    init(tasks: [TaskItem], language: AppLanguage, now: Date, calendar: Calendar = .current) {
        languageCode = language.rawValue
        let today = calendar.startOfDay(for: now)
        days = (0...1).compactMap { offset -> Day? in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            let start = calendar.startOfDay(for: day)
            let plan = DailyPlan(tasks: tasks, on: start, calendar: calendar)
            let rows = plan.pending.prefix(6).map {
                Row(id: $0.id, title: $0.title, direction: $0.direction, estimatedMinutes: $0.estimatedMinutes)
            }
            return Day(start: start, completedCount: plan.completedCount, totalCount: plan.tasks.count, rows: rows)
        }
    }

    func day(at date: Date, calendar: Calendar = .current) -> Day? {
        days.first { $0.start == calendar.startOfDay(for: date) }
    }

    // The widget's Foundation home is its sandbox. Resolve the account home
    // for the one file named by the local package's read-only entitlement.
    static func fileURL() throws -> URL {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return try buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &entry, bytes.baseAddress!, bytes.count, &result) == 0,
                  result != nil, let home = entry.pw_dir else { throw CocoaError(.fileReadUnknown) }
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
                .appendingPathComponent("Library/Application Support/TaskDeck/Widget/Today.json")
        }
    }

    func write(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func read(from url: URL) throws -> Self {
        let snapshot = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard snapshot.days.count <= 2, snapshot.days.allSatisfy({ day in
            day.totalCount >= day.completedCount && day.completedCount >= 0 &&
            day.rows.count == min(6, day.totalCount - day.completedCount) &&
            Set(day.rows.map(\.id)).count == day.rows.count
        }) else { throw CocoaError(.fileReadCorruptFile) }
        return snapshot
    }
}
