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
                    onSelect: selectFilter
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
                        showDesktop: { openWindow(id: "desktop") }
                    )

                    SearchFilterBar(
                        searchText: $searchText,
                        priorityFilter: $priorityFilter,
                        dateFilter: $dateFilter,
                        slotMinutes: $slotMinutes,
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
                    .accessibilityLabel(language.text("全局搜索", "Global search"))
                    .accessibilityHint(language.text("搜索任务名称、大方向、备注和子任务", "Search task titles, directions, notes, and subtasks"))
                Text("⌘F").keyHint()
            }
            .padding(.horizontal, 10)
            .frame(minWidth: 145, maxWidth: .infinity)
            .frame(height: 31)
            .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(searchFocus.wrappedValue ? DeckTheme.cyan : DeckTheme.border))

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
            SavedViewsButton(list: list, direction: direction, query: searchText,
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
        let scope = view.query.isEmpty ? (view.direction ?? view.list.title(in: language.current)) : language.text("搜索“\(view.query)”", "Search “\(view.query)”")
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
    @State private var showingPlanner = false
    let filter: TaskFilter
    let selectedDirection: String?
    let onAdd: () -> Void
    let showDesktop: () -> Void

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
            Button {
                showingPlanner = true
            } label: {
                Label(language.text("日程", "Planner"), systemImage: "calendar")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .keyboardShortcut("l", modifiers: [.command, .shift])
            .help(language.text("规划日程与查看冲突", "Plan a day or week and review time conflicts") + "  ⇧⌘L")
            .sheet(isPresented: $showingPlanner) { PlannerView() }

            Button(action: showDesktop) {
                Label(language.text("桌面悬浮", "Desktop board"), systemImage: "rectangle.on.rectangle")
                    .headerButton()
            }
            .buttonStyle(.plain)
            .help(language.text("打开置顶任务板", "Open the compact always-on-top task board") + "  ⇧⌘D")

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
