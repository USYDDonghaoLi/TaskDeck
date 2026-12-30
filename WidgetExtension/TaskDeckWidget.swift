import AppIntents
import OSLog
import SwiftUI
import UserNotifications
import WidgetKit

private enum WidgetPalette {
    static let void = Color(red: 0.020, green: 0.043, blue: 0.083)
    static let text = Color.white
}

private struct WidgetInk: DynamicProperty {
    @Environment(\.widgetRenderingMode) private var mode

    // Vibrant rendering uses luminance to determine contrast. Preserve solid
    // foreground shapes when macOS replaces a widget's brand colors.
    var cyan: Color { mode == .fullColor ? Color(red: 0.28, green: 0.94, blue: 1) : .white }
    var lime: Color { mode == .fullColor ? Color(red: 0.68, green: 1, blue: 0.46) : .white }
    var secondary: Color { mode == .fullColor ? Color(red: 0.81, green: 0.87, blue: 0.96) : Color(white: 0.93) }
    var rule: Color { mode == .fullColor ? Color(red: 0.26, green: 0.35, blue: 0.46) : .white.opacity(0.35) }
}

struct TaskDeckWidgetEntry: TimelineEntry {
    let date: Date
    let language: AppLanguage
    let pending: [TaskItem]
    let totalCount: Int
    let completedCount: Int
    let isTop: Bool
    let unavailable: Bool

    var openCount: Int { totalCount - completedCount }
    var progress: Double { totalCount == 0 ? 0 : Double(completedCount) / Double(totalCount) }
    var completionPercent: Int { totalCount == 0 ? 0 : Int(100.0 * Double(completedCount) / Double(totalCount)) }

    init(date: Date, tasks: [TaskItem], language: AppLanguage, unavailable: Bool = false, top: [TaskItem] = []) {
        let plan = DailyPlan(tasks: tasks, on: date)
        self.date = date
        self.language = language
        self.unavailable = unavailable
        isTop = !top.isEmpty
        let open = top.isEmpty ? plan.pending : top.filter { !$0.isCompleted }
        pending = Array(open.filter { !$0.isBlocked(in: tasks) }.prefix(6))
        totalCount = top.isEmpty ? plan.tasks.count : top.count
        completedCount = totalCount - open.count
    }

    #if TASKDECK_LOCAL_WIDGET
    init(date: Date, day: LocalWidgetSnapshot.Day, language: AppLanguage) {
        self.date = date
        self.language = language
        unavailable = false
        isTop = day.isTop == true
        pending = day.rows.map {
            TaskItem(id: $0.id, direction: $0.direction, title: $0.title, estimatedMinutes: $0.estimatedMinutes)
        }
        totalCount = day.totalCount
        completedCount = day.completedCount
    }
    #endif
}

private enum WidgetData {
    static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TaskDeckWidget", category: "WidgetData")

    #if !TASKDECK_LOCAL_WIDGET
    static var sharedURL: URL? {
        guard let root = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: TaskDeckShared.appGroupIdentifier
        ) else { return nil }
        return TaskDeckShared.databaseURL(groupRoot: root)
    }
    #endif

    static func entries(for dates: [Date]) -> [TaskDeckWidgetEntry] {
        func unavailable(_ date: Date) -> TaskDeckWidgetEntry {
            TaskDeckWidgetEntry(date: date, tasks: [], language: .english, unavailable: true)
        }
        do {
            #if TASKDECK_LOCAL_WIDGET
            let snapshot = try LocalWidgetSnapshot.read(from: LocalWidgetSnapshot.fileURL())
            let language = AppLanguage(rawValue: snapshot.languageCode) ?? .english
            log.info("Local widget snapshot read successfully")
            return dates.map { date in
                guard let day = snapshot.day(at: date) else { return unavailable(date) }
                return TaskDeckWidgetEntry(date: date, day: day, language: language)
            }
            #else
            guard let url = sharedURL else { throw CocoaError(.fileReadNoPermission) }
            let state = try TaskDatabase(url: url, readOnly: true).loadScheduleState()
            let defaults = UserDefaults(suiteName: TaskDeckShared.appGroupIdentifier)
            let language = TaskDeckShared.storedLanguage()
            return dates.map { date in
                let top = defaults.map {
                    DailyTopPicks(day: DayStamp.string(date), workspace: state.workspace, tasks: state.tasks,
                                  defaults: $0).orderedTasks(in: state.tasks)
                } ?? []
                return TaskDeckWidgetEntry(date: date, tasks: state.tasks, language: language, top: top)
            }
            #endif
        } catch {
            log.error("Widget data unavailable (code: \((error as NSError).code, privacy: .public))")
            return dates.map(unavailable)
        }
    }
}

struct TaskDeckTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> TaskDeckWidgetEntry {
        let now = Date()
        return TaskDeckWidgetEntry(
            date: now,
            tasks: [
                TaskItem(direction: "VIBE CODING", title: "Ship the next precise task", estimatedMinutes: 25, dueAt: now),
                TaskItem(direction: "LEARNING", title: "Review WidgetKit notes", estimatedMinutes: 15, dueAt: now)
            ],
            language: .english
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (TaskDeckWidgetEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : WidgetData.entries(for: [Date()])[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TaskDeckWidgetEntry>) -> Void) {
        let now = Date()
        var dates = [now]
        var nextRefresh = now.addingTimeInterval(900)
        if let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end {
            dates.append(midnight)
            nextRefresh = min(nextRefresh, midnight)
            #if TASKDECK_LOCAL_WIDGET
            // Expire the last display day even if the host stays closed.
            if let end = Calendar.current.dateInterval(of: .day, for: midnight)?.end { dates.append(end) }
            #endif
        }
        completion(Timeline(entries: WidgetData.entries(for: dates), policy: .after(nextRefresh)))
    }
}

#if !TASKDECK_LOCAL_WIDGET
struct ToggleTaskIntent: AppIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let description = IntentDescription("Mark a TaskDeck task complete.")
    static let openAppWhenRun = false

    @Parameter(title: "Task ID")
    var taskID: String

    @Parameter(title: "Displayed plan")
    var displayedPlan: String?

    init() {
        taskID = ""
    }

    init(task: TaskItem) {
        taskID = task.id.uuidString
        displayedPlan = task.planToken
    }

    func perform() async throws -> some IntentResult {
        guard let id = UUID(uuidString: taskID), let displayedPlan,
              let url = WidgetData.sharedURL, FileManager.default.fileExists(atPath: url.path) else {
            WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
            return .result()
        }
        if let completion = try TaskDeckShared.completeTask(id: id, expectedPlan: displayedPlan) {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: [completion.task.id.uuidString])
            let tasks = (try? TaskDeckShared.loadTasks(from: url)) ?? [completion.nextTask].compactMap { $0 }
            for next in tasks where next.id == completion.nextTask?.id || next.project?.requires.contains(id) == true {
                guard let request = TaskDeckShared.reminderRequest(for: next, language: TaskDeckShared.storedLanguage(),
                                                                   tasks: tasks) else { continue }
                do {
                    try await center.add(request)
                } catch {
                    NSLog("TaskDeck widget could not schedule reminder: %@", error.localizedDescription)
                }
            }
        }
        WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
        return .result()
    }
}
#endif

@main
struct TaskDeckWidgetBundle: WidgetBundle {
    var body: some Widget {
        TaskDeckTodayWidget()
    }
}

struct TaskDeckTodayWidget: Widget {
    let kind = TaskDeckShared.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TaskDeckTimelineProvider()) { entry in
            TaskDeckWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    WidgetPalette.void
                }
        }
        .containerBackgroundRemovable(false)
        .contentMarginsDisabled()
        .configurationDisplayName("TaskDeck")
        .description("Today's progress and tasks. Open a task in TaskDeck.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct TaskDeckWidgetView: View {
    var ink = WidgetInk()
    @Environment(\.widgetFamily) private var family
    let entry: TaskDeckWidgetEntry

    var body: some View {
        Group {
            if entry.unavailable {
                VStack(alignment: .leading, spacing: 7) {
                    Label("TaskDeck", systemImage: "calendar").foregroundStyle(ink.cyan)
                    Text("Tasks unavailable").font(.headline)
                    Text("Open TaskDeck to refresh.").font(.caption)
                }
                .widgetURL(URL(string: "taskdeck://today"))
            } else {
                switch family {
                case .systemSmall:
                    SmallProgressView(entry: entry)
                case .systemMedium:
                    TaskListWidgetView(entry: entry, limit: 3, showsDirection: false)
                default:
                    TaskListWidgetView(entry: entry, limit: 6, showsDirection: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .foregroundStyle(WidgetPalette.text)
    }
}

private struct SmallProgressView: View {
    var ink = WidgetInk()
    let entry: TaskDeckWidgetEntry

    var body: some View {
        let completed = entry.completedCount
        let total = entry.totalCount
        let progress = entry.progress
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("TASKDECK", systemImage: "command")
                    .font(.system(size: 12, weight: .black, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(ink.cyan)
                Spacer()
                Circle()
                    .fill(ink.lime)
                    .frame(width: 8, height: 8)
                    .widgetAccentable()
            }

            Spacer(minLength: 0)

            ZStack {
                Circle()
                    .stroke(ink.rule, lineWidth: 8)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(ink.cyan, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 1) {
                    Text("\(entry.completionPercent)%")
                        .font(.system(size: 24, weight: .black, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 58)
                    Text(entry.isTop ? text("重点", "TOP 3") : text("今日", "TODAY"))
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(ink.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: 82)

            Spacer(minLength: 0)

            Text(text("完成 \(completed) / \(total)", "\(completed) / \(total) COMPLETE"))
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(ink.secondary)
                .frame(maxWidth: .infinity)
        }
        .widgetURL(URL(string: "taskdeck://today"))
    }

    private func text(_ chinese: String, _ english: String) -> String {
        entry.language == .simplifiedChinese ? chinese : english
    }
}

private struct TaskListWidgetView: View {
    var ink = WidgetInk()
    let entry: TaskDeckWidgetEntry
    let limit: Int
    let showsDirection: Bool

    var body: some View {
        let visibleTasks = Array(entry.pending.prefix(limit))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "command")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(ink.cyan)
                    .widgetAccentable()
                Text(entry.isTop ? text("TASKDECK // 重点", "TASKDECK // TOP 3") : "TASKDECK // TODAY")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(0.6)
                    .foregroundStyle(ink.cyan)
                Spacer(minLength: 4)
                Text("\(entry.openCount)")
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(ink.lime)
                    .widgetAccentable()
                Text(text("待办", "OPEN"))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(ink.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(height: 24)
            .padding(.bottom, 6)

            Rectangle().fill(ink.rule).frame(height: 1)
            if visibleTasks.isEmpty {
                Label(entry.openCount > 0 ? text("等待前置任务", "Waiting on prerequisites")
                      : entry.isTop ? text("重点已完成", "TOP TASKS COMPLETE")
                      : text("今日队列已清空", "TODAY'S QUEUE IS CLEAR"),
                      systemImage: entry.openCount > 0 ? "lock" : "checkmark.seal.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(ink.lime)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(visibleTasks) { task in
                    WidgetTaskRow(task: task, date: entry.date, language: entry.language, showsDirection: showsDirection,
                                  isSingle: visibleTasks.count == 1)
                        .frame(maxHeight: visibleTasks.count == limit ? .infinity : (showsDirection ? 60 : 52))
                    if task.id != visibleTasks.last?.id {
                        Rectangle().fill(ink.rule).frame(height: 1)
                    }
                }
                if visibleTasks.count < limit {
                    Spacer(minLength: 0)
                }
            }
        }
        .widgetURL(URL(string: "taskdeck://today"))
    }

    private func text(_ chinese: String, _ english: String) -> String {
        entry.language == .simplifiedChinese ? chinese : english
    }
}

private struct WidgetTaskRow: View {
    var ink = WidgetInk()
    let task: TaskItem
    let date: Date
    let language: AppLanguage
    let showsDirection: Bool
    let isSingle: Bool

    var body: some View {
        HStack(spacing: 9) {
            #if !TASKDECK_LOCAL_WIDGET
            Button(intent: ToggleTaskIntent(task: task)) {
                Image(systemName: "square")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(ink.cyan)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(text("标记完成", "Mark complete"))
            #endif
            Link(destination: URL(string: "taskdeck://task/\(task.id.uuidString)")!) {
                HStack(spacing: 9) {
                    #if TASKDECK_LOCAL_WIDGET
                    Image(systemName: "arrow.up.right.square.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(ink.cyan)
                        .widgetAccentable()
                        .accessibilityHidden(true)
                    #endif
                    VStack(alignment: .leading, spacing: showsDirection ? 3 : 1) {
                        if showsDirection {
                            Text("// \(task.displayDirection(in: language).uppercased())")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .tracking(0.7)
                                .foregroundStyle(ink.cyan)
                                .lineLimit(1)
                        }
                        Text(task.title)
                            .font(.system(size: isSingle ? 16 : 15, weight: .bold))
                            .foregroundStyle(WidgetPalette.text)
                            .lineLimit(isSingle ? 2 : 1)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Label(durationText, systemImage: "timer")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(ink.secondary)
                        .fixedSize()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var durationText: String {
        let minutes = task.displayMinutes(on: date)
        return minutes >= 60 ? String(format: "%.1fH", Double(minutes) / 60) : "\(minutes)M"
    }

    private func text(_ chinese: String, _ english: String) -> String {
        language == .simplifiedChinese ? chinese : english
    }
}
