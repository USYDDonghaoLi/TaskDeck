import AppKit
import SwiftUI

struct DesktopWidgetView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @State private var showingComposer = false
    @State private var editingTask: TaskItem?

    var body: some View {
        let plan = store.dailyPlan()
        let pending = plan.pending.filter { !$0.isBlocked(in: store.tasks) }
        let blocked = pending.isEmpty && !plan.pending.isEmpty
        ZStack {
            DeckTheme.void.ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "command")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(DeckTheme.cyan)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("TaskDeck")
                            .font(.system(size: 15, weight: .bold))
                            .tracking(-0.3)
                        Text(Date.now.formatted(.dateTime.weekday(.wide).month().day().locale(language.current.locale)))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DeckTheme.muted)
                    }
                    Spacer()
                    Button {
                        editingTask = nil
                        showingComposer = true
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(DeckTheme.void)
                            .frame(width: 28, height: 28)
                            .background(DeckTheme.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("添加任务", "Add task"))
                }
                .padding(17)

                Rectangle().fill(DeckTheme.border).frame(height: 1)

                if focus.active != nil {
                    DesktopFocusStrip()
                    Rectangle().fill(DeckTheme.border).frame(height: 1)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(language.text("今日进度", "Today's progress"))
                            .font(.system(size: 11, weight: .black))
                        Text(language.format("已完成 %d · 待办 %d", "%d done · %d open", plan.completedCount, plan.pending.count))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(DeckTheme.muted)
                            .tracking(0.6)
                    }
                    Spacer()
                    Text("\(plan.completionPercent)%")
                        .font(.system(size: 20, weight: .black))
                        .foregroundStyle(DeckTheme.cyan)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 14)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(DeckTheme.panelRaised)
                        Capsule().fill(DeckTheme.cyan).frame(width: geometry.size.width * plan.progress)
                    }
                }
                .frame(height: 4)
                .padding(.horizontal, 17)

                ScrollView {
                    LazyVStack(spacing: 0) {
                        if pending.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: blocked ? "lock" : "checkmark.seal.fill")
                                    .font(.system(size: 27, weight: .light))
                                    .foregroundStyle(DeckTheme.lime)
                                Text(blocked ? language.text("等待前置任务", "Waiting on prerequisites") : language.text("队列已清空", "Queue Cleared"))
                                    .font(.system(size: 14, weight: .semibold))
                                Text(blocked ? language.text("完成前置任务后可继续", "Finish the previous steps to continue.")
                                             : language.text("点击右上角的加号添加任务", "Use the plus button to add a task."))
                                    .font(.system(size: 12))
                                    .foregroundStyle(DeckTheme.muted)
                            }
                            .padding(.top, 55)
                        } else {
                            ForEach(pending) { task in
                                DesktopTaskRow(task: task) {
                                    editingTask = task
                                    showingComposer = true
                                }
                            }
                        }
                    }
                    .padding(17)
                }
                .scrollIndicators(.never)
            }
        }
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .sheet(isPresented: $showingComposer, onDismiss: { editingTask = nil }) {
            TaskComposerView(editingTask: editingTask)
                .environmentObject(store)
                .environmentObject(notifications)
                .environmentObject(language)
        }
        .background(
            WindowAccessor { window in
                window.level = .floating
                window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                window.titlebarAppearsTransparent = true
                window.isMovableByWindowBackground = true
                window.minSize = NSSize(width: 330, height: 400)
                window.backgroundColor = .clear
            }
        )
    }
}

private struct DesktopTaskRow: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    let task: TaskItem
    let onEdit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Button {
                var generatedTask: TaskItem?
                withAnimation(.easeInOut(duration: 0.2)) { generatedTask = store.toggle(task) }
                guard store.activeTasks.contains(where: { $0.id == task.id && $0.isCompleted }) else { return }
                if focus.active?.taskID == task.id { focus.refreshFromDatabase() }
                notifications.cancel(for: task)
                if let generatedTask { notifications.schedule(for: generatedTask) }
            } label: {
                RoundedRectangle(cornerRadius: 5)
                    .stroke(DeckTheme.cyan.opacity(0.7), lineWidth: 1)
                    .frame(width: 23, height: 23)
                    .overlay {
                        Circle().fill(DeckTheme.cyan.opacity(0.16)).frame(width: 7, height: 7)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("完成任务", "Complete task") + " " + task.title)

            VStack(alignment: .leading, spacing: 6) {
                Text(task.title)
                    .font(.system(size: 14, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                TaskMetadataLayout {
                    if task.priority != .normal {
                        Label(task.priority.title(in: language.current), systemImage: task.priority.symbol)
                            .foregroundStyle(task.priority == .urgent ? DeckTheme.warning : DeckTheme.violet)
                    }
                    Text(task.displayDirection(in: language.current))
                        .lineLimit(1)
                    Label(DailyPlan.duration(task.displayMinutes(on: Date())), systemImage: "timer")
                    if let dueAt = task.visibleStart(on: Date()) {
                        Label(dueAt.formatted(.dateTime.hour().minute().locale(language.current.locale)),
                              systemImage: task.reminderEnabled && task.reminderAt == nil ? "bell.fill" : "clock")
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
                TaskReminderLabel(task: task)
                TaskDeadlineLabel(task: task)
            }
            Spacer(minLength: 2)
            Button { _ = focus.beginOrToggle(task) } label: {
                Image(systemName: focus.active?.taskID == task.id && focus.active?.isPaused == false ? "pause.fill" : "play.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(focus.active?.taskID == task.id ? DeckTheme.void : DeckTheme.cyan)
                    .frame(width: 22, height: 22)
                    .background(focus.active?.taskID == task.id ? DeckTheme.cyan : DeckTheme.cyan.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .disabled(focus.active != nil && focus.active?.taskID != task.id && focus.active?.isPaused == false)
            .accessibilityLabel((focus.active?.taskID == task.id
                ? language.text("暂停或继续专注", "Pause or resume focus")
                : language.text("开始专注", "Start focus")) + " " + task.title)
            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("编辑任务", "Edit task") + " " + task.title)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(DeckTheme.border).frame(height: 1) }
        .overlay(alignment: .leading) {
            if focus.active?.taskID == task.id { Rectangle().fill(DeckTheme.cyan).frame(width: 2) }
        }
    }
}

private struct DesktopFocusStrip: View {
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore

    var body: some View {
        if let active = focus.active {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                HStack(spacing: 10) {
                    Button { active.isPaused ? focus.resume() : focus.pause() } label: {
                        Image(systemName: active.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DeckTheme.void)
                            .frame(width: 24, height: 24)
                            .background(DeckTheme.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(active.isPaused
                        ? language.text("继续专注", "Resume focus")
                        : language.text("暂停专注", "Pause focus"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(active.taskTitle)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(active.isPaused
                            ? language.text("已暂停", "PAUSED")
                            : language.text("专注进行中", "FOCUS ACTIVE"))
                            .font(.system(size: 6, weight: .black))
                            .foregroundStyle(active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
                            .tracking(0.7)
                    }
                    Spacer()
                    Text(format(Int(focus.elapsed(at: context.date))))
                        .font(.system(size: 13, weight: .black))
                        .monospacedDigit()
                    FocusFinishButton(variant: .desktop)
                }
                .padding(.horizontal, 17)
                .frame(height: 46)
                .background(DeckTheme.cyan.opacity(0.035))
            }
        }
    }

    private func format(_ seconds: Int) -> String {
        String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
