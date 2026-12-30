import AppKit
import CoreGraphics
import Foundation

/// Heatmap days and lifetime task totals are independent of the selected report period.
struct ReportActivity {
    struct Day {
        let date: Date
        let completed: Int
        let focusSeconds: Int
        var level: Int { min(4, completed + focusSeconds / 1_500) }
    }

    static let weeks = 12
    let days: [Day]
    let secondsByTask: [UUID: Int]

    static func duration(_ seconds: Int, precise: Bool = false) -> String {
        if seconds > 0 && seconds < 60 { return "\(seconds)S" }
        let minutes = seconds / 60
        let secondsText = precise && seconds % 60 != 0 ? " \(seconds % 60)S" : ""
        guard minutes >= 60 else { return "\(minutes)M" + secondsText }
        let remainder = minutes % 60
        return "\(minutes / 60)H" + (remainder == 0 ? "" : " \(remainder)M") + secondsText
    }

    func comparison(for task: TaskItem) -> EstimateComparison {
        EstimateComparison(
            originalSeconds: task.originalEstimatedMinutes * 60,
            actualSeconds: secondsByTask[task.id],
            revisedSeconds: task.estimatedMinutes == task.originalEstimatedMinutes ? nil : task.estimatedMinutes * 60
        )
    }

    init(tasks: [TaskItem], sessions: [FocusSession], reference: Date, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: reference)
        let week = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let firstDay = calendar.date(byAdding: .weekOfYear, value: 1 - Self.weeks, to: week) ?? week
        var completions: [Date: Int] = [:]
        for task in tasks where !task.isDeleted {
            guard let date = task.completedAt, date >= firstDay else { continue }
            completions[calendar.startOfDay(for: date), default: 0] += 1
        }

        var totals: [UUID: Int] = [:]
        var daily: [Date: Int] = [:]
        for session in sessions {
            totals[session.taskID, default: 0] += session.durationSeconds
            if session.startedAt == session.endedAt {
                if session.startedAt >= firstDay && session.startedAt <= reference {
                    daily[calendar.startOfDay(for: session.startedAt), default: 0] += session.durationSeconds
                }
                continue
            }
            var cursor = max(session.startedAt, firstDay)
            while cursor < session.endedAt && cursor <= reference {
                guard let day = calendar.dateInterval(of: .day, for: cursor), day.end > cursor else { break }
                daily[day.start, default: 0] += session.seconds(in: day)
                cursor = day.end
            }
        }
        secondsByTask = totals
        days = (0..<(Self.weeks * 7)).map { offset in
            let offsetDate = calendar.date(byAdding: .day, value: offset, to: firstDay) ?? firstDay
            let date = calendar.startOfDay(for: offsetDate)
            return Day(date: date, completed: completions[date, default: 0], focusSeconds: daily[date, default: 0])
        }
    }
}

/// A missing session is different from a recorded zero. Retain that distinction
/// in the task list, the weighted comparison and both export formats.
struct EstimateComparison {
    let originalSeconds: Int
    let actualSeconds: Int?
    var revisedSeconds: Int? = nil

    var difference: String? {
        guard let actualSeconds, originalSeconds > 0 else { return nil }
        let delta = actualSeconds - originalSeconds
        let percent = Int((Double(delta) * 100 / Double(originalSeconds)).rounded(.toNearestOrAwayFromZero))
        let sign = delta > 0 ? "+" : delta < 0 ? "-" : ""
        let amount = ReportActivity.duration(abs(delta), precise: true)
        return "\(sign)\(amount) (\(percent > 0 ? "+" : "")\(percent)%)"
    }

    func times(in language: AppLanguage) -> String {
        let original = ReportActivity.duration(originalSeconds)
        let revised = revisedSeconds.map { ReportActivity.duration($0) }
        let actual = actualSeconds.map { ReportActivity.duration($0, precise: true) }
        if language == .simplifiedChinese {
            let estimate = "原估时 \(original)" + (revised.map { " · 调整为 \($0)" } ?? "")
            return estimate + " · " + (actual.map { "累计专注 \($0)" } ?? "未计时")
        }
        let estimate = "Original \(original)" + (revised.map { " · Revised to \($0)" } ?? "")
        return estimate + " · " + (actual.map { "Lifetime focus \($0)" } ?? "Untracked")
    }

    func description(in language: AppLanguage) -> String {
        times(in: language) + (difference.map { " · \($0)" } ?? "")
    }
}

struct EstimateReview {
    let completedCount: Int
    let trackedCount: Int
    let totals: EstimateComparison?

    init(completed: [TaskItem], activity: ReportActivity) {
        var tracked = 0
        var original = 0
        var actual = 0
        for task in completed {
            let comparison = activity.comparison(for: task)
            guard let seconds = comparison.actualSeconds else { continue }
            original += comparison.originalSeconds
            actual += seconds
            tracked += 1
        }
        completedCount = completed.count
        trackedCount = tracked
        totals = tracked == 0 ? nil : EstimateComparison(originalSeconds: original, actualSeconds: actual)
    }

    func coverage(in language: AppLanguage) -> String {
        language == .simplifiedChinese
            ? "已计时 \(trackedCount)/\(completedCount) 项"
            : "\(trackedCount)/\(completedCount) tracked"
    }

    func summary(in language: AppLanguage) -> String {
        coverage(in: language) + (totals.map { " · \($0.description(in: language))" } ?? "")
    }
}

struct PDFReportPayload {
    let periodTitle: String
    let interval: DateInterval
    let completedTasks: [TaskItem]
    let focusSessions: [FocusSession]
    let streak: Int
    let generatedAt: Date
    let language: AppLanguage
    let activity: ReportActivity
}

enum PDFReportError: LocalizedError {
    case cannotCreateFile

    var errorDescription: String? {
        "无法创建 PDF 文件，请检查保存位置和磁盘权限。"
    }
}

@MainActor
enum PDFReportExporter {
    static func write(_ payload: PDFReportPayload, to url: URL) throws {
        let renderer = PDFRenderer(payload: payload, pageSize: CGSize(width: 595, height: 842))
        let data = try renderer.renderPage(1)
        try data.write(to: url, options: .atomic)
    }
}

@MainActor
private final class PDFRenderer {
    private let payload: PDFReportPayload
    private let pageSize: CGSize
    private let margin: CGFloat = 46
    private let firstPageCount = 5

    private let ink = NSColor(red: 0.035, green: 0.055, blue: 0.085, alpha: 1)
    private let muted = NSColor(red: 0.35, green: 0.42, blue: 0.50, alpha: 1)
    private let cyan = NSColor(red: 0.0, green: 0.72, blue: 0.66, alpha: 1)
    private let cyanPale = NSColor(red: 0.91, green: 0.98, blue: 0.97, alpha: 1)
    private let lime = NSColor(red: 0.38, green: 0.66, blue: 0.12, alpha: 1)
    private let violet = NSColor(red: 0.43, green: 0.31, blue: 0.78, alpha: 1)
    private let orange = NSColor(red: 0.88, green: 0.40, blue: 0.12, alpha: 1)
    private let rule = NSColor(red: 0.88, green: 0.90, blue: 0.92, alpha: 1)

    init(payload: PDFReportPayload, pageSize: CGSize) {
        self.payload = payload
        self.pageSize = pageSize
    }

    var totalPages: Int {
        1
    }

    func renderPage(_ pageNumber: Int) throws -> Data {
        let canvas = PDFCanvasView(frame: CGRect(origin: .zero, size: pageSize))
        canvas.drawContent = { [self] in
            NSColor.white.setFill()
            NSBezierPath(rect: CGRect(origin: .zero, size: pageSize)).fill()

            drawSummaryPage(tasks: Array(payload.completedTasks.prefix(firstPageCount)))
            drawFooter(page: pageNumber, total: totalPages)
        }
        return canvas.dataWithPDF(inside: canvas.bounds)
    }

    private func drawSummaryPage(tasks: [TaskItem]) {
        drawBrandHeader()
        drawText(payload.periodTitle, in: CGRect(x: margin, y: 83, width: 380, height: 32), font: .systemFont(ofSize: 25, weight: .bold), color: ink)
        drawText(intervalText, in: CGRect(x: margin, y: 116, width: 430, height: 18), font: mono(size: 9, weight: .semibold), color: muted)

        let estimated = payload.completedTasks.reduce(0) { $0 + $1.estimatedMinutes * 60 }
        let actual = payload.focusSessions.reduce(0) { $0 + $1.durationSeconds }
        let cardWidth: CGFloat = 116
        let gap: CGFloat = 11
        drawMetricCard(x: margin, value: "\(payload.completedTasks.count)", label: tr("已完成", "COMPLETED"), color: lime)
        drawMetricCard(x: margin + cardWidth + gap, value: duration(actual), label: tr("本期专注", "PERIOD FOCUS"), color: cyan)
        drawMetricCard(
            x: margin + (cardWidth + gap) * 2,
            value: payload.language == .simplifiedChinese ? "\(payload.streak) 天" : "\(payload.streak) DAYS",
            label: tr("连续完成", "CURRENT STREAK"),
            color: orange
        )
        drawMetricCard(x: margin + (cardWidth + gap) * 3, value: duration(estimated), label: tr("已完成任务最新估时", "LATEST EST. · DONE"), color: violet)
        drawText(
            tr("本期专注包含未完成任务。已完成任务的累计专注包含此前投入。", "Period focus includes unfinished work. Completed task totals include time from earlier periods."),
            in: CGRect(x: margin, y: 227, width: 503, height: 13),
            font: .systemFont(ofSize: 8),
            color: muted
        )

        let review = EstimateReview(completed: payload.completedTasks, activity: payload.activity)
        cyanPale.setFill()
        NSBezierPath(roundedRect: CGRect(x: margin, y: 247, width: 503, height: 33), xRadius: 6, yRadius: 6).fill()
        drawText(tr("估时复盘", "ESTIMATE REVIEW"), in: CGRect(x: margin + 12, y: 252, width: 92, height: 12),
                 font: mono(size: 8, weight: .bold), color: ink)
        drawText(review.coverage(in: payload.language), in: CGRect(x: margin + 12, y: 264, width: 100, height: 13),
                 font: .systemFont(ofSize: 8), color: muted)
        let summary = review.totals?.description(in: payload.language) ?? tr("暂无计时完成项", "No tracked completions")
        drawText(summary, in: CGRect(x: margin + 116, y: 258, width: 375, height: 14),
                 font: .systemFont(ofSize: 8, weight: .semibold), color: ink, alignment: .right)

        drawSectionTitle(tr("活动热力图 // 12 周", "ACTIVITY HEATMAP // 12 WEEKS"), y: 295)
        drawHeatmap(y: 323)

        drawSectionTitle(tr("方向完成分布", "DIRECTION BREAKDOWN"), y: 426)
        drawDirectionRows(y: 456)

        drawSectionTitle(tr("已完成任务", "COMPLETED TASKS"), y: 586)
        if payload.completedTasks.count > firstPageCount {
            let hiddenCount = payload.completedTasks.count - firstPageCount
            drawText(
                payload.language == .simplifiedChinese
                    ? "最近 \(firstPageCount) 项 · 另有 \(hiddenCount) 项可在 TASKDECK 查看"
                    : "LATEST \(firstPageCount) · \(hiddenCount) MORE IN TASKDECK",
                in: CGRect(x: 290, y: 586, width: 259, height: 17),
                font: mono(size: 6.5, weight: .semibold),
                color: muted,
                alignment: .right
            )
        }
        if tasks.isEmpty {
            drawText(tr("此周期暂无完成记录。", "No completed tasks in this period."), in: CGRect(x: margin, y: 621, width: 500, height: 30), font: .systemFont(ofSize: 10), color: muted)
        } else {
            for (index, task) in tasks.enumerated() {
                drawTaskRow(task, y: 615 + CGFloat(index) * 37)
            }
        }
    }

    private func drawBrandHeader() {
        NSColor(red: 0.02, green: 0.06, blue: 0.08, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: margin, y: 38, width: 28, height: 28), xRadius: 7, yRadius: 7).fill()
        drawText(">_", in: CGRect(x: margin + 6, y: 44, width: 20, height: 16), font: mono(size: 10, weight: .bold), color: cyan)
        drawText("TASKDECK // ACTIVITY REPORT", in: CGRect(x: margin + 40, y: 43, width: 300, height: 18), font: mono(size: 10, weight: .bold), color: ink)
        drawText("LOCAL FIRST · PERSONAL OPS", in: CGRect(x: 398, y: 44, width: 150, height: 16), font: mono(size: 7, weight: .semibold), color: muted, alignment: .right)
    }

    private func drawMetricCard(x: CGFloat, value: String, label: String, color: NSColor) {
        let rect = CGRect(x: x, y: 151, width: 116, height: 70)
        NSColor(red: 0.965, green: 0.975, blue: 0.98, alpha: 1).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
        color.withAlphaComponent(0.22).setStroke()
        let outline = NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9)
        outline.lineWidth = 1
        outline.stroke()
        drawText(value, in: CGRect(x: x + 12, y: 165, width: 92, height: 25), font: .systemFont(ofSize: 18, weight: .bold), color: color)
        drawText(label, in: CGRect(x: x + 12, y: 196, width: 92, height: 14), font: mono(size: 7, weight: .bold), color: muted)
    }

    private func drawHeatmap(y: CGFloat) {
        let cell: CGFloat = 9
        let gap: CGFloat = 4
        for week in 0..<ReportActivity.weeks {
            for day in 0..<7 {
                let activity = payload.activity.days[week * 7 + day]
                let color: NSColor
                if activity.date > payload.generatedAt {
                    color = rule.withAlphaComponent(0.45)
                } else {
                    switch activity.level {
                    case 0: color = rule
                    case 1: color = cyan.withAlphaComponent(0.28)
                    case 2: color = cyan.withAlphaComponent(0.50)
                    case 3: color = cyan.withAlphaComponent(0.72)
                    default: color = cyan
                    }
                }
                color.setFill()
                let x = margin + CGFloat(week) * (cell + gap)
                let cellY = y + CGFloat(day) * (cell + gap)
                NSBezierPath(roundedRect: CGRect(x: x, y: cellY, width: cell, height: cell), xRadius: 2, yRadius: 2).fill()
            }
        }

        drawText(
            tr("完成任务与每 25 分钟专注都会提高活跃度", "Tasks and every 25 focus minutes increase activity"),
            in: CGRect(x: 230, y: y + 31, width: 310, height: 30),
            font: .systemFont(ofSize: 8),
            color: muted,
            alignment: .right
        )
    }

    private func drawDirectionRows(y: CGFloat) {
        let rows = directionRows
        if rows.isEmpty {
            drawText(tr("暂无方向数据", "No direction data"), in: CGRect(x: margin, y: y, width: 300, height: 20), font: .systemFont(ofSize: 9), color: muted)
            return
        }

        let maxCount = max(1, rows.map(\.count).max() ?? 1)
        for (index, row) in rows.prefix(4).enumerated() {
            let rowY = y + CGFloat(index) * 31
            let direction = row.direction == "未分类" ? tr("未分类", "Uncategorized") : row.direction
            drawText(direction, in: CGRect(x: margin, y: rowY, width: 155, height: 16), font: .systemFont(ofSize: 9, weight: .semibold), color: ink)
            drawText("\(row.count) TASKS · \(duration(row.seconds))", in: CGRect(x: 405, y: rowY, width: 140, height: 16), font: mono(size: 7, weight: .bold), color: muted, alignment: .right)
            rule.setFill()
            NSBezierPath(roundedRect: CGRect(x: margin, y: rowY + 19, width: 499, height: 4), xRadius: 2, yRadius: 2).fill()
            cyan.setFill()
            NSBezierPath(roundedRect: CGRect(x: margin, y: rowY + 19, width: 499 * CGFloat(row.count) / CGFloat(maxCount), height: 4), xRadius: 2, yRadius: 2).fill()
        }
    }

    private func drawTaskRow(_ task: TaskItem, y: CGFloat) {
        let height: CGFloat = 33
        NSColor(red: 0.975, green: 0.98, blue: 0.985, alpha: 1).setFill()
        NSBezierPath(roundedRect: CGRect(x: margin, y: y, width: 503, height: height), xRadius: 6, yRadius: 6).fill()
        lime.setFill()
        NSBezierPath(ovalIn: CGRect(x: margin + 10, y: y + (height - 7) / 2, width: 7, height: 7)).fill()
        drawText(task.title, in: CGRect(x: margin + 27, y: y + 4, width: 332, height: 12),
                 font: .systemFont(ofSize: 9, weight: .semibold), color: ink)
        drawText(task.displayDirection(in: payload.language), in: CGRect(x: 414, y: y + 5, width: 125, height: 11),
                 font: .systemFont(ofSize: 7, weight: .semibold), color: muted, alignment: .right)
        let comparison = payload.activity.comparison(for: task)
        drawText(comparison.description(in: payload.language), in: CGRect(x: margin + 27, y: y + 18, width: 466, height: 12),
                 font: mono(size: 7, weight: .semibold), color: muted)
    }

    private func drawSectionTitle(_ title: String, y: CGFloat) {
        drawText(title, in: CGRect(x: margin, y: y, width: 360, height: 17), font: mono(size: 9, weight: .bold), color: ink)
        drawLine(y: y + 22)
    }

    private func drawLine(y: CGFloat) {
        rule.setStroke()
        let path = NSBezierPath()
        path.move(to: CGPoint(x: margin, y: y))
        path.line(to: CGPoint(x: pageSize.width - margin, y: y))
        path.lineWidth = 1
        path.stroke()
    }

    private func drawFooter(page: Int, total: Int) {
        drawLine(y: 806)
        let generated = localizedDate(payload.generatedAt, includeTime: true)
        drawText(tr("由 TaskDeck 在本地生成", "Generated locally by TaskDeck") + " · \(generated)", in: CGRect(x: margin, y: 816, width: 360, height: 14), font: mono(size: 6.5, weight: .medium), color: muted)
        drawText("PAGE \(page) / \(total)", in: CGRect(x: 450, y: 816, width: 99, height: 14), font: mono(size: 6.5, weight: .bold), color: muted, alignment: .right)
    }

    private func drawText(
        _ text: String,
        in rect: CGRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left
    ) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(
            in: rect,
            withAttributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    private func mono(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    private func duration(_ seconds: Int) -> String {
        ReportActivity.duration(seconds)
    }

    private var intervalText: String {
        let start = localizedDate(payload.interval.start)
        let end = localizedDate(payload.interval.end.addingTimeInterval(-1))
        return "\(start) - \(end)"
    }

    private func localizedDate(_ date: Date, includeTime: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = payload.language.locale
        formatter.dateFormat = includeTime
            ? (payload.language == .simplifiedChinese ? "yyyy/MM/dd HH:mm" : "dd/MM/yyyy HH:mm")
            : (payload.language == .simplifiedChinese ? "yyyy/MM/dd" : "dd/MM/yyyy")
        return formatter.string(from: date)
    }

    private func tr(_ chinese: String, _ english: String) -> String {
        payload.language == .simplifiedChinese ? chinese : english
    }

    private var directionRows: [(direction: String, count: Int, seconds: Int)] {
        let taskGroups = Dictionary(grouping: payload.completedTasks, by: \.normalizedDirection)
        let focusGroups = Dictionary(grouping: payload.focusSessions, by: \.direction)
        let directions = Set(taskGroups.keys).union(focusGroups.keys)
        return directions.map { direction in
            (
                direction: direction,
                count: taskGroups[direction]?.count ?? 0,
                seconds: focusGroups[direction]?.reduce(0) { $0 + $1.durationSeconds } ?? 0
            )
        }.sorted {
            if $0.count != $1.count { return $0.count > $1.count }
            return $0.seconds > $1.seconds
        }
    }
}

private final class PDFCanvasView: NSView {
    var drawContent: (() -> Void)?

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawContent?()
    }
}
