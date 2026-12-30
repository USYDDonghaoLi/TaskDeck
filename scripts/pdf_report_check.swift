import Foundation
import PDFKit

@main
struct PDFReportCheck {
    static func main() throws {
        guard (2...3).contains(CommandLine.arguments.count) else {
            fputs("Usage: pdf_report_check OUTPUT.pdf [en]\n", stderr)
            exit(2)
        }

        let language: AppLanguage = CommandLine.arguments.count == 3 && CommandLine.arguments[2] == "en"
            ? .english
            : .simplifiedChinese

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current

        func date(_ day: Int, hour: Int = 18) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: 8, day: day, hour: hour))!
        }

        var completed = TaskItem(direction: "Test", title: "Overnight", estimatedMinutes: 60, completedAt: date(31))
        completed.estimatedMinutes = 90
        let pending = TaskItem(direction: "Test", title: "Pending", estimatedMinutes: 90)
        let midnight = date(31, hour: 0)
        func session(_ task: TaskItem, offset: Int, minutes: Int) -> FocusSession {
            let start = midnight.addingTimeInterval(Double(offset * 60))
            return FocusSession(taskID: task.id, taskTitle: task.title, direction: task.direction,
                                startedAt: start, endedAt: start.addingTimeInterval(Double(minutes * 60)),
                                durationSeconds: minutes * 60)
        }
        let history = [session(completed, offset: -40, minutes: 60), session(pending, offset: 60, minutes: 90)]
        let activity = ReportActivity(tasks: [completed, pending], sessions: history, reference: date(31), calendar: calendar)
        precondition(activity.days.count == 84 && ReportActivity.duration(6_600) == "1H 50M")
        precondition(activity.secondsByTask[completed.id] == 60 * 60)
        let yesterday = activity.days.first { calendar.isDate($0.date, inSameDayAs: date(30)) }
        let today = activity.days.first { calendar.isDate($0.date, inSameDayAs: date(31)) }
        precondition(yesterday?.focusSeconds == 40 * 60 && yesterday?.level == 1)
        precondition(today?.focusSeconds == 110 * 60 && today?.completed == 1)
        precondition(activity.comparison(for: completed).difference == "0M (0%)")
        let point = FocusSession(taskID: completed.id, taskTitle: completed.title, direction: completed.direction,
                                 startedAt: midnight, endedAt: midnight, durationSeconds: 5)
        let pointActivity = ReportActivity(tasks: [completed], sessions: [point], reference: date(31), calendar: calendar)
        precondition(pointActivity.days.first { $0.date == midnight }?.focusSeconds == 5)
        precondition(pointActivity.days.reduce(0) { $0 + $1.focusSeconds } == 5)

        let untracked = TaskItem(direction: "Test", title: String(repeating: "Long title ", count: 20),
                                 estimatedMinutes: 90, completedAt: date(29))
        let zero = TaskItem(direction: "Test", title: "Zero", estimatedMinutes: 10, completedAt: date(30))
        let short = TaskItem(direction: "Test", title: "Short", estimatedMinutes: 1, completedAt: date(28))
        let completedTasks = [short, untracked, zero, completed]
        let reviewHistory = history + [
            session(completed, offset: -120 * 24 * 60, minutes: 25),
            session(zero, offset: -1_440, minutes: 0),
            FocusSession(taskID: short.id, taskTitle: short.title, direction: short.direction,
                         startedAt: date(28, hour: 14), endedAt: date(28, hour: 14).addingTimeInterval(30),
                         durationSeconds: 30)
        ]
        let comparisonActivity = ReportActivity(tasks: completedTasks, sessions: reviewHistory, reference: date(31))
        let review = EstimateReview(completed: completedTasks, activity: comparisonActivity)
        precondition(review.trackedCount == 3 && review.completedCount == 4)
        precondition(review.totals?.originalSeconds == 71 * 60)
        precondition(review.totals?.actualSeconds == 85 * 60 + 30)
        precondition(review.totals?.difference == "+14M 30S (+20%)")
        precondition(comparisonActivity.comparison(for: completed).difference == "+25M (+42%)")
        precondition(comparisonActivity.comparison(for: completed).revisedSeconds == 90 * 60)
        precondition(comparisonActivity.comparison(for: short).revisedSeconds == nil)
        precondition(comparisonActivity.comparison(for: untracked).difference == nil)
        precondition(comparisonActivity.comparison(for: zero).difference == "-10M (-100%)")
        precondition(comparisonActivity.comparison(for: short).difference == "-30S (-50%)")
        precondition(EstimateReview(completed: [untracked], activity: comparisonActivity).totals == nil)
        precondition(EstimateReview(completed: [], activity: comparisonActivity).totals == nil)
        precondition(EstimateComparison(originalSeconds: 600, actualSeconds: 597).difference == "-3S (-1%)")
        precondition(EstimateComparison(originalSeconds: 600, actualSeconds: 603).difference == "+3S (+1%)")
        precondition(EstimateComparison(originalSeconds: 600, actualSeconds: 599).difference == "-1S (0%)")

        let directions = ["产品迭代", "深度学习", "力量训练", "内容创作"]
        var tasks: [TaskItem] = []
        var sessions: [FocusSession] = []

        for index in 0..<24 {
            let task = TaskItem(
                direction: directions[index % directions.count],
                title: "完成第 \(index + 1) 个关键行动并记录复盘结论",
                notes: index.isMultiple(of: 3) ? "这是一个用于验证 PDF 中文排版的任务备注" : "",
                estimatedMinutes: 20 + (index % 4) * 15,
                priority: index.isMultiple(of: 5) ? .urgent : .normal,
                dueAt: date(index + 1, hour: 10),
                reminderEnabled: false,
                completedAt: date(index + 1)
            )
            tasks.append(task)

            let duration = 900 + (index % 4) * 600
            sessions.append(FocusSession(
                taskID: task.id,
                taskTitle: task.title,
                direction: task.normalizedDirection,
                startedAt: date(index + 1, hour: 16),
                endedAt: date(index + 1, hour: 17),
                durationSeconds: duration
            ))
        }

        let interval = DateInterval(start: date(1, hour: 0), end: calendar.date(from: DateComponents(year: 2026, month: 9, day: 1))!)
        tasks += completedTasks
        sessions += reviewHistory
        let payload = PDFReportPayload(
            periodTitle: ReportPeriod.month.reportTitle(in: language),
            interval: interval,
            completedTasks: tasks.reversed(),
            focusSessions: sessions.compactMap { $0.clipped(to: interval) },
            streak: 7,
            generatedAt: date(31, hour: 20),
            language: language,
            activity: ReportActivity(tasks: tasks, sessions: sessions, reference: date(31, hour: 20), calendar: calendar)
        )

        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        try PDFReportExporter.write(payload, to: url)
        let pdf = PDFDocument(url: url)
        precondition(pdf?.pageCount == 1)
        let text = pdf?.string?.filter { !$0.isWhitespace } ?? ""
        for expected in ["27/28", "+25M(+42%)", "-10M(-100%)", "-30S(-50%)",
                         language == .english ? "Untracked" : "未计时",
                         language == .english ? "Revisedto1H30M" : "调整为1H30M"] {
            precondition(text.contains(expected), "Missing PDF text: \(expected)")
        }
        print(CommandLine.arguments[1])
    }
}
