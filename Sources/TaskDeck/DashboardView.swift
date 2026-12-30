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
    @Environment(\.self) private var environment

    @State private var filter: TaskFilter = .today
    @State private var selectedDirection: String?
    @State private var reportPeriod: ReportPeriod = .day
    @State private var showingComposer = false
    @State private var showingDaily = false
    @State private var showingSmart = false
    @State private var showingProjects = false
    @State private var showingPlanner = false
    @State private var showingCommands = false
    @State private var commandDestination: CommandDestination?
    @State private var editingTask: TaskItem?
    @State private var highlightedTaskID: UUID?
    @State private var searchText = ""
    @State private var limitToList = false
    @State private var priorityFilter: TaskPriorityFilter = .all
    @State private var dateFilter: TaskDateFilter = .all
    @State private var slotMinutes: Int?
    @FocusState private var searchFocused: Bool
    @AppStorage("TaskDeck.hasCompletedOnboarding") private var hasCompletedOnboarding = false

    var body: some View {
        ZStack {
            DeckTheme.void.ignoresSafeArea()

            HStack(spacing: 0) {
                SidebarView(
                    filter: filter,
                    selectedDirection: selectedDirection,
                    onSelect: selectFilter,
                    showProjects: { showingProjects = true }
                )
                .frame(width: 204)

                Rectangle()
                    .fill(DeckTheme.border)
                    .frame(width: 1)

                VStack(spacing: 0) {
                    CommandHeader(
                        filter: filter,
                        selectedDirection: selectedDirection,
                        onAdd: presentNewTask,
                        showCommands: { showingCommands = true },
                        showPlanner: { showingPlanner = true },
                        showDesktop: { openWindow(id: "desktop") }
                    )

                    SearchFilterBar(
                        searchText: $searchText,
                        limitToList: $limitToList,
                        priorityFilter: $priorityFilter,
                        dateFilter: $dateFilter,
                        slotMinutes: $slotMinutes,
                        searchFocus: $searchFocused,
                        list: filter,
                        direction: selectedDirection,
                        onRecall: { saved in
                            selectFilter(saved.list, direction: saved.direction)
                            searchText = saved.query
                            limitToList = saved.limitToList == true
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
                            limitToList: limitToList,
                            priorityFilter: priorityFilter,
                            dateFilter: dateFilter,
                            slotMinutes: $slotMinutes,
                            highlightedTaskID: highlightedTaskID,
                            onEdit: presentEditor
                        )
                            .frame(minWidth: 470, maxWidth: .infinity, maxHeight: .infinity)

                        Rectangle()
                            .fill(DeckTheme.border)
                            .frame(width: 1)

                        ReportPanel(period: $reportPeriod)
                            .frame(width: 296)
                            .frame(maxHeight: .infinity)
                    }
                }
            }
        }
        .foregroundStyle(DeckTheme.text)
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
                    .font(.system(size: 12, weight: .medium))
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
        .sheet(isPresented: $showingDaily) { DailyReviewView() }
        .sheet(isPresented: $showingSmart) { SmartScheduleView(didApply: { _ in }) }
        .sheet(isPresented: $showingProjects) { DeliveryProjectsView() }
        .sheet(isPresented: $showingPlanner) { PlannerView() }
        .sheet(isPresented: $showingCommands, onDismiss: openCommandDestination) {
            CommandPalette { commandDestination = $0 }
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

    // Wait for the palette's sheet to close before presenting a second sheet.
    private func openCommandDestination() {
        guard let destination = commandDestination else { return }
        commandDestination = nil
        switch destination {
        case .add: presentNewTask()
        case .search: searchFocused = true
        case .clear: selectFilter(filter)
        case .list(let item): selectFilter(item)
        case .planner: showingPlanner = true
        case .projects: showingProjects = true
        case .daily: showingDaily = true
        case .smart: showingSmart = true
        case .desktop: openWindow(id: "desktop")
        case .settings:
            if #available(macOS 14.0, *) {
                environment.openSettings()
            } else {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }

    private func selectFilter(_ selected: TaskFilter, direction: String? = nil) {
        searchFocused = false
        searchText = ""
        priorityFilter = .all
        dateFilter = .all
        highlightedTaskID = nil
        slotMinutes = nil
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
            DeckTheme.void.ignoresSafeArea()

            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Image(systemName: "command.square.fill")
                        .font(.system(size: 45, weight: .bold))
                        .foregroundStyle(DeckTheme.cyan)
                        .accessibilityHidden(true)
                    Text("TaskDeck")
                        .font(.system(size: 16, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(DeckTheme.cyan)
                    Text(language.text("安排今天的任务", "Plan your day"))
                        .font(.system(size: 22, weight: .bold))
                        .multilineTextAlignment(.center)
                    Text(language.text("所有内容默认只保存在你的 Mac，并在每次修改前自动备份。", "Everything stays on your Mac by default and is backed up before every change."))
                        .font(.system(size: 13))
                        .foregroundStyle(DeckTheme.muted)
                }

                HStack(alignment: .top, spacing: 12) {
                    onboardingFeature(
                        "scope",
                        language.text("任务与方向", "Tasks and directions"),
                        language.text("先写清长期方向，再定义下一步可执行动作。", "Name the long-term direction, then define the next executable action.")
                    )
                    onboardingFeature(
                        "timer",
                        language.text("专注与复盘", "Focus and review"),
                        language.text("为任务计时，用日、周、月报告回看真实投入。", "Time a task and review actual effort in daily, weekly, and monthly reports.")
                    )
                    onboardingFeature(
                        "command",
                        language.text("键盘优先", "Keyboard First"),
                        language.text("⌘K 命令面板 · ⌘N 新建 · ⌘F 搜索", "⌘K commands · ⌘N new · ⌘F search")
                    )
                }
                .frame(maxWidth: 780)

                LanguageSelector(selection: $language.current)
                .frame(width: 220)
                .accessibilityLabel(language.text("界面语言", "Interface language"))

                HStack(spacing: 12) {
                    Button(language.text("先看看界面", "Explore First"), action: onSkip)
                        .buttonStyle(.plain)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(DeckTheme.muted)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    Button(action: onStart) {
                        Label(language.text("创建第一个任务", "Create My First Task"), systemImage: "arrow.right")
                            .font(.system(size: 13, weight: .bold))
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
                .font(.system(size: 14, weight: .bold))
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .deckPanel(radius: 8, padding: 15)
        .accessibilityElement(children: .combine)
    }
}

private struct SearchFilterBar: View {
    @EnvironmentObject private var language: LanguageStore
    @Binding var searchText: String
    @Binding var limitToList: Bool
    @Binding var priorityFilter: TaskPriorityFilter
    @Binding var dateFilter: TaskDateFilter
    @Binding var slotMinutes: Int?
    let searchFocus: FocusState<Bool>.Binding
    let list: TaskFilter
    let direction: String?
    let onRecall: (SavedTaskView) -> Void

    private var canSuggest: Bool {
        (list == .today || (list == .allTasks && direction != nil))
            && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isFiltering: Bool {
        !searchText.isEmpty || priorityFilter != .all || dateFilter != .all || slotMinutes != nil
    }

    private func reset() {
        searchText = ""
        priorityFilter = .all
        dateFilter = .all
        slotMinutes = nil
    }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(searchFocus.wrappedValue ? DeckTheme.cyan : DeckTheme.muted)
                TextField(language.text("搜索任务、方向或备注", "Search tasks, directions or notes"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .focused(searchFocus)
                    .accessibilityLabel(limitToList ? language.text("范围内搜索", "Search current list") : language.text("全局搜索", "Global search"))
                    .accessibilityHint(language.text("搜索任务名称、大方向、备注和子任务", "Search task titles, directions, notes, and subtasks"))
                Text("⌘F").keyHint()
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 145, maxWidth: .infinity)
            .frame(height: 31)
            .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(searchFocus.wrappedValue ? DeckTheme.cyan : DeckTheme.border))

            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let current = direction ?? list.title(in: language.current)
                let global = language.text("全局", "Everywhere")
                choice(limitToList ? language.text("当前范围", "Current") : global,
                       name: language.text("搜索范围", "Search scope"), symbol: "scope", active: limitToList) {
                    Picker(language.text("搜索范围", "Search scope"), selection: $limitToList) {
                        Text(global).tag(false)
                        Text(current).tag(true)
                    }.pickerStyle(.inline).labelsHidden()
                }
                .help(limitToList ? current : global)
            }
            choice(priorityFilter == .all ? language.text("优先级", "Priority") : priorityFilter.title(in: language.current),
                   name: language.text("优先级筛选", "Priority filter"), symbol: "flag", active: priorityFilter != .all) {
                Picker(language.text("优先级", "Priority"), selection: $priorityFilter) {
                    ForEach(TaskPriorityFilter.allCases) { item in
                        Text(item.title(in: language.current)).tag(item)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }
            choice(dateFilter == .all ? language.text("日期", "Date") : dateFilter.title(in: language.current),
                   name: language.text("日期筛选", "Date filter"), symbol: "calendar", active: dateFilter != .all) {
                Picker(language.text("日期", "Date"), selection: $dateFilter) {
                    ForEach(TaskDateFilter.allCases) { item in
                        Text(item.title(in: language.current)).tag(item)
                    }
                }.pickerStyle(.inline).labelsHidden()
            }

            if canSuggest {
                choice(slotMinutes.map { language.format("%d 分钟", "%d min", $0) } ?? language.text("可用时间", "Time available"),
                       name: language.text("可用时间", "Time available"), symbol: "clock", active: slotMinutes != nil) {
                    ForEach([15, 30, 60], id: \.self) { value in
                        Button {
                            slotMinutes = slotMinutes == value ? nil : value
                        } label: {
                            let title = language.format("%d 分钟", "%d minutes", value)
                            if slotMinutes == value {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                        .accessibilityAddTraits(slotMinutes == value ? .isSelected : [])
                    }
                    if slotMinutes != nil {
                        Divider()
                        Button(language.text("隐藏推荐", "Hide suggestions")) { slotMinutes = nil }
                    }
                }
                .help(language.text("按可用时间推荐任务", "Suggest tasks that fit your time"))
            }
            SavedViewsButton(list: list, direction: direction, query: searchText, limitToList: limitToList,
                             priority: priorityFilter, date: dateFilter, onRecall: onRecall)

            if isFiltering {
                Button(action: reset) {
                    Label(language.text("清除筛选", "Clear filters"), systemImage: "xmark.circle")
                        .labelStyle(.iconOnly).frame(width: 24, height: 28)
                }
                .foregroundStyle(DeckTheme.muted)
                .buttonStyle(.plain)
                .help(language.text("清除筛选", "Clear filters"))
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 8)
        .frame(height: 42)
        .onChange(of: canSuggest) { available in
            if !available { slotMinutes = nil }
        }
        .onExitCommand {
            if searchFocus.wrappedValue { searchFocus.wrappedValue = false }
            else if isFiltering { reset() }
        }
    }

    private func choice<Content: View>(_ title: String, name: String, symbol: String, active: Bool,
                                       @ViewBuilder content: () -> Content) -> some View {
        Menu(content: content) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(active ? DeckTheme.cyan : DeckTheme.text)
            .padding(.horizontal, 4)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(name)
        .accessibilityValue(title)
    }
}

private struct SavedViewsButton: View {
    @EnvironmentObject private var language: LanguageStore
    let list: TaskFilter
    let direction: String?
    let query: String
    let limitToList: Bool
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
                      priority: priority, date: date, limitToList: limitToList)
    }

    private func summary(_ view: SavedTaskView) -> String {
        let current = view.direction ?? view.list.title(in: language.current)
        let range = view.limitToList == true ? current : language.text("全局", "Everywhere")
        let scope = view.query.isEmpty ? current : range + " · “" + view.query + "”"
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
            Label(language.text("已存视图", "Saved views"), systemImage: "bookmark")
                .labelStyle(.iconOnly)
        }
        .buttonStyle(.plain)
        .foregroundStyle(DeckTheme.muted)
        .frame(width: 26, height: 30)
        .help(language.text("保存筛选或打开已存视图", "Save filters or open a saved view"))
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 12) {
                Text(language.text("已存视图", "Saved views")).font(.headline)
                Text(summary(current)).lineLimit(3).font(.caption)
                if let views = SavedTaskView.read(data) {
                    HStack {
                        TextField(language.text("视图名称", "View name"), text: $name)
                        Button(language.text("保存", "Save")) {
                            guard let latest = SavedTaskView.read(data), current.canSave(in: latest) else { return }
                            update(latest + [current])
                            if !writeFailed { name = "" }
                        }.disabled(!current.canSave(in: views))
                    }
                    if writeFailed {
                        Text(language.text("无法保存视图。", "Could not save these views.")).font(.caption)
                    } else if !name.isEmpty && !current.canSave(in: views) {
                        Text(language.text("请输入未使用的名称，长度为 1 至 48 个可见字符。", "Choose a unique name of 1–48 visible characters.")).font(.caption)
                    } else {
                        Text(language.text("保存在此 Mac。相对日期会每天更新。", "Saved on this Mac. Relative dates update each day.")).font(.caption)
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
                    Text(language.text("无法读取视图，原始数据已保留。", "Saved views could not be read. The original data is unchanged."))
                }
            }.padding(16).frame(width: 350)
        }
    }

    private func savedRow(_ view: SavedTaskView) -> some View {
        HStack {
            if removing == view.id {
                Text(language.text("移除“\(view.name)”？", "Remove “\(view.name)”?")).lineLimit(1)
                Spacer()
                Button(language.text("取消", "Cancel")) { removing = nil }
                Button(language.text("移除", "Remove"), role: .destructive) {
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
                    Label(language.text("移除 \(view.name)", "Remove \(view.name)"), systemImage: "trash").labelStyle(.iconOnly)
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
    let showProjects: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "command")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(DeckTheme.cyan)
                Text("TaskDeck")
                    .font(.system(size: 18, weight: .bold))
                    .tracking(-0.5)
            }
            .frame(height: 54)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            Text(language.text("任务", "Workspace")).sidebarLabel()
            VStack(spacing: 3) {
                ForEach(TaskFilter.allCases) { item in
                    SidebarRow(
                        title: item.title(in: language.current),
                        symbol: item.symbol,
                        count: store.count(for: item),
                        isSelected: filter == item && selectedDirection == nil,
                        isOverdue: item == .overdue
                    ) {
                        onSelect(item, nil)
                    }
                }
                SidebarRow(
                    title: language.text("项目试排", "Projects"), symbol: "rectangle.3.group",
                    count: Set(store.tasks.compactMap { $0.isDeleted ? nil : $0.project?.id }).count,
                    isSelected: false, action: showProjects
                )
            }
            .padding(.horizontal, 10)

            Rectangle().fill(DeckTheme.border).frame(height: 1)
                .padding(.horizontal, 18).padding(.vertical, 18)
            Text(language.text("方向", "Directions")).sidebarLabel()
            ScrollView {
                LazyVStack(spacing: 3) {
                    if store.directions.isEmpty {
                        Text(language.text("添加任务时可创建方向", "Set a direction when adding a task."))
                            .font(.system(size: 12))
                            .foregroundStyle(DeckTheme.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                    }
                    ForEach(store.directions, id: \.self) { direction in
                        SidebarRow(
                            title: direction,
                            symbol: "number",
                            count: store.count(for: direction),
                            isSelected: selectedDirection == direction
                        ) {
                            onSelect(.allTasks, direction)
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            VStack(spacing: 0) {
                Rectangle().fill(DeckTheme.border).frame(height: 1)
                settingsControl
            }
            .padding(.horizontal, 18)
        }
        .background(DeckTheme.panel)
    }

    @ViewBuilder
    private var settingsControl: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { settingsLabel }
                .buttonStyle(.plain)
        } else {
            Button {
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            } label: {
                settingsLabel
            }
            .buttonStyle(.plain)
        }
    }

    private var settingsLabel: some View {
        HStack(spacing: 10) {
            Image(systemName: "gearshape")
            Text(language.text("设置", "Settings"))
            Spacer()
            Text("⌘,").keyHint()
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(DeckTheme.muted)
        .frame(height: 52)
        .contentShape(Rectangle())
        .help(language.text("设置与数据管理", "Settings and data management"))
    }
}

private struct SidebarRow: View {
    @EnvironmentObject private var language: LanguageStore
    let title: String
    let symbol: String
    let count: Int
    let isSelected: Bool
    var isOverdue = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 17)
                    .foregroundStyle(isSelected ? DeckTheme.cyan : DeckTheme.muted)
                Text(title)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? DeckTheme.cyan : DeckTheme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(isOverdue ? DeckTheme.warning : (isSelected ? DeckTheme.cyan : DeckTheme.muted))
                        .fixedSize()
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(isSelected ? DeckTheme.cyan.opacity(0.11) : (hovered ? DeckTheme.panelRaised : .clear))
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title)
        .accessibilityLabel("\(title), \(count)")
        .accessibilityValue(isSelected ? language.text("已选中", "Selected") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct CommandHeader: View {
    @EnvironmentObject private var language: LanguageStore
    let filter: TaskFilter
    let selectedDirection: String?
    let onAdd: () -> Void
    let showCommands: () -> Void
    let showPlanner: () -> Void
    let showDesktop: () -> Void
    @State private var showingCapture = false

    var body: some View {
        HStack(spacing: 12) {
            Text(selectedDirection ?? filter.title(in: language.current))
                .font(.system(size: 20, weight: .bold))
                .lineLimit(1)
                .help(selectedDirection ?? filter.title(in: language.current))
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(language.current.locale)))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
                .lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Button(action: showCommands) {
                HStack(spacing: 6) {
                    Text(language.text("命令", "Commands"))
                    Text("⌘K").keyHint()
                }
                .headerButton()
            }
            .buttonStyle(.plain)
            .keyboardShortcut("k", modifiers: .command)
            .accessibilityLabel(language.text("打开命令面板", "Open command palette"))
            .help(language.text("搜索命令、快捷键或任务", "Find commands, shortcuts or tasks") + "  ⌘K")

            Button(action: showPlanner) {
                Label(language.text("日程", "Planner"), systemImage: "calendar")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .help(language.text("规划日程与查看冲突", "Plan a day or week and review time conflicts") + "  ⇧⌘L")

            Button(action: showDesktop) {
                Label(language.text("桌面悬浮", "Desktop board"), systemImage: "rectangle.on.rectangle")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .help(language.text("打开置顶任务板", "Open the compact always-on-top task board") + "  ⇧⌘D")

            Button { showingCapture = true } label: {
                Label(language.text("批量添加", "Add multiple tasks"), systemImage: "doc.on.clipboard")
                    .labelStyle(.iconOnly).headerButton()
            }
            .buttonStyle(.plain)
            .help(language.text("粘贴多行、复制清单或撤销最近一批", "Paste lines, copy a checklist or undo the last batch"))
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .sheet(isPresented: $showingCapture) { CaptureSheet(direction: selectedDirection ?? "") }
            Button(action: onAdd) {
                HStack(spacing: 7) {
                    Image(systemName: "plus").fontWeight(.bold)
                    Text(language.text("添加任务", "Add task"))
                    Text("⌘N")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(DeckTheme.void.opacity(0.75))
                        .padding(.leading, 4)
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DeckTheme.void)
                .padding(.horizontal, 12)
                .frame(height: 31)
                .background(DeckTheme.cyan, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("添加任务", "Add task"))
            .help(language.text("添加任务", "Add task") + "  ⌘N")
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
    }
}

private enum CommandDestination: Hashable {
    case add, search, clear, planner, smart, daily, desktop, settings, projects
    case list(TaskFilter)
}

private struct PaletteEntry: Identifiable {
    enum Action: Hashable {
        case open(CommandDestination)
        case chooseTask
        case start(UUID)
    }

    let id: Action
    let title: String
    let symbol: String
    let shortcut: String
    let detail: String

    static func matches(query: String, tasksOnly: Bool, tasks: [TaskItem], language: AppLanguage) -> [Self] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        var results: [Self] = []
        func include(_ text: String) -> Bool {
            words.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
        func append(_ action: Action, _ symbol: String, _ chinese: String, _ english: String,
                    _ shortcut: String = "", _ aliases: String = "") {
            let keys = shortcut.isEmpty ? "" : shortcut + " shortcuts keyboard 快捷键"
            guard include([chinese, english, aliases, keys].joined(separator: " ")) else { return }
            let title = language == .simplifiedChinese ? chinese : english
            results.append(Self(id: action, title: title, symbol: symbol, shortcut: shortcut, detail: ""))
        }
        if !tasksOnly {
            append(.open(.add), "plus", "添加任务", "Add task", "⌘N", "新建 创建 new create")
            append(.open(.search), "magnifyingglass", "全局搜索", "Global search", "⌘F", "查找 find")
            append(.chooseTask, "play", "选择任务开始专注", "Start focus on a task", "", "计时 timer")
            append(.open(.daily), "list.bullet.clipboard", "每日回顾", "Daily review", "", "早间规划 晚间复盘 重点 morning evening top 3")
            append(.open(.smart), "calendar.badge.clock", "智能排期", "Smart schedule", "", "排程 planning")
            append(.open(.projects), "rectangle.3.group", "项目试排", "Projects", "", "依赖 交付 预测 排期 dependencies delivery forecast")
            append(.open(.planner), "calendar", "日程", "Planner", "⇧⌘L", "日历 计划 schedule calendar")
            for item in TaskFilter.allCases {
                let shortcut: String
                let alias: String
                switch item {
                case .today: (shortcut, alias) = ("⌘1", "今天")
                case .allTasks: (shortcut, alias) = ("⌘2", "所有")
                case .completed: (shortcut, alias) = ("⌘3", "done")
                case .inbox: (shortcut, alias) = ("⌘4", "收集")
                case .overdue: (shortcut, alias) = ("", "逾期 过期 overdue")
                case .tomorrow: (shortcut, alias) = ("", "明日")
                case .nextSevenDays: (shortcut, alias) = ("", "一周 week")
                }
                append(.open(.list(item)), item.symbol, item.title(in: .simplifiedChinese),
                       item.title(in: .english), shortcut, alias)
            }
            append(.open(.clear), "line.3.horizontal.decrease.circle", "清除搜索与筛选", "Clear search and filters", "⌥⌘F", "reset")
            append(.open(.desktop), "rectangle.on.rectangle", "打开桌面悬浮", "Open desktop board", "⇧⌘D")
            append(.open(.settings), "gearshape", "设置", "Settings", "⌘,", "偏好 preferences")
        }
        for task in tasks {
            let direction = task.displayDirection(in: language)
            guard words.isEmpty || include("开始专注 start focus \(task.title) \(direction)") else { continue }
            let detail = direction + " · " + DailyPlan.duration(task.estimatedMinutes)
            results.append(Self(id: .start(task.id), title: task.title, symbol: "play", shortcut: "", detail: detail))
        }
        return results
    }
}

private struct CommandPalette: View {
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tasksOnly = false
    @State private var selection: PaletteEntry.Action?
    @State private var error: String?
    let open: (CommandDestination) -> Void

    var body: some View {
        let entries = PaletteEntry.matches(query: query, tasksOnly: tasksOnly, tasks: store.focusCandidates, language: language.current)
        let current = entries.first { $0.id == selection } ?? entries.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if tasksOnly {
                    Button {
                        showTasks(false)
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 24, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("返回命令列表", "Back to commands"))
                } else {
                    Image(systemName: "command").foregroundStyle(DeckTheme.cyan).accessibilityHidden(true)
                }
                PaletteQueryField(
                    query: Binding(get: { query }, set: { value in updateQuery(value) }),
                    prompt: tasksOnly ? language.text("按任务或方向搜索", "Search tasks or directions")
                        : language.text("搜索命令、快捷键或任务", "Find commands, shortcuts or tasks"),
                    selection: current?.title ?? language.text("无匹配项", "No results"),
                    move: { step in move(step, in: entries) },
                    run: runSelection,
                    cancel: { dismiss() }
                )
                .id(tasksOnly)
                .frame(height: 23)
                Button { dismiss() } label: { Text("esc").keyHint().padding(4).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel(language.text("关闭命令面板", "Close command palette"))
            }
            .font(.system(size: 16, weight: .medium))
            .padding(.horizontal, 18)
            .frame(height: 58)
            Rectangle().fill(DeckTheme.border).frame(height: 1)
            results(entries, selected: current?.id)
            Rectangle().fill(DeckTheme.border).frame(height: 1)
            HStack(spacing: 8) {
                Text("↑ ↓").keyHint()
                Text(language.text("选择", "Select"))
                Text("↩").keyHint().padding(.leading, 6)
                Text(language.text("执行", "Run"))
                Spacer()
                if let error {
                    Text(error).foregroundStyle(DeckTheme.warning).lineLimit(2)
                } else if case .start = current?.id {
                    Text(focusBlocker ?? language.text("开始专注", "Start focus"))
                        .foregroundStyle(focusBlocker == nil ? DeckTheme.cyan : DeckTheme.warning)
                        .lineLimit(2)
                } else {
                    Text(tasksOnly ? language.text("选择专注任务", "Choose a focus task") : language.text("命令面板", "Command palette"))
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(DeckTheme.muted)
            .padding(.horizontal, 18)
            .frame(height: 48)
        }
        .frame(width: 560, height: 452)
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.panel)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func results(_ entries: [PaletteEntry], selected: PaletteEntry.Action?) -> some View {
        if entries.isEmpty {
            VStack(spacing: 9) {
                Text(tasksOnly && store.focusCandidates.isEmpty
                     ? language.text("没有待办任务", "No open tasks")
                     : language.text("无匹配项", "No results"))
                    .font(.system(size: 15, weight: .semibold))
                Text(tasksOnly ? language.text("返回命令列表可添加任务。", "Go back to commands to add a task.")
                     : language.text("试试更短的关键词，或搜索“专注”。", "Try a shorter query or search for “focus”."))
                    .font(.system(size: 13))
                    .foregroundStyle(DeckTheme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            row(entry, selected: selected == entry.id)
                                .id(entry.id)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selected) { id in
                    if let id { reader.scrollTo(id) }
                }
            }
        }
    }

    private func row(_ entry: PaletteEntry, selected: Bool) -> some View {
        Button { perform(entry.id) } label: {
            HStack(spacing: 12) {
                Image(systemName: entry.symbol)
                    .foregroundStyle(selected ? DeckTheme.cyan : DeckTheme.muted)
                    .frame(width: 18)
                Text(entry.title).lineLimit(1)
                Spacer(minLength: 0)
                if !entry.shortcut.isEmpty {
                    Text(entry.shortcut).keyHint()
                } else if !entry.detail.isEmpty {
                    Text(entry.detail)
                        .font(.system(size: 12)).foregroundStyle(DeckTheme.muted)
                        .lineLimit(1).truncationMode(.middle).frame(maxWidth: 175, alignment: .trailing)
                } else if entry.id == .chooseTask {
                    Image(systemName: "chevron.right").foregroundStyle(DeckTheme.muted)
                }
            }
            .font(.system(size: 14, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? DeckTheme.cyan : DeckTheme.text)
            .padding(.horizontal, 12)
            .frame(height: 39)
            .background(selected ? DeckTheme.cyan.opacity(0.10) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.detail.isEmpty ? entry.title : language.text("开始专注", "Start focus") + " " + entry.title)
        .accessibilityValue(entry.detail.isEmpty ? entry.shortcut : entry.detail)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(entry.detail.isEmpty ? entry.title : language.text("开始专注", "Start focus") + " · " + entry.title)
    }

    private func updateQuery(_ text: String) {
        selection = nil
        query = text
        error = nil
    }

    private func showTasks(_ enabled: Bool) {
        updateQuery("")
        tasksOnly = enabled
    }

    // A key repeat can change the selection before SwiftUI redraws the highlighted row.
    private func runSelection() {
        let entries = PaletteEntry.matches(query: query, tasksOnly: tasksOnly, tasks: store.focusCandidates, language: language.current)
        guard let id = selection ?? entries.first?.id else { return }
        guard entries.contains(where: { $0.id == id }) else {
            selection = nil
            error = language.text("任务已变更，请重新选择。", "The task changed. Select it again.")
            return
        }
        perform(id)
    }

    private func move(_ step: Int, in entries: [PaletteEntry]) {
        guard !entries.isEmpty else { return }
        let index = entries.firstIndex { $0.id == selection } ?? 0
        selection = entries[(index + step + entries.count) % entries.count].id
        error = nil
    }

    private var focusBlocker: String? {
        if experience.pendingIdleReview != nil {
            return language.text("请先确认离开期间的计时。", "Review your idle time first.")
        }
        if experience.pomodoroBreak != nil {
            return language.text("请先结束番茄钟休息。", "Finish the current break first.")
        }
        if focus.active != nil {
            return language.text("已有计时，请先结束或按 ⌥⌘K 切换。", "Finish the existing timer or switch with ⌥⌘K.")
        }
        return nil
    }

    private func perform(_ action: PaletteEntry.Action) {
        switch action {
        case .open(let destination):
            open(destination)
            dismiss()
        case .chooseTask:
            showTasks(true)
        case .start(let id):
            store.refreshFromDisk()
            focus.refreshFromDatabase()
            if let focusBlocker { error = focusBlocker; return }
            guard store.persistenceError == nil, focus.persistenceError == nil,
                  let task = store.focusCandidates.first(where: { $0.id == id }),
                  focus.beginOrToggle(task) else {
                error = language.text("未能开始专注，请重新选择任务。", "Could not start focus. Select a task again.")
                return
            }
            experience.recordRecentTask(id)
            dismiss()
        }
    }
}

// Keep keyboard handling in this field's editor. Input methods retain their candidate keys.
private struct PaletteQueryField: NSViewRepresentable {
    @Binding var query: String
    let prompt: String
    let selection: String
    let move: (Int) -> Void
    let run: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSTextField {
        let field = SearchField()
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 16, weight: .medium)
        field.textColor = NSColor(DeckTheme.text)
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.setAccessibilityHelp(selection)
        let editor = field.currentEditor() as? NSTextView
        if field.stringValue != query, editor?.hasMarkedText() != true {
            field.stringValue = query
        }
    }

    private final class SearchField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            window.initialFirstResponder = self
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.window?.makeFirstResponder(self)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteQueryField
        init(_ parent: PaletteQueryField) { self.parent = parent }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.query = field.stringValue }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch commandSelector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertNewline(_:)): parent.run()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
}

private extension View {
    func sidebarLabel() -> some View {
        self
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(DeckTheme.muted)
            .textCase(.uppercase)
            .tracking(1.1)
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
    }

    func headerButton() -> some View {
        self
            .font(.system(size: 12, weight: .medium))
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(DeckTheme.text)
            .padding(.horizontal, 6)
            .frame(height: 31)
            .contentShape(Rectangle())
    }

    func keyHint() -> some View {
        self
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(DeckTheme.muted)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(DeckTheme.border))
            .fixedSize()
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

private struct CaptureSheet: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var notifications: NotificationManager
    @Environment(\.dismiss) private var dismiss
    let direction: String
    @State private var copying = false
    @State private var templateID: UUID?
    @State private var draft = ""
    @State private var title = ""
    @State private var preview: CapturePreview?
    @State private var selected = Set<UUID>()
    @State private var issue = ""
    @State private var saved = 0
    @State private var confirmingUndo = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(language.text("批量添加", "Add multiple tasks")).font(.headline)
                Spacer()
                if preview == nil && store.undoCaptureCount > 0 {
                    Button(language.format("撤销上一批（%d 项）", "Undo last batch (%d)", store.undoCaptureCount)) {
                        confirmingUndo = true
                    }
                }
            }
            if saved > 0 {
                Spacer()
                Label(language.format("已添加 %d 项任务", "Added %d tasks", saved), systemImage: "checkmark.circle")
                    .font(.headline).foregroundStyle(DeckTheme.lime)
                Text(language.text("没有计划时间的任务在收件箱内。", "Tasks without a plan are in Inbox."))
                Spacer()
            } else if let preview {
                review(preview)
            } else {
                editor
            }
            if !issue.isEmpty {
                Text(issue).foregroundStyle(DeckTheme.warning).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button(saved > 0 ? language.text("完成", "Done") : language.text("取消", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if let preview {
                    Button(language.text("返回修改", "Back to edit")) { self.preview = nil; issue = "" }
                    Button(language.format("添加 %d 项", "Add %d tasks", selected.count)) { commit(preview) }
                        .disabled(selected.isEmpty)
                } else if saved == 0 {
                    Button(language.text("预览", "Preview")) { prepare() }
                        .disabled(copying ? templateID == nil : draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding(20)
        .frame(width: 540, height: min(490, (NSScreen.main?.visibleFrame.height ?? 660) - 100))
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .alert(language.format("将上批 %d 项移到回收站？", "Move the previous %d tasks to Trash?", store.undoCaptureCount),
               isPresented: $confirmingUndo) {
            Button(language.text("取消", "Cancel"), role: .cancel) {}
            Button(language.text("撤销", "Undo"), role: .destructive) {
                do {
                    try store.undoCapture()
                    notifications.reconcileTaskReminders()
                    if saved > 0 { dismiss() } else { issue = "" }
                } catch {
                    issue = language.text("整批保留。请检查条目是否有修改、已计时或无法保存。",
                                          "Nothing removed. Check for edits, timers or a save error.")
                }
            }
        }
    }

    @ViewBuilder private var editor: some View {
        Picker(language.text("添加方式", "Input"), selection: $copying) {
            Text(language.text("粘贴多行", "Paste lines")).tag(false)
            Text(language.text("复制任务", "Copy task")).tag(true)
        }.pickerStyle(.segmented).labelsHidden()
        if copying {
            Picker(language.text("模板任务", "Source task"), selection: $templateID) {
                Text(language.text("选择任务", "Choose task")).tag(nil as UUID?)
                ForEach(store.activeTasks) { task in
                    Text(task.title + " · " + task.displayDirection(in: language.current)).tag(Optional(task.id))
                }
            }
            TextField(language.text("新标题，留空保留原名", "New title, or blank for original"), text: $title)
            Text(language.text("复制备注、估时、方向、优先级和未勾选的步骤。新任务存入收件箱，不带日期、提醒或计时。",
                               "Copy notes, estimate, direction, priority and unchecked steps into Inbox. Dates, reminders and timers stay behind."))
                .foregroundStyle(DeckTheme.muted)
            Spacer()
        } else {
            Text(language.text("一行一项，最多 100 项，每行最多 1024 个字符。没有时间的任务存入收件箱。",
                               "One task per line, up to 100 lines of 1,024 characters. Undated tasks go to Inbox."))
                .foregroundStyle(DeckTheme.muted)
            TextEditor(text: $draft)
                .font(.body).padding(6)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(DeckTheme.border))
                .accessibilityLabel(language.text("任务文本", "Task lines"))
        }
        Text(language.text("只可撤销本次运行中最后一批未修改、未计时的任务。",
                           "Undo covers only the last unchanged, untracked batch in this session."))
            .font(.caption).foregroundStyle(DeckTheme.muted)
    }

    private func review(_ plan: CapturePreview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(language.format("已选 %d / %d 项", "%d of %d selected", selected.count, plan.rows.count))
                    .foregroundStyle(DeckTheme.cyan)
                Spacer()
                if !plan.usesTemplate && plan.rows.contains(where: { $0.duplicate }) {
                    Button(language.text("全选", "Select all")) { selected = Set(plan.rows.map(\.id)) }
                    Button(language.text("跳过重复项", "Skip matches")) {
                        selected.subtract(plan.rows.filter(\.duplicate).map(\.id))
                    }
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(plan.rows) { row in
                        Toggle(isOn: Binding(get: { selected.contains(row.id) }, set: { on in
                            if on { selected.insert(row.id) } else { selected.remove(row.id) }
                        })) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(row.task.title).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                                Text(detail(row.task)).font(.caption).foregroundStyle(DeckTheme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                if row.duplicate {
                                    Text(language.text("重复 · 标题和任务详情相同", "Match · Same title and details"))
                                        .font(.caption).foregroundStyle(DeckTheme.warning)
                                } else if row.sameTitle {
                                    Text(language.text("同名 · 任务详情不同", "Same title · Different details"))
                                        .font(.caption).foregroundStyle(DeckTheme.cyan)
                                }
                            }
                        }.toggleStyle(.checkbox)
                        Divider()
                    }
                }
            }
        }
    }

    private func detail(_ task: TaskItem) -> String {
        func stamp(_ date: Date) -> String {
            date.formatted(.dateTime.year().month().day().hour().minute().locale(language.current.locale))
        }
        var fields = [task.dueAt.map(stamp) ?? TaskFilter.inbox.title(in: language.current),
                      task.displayDirection(in: language.current), DailyPlan.duration(task.estimatedMinutes),
                      task.priority.title(in: language.current)]
        if let earliest = task.availableAt { fields.append(language.text("最早可开始 ", "Earliest start ") + stamp(earliest)) }
        if let day = task.deadlineDay { fields.append(language.text("截止 ", "Due ") + day) }
        if let reminder = task.reminderAt { fields.append(language.text("提醒 ", "Reminder ") + stamp(reminder)) }
        if task.recurrence != .none { fields.append(task.recurrence.title(in: language.current)) }
        if !task.subtasks.isEmpty { fields.append(language.format("%d 个步骤", "%d steps", task.subtasks.count)) }
        return fields.joined(separator: " · ")
    }

    private func prepare() {
        do {
            let plan = try CapturePreview(state: store.batchState(), text: copying ? title : draft,
                                          direction: direction, templateID: copying ? templateID : nil)
            selected = Set(plan.rows.filter { plan.usesTemplate || !$0.duplicate }.map(\.id))
            issue = ""
            preview = plan
        } catch CapturePreview.Issue.invalidLines {
            issue = language.text("请检查行数、长度和标题。", "Check line count, length and titles.")
        } catch {
            issue = language.text("无法载入任务，请重新检查。", "Could not load the tasks. Check again.")
        }
    }

    private func commit(_ plan: CapturePreview) {
        do {
            saved = try store.applyCapture(plan, ids: selected)
            notifications.reconcileTaskReminders()
            preview = nil
            issue = ""
        } catch {
            issue = language.text("任务已变更或无法保存，请返回重新预览。", "Tasks changed or save failed. Go back and preview again.")
        }
    }
}
