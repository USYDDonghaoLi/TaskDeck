import AppKit
import SwiftUI

private enum PlannerText {
    static func clock(_ date: Date, calendar: Calendar) -> String {
        let value = LocalTimeInput.clock(date, in: calendar)
        return value.hasSuffix(":00") ? String(value.prefix(5)) : value
    }

    static func stamp(_ date: Date, calendar: Calendar) -> String {
        "\(DayStamp.string(date, calendar: calendar)) \(localTime(date, calendar: calendar))"
    }

    static func localTime(_ date: Date, calendar: Calendar) -> String {
        let time = clock(date, calendar: calendar)
        guard calendar.dateInterval(of: .day, for: date)?.duration != 86_400,
              let zone = calendar.timeZone.abbreviation(for: date) else { return time }
        return "\(time) \(zone)"
    }

    static func span(_ task: TaskItem, calendar: Calendar) -> String {
        guard let start = task.dueAt else { return "Inbox" }
        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
        let finish = calendar.isDate(start, inSameDayAs: end)
            ? localTime(end, calendar: calendar) : stamp(end, calendar: calendar)
        return "\(stamp(start, calendar: calendar)) – \(finish)"
    }

    static func color(_ task: TaskItem) -> Color {
        switch task.priority {
        case .urgent: return DeckTheme.warning
        case .important: return Color(red: 0.74, green: 0.64, blue: 1)
        case .normal: return DeckTheme.cyan
        }
    }
}

private struct PlannerDay: Identifiable {
    let date: Date
    let end: Date
    let blocks: [PlanBlock]
    var id: Date { date }
    var minutes: Int { Int(end.timeIntervalSince(date) / 60) }

    // Drawing follows elapsed minutes. Repeated local hours have separate rows.
    func offset(_ instant: Date) -> CGFloat {
        CGFloat(instant.timeIntervalSince(date) / 60)
    }

    func slot(at offset: CGFloat, calendar: Calendar) -> Date? {
        guard offset.isFinite, offset >= 0, offset < CGFloat(minutes) else { return nil }
        let elapsed = min(Int((offset / 15).rounded()) * 15, minutes - 15)
        let instant = date.addingTimeInterval(Double(elapsed) * 60)
        let wallMinute = calendar.component(.hour, from: instant) * 60 + calendar.component(.minute, from: instant)
        return Planner.slot(on: date, minute: wallMinute, calendar: calendar)
    }
}

private struct PlannerRange {
    let days: [PlannerDay]
    let planned: [TaskItem]
    let overlaps: Set<UUID>
    let hasInbox: Bool

    init(containing date: Date, week: Bool, tasks: [TaskItem], calendar: Calendar) {
        days = Planner.days(containing: date, week: week, calendar: calendar).compactMap { day in
            guard let interval = calendar.dateInterval(of: .day, for: day) else { return nil }
            return PlannerDay(
                date: interval.start, end: interval.end,
                blocks: Planner.blocks(tasks: tasks, on: day, calendar: calendar)
            )
        }
        var seen: Set<UUID> = []
        let blocks = days.flatMap(\.blocks)
        planned = blocks.compactMap { seen.insert($0.task.id).inserted ? $0.task : nil }
        overlaps = Set(blocks.filter(\.hasConflicts).map(\.task.id))
        hasInbox = tasks.contains { $0.dueAt == nil }
    }
}

private struct PlannerDraft {
    let task: TaskItem
    var input: LocalTimeInput

    init(_ task: TaskItem, start: Date, calendar: Calendar) {
        self.task = task
        input = LocalTimeInput(start, calendar: calendar)
    }

    func resolved(in calendar: Calendar) -> Date? {
        var value = input
        if value.time.utf8.count == 5 { value.time += ":00" }
        return value.resolved(in: calendar)
    }
}

private struct PlannerPreview {
    let task: TaskItem
    let start: Date
    var end: Date { start.addingTimeInterval(Double(task.estimatedMinutes) * 60) }
}

struct PlannerView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @Environment(\.dismiss) private var dismiss

    @State private var calendar = DayStamp.gregorian(.current)
    @State private var anchor = Date()
    @State private var week = false
    @State private var inbox = false
    @State private var query = ""
    @State private var draft: PlannerDraft?
    @State private var feedback = ""
    @State private var failed = false

    var body: some View {
        let tasks = store.pendingTasks
        let range = PlannerRange(containing: anchor, week: week, tasks: tasks, calendar: calendar)
        let unscheduled = tasks.filter { $0.dueAt == nil }
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1_020, height: 710)
        VStack(spacing: 0) {
            toolbar
            Divider()
            HStack(spacing: 0) {
                PlannerTimeline(
                    range: range, anchor: anchor, calendar: calendar, selection: draft?.task,
                    preview: preview, showDay: { anchor = $0; week = false },
                    select: { select($0) }, propose: propose
                )
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    if let draft {
                        editor(binding(for: draft), tasks: tasks)
                            .id(draft.task.id)
                    } else {
                        chooser(range: range, unscheduled: unscheduled)
                    }
                    if !feedback.isEmpty {
                        Text(feedback)
                            .font(.callout)
                            .foregroundStyle(failed ? DeckTheme.warning : DeckTheme.lime)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .frame(width: 284)
                .frame(maxHeight: .infinity, alignment: .topLeading)
                .background(DeckTheme.panel)
            }
        }
        .frame(width: min(900, max(760, screen.width - 80)), height: min(610, max(470, screen.height - 90)))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
        .environment(\.calendar, calendar)
        .environment(\.timeZone, calendar.timeZone)
        .fontDesign(.monospaced)
    }

    private var toolbar: some View {
        HStack(spacing: 10) {
            Label("Planner", systemImage: "calendar")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(DeckTheme.cyan)
            Spacer()
            Picker("Time span", selection: $week) {
                Text("Day").tag(false)
                Text("Week").tag(true)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 135)
            Button("Today") { anchor = Date() }
            Button { step(-1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(week ? "Previous week" : "Previous day")
            DatePicker("Selected day", selection: $anchor, displayedComponents: .date)
                .labelsHidden()
                .datePickerStyle(.field)
            Button { step(1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel(week ? "Next week" : "Next day")
            Spacer()
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .frame(height: 60)
    }

    private func step(_ delta: Int) {
        guard let date = calendar.date(byAdding: .day, value: delta * (week ? 7 : 1), to: anchor),
              DayStamp.isValid(DayStamp.string(date, calendar: calendar)) else { return }
        anchor = date
    }

    private var preview: PlannerPreview? {
        guard let draft, let start = draft.resolved(in: calendar), start != draft.task.dueAt,
              Planner.canPlace(draft.task, at: start, calendar: calendar) else { return nil }
        return PlannerPreview(task: draft.task, start: start)
    }

    // A date field can read its binding while AppKit is removing the editor.
    private func binding(for current: PlannerDraft) -> Binding<PlannerDraft> {
        Binding(
            get: { draft.flatMap { $0.task.id == current.task.id ? $0 : nil } ?? current },
            set: { if draft?.task.id == current.task.id { draft = $0 } }
        )
    }

    private func select(_ task: TaskItem, start: Date? = nil) {
        let now = Date()
        let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let suggested = calendar.isDate(now, inSameDayAs: anchor) ? min(1_425, (minute / 15 + 1) * 15) : 540
        let target = start ?? task.dueAt ?? Planner.slot(on: anchor, minute: suggested, calendar: calendar) ?? anchor
        draft = PlannerDraft(task, start: target, calendar: calendar)
        feedback = ""
        failed = false
    }

    private func propose(_ task: TaskItem, start: Date?) {
        guard let start else {
            failed = true
            feedback = "Drop inside a day or enter a time in the editor."
            return
        }
        select(task, start: start)
    }

    private func chooser(range: PlannerRange, unscheduled: [TaskItem]) -> some View {
        let entries = inbox ? unscheduled : range.planned
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = entries.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                || $0.displayDirection(in: .english).localizedCaseInsensitiveContains(search)
        }
        return VStack(alignment: .leading, spacing: 12) {
            Picker("Tasks", selection: $inbox) {
                Text("Planned \(range.planned.count)").tag(false)
                Text("Inbox \(unscheduled.count)").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Search tasks or directions", text: $query)
                .textFieldStyle(.roundedBorder)
            if matches.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: inbox ? "tray" : "calendar")
                        .font(.title)
                    Text(!search.isEmpty ? "No matching tasks." : inbox ? "Inbox is empty." : "No planned tasks here.")
                    if !inbox && !unscheduled.isEmpty {
                        Button("Schedule from Inbox") { inbox = true; query = "" }
                    }
                }
                .font(.callout)
                .foregroundStyle(DeckTheme.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(matches) { task in
                            taskRow(task, conflict: range.overlaps.contains(task.id))
                        }
                    }
                    .padding(.trailing, 5)
                }
            }
            Text("Select any open task to preview a new time. All directions are included.")
                .font(.caption)
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func taskRow(_ task: TaskItem, conflict: Bool) -> some View {
        let late = task.dueAt.map { $0 < Date() } ?? false
        let priority = task.priority.title(in: .english)
        return Button { select(task) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(priority).foregroundStyle(PlannerText.color(task))
                    Text("\(task.estimatedMinutes)m").foregroundStyle(DeckTheme.muted)
                    Spacer()
                    if late { Text("Late").foregroundStyle(DeckTheme.warning) }
                    if conflict {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .accessibilityLabel("Overlaps another task")
                            .foregroundStyle(DeckTheme.warning)
                    }
                }
                .font(.caption)
                Text(task.title).font(.callout.bold()).lineLimit(2)
                if task.dueAt != nil {
                    Text(PlannerText.span(task, calendar: calendar)).font(.caption)
                }
                Text(task.displayDirection(in: .english))
                    .font(.caption).foregroundStyle(DeckTheme.muted).lineLimit(1)
            }
            .padding(10)
            .background(DeckTheme.panelRaised, in: RoundedRectangle(cornerRadius: 9))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(task.title)
    }

    private func editor(_ binding: Binding<PlannerDraft>, tasks: [TaskItem]) -> some View {
        let task = binding.wrappedValue.task
        let start = binding.wrappedValue.resolved(in: calendar)
        let stale = !tasks.contains { $0.id == task.id && TaskStore.matchesBlock($0, task) }
        let conflicts = start.map { Planner.conflicts(for: task, at: $0, tasks: tasks) } ?? []
        let valid = start.map { $0 == task.dueAt || Planner.canPlace(task, at: $0, calendar: calendar) } ?? false
        let canApply = valid && !stale && start != task.dueAt
        return VStack(alignment: .leading, spacing: 12) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(task.title).font(.headline).lineLimit(3).help(task.title)
                    Text("\(task.displayDirection(in: .english)) · \(task.priority.title(in: .english)) · \(task.estimatedMinutes)m")
                        .foregroundStyle(PlannerText.color(task))
                        .lineLimit(2)
                    Text(PlannerText.span(task, calendar: calendar)).foregroundStyle(DeckTheme.muted)
                    Divider()
                    Text("Proposed start").font(.callout.bold())
                    HStack(spacing: 8) {
                        DatePicker("Start date", selection: binding.input.day, displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.field)
                        TextField("HH:mm:ss", text: binding.input.time)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Start time")
                            .accessibilityHint("Use 24-hour time, for example 09:15:00.")
                            .frame(width: 94)
                    }
                    Text("24-hour · HH:mm or HH:mm:ss")
                        .foregroundStyle(DeckTheme.muted)
                    if stale {
                        notice("This task changed or closed. Select it again.")
                    } else if let start, valid {
                        let end = start.addingTimeInterval(Double(task.estimatedMinutes) * 60)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Start  \(PlannerText.stamp(start, calendar: calendar))")
                            Text("End    \(PlannerText.stamp(end, calendar: calendar))")
                        }
                        .foregroundStyle(DeckTheme.cyan)
                        if let interval = calendar.dateInterval(of: .day, for: start), interval.duration > 86_400 {
                            Text("New times use the first occurrence of a repeated hour.")
                                .foregroundStyle(DeckTheme.muted)
                        }
                        if start == task.dueAt {
                            Text("Choose a different time.").foregroundStyle(DeckTheme.muted)
                        }
                        if let deadline = task.deadlineDay {
                            if deadline < DayStamp.string(start, calendar: calendar) {
                                notice("Starts after deadline \(deadline).")
                            } else {
                                Text("Deadline \(deadline)")
                            }
                        }
                        if start < Date() { notice("This start is in the past.") }
                        if !conflicts.isEmpty {
                            notice("Overlaps \(conflicts.count) other \(conflicts.count == 1 ? "task" : "tasks")")
                            ForEach(conflicts) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).bold()
                                    Text(PlannerText.span(item, calendar: calendar))
                                        .font(.caption).foregroundStyle(DeckTheme.muted)
                                }
                            }
                        }
                        if let reminder = task.reminderAt {
                            Text("Reminder stays at \(PlannerText.stamp(reminder, calendar: calendar)).")
                        } else if task.reminderEnabled {
                            Text("Reminder follows the new plan.")
                        }
                        if focus.active?.taskID == task.id {
                            Text("The current timer will stay unchanged.")
                        }
                    } else {
                        notice("Use an existing local time and dates from 1583 to 9999.")
                    }
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(5)
            }
            HStack {
                Button("Cancel") { draft = nil; feedback = "" }
                Spacer()
                Button {
                    guard let start else { return }
                    apply(task, start: start, conflicts: conflicts)
                } label: {
                    Text(conflicts.isEmpty || !canApply ? "Apply" : "Move anyway")
                        .font(.callout.bold())
                        .foregroundStyle(DeckTheme.void)
                        .frame(width: 130, height: 30)
                        .background(
                            canApply ? (conflicts.isEmpty ? DeckTheme.cyan : DeckTheme.warning) : DeckTheme.muted,
                            in: RoundedRectangle(cornerRadius: 7)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!canApply)
            }
        }
        .onChange(of: binding.wrappedValue.input.day) { date in
            if !calendar.isDate(date, inSameDayAs: anchor) { anchor = date }
        }
    }

    private func notice(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.callout)
            .foregroundStyle(DeckTheme.warning)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func apply(_ task: TaskItem, start: Date, conflicts: [TaskItem]) {
        guard let updated = store.moveBlock(task, to: start, accepting: conflicts) else {
            store.refreshFromDisk()
            failed = true
            feedback = "The plan changed. Review current tasks and overlaps, then try again."
            return
        }
        notifications.cancel(for: task)
        notifications.schedule(for: updated)
        draft = nil
        query = ""
        inbox = false
        failed = false
        anchor = start
        feedback = "Planned for \(PlannerText.stamp(start, calendar: calendar))."
    }
}

private struct PlannerTimeline: View {
    private struct Position: Equatable {
        let date: Date?
        let compact: Bool
        let taskID: UUID?
        let hour: Int
    }

    let range: PlannerRange
    let anchor: Date
    let calendar: Calendar
    let selection: TaskItem?
    let preview: PlannerPreview?
    let showDay: (Date) -> Void
    let select: (TaskItem) -> Void
    let propose: (TaskItem, Date?) -> Void

    @GestureState private var drag: PlannerPreview?
    private let axis: CGFloat = 48
    private var height: CGFloat { CGFloat(range.days.map(\.minutes).max() ?? 1_440) }
    private var compact: Bool { range.days.count > 1 }
    private var proposed: PlannerPreview? { drag ?? preview }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
            GeometryReader { geometry in
                let width = max(1, (geometry.size.width - axis - 12) / CGFloat(max(range.days.count, 1)))
                VStack(spacing: 0) {
                    headings(width: width).frame(maxWidth: .infinity, alignment: .leading)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            grid(width: width)
                                .padding(.vertical, 14)
                        }
                        .task(id: position) {
                            await Task.yield()
                            if !Task.isCancelled {
                                proxy.scrollTo("planner-hour-\(position.hour)", anchor: .top)
                            }
                        }
                        .overlay { emptyState }
                    }
                }
            }
            Divider()
            footer
        }
    }

    private var summary: some View {
        HStack(spacing: 10) {
            Text(compact ? "Week of \(DayStamp.string(range.days[0].date, calendar: calendar))"
                 : DayStamp.string(anchor, calendar: calendar))
                .bold()
            Text("\(range.planned.count) open").foregroundStyle(DeckTheme.muted)
            Spacer()
            if !range.overlaps.isEmpty {
                Label("\(range.overlaps.count) overlapping", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(DeckTheme.warning)
            }
        }
        .font(.callout)
        .padding(.horizontal, 14)
        .frame(height: 38)
    }

    private func headings(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            Text("Local")
                .font(.caption2).foregroundStyle(DeckTheme.muted)
                .frame(width: axis)
            ForEach(range.days) { day in
                let active = calendar.isDate(day.date, inSameDayAs: anchor)
                let name = calendar.shortWeekdaySymbols[calendar.component(.weekday, from: day.date) - 1]
                Button { showDay(day.date) } label: {
                    HStack(spacing: 4) {
                        Text(name)
                        Text("\(calendar.component(.day, from: day.date))").bold()
                        if calendar.isDateInToday(day.date) {
                            Circle().fill(DeckTheme.cyan).frame(width: 5, height: 5)
                        }
                    }
                    .font(.system(size: 11))
                    .frame(width: width, height: 32)
                    .foregroundStyle(active ? DeckTheme.cyan : DeckTheme.text)
                    .background(active ? DeckTheme.cyan.opacity(0.09) : DeckTheme.panelRaised)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open \(DayStamp.string(day.date, calendar: calendar)) in day view")
            }
        }
    }

    @ViewBuilder private var emptyState: some View {
        if range.planned.isEmpty && selection == nil {
            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.plus")
                    .font(.title2).foregroundStyle(DeckTheme.cyan)
                Text(compact ? "This week is open" : "This day is open").bold()
                Text(range.hasInbox ? "Select an Inbox task to plan time here." : "Try another date or add a task on the board.")
                    .font(.callout).foregroundStyle(DeckTheme.muted)
            }
            .deckPanel()
            .allowsHitTesting(false)
        }
    }

    private var footer: some View {
        HStack {
            if let drag {
                Text("Release to preview \(PlannerText.stamp(drag.start, calendar: calendar))")
                    .foregroundStyle(DeckTheme.cyan)
            } else {
                Text(selection == nil
                     ? "Drag start blocks in 15-minute steps. Select a task for exact times."
                     : "Click open space for a new start. Edit overnight tasks in the list.")
                Spacer(minLength: 4)
                Text(calendar.timeZone.identifier).lineLimit(1)
            }
        }
        .foregroundStyle(DeckTheme.muted)
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    private var position: Position {
        let starts = range.days.flatMap { day in
            day.blocks.compactMap { block -> Int? in
                if let selection, selection.id != block.id { return nil }
                guard block.start == block.task.dueAt else { return nil }
                return Int(day.offset(block.start))
            }
        }
        let proposedMinute = preview.flatMap { candidate in
            range.days.first { $0.date <= candidate.start && candidate.start < $0.end }
                .map { Int($0.offset(candidate.start)) }
        }
        let minute = proposedMinute ?? starts.min() ?? (range.planned.isEmpty ? 540 : 0)
        return Position(date: range.days.first?.date, compact: compact, taskID: selection?.id,
                        hour: max(0, minute / 60 - 1))
    }

    private func grid(width: CGFloat) -> some View {
        let gridWidth = CGFloat(range.days.count) * width
        return ZStack(alignment: .topLeading) {
            ForEach(Array(range.days.enumerated()), id: \.element.date) { index, day in
                dayBackground(day, width: width)
                    .offset(x: axis + CGFloat(index) * width)
            }
            VStack(spacing: 0) {
                ForEach(0...Int(height / 60), id: \.self) { hour in
                    HStack(spacing: 6) {
                        Text(tick(hour: hour))
                            .font(.system(size: 9).monospacedDigit()).foregroundStyle(DeckTheme.muted)
                            .frame(width: axis - 6, alignment: .trailing)
                            .offset(y: 6)
                            .overlay(alignment: .trailing) {
                                if !compact, let day = range.days.first,
                                   day.minutes != 1_440, hour * 60 < day.minutes {
                                    let date = day.date.addingTimeInterval(Double(hour * 3_600))
                                    Text(calendar.timeZone.abbreviation(for: date) ?? "")
                                        .font(.system(size: 8))
                                        .foregroundStyle(DeckTheme.warning)
                                        .offset(y: 18)
                                }
                            }
                        Rectangle().fill(DeckTheme.border).frame(width: gridWidth, height: 1)
                    }
                    .offset(y: -5)
                    .frame(height: CGFloat(hour * 60) < height ? 60 : 1, alignment: .top)
                    .id("planner-hour-\(hour)")
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            ForEach(Array(range.days.enumerated()), id: \.element.date) { index, day in
                let left = axis + CGFloat(index) * width
                dayContent(day, width: width)
                    .offset(x: left)
            }
        }
        .frame(width: axis + gridWidth, height: height, alignment: .topLeading)
        .coordinateSpace(name: "planner-grid")
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tick(hour: Int) -> String {
        if !compact, let day = range.days.first {
            guard hour * 60 < day.minutes else { return "24:00" }
            let instant = day.date.addingTimeInterval(Double(hour * 3_600))
            return PlannerText.clock(instant, calendar: calendar)
        }
        return hour <= 24 ? String(format: "%02d:00", hour) : ""
    }

    private func dayBackground(_ day: PlannerDay, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(calendar.isDateInToday(day.date) ? DeckTheme.cyan.opacity(0.035) : DeckTheme.panel.opacity(0.4))
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { gesture in
                    if let selection { propose(selection, day.slot(at: gesture.location.y, calendar: calendar)) }
                })
            Rectangle().fill(DeckTheme.border).frame(width: 1)
            ForEach(0..<max(1, day.minutes / 60), id: \.self) { hour in
                Rectangle().fill(DeckTheme.border.opacity(0.44))
                    .frame(width: width, height: 1)
                    .offset(y: CGFloat(hour * 60 + 30))
                    .allowsHitTesting(false)
                if compact && day.minutes != 1_440 {
                    let time = day.date.addingTimeInterval(Double(hour * 3_600))
                    Text(PlannerText.clock(time, calendar: calendar))
                        .font(.system(size: 8)).foregroundStyle(DeckTheme.warning)
                        .offset(x: 3, y: CGFloat(hour * 60) + 1)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(width: width, height: CGFloat(day.minutes))
        .accessibilityHidden(true)
    }

    private func dayContent(_ day: PlannerDay, width: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(day.blocks) { block in
                let lane = width / CGFloat(max(1, block.columnCount))
                let blockWidth = max(1, lane - 3)
                let top = day.offset(block.start)
                let length = max(1, day.offset(block.end) - top - 1)
                let continued = block.start > (block.task.dueAt ?? block.start)
                blockView(block, width: blockWidth, height: length, continued: continued)
                    .contentShape(Rectangle())
                    .onTapGesture { select(block.task) }
                    .gesture(continued ? nil : blockDrag(block, from: day, width: width))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { select(block.task) }
                    .offset(x: CGFloat(block.column) * lane + 1.5, y: top)
            }
            if let proposed, proposed.start < day.end && proposed.end > day.date {
                let top = day.offset(max(day.date, proposed.start))
                let bottom = day.offset(min(day.end, proposed.end))
                RoundedRectangle(cornerRadius: 5)
                    .fill(DeckTheme.cyan.opacity(0.15))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(
                        DeckTheme.cyan, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])
                    ))
                    .frame(width: max(1, width - 4), height: max(2, bottom - top))
                    .offset(x: 2, y: top)
                    .allowsHitTesting(false)
            }
            if calendar.isDateInToday(day.date) {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    Rectangle().fill(DeckTheme.lime)
                        .frame(width: width, height: 1)
                        .overlay(alignment: .leading) { Circle().fill(DeckTheme.lime).frame(width: 5, height: 5) }
                        .offset(y: day.offset(context.date))
                }
                .allowsHitTesting(false)
            }
        }
        .frame(width: width, height: CGFloat(day.minutes), alignment: .topLeading)
    }

    private func blockView(_ block: PlanBlock, width: CGFloat, height: CGFloat, continued: Bool) -> some View {
        let task = block.task
        let tint = PlannerText.color(task)
        let selected = selection?.id == task.id
        let conflict = block.hasConflicts
        let late = (task.dueAt ?? block.start) < Date()
        let title = (continued ? "↳ " : "") + task.title
        let span = PlannerText.span(task, calendar: calendar)
        let clock = width > 260 ? PlannerText.localTime : PlannerText.clock
        let start = clock(block.start, calendar)
        let finish = clock(block.end, calendar)
        let detail = "\(span) · \(task.priority.title(in: .english))" + (conflict ? " · Overlap" : "") + (late ? " · Late" : "")
        let small = compact || width < 95
        return ZStack(alignment: height > 90 ? .topLeading : .leading) {
            tint.opacity(selected ? 0.32 : 0.15)
            Rectangle().fill(tint).frame(width: min(3, width))
            if width > 20 && width < 48 && height > 10 {
                VStack(alignment: .leading, spacing: 3) {
                    if conflict && height > 35 {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DeckTheme.warning)
                    }
                    Text(title).bold().lineLimit(height > 50 ? 2 : 1)
                    if height > 21 {
                        Text(start.prefix(5)).font(.system(size: 7)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .font(.system(size: 8))
                .padding(.leading, 5)
                .padding(.top, height > 90 ? 5 : 0)
            } else if width >= 48 && height > 10 {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 3) {
                        if conflict { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(DeckTheme.warning) }
                        if late && width > 55 { Image(systemName: "clock.badge.exclamationmark").foregroundStyle(DeckTheme.warning) }
                        Text(title).bold().lineLimit(height > 65 ? 2 : 1)
                        if width > 180 && height < 30 {
                            Spacer(minLength: 3)
                            Text("\(start) – \(finish)").foregroundStyle(tint).fixedSize()
                        }
                    }
                    if height >= (small ? 23 : 30) {
                        Text(width >= 94 ? "\(start) – \(finish)" : start).lineLimit(1)
                            .foregroundStyle(tint)
                    }
                    if height >= 46 && width > 53 {
                        Text(task.priority.title(in: .english))
                            .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .font(.system(size: small ? 9 : 11))
                .padding(.leading, min(7, width * 0.2))
                .padding(.trailing, 2)
                .padding(.top, height > 90 ? 7 : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: width, height: height, alignment: .leading)
        .background(DeckTheme.void)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(selected ? DeckTheme.cyan : tint.opacity(0.38)))
        .help("\(title)\n\(detail)" + (continued ? "\nSelect to change the original start." : ""))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
    }

    private func blockDrag(_ block: PlanBlock, from day: PlannerDay, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("planner-grid"))
            .updating($drag) { value, stage, _ in
                stage = destination(block, day: day, width: width, location: value.location, translation: value.translation)
                    .map { PlannerPreview(task: block.task, start: $0) }
            }
            .onEnded { value in
                propose(block.task, destination(
                    block, day: day, width: width, location: value.location, translation: value.translation
                ))
            }
    }

    private func destination(
        _ block: PlanBlock, day: PlannerDay, width: CGFloat, location: CGPoint, translation: CGSize
    ) -> Date? {
        guard block.start == block.task.dueAt, width > 0, location.x >= axis,
              location.x < axis + CGFloat(range.days.count) * width else { return nil }
        let index = Int((location.x - axis) / width)
        guard location.y >= 0, location.y < CGFloat(range.days[index].minutes) else { return nil }
        return range.days[index].slot(at: day.offset(block.start) + translation.height, calendar: calendar)
    }
}
