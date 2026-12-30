import AppKit
import SwiftUI

extension Notification.Name {
    static let taskDeckNewTask = Notification.Name("TaskDeck.command.newTask")
    static let taskDeckFocusSearch = Notification.Name("TaskDeck.command.focusSearch")
    static let taskDeckClearFilters = Notification.Name("TaskDeck.command.clearFilters")
    static let taskDeckOpenDesktop = Notification.Name("TaskDeck.command.openDesktop")
    static let taskDeckOpenFocusSwitcher = Notification.Name("TaskDeck.command.openFocusSwitcher")
    static let taskDeckSelectFilter = Notification.Name("TaskDeck.command.selectFilter")
}

struct DashboardView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.openWindow) private var openWindow

    @State private var filter: TaskFilter = .today
    @State private var selectedDirection: String?
    @State private var reportPeriod: ReportPeriod = .day
    @State private var showingComposer = false
    @State private var editingTask: TaskItem?
    @State private var highlightedTaskID: UUID?
    @State private var searchText = ""
    @State private var priorityFilter: TaskPriorityFilter = .all
    @State private var dateFilter: TaskDateFilter = .all
    @FocusState private var searchFocused: Bool
    @AppStorage("TaskDeck.hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some View {
        ZStack {
            DeckTheme.void.ignoresSafeArea()
            GridBackground().ignoresSafeArea()

            HStack(spacing: 0) {
                SidebarView(
                    filter: filter,
                    selectedDirection: selectedDirection,
                    onSelect: selectFilter,
                    onAdd: presentNewTask
                )
                .frame(width: 224)

                Rectangle()
                    .fill(DeckTheme.border)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    CommandHeader(
                        filter: filter,
                        selectedDirection: selectedDirection,
                        onAdd: presentNewTask,
                        showDesktop: { openWindow(id: "desktop") }
                    )

                    SearchFilterBar(
                        searchText: $searchText,
                        priorityFilter: $priorityFilter,
                        dateFilter: $dateFilter,
                        searchFocus: $searchFocused,
                        list: filter,
                        direction: selectedDirection,
                        onRecall: { saved in
                            selectFilter(saved.list, direction: saved.direction)
                            searchText = saved.query
                            priorityFilter = saved.priority
                            dateFilter = saved.date
                        }
                    )

                    Rectangle()
                        .fill(DeckTheme.border)
                        .frame(height: 1)

                    FocusConsoleView()

                    HStack(spacing: 0) {
                        TaskBoardView(
                            filter: filter,
                            direction: selectedDirection,
                            searchText: searchText,
                            priorityFilter: priorityFilter,
                            dateFilter: dateFilter,
                            highlightedTaskID: highlightedTaskID,
                            onEdit: presentEditor
                        )
                            .frame(minWidth: 470, maxWidth: .infinity, maxHeight: .infinity)

                        Rectangle()
                            .fill(DeckTheme.border)
                            .frame(width: 1)

                        ReportPanel(period: $reportPeriod)
                            .frame(width: 310)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .foregroundStyle(DeckTheme.text)
        .fontDesign(.monospaced)
        .environment(\.colorScheme, .dark)
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if let deleted = store.lastDeletedTask {
                    HStack(spacing: 12) {
                        Label(
                            language.format("“%@”已移到回收站", "“%@” moved to Trash", deleted.title),
                            systemImage: "trash"
                        )
                        Button(language.text("撤销", "Undo")) {
                            if let restored = store.undoLastDelete() {
                                notifications.schedule(for: restored)
                            }
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DeckTheme.cyan)
                        .fontWeight(.black)
                    }
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(DeckTheme.panelRaised)
                    .clipShape(Capsule())
                }
                if let error = store.persistenceError {
                    Label(localizedPersistenceError(error), systemImage: "externaldrive.badge.exclamationmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DeckTheme.warning)
                        .padding(.horizontal, 14)
                        .frame(height: 34)
                        .background(DeckTheme.panelRaised)
                        .clipShape(Capsule())
                }
            }
            .padding(.bottom, 12)
        }
        .overlay {
            if !hasCompletedOnboarding && store.tasks.isEmpty && store.persistenceError == nil {
                OnboardingView {
                    hasCompletedOnboarding = true
                    presentNewTask()
                } onSkip: {
                    hasCompletedOnboarding = true
                }
                .environmentObject(language)
            }
        }
        .sheet(isPresented: $showingComposer, onDismiss: { editingTask = nil }) {
            TaskComposerView(editingTask: editingTask, filter: filter, selectedDirection: selectedDirection)
                .environmentObject(store)
                .environmentObject(notifications)
                .environmentObject(language)
        }
        .background(
            WindowAccessor { window in
                window.title = "TaskDeck"
                window.titlebarAppearsTransparent = true
                window.isMovableByWindowBackground = true
                window.minSize = NSSize(width: 1_020, height: 680)
            }
        )
        .onOpenURL(perform: openDeepLink)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.refreshFromDisk()
            focus.refreshFromDatabase()
            notifications.refreshStatus()
        }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckNewTask)) { _ in presentNewTask() }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckFocusSearch)) { _ in searchFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckClearFilters)) { _ in
            selectFilter(filter)
        }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckOpenDesktop)) { _ in openWindow(id: "desktop") }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckSelectFilter)) { notification in
            guard let rawValue = notification.object as? String, let selected = TaskFilter(rawValue: rawValue) else { return }
            selectFilter(selected)
        }
    }

    private func selectFilter(_ selected: TaskFilter, direction: String? = nil) {
        searchFocused = false
        searchText = ""
        priorityFilter = .all
        dateFilter = .all
        highlightedTaskID = nil
        selectedDirection = direction
        filter = selected
    }

    private func presentNewTask() {
        editingTask = nil
        showingComposer = true
    }

    private func presentEditor(_ task: TaskItem) {
        editingTask = task
        showingComposer = true
    }

    private func openDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "taskdeck" else { return }

        switch url.host?.lowercased() {
        case "today": selectFilter(.today)
        case "inbox": selectFilter(.inbox)
        case "task":
            guard
                let idText = url.pathComponents.dropFirst().first,
                let id = UUID(uuidString: idText),
                let task = store.activeTasks.first(where: { $0.id == id })
            else { return }

            let destination: TaskFilter = task.isCompleted ? .completed : (task.dueAt == nil ? .inbox : .allTasks)
            selectFilter(destination, direction: task.normalizedDirection)
            DispatchQueue.main.async {
                highlightedTaskID = id
            }
        default: return
        }
    }

    private func localizedPersistenceError(_ error: String) -> String {
        guard language.current == .english else { return error }
        if error.contains("读取失败") {
            return "The task database could not be loaded. The legacy JSON and database files were preserved."
        }
        if error.contains("保存失败") {
            return "The task database could not be saved. The pre-change backup is still available."
        }
        if error.contains("刷新失败") {
            return "The shared database could not be refreshed. Existing on-screen data was retained."
        }
        return error
    }
}

private struct OnboardingView: View {
    @EnvironmentObject private var language: LanguageStore
    let onStart: () -> Void
    let onSkip: () -> Void

    var body: some View {
        ZStack {
            DeckTheme.void.opacity(0.97).ignoresSafeArea()
            GridBackground().ignoresSafeArea()

            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "command.square.fill")
                        .font(.system(size: 45, weight: .black))
                        .foregroundStyle(DeckTheme.cyan)
                        .accessibilityHidden(true)
                    Text("TASKDECK // FIRST BOOT")
                        .font(.system(size: 9, weight: .black))
                        .tracking(1.8)
                        .foregroundStyle(DeckTheme.cyan)
                    Text(language.text("把方向变成今天能完成的精准行动", "Turn direction into precise actions you can finish today"))
                        .font(.system(size: 22, weight: .black))
                        .multilineTextAlignment(.center)
                    Text(language.text("所有内容默认只保存在你的 Mac，并在每次修改前自动备份。", "Everything stays on your Mac by default and is backed up before every change."))
                        .font(.system(size: 10))
                        .foregroundStyle(DeckTheme.muted)
                }

                HStack(alignment: .top, spacing: 12) {
                    onboardingFeature(
                        "scope",
                        language.text("方向 + 精准任务", "Direction + Precise Task"),
                        language.text("先写清长期方向，再定义下一步可执行动作。", "Name the long-term direction, then define the next executable action.")
                    )
                    onboardingFeature(
                        "timer",
                        language.text("专注 + 复盘", "Focus + Review"),
                        language.text("为任务计时，用日、周、月报告回看真实投入。", "Time a task and review actual effort in daily, weekly, and monthly reports.")
                    )
                    onboardingFeature(
                        "command",
                        language.text("键盘优先", "Keyboard First"),
                        language.text("⌘N 新建 · ⌘F 搜索 · ⌘1/2/3/4 切换任务流", "⌘N new · ⌘F search · ⌘1/2/3/4 switch task views")
                    )
                }
                .frame(maxWidth: 780)

                LanguageSelector(selection: $language.current)
                .frame(width: 220)
                .accessibilityLabel(language.text("界面语言", "Interface language"))

                HStack(spacing: 12) {
                    Button(language.text("先看看界面", "Explore First"), action: onSkip)
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(DeckTheme.muted)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Button(action: onStart) {
                        Label(language.text("创建第一个任务", "Create My First Task"), systemImage: "arrow.right")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(DeckTheme.void)
                            .padding(.horizontal, 20)
                            .frame(height: 40)
                            .background(DeckTheme.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(40)
        }
        .accessibilityElement(children: .contain)
    }

    private func onboardingFeature(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(DeckTheme.cyan)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 11, weight: .black))
            Text(detail)
                .font(.system(size: 9))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckPanel(radius: 12, padding: 15)
        .accessibilityElement(children: .combine)
    }
}

private struct SearchFilterBar: View {
    @EnvironmentObject private var language: LanguageStore
    @Binding var searchText: String
    @Binding var priorityFilter: TaskPriorityFilter
    @Binding var dateFilter: TaskDateFilter
    let searchFocus: FocusState<Bool>.Binding
    let list: TaskFilter
    let direction: String?
    let onRecall: (SavedTaskView) -> Void

    private var isFiltering: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || priorityFilter != .all
            || dateFilter != .all
    }

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DeckTheme.cyan)
                TextField(language.text("全局搜索任务、方向、备注或子任务", "Search tasks, directions, notes, or subtasks"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .focused(searchFocus)
                    .accessibilityLabel(language.text("全局搜索", "Global search"))
                    .accessibilityHint(language.text("搜索任务名称、大方向、备注和子任务", "Search task titles, directions, notes, and subtasks"))
                Text("⌘F")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(DeckTheme.muted)
            }
            .padding(.horizontal, 11)
            .frame(maxWidth: 410)
            .frame(height: 32)
            .background(DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(searchFocus.wrappedValue ? DeckTheme.cyan.opacity(0.7) : DeckTheme.border))

            Picker(language.text("优先级", "Priority"), selection: $priorityFilter) {
                ForEach(TaskPriorityFilter.allCases) { item in
                    Text(item.title(in: language.current)).tag(item)
                }
            }
            .labelsHidden()
            .frame(width: 140)
            .accessibilityLabel(language.text("优先级筛选", "Priority filter"))

            Picker(language.text("日期", "Date"), selection: $dateFilter) {
                ForEach(TaskDateFilter.allCases) { item in
                    Text(item.title(in: language.current)).tag(item)
                }
            }
            .labelsHidden()
            .frame(width: 130)
            .accessibilityLabel(language.text("日期筛选", "Date filter"))

            SavedViewsButton(list: list, direction: direction, query: searchText,
                             priority: priorityFilter, date: dateFilter, onRecall: onRecall)

            if isFiltering {
                Button {
                    searchText = ""
                    priorityFilter = .all
                    dateFilter = .all
                } label: {
                    Label(language.text("清除", "Clear"), systemImage: "xmark.circle.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(DeckTheme.muted)
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 24)
        .frame(height: 48)
        .background(DeckTheme.void.opacity(0.72))
        .onExitCommand {
            if searchFocus.wrappedValue {
                searchFocus.wrappedValue = false
            } else if isFiltering {
                searchText = ""
                priorityFilter = .all
                dateFilter = .all
            }
        }
    }
}

private struct SavedViewsButton: View {
    @EnvironmentObject private var language: LanguageStore
    let list: TaskFilter
    let direction: String?
    let query: String
    let priority: TaskPriorityFilter
    let date: TaskDateFilter
    let onRecall: (SavedTaskView) -> Void

    @AppStorage(SavedTaskView.key) private var data = Data("[]".utf8)
    @State private var name = ""
    @State private var showing = false
    @State private var removing: UUID?
    @State private var writeFailed = false

    private var current: SavedTaskView {
        SavedTaskView(name: name, list: list, direction: direction, query: query,
                      priority: priority, date: date)
    }

    private func summary(_ view: SavedTaskView) -> String {
        let scope = view.query.isEmpty ? (view.direction ?? view.list.title(in: language.current)) : "Search “\(view.query)”"
        return [scope, view.priority.title(in: language.current), view.date.title(in: language.current)]
            .joined(separator: " · ")
    }

    private func update(_ views: [SavedTaskView]) {
        guard let encoded = try? JSONEncoder().encode(views) else { writeFailed = true; return }
        data = encoded
        writeFailed = false
        removing = nil
    }

    var body: some View {
        Button {
            name = ""
            removing = nil
            showing = true
        } label: {
            Label("Saved views", systemImage: "bookmark")
                .labelStyle(.iconOnly)
        }
        .help("Save filters or open a saved view")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Saved views").font(.headline)
                Text(summary(current)).lineLimit(3).font(.caption)
                if let views = SavedTaskView.read(data) {
                    HStack {
                        TextField("View name", text: $name)
                        Button("Save") {
                            guard let latest = SavedTaskView.read(data), current.canSave(in: latest) else { return }
                            update(latest + [current])
                            if !writeFailed { name = "" }
                        }.disabled(!current.canSave(in: views))
                    }
                    if writeFailed {
                        Text("Could not save these views.").font(.caption)
                    } else if !name.isEmpty && !current.canSave(in: views) {
                        Text("Choose a unique name of 1–48 visible characters.").font(.caption)
                    } else {
                        Text("Saved on this Mac. Relative dates update each day.").font(.caption)
                    }
                    if !views.isEmpty {
                        Divider()
                        ScrollView {
                            VStack(spacing: 12) {
                                ForEach(views) { view in
                                    savedRow(view)
                                }
                            }
                        }.frame(height: min(240, CGFloat(views.count) * 56))
                    }
                } else {
                    Text("Saved views could not be read. The original data is unchanged.")
                }
            }.padding(16).frame(width: 350)
        }
    }

    private func savedRow(_ view: SavedTaskView) -> some View {
        HStack {
            if removing == view.id {
                Text("Remove “\(view.name)”?").lineLimit(1)
                Spacer()
                Button("Cancel") { removing = nil }
                Button("Remove", role: .destructive) {
                    guard let latest = SavedTaskView.read(data) else { return }
                    update(latest.filter { $0.id != view.id })
                }
            } else {
                Button {
                    showing = false
                    onRecall(view)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(view.name).font(.headline).lineLimit(1)
                        Text(summary(view)).font(.caption).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help(summary(view))
                Button {
                    removing = view.id
                } label: {
                    Label("Remove \(view.name)", systemImage: "trash").labelStyle(.iconOnly)
                }
            }
        }.frame(minHeight: 40)
    }
}

private struct SidebarView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter
    let selectedDirection: String?
    let onSelect: (TaskFilter, String?) -> Void
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(DeckTheme.cyan)
                        .frame(width: 34, height: 34)
                    Image(systemName: "command")
                        .font(.system(size: 17, weight: .black))
                        .foregroundStyle(DeckTheme.void)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("TASKDECK")
                        .font(.system(size: 14, weight: .black))
                        .tracking(1.2)
                    Text("PERSONAL OPS")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(DeckTheme.muted)
                        .tracking(1.4)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 18)

            Button(action: onAdd) {
                HStack {
                    Image(systemName: "plus")
                    Text(language.text("新建精准任务", "New Precise Task"))
                    Spacer()
                    Text("⌘N")
                        .foregroundStyle(DeckTheme.void.opacity(0.6))
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(DeckTheme.void)
                .padding(.horizontal, 13)
                .frame(height: 39)
                .background(DeckTheme.cyan)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("n", modifiers: .command)
            .accessibilityLabel(language.text("新建精准任务", "New precise task"))
            .accessibilityHint(language.text("打开任务编辑器，快捷键 Command N", "Opens the task editor. Shortcut Command N."))
            .padding(.horizontal, 14)
            .padding(.bottom, 20)

            Text(language.text("任务流", "Task Flow"))
                .sidebarLabel()

            VStack(spacing: 4) {
                ForEach(TaskFilter.allCases) { item in
                    SidebarRow(
                        title: item.title(in: language.current),
                        symbol: item.symbol,
                        count: store.count(for: item),
                        isSelected: filter == item && selectedDirection == nil
                    ) {
                        onSelect(item, nil)
                    }
                }
            }
            .padding(.horizontal, 10)

            Text(language.text("作战方向", "Directions"))
                .sidebarLabel()
                .padding(.top, 16)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(store.directions, id: \.self) { direction in
                        SidebarRow(
                            title: direction,
                            symbol: "arrow.up.right",
                            count: store.count(for: direction),
                            isSelected: selectedDirection == direction
                        ) {
                            onSelect(.allTasks, direction)
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            HStack(spacing: 7) {
                Circle()
                    .fill(DeckTheme.lime)
                    .frame(width: 6, height: 6)
                    .shadow(color: DeckTheme.lime, radius: 5)
                Text("LOCAL DATA + BACKUP // ONLINE")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(DeckTheme.muted)
                    .tracking(0.6)
            }
            .padding(18)
        }
        .background(DeckTheme.panel.opacity(0.58))
    }
}

private struct SidebarRow: View {
    @EnvironmentObject private var language: LanguageStore
    let title: String
    let symbol: String
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 18)
                    .foregroundStyle(isSelected ? DeckTheme.cyan : DeckTheme.muted)
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .bold : .medium))
                    .lineLimit(1)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(isSelected ? DeckTheme.cyan : DeckTheme.muted)
                }
            }
            .foregroundStyle(isSelected ? DeckTheme.text : DeckTheme.muted)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(isSelected ? DeckTheme.cyan.opacity(0.09) : .clear)
            .overlay(alignment: .leading) {
                if isSelected {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(DeckTheme.cyan)
                        .frame(width: 2, height: 18)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(isSelected ? language.text("已选中", "Selected") : "")
    }
}

private struct CommandHeader: View {
    @EnvironmentObject private var language: LanguageStore
    @State private var showingPlanner = false
    let filter: TaskFilter
    let selectedDirection: String?
    let onAdd: () -> Void
    let showDesktop: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(selectedDirection ?? filter.title(in: language.current))
                    .font(.system(size: 18, weight: .black))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .help(selectedDirection ?? filter.title(in: language.current))
                Text(Date.now.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(language.current.locale)))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(DeckTheme.muted)
            }

            Spacer()

            settingsControl

            Button {
                showingPlanner = true
            } label: {
                Label("Planner", systemImage: "calendar.day.timeline.left")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .help("Plan a day or week and review time conflicts")
            .sheet(isPresented: $showingPlanner) { PlannerView() }

            Button(action: showDesktop) {
                Label(language.text("桌面悬浮", "Desktop Board"), systemImage: "rectangle.on.rectangle")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .help(language.text("打开一个可置顶的紧凑任务板", "Open the compact always-on-top task board"))

            Button(action: onAdd) {
                Label(language.text("添加任务", "Add Task"), systemImage: "plus")
                    .headerButton(accented: true)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 24)
        .frame(height: 78)
        .background(DeckTheme.void.opacity(0.72))
    }

    @ViewBuilder
    private var settingsControl: some View {
        if #available(macOS 14.0, *) {
            SettingsLink {
                settingsLabel
            }
            .buttonStyle(.plain)
            .help(language.text("打开设置与数据管理", "Open settings and data management"))
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                settingsLabel
            }
            .buttonStyle(.plain)
            .help(language.text("打开设置与数据管理", "Open settings and data management"))
        }
    }

    private var settingsLabel: some View {
        Label(
            "\(language.text("设置", "Settings")) · \(language.current.shortLabel)",
            systemImage: "gearshape"
        )
        .headerButton()
    }
}

private extension View {
    func sidebarLabel() -> some View {
        self
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(DeckTheme.muted)
            .textCase(.uppercase)
            .tracking(1.4)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
    }

    func headerButton(accented: Bool = false) -> some View {
        self
            .font(.system(size: 10, weight: .bold))
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(accented ? DeckTheme.void : DeckTheme.text)
            .padding(.horizontal, 13)
            .frame(height: 34)
            .background(accented ? DeckTheme.cyan : DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if !accented {
                    RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border)
                }
            }
    }
}

struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window { configure(window) }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window { configure(window) }
        }
    }
}
