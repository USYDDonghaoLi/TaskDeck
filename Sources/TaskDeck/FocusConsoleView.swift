import SwiftUI

struct FocusConsoleView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore

    var body: some View {
        if let active = focus.active {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let elapsed = focus.elapsed(at: context.date)
                let target = focus.goalSeconds(for: active)
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Button {
                            active.isPaused ? focus.resume() : focus.pause()
                        } label: {
                            Image(systemName: active.isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(DeckTheme.cyan)
                                .frame(width: 26, height: 26)
                                .background(DeckTheme.cyan.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(active.isPaused
                            ? language.text("继续专注", "Resume focus")
                            : language.text("暂停专注", "Pause focus"))

                        Text(focus.activeBlock.map {
                            language.format("第 %d/%d 段", "Block %d/%d", $0.number, $0.count)
                        } ?? (active.isPaused ? language.text("已暂停", "Paused") : language.text("专注中", "Focusing")))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(active.isPaused ? DeckTheme.muted : DeckTheme.cyan)
                            .fixedSize()
                        Text(active.taskTitle)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                            .help(active.taskTitle + " · " + (active.direction == "未分类"
                                  ? language.text("未分类", "Uncategorized") : active.direction))

                        Spacer(minLength: 2)
                        Text(Self.formatDuration(Int(elapsed)))
                            .font(.system(size: 14, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .frame(width: 80, alignment: .trailing)
                        Text("/ " + (target % 60 == 0 ? DailyPlan.duration(target / 60) : Self.formatDuration(target)))
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(DeckTheme.muted)
                            .fixedSize()
                            .accessibilityLabel(Self.goalLabel(target, language: language))

                        if focus.activeBlock != nil { BlockExtensionButton() }
                        FocusFinishButton(variant: .console)

                        Menu {
                            Button(language.text("放弃本次记录", "Discard This Session"), role: .destructive) { focus.discardActive() }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(DeckTheme.muted)
                                .frame(width: 24, height: 28)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel(language.text("更多专注操作", "More focus actions"))
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 40)

                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(DeckTheme.panelRaised)
                            Rectangle()
                                .fill(elapsed >= Double(target) ? DeckTheme.lime : DeckTheme.cyan)
                                .frame(width: geometry.size.width * min(1, elapsed / Double(max(1, target))))
                        }
                    }
                    .frame(height: 2)
                }
                .background(DeckTheme.panel.opacity(0.88))
            }
        }
    }

    static func goalLabel(_ seconds: Int, language: LanguageStore) -> String {
        if seconds < 60 { return language.format("目标 %d 秒", "Goal %d seconds", seconds) }
        if seconds % 60 == 0 { return language.format("目标 %d 分钟", "Goal %d minutes", seconds / 60) }
        return language.format("目标 %d 分 %d 秒", "Goal %dm %ds", seconds / 60, seconds % 60)
    }

    static func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remaining = seconds % 60
        return hours > 0
            ? String(format: "%02d:%02d:%02d", hours, minutes, remaining)
            : String(format: "%02d:%02d", minutes, remaining)
    }
}

struct BlockExtensionButton: View {
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @State private var warning: FocusStore.ExtensionWarning?
    @State private var reviewed: ActiveFocus?
    @State private var previousTarget: Int?
    @State private var showing = false

    var body: some View {
        Button("+5m") { extend() }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(DeckTheme.cyan)
            .frame(width: 40, height: 30)
            .background(DeckTheme.cyan.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            .help(language.text("本段加时 5 分钟，保留原计划", "Extend this block by 5 minutes without moving the plan"))
            .disabled(focus.blockExtension(at: Date()) == nil)
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                if let warning {
                    HStack(spacing: 8) {
                        Text(summary(warning)).font(.callout).lineLimit(2).frame(maxWidth: 245)
                        Button(language.text("取消", "Cancel")) { showing = false }.keyboardShortcut(.cancelAction)
                        if warning.cappedSeconds != nil {
                            Button(language.text("加到空档结束", "Until next")) { extend(limit: true) }
                        }
                        Button(language.text("仍要加时", "Extend anyway")) { extend(approved: true) }
                    }
                    .padding(10)
                }
            }
    }

    private func summary(_ warning: FocusStore.ExtensionWarning) -> String {
        let name: String
        switch warning.source {
        case .task(let task): name = task.title
        case .projection(let task): name = language.text("预计重复 ", "Projected repeat ") + task.title
        case .calendar: name = language.text("日历忙时", "Calendar busy")
        case .unavailable: return language.text("无法读取当前安排。", "Availability unavailable.")
        }
        let time = warning.start?.formatted(date: .omitted, time: .shortened) ?? ""
        return time + " · " + name + " · " + language.format("重叠 %d 分钟", "%d min overlap", warning.overlapMinutes)
    }

    private func extend(approved: Bool = false, limit: Bool = false) {
        let now = Date()
        guard let extra = focus.blockExtension(at: now) else { showing = false; return }
        let bounds = DateInterval(start: Calendar.current.startOfDay(for: now), end: extra.span.end)
        let busy = CalendarAvailability.shared.intervals(in: bounds, fresh: true)
        let next = focus.extensionWarning(at: now, busy: busy)
        if approved || limit {
            guard reviewed == focus.active, previousTarget == focus.portableGoalSeconds else {
                showing = false
                return
            }
            guard let next, let warning, warning.source == next.source, warning.start == next.start,
                  !limit || next.cappedSeconds != nil else {
                warning = next
                showing = next != nil
                return
            }
        } else if let next {
            reviewed = focus.active
            previousTarget = focus.portableGoalSeconds
            warning = next
            showing = true
            return
        }
        if focus.extendBlock(at: now, busy: busy, approved: approved, cap: limit ? next?.cappedSeconds : nil) {
            showing = false
        }
    }
}

struct BlockStatus: View {
    let block: FocusStore.Block
    let now: Date
    let remaining: Int
    @EnvironmentObject private var language: LanguageStore
    @ObservedObject private var availability = CalendarAvailability.shared
    @State private var spans = [DateInterval]()

    var body: some View {
        let busy = spans.first { $0.end > now }
        let label = language.format("第 %d/%d 段", "Block %d/%d", block.number, block.count)
        Text(label + hint(busy))
            .lineLimit(1)
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
            .foregroundStyle(remaining <= 0 || busy != nil ? DeckTheme.warning : DeckTheme.cyan)
            .task(id: availability.revision) {
                guard !availability.selected.isEmpty else { spans = []; return }
                while !Task.isCancelled {
                    let bounds = DateInterval(start: Date(), duration: 3600)
                    spans = availability.intervals(in: bounds, fresh: true) ?? []
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { return }
                }
            }
    }

    private func hint(_ busy: DateInterval?) -> String {
        if let busy {
            let minutes = Int(ceil(busy.start.timeIntervalSince(now) / 60))
            return minutes <= 0 ? language.text(" · 正值忙时", " · Busy now") :
                language.format(" · %d 分钟后忙时", " · Busy in %dm", minutes)
        }
        return remaining <= 0 ? language.text(" · 已到点", " · Time up") : ""
    }
}

struct RemainingMinutesField: View {
    @EnvironmentObject private var language: LanguageStore
    @Binding var value: String
    let task: TaskItem
    let seconds: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(language.text("还需（分钟）", "Work left (min)"))
                TextField(language.text("暂不确定", "Unsure"), text: $value)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 110)
                ForEach([15, 30], id: \.self) { minutes in
                    Button("\(minutes)") { value = String(minutes) }
                }
            }
            if seconds >= task.estimatedMinutes * 60 {
                Text(language.text("已用完当前估时", "Current estimate reached"))
                    .foregroundStyle(DeckTheme.warning)
            }
            if !value.isEmpty {
                let spent = (seconds + 59) / 60
                let total = spent + (Int(value).flatMap { (1...3600).contains($0) ? $0 : nil } ?? 0)
                let booked = task.scheduleParts.reduce(0) { $0 + $1.minutes }
                if total <= spent || total > 3600 {
                    Text(language.text("请输入正整数，总估时不能超过 3600 分钟。", "Use whole minutes. The total must fit in 3600 min."))
                        .foregroundStyle(DeckTheme.warning)
                } else if total < booked {
                    Text(language.text("新总估时比已排时长短，请先调整计划。", "The new total is below booked time. Adjust bookings first."))
                        .foregroundStyle(DeckTheme.warning)
                } else {
                    Text(language.format("已记录时间向上取整至 %d 分钟 · 新总估时 %d 分钟", "Recorded time rounded up to %d min · new total %d min", spent, total))
                    Text(task.recurrence == .none
                         ? language.text("保留原计划和初始估时。", "Bookings and the original estimate stay intact.")
                         : language.text("保留原计划。下次重复沿用新总估时。", "Bookings stay intact. The next repeat uses the new total."))
                }
            }
        }
        .font(.caption)
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum FocusFinishButtonVariant {
    case hud
    case console
    case desktop
}

private enum FocusFinishAction: Equatable {
    case stop
    case complete
    case next
}

struct FocusFinishButton: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore

    let variant: FocusFinishButtonVariant
    @State private var isPresented = false
    @State private var note = ""
    @State private var remaining = ""
    @State private var estimateFailed = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            buttonLabel
        }
        .buttonStyle(.plain)
        .help(language.text("选择如何结束本次专注", "Choose how to finish this focus session"))
        .accessibilityLabel(language.text("结束专注选项", "Finish focus options"))
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            finishPopover
        }
        .onChange(of: focus.active?.taskID) { _ in
            isPresented = false
            note = ""
            remaining = ""
            estimateFailed = false
        }
    }

    @ViewBuilder
    private var buttonLabel: some View {
        switch variant {
        case .hud:
            Label(language.text("结束", "Finish"), systemImage: "stop.fill")
                .font(.system(size: 8, weight: .black))
                .foregroundStyle(DeckTheme.text)
                .padding(.horizontal, 11)
                .frame(height: 34)
                .background(DeckTheme.panelRaised)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(DeckTheme.border))
        case .console:
            Text(language.text("结束专注", "Finish focus"))
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
                .foregroundStyle(DeckTheme.text)
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(DeckTheme.panelRaised)
                .clipShape(RoundedRectangle(cornerRadius: 7))
        case .desktop:
            Text(language.text("结束", "Finish"))
                .font(.system(size: 7, weight: .black))
                .foregroundStyle(DeckTheme.muted)
        }
    }

    private var finishPopover: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 3) {
                Text(focus.activeBlock == nil ? language.text("结束本次专注", "Finish This Focus Session")
                                               : language.text("本段专注", "Block focus"))
                    .font(.system(size: 16, weight: .semibold))
                Text(focus.active?.taskTitle ?? "")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(language.text("本次完成了什么（可选）", "What did you accomplish? (optional)"))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
                TextField(language.text("用一句话记录成果", "Capture the outcome in one sentence"), text: $note)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .regular))
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(DeckTheme.panelRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(DeckTheme.border))
            }

            if let active = focus.active, let task = store.pendingTasks.first(where: { $0.id == active.taskID }) {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let live = active.runningSince.map { max(0, Int(context.date.timeIntervalSince($0))) } ?? 0
                    RemainingMinutesField(value: $remaining, task: task, seconds: focus.seconds(for: task.id) + live)
                }
                if estimateFailed {
                    Text(language.text("未结束专注。请检查估时和计划，或清空剩余时间后重试。",
                                       "Focus remains active. Check bookings and estimate or clear work left to retry."))
                        .foregroundStyle(DeckTheme.warning).font(.caption)
                }
            }

            VStack(spacing: 7) {
                finishOption(
                    title: focus.activeBlock == nil ? language.text("仅结束专注", "Finish Focus Only")
                                                     : language.text("结束本段", "Finish this block"),
                    detail: focus.activeBlock == nil ? language.text("任务仍保持未完成", "Keep the task open")
                                                      : language.text("记录实际用时，保留整项任务与计划", "Save actual time and keep the task and plan"),
                    symbol: "stop.circle",
                    color: DeckTheme.cyan,
                    action: .stop
                )
                finishOption(
                    title: focus.activeBlock == nil ? language.text("结束并完成任务", "Finish and Complete Task")
                                                     : language.text("完成整项任务", "Complete entire task"),
                    detail: language.text("勾选任务并保留专注记录", "Complete the task and keep the focus history"),
                    symbol: "checkmark.circle.fill",
                    color: DeckTheme.lime,
                    action: .complete,
                    isDisabled: !remaining.isEmpty
                )
                finishOption(
                    title: language.text("结束并切换到下一项", "Finish and Start Next"),
                    detail: nextTask.map { language.text("下一项：", "Next: ") + $0.title }
                        ?? language.text("没有其他待办任务", "No other pending task"),
                    symbol: "arrow.right.circle.fill",
                    color: DeckTheme.muted,
                    action: .next,
                    isDisabled: nextTask == nil
                )
            }
        }
        .padding(16)
        .frame(width: 380)
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .fontDesign(.default)
    }

    private func finishOption(
        title: String,
        detail: String,
        symbol: String,
        color: Color,
        action: FocusFinishAction,
        isDisabled: Bool = false
    ) -> some View {
        Button { finish(action) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(color)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Text(detail)
                        .font(.system(size: 11))
                        .foregroundStyle(DeckTheme.muted)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background(DeckTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))
            .opacity(isDisabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
    }

    private var nextTask: TaskItem? {
        guard let activeTaskID = focus.active?.taskID else { return nil }
        return store.focusCandidates.first { $0.id != activeTaskID }
    }

    private func finish(_ action: FocusFinishAction) {
        guard let active = focus.active else { return }
        let currentTask = store.activeTasks.first { $0.id == active.taskID }
        let followingTask = nextTask
        let minutes = remaining.isEmpty ? nil : Int(remaining)
        guard remaining.isEmpty || (action != .complete && (1...3600).contains(minutes ?? 0)) else {
            estimateFailed = true
            return
        }
        _ = focus.finish(note: note, switching: action == .next && followingTask != nil, remainingMinutes: minutes)
        guard focus.active == nil else { estimateFailed = true; return }
        if minutes != nil { store.refreshFromDisk() }

        if action == .complete, let currentTask, !currentTask.isCompleted {
            let generatedTask = store.toggle(currentTask)
            guard store.activeTasks.contains(where: { $0.id == currentTask.id && $0.isCompleted }) else { return }
            notifications.cancel(for: currentTask)
            if let generatedTask {
                notifications.schedule(for: generatedTask)
            }
        } else if action == .next, let followingTask,
                  focus.beginOrToggle(followingTask) {
            experience.recordRecentTask(followingTask.id)
        }

        note = ""
        isPresented = false
    }
}
