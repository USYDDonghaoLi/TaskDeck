import AppKit
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI
import WidgetKit

@main
@MainActor
struct TaskDeckApp: App {
    @StateObject private var store: TaskStore
    @StateObject private var notifications: NotificationManager
    @StateObject private var focus: FocusStore
    @StateObject private var language: LanguageStore
    @StateObject private var focusExperience: FocusExperienceController
    @StateObject private var focusHUD: FocusHUDController
    @StateObject private var quickCapture: QuickCaptureController
    private let widgetUpdates: AnyCancellable
    private let reminderUpdates: AnyCancellable

    init() {
        let store = TaskStore()
        let notifications = NotificationManager()
        // Editing, reopening or completing a prerequisite changes the reminder
        // eligibility of other tasks without modifying those tasks themselves.
        reminderUpdates = store.$tasks.removeDuplicates().dropFirst().sink { [weak notifications] _ in
            notifications?.reconcileTaskReminders()
        }
        let focus = FocusStore()
        let language = LanguageStore()
        #if TASKDECK_LOCAL_WIDGET
        let dates = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange),
                   NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification),
                   NotificationCenter.default.publisher(for: DailyTopPicks.didChange))
            .map { _ in Date() }
            .prepend(Date())
        widgetUpdates = store.$tasks.combineLatest(language.$current, store.$persistenceError, dates)
            .map { tasks, language, error, _ -> LocalWidgetSnapshot? in
                guard error == nil else { return nil }
                return LocalWidgetSnapshot(tasks: tasks, language: language, now: Date(),
                                           workspace: store.dailyWorkspace, defaults: .standard)
            }
            .removeDuplicates()
            .sink { snapshot in
                do {
                    let url = try LocalWidgetSnapshot.fileURL()
                    if let snapshot {
                        try snapshot.write(to: url)
                    } else if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                        try FileManager.default.removeItem(at: url)
                    }
                } catch {
                    NSLog("TaskDeck could not publish the local widget snapshot.")
                }
                WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
            }
        #else
        widgetUpdates = NotificationCenter.default.publisher(for: DailyTopPicks.didChange)
            .map { _ in () }.prepend(()).sink { _ in
                let shared = UserDefaults(suiteName: TaskDeckShared.appGroupIdentifier)
                shared?.set(UserDefaults.standard.data(forKey: DailyTopPicks.key), forKey: DailyTopPicks.key)
                WidgetCenter.shared.reloadTimelines(ofKind: TaskDeckShared.widgetKind)
            }
        #endif
        let focusExperience = FocusExperienceController(
            focus: focus,
            notifications: notifications,
            language: language
        )
        _store = StateObject(wrappedValue: store)
        _notifications = StateObject(wrappedValue: notifications)
        _focus = StateObject(wrappedValue: focus)
        _language = StateObject(wrappedValue: language)
        let capture = QuickCaptureController(store: store, language: language)
        _quickCapture = StateObject(wrappedValue: capture)
        DispatchQueue.main.async { [weak capture] in capture?.restoreShortcut() }
        _focusExperience = StateObject(wrappedValue: focusExperience)
        _focusHUD = StateObject(
            wrappedValue: FocusHUDController(
                store: store,
                notifications: notifications,
                focus: focus,
                language: language,
                experience: focusExperience
            )
        )
    }

    var body: some Scene {
        WindowGroup("TaskDeck") {
            DashboardView()
                .environmentObject(store)
                .environmentObject(notifications)
                .environmentObject(focus)
                .environmentObject(language)
                .environmentObject(focusExperience)
                .environment(\.locale, language.current.locale)
                .frame(minWidth: 1_020, minHeight: 680)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1_260, height: 800)
        .commands {
            CommandMenu("TaskDeck") {
                Button(language.text("添加任务", "Add Task")) {
                    NotificationCenter.default.post(name: .taskDeckNewTask, object: nil)
                }
                .keyboardShortcut("n", modifiers: .command)

                Button(language.text("快速添加", "Quick Capture")) {
                    quickCapture.present()
                }

                Button(language.text("全局搜索", "Global Search")) {
                    NotificationCenter.default.post(name: .taskDeckFocusSearch, object: nil)
                }
                .keyboardShortcut("f", modifiers: .command)

                Button(language.text("清除搜索与筛选", "Clear Search & Filters")) {
                    NotificationCenter.default.post(name: .taskDeckClearFilters, object: nil)
                }
                .keyboardShortcut("f", modifiers: [.command, .option])

                Divider()

                Button(TaskFilter.today.title(in: language.current)) {
                    selectFilter(.today)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button(TaskFilter.allTasks.title(in: language.current)) {
                    selectFilter(.allTasks)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button(TaskFilter.completed.title(in: language.current)) {
                    selectFilter(.completed)
                }
                .keyboardShortcut("3", modifiers: .command)

                Button(TaskFilter.inbox.title(in: language.current)) {
                    selectFilter(.inbox)
                }
                .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button(language.text("打开桌面悬浮", "Open Desktop Board")) {
                    NotificationCenter.default.post(name: .taskDeckOpenDesktop, object: nil)
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])

                Button(language.text("切换专注任务", "Switch Focus Task")) {
                    NotificationCenter.default.post(name: .taskDeckOpenFocusSwitcher, object: nil)
                }
                .keyboardShortcut("k", modifiers: [.command, .option])

                Button(language.text("切换到最近任务", "Switch to Recent Task")) {
                    switchToRecentTask()
                }
                .keyboardShortcut("j", modifiers: [.command, .option])
                .disabled(focus.active == nil)
            }
        }

        MenuBarExtra("TaskDeck", systemImage: "command") {
            MenuBarQuickAddView(draft: quickCapture.draft)
                .environmentObject(store)
                .environmentObject(language)
                .environment(\.locale, language.current.locale)
        }
        .menuBarExtraStyle(.window)

        WindowGroup("TaskDeck Desktop", id: "desktop") {
            DesktopWidgetView()
                .environmentObject(store)
                .environmentObject(notifications)
                .environmentObject(focus)
                .environmentObject(language)
                .environmentObject(focusExperience)
                .environment(\.locale, language.current.locale)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 370, height: 520)

        Settings {
            SettingsView()
                .environmentObject(quickCapture)
                .environmentObject(store)
                .environmentObject(notifications)
                .environmentObject(focus)
                .environmentObject(language)
                .environmentObject(focusExperience)
                .environment(\.locale, language.current.locale)
        }
    }

    private func selectFilter(_ filter: TaskFilter) {
        NotificationCenter.default.post(name: .taskDeckSelectFilter, object: filter.rawValue)
    }

    private func switchToRecentTask() {
        guard let activeTaskID = focus.active?.taskID else { return }
        let pending = store.focusCandidates.filter { $0.id != activeTaskID }
        let recent = focusExperience.recentTaskIDs
            .compactMap { id in pending.first { $0.id == id } }
            .first
        guard let target = recent ?? pending.first, focus.switchTo(target) else { return }
        focusExperience.recordRecentTask(target.id)
    }
}

private extension Notification.Name {
    static let taskDeckCapturePressed = Notification.Name("TaskDeck.capturePressed")
}

@MainActor
protocol CaptureShortcut {
    func register() -> Bool
    func unregister() -> Bool
}

@MainActor
private final class GlobalCaptureShortcut: CaptureShortcut {
    private var handler: EventHandlerRef?
    private var shortcut: EventHotKeyRef?
    private static let signature: UInt32 = 0x54445143 // TDQC

    func register() -> Bool {
        if shortcut != nil { return true }
        let target = GetApplicationEventTarget()
        if handler == nil {
            var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(target, { _, event, _ in
                var key = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                               EventParamType(typeEventHotKeyID), nil,
                                               MemoryLayout<EventHotKeyID>.size, nil, &key)
                guard result == noErr, key.signature == GlobalCaptureShortcut.signature, key.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .taskDeckCapturePressed, object: nil)
                }
                return noErr
            }, 1, &type, nil, &handler)
            guard status == noErr else { return false }
        }
        let identifier = EventHotKeyID(signature: Self.signature, id: 1)
        // Nonexclusive registration can silently share a shortcut with another app.
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey | cmdKey),
                                         identifier, target, OptionBits(kEventHotKeyExclusive), &shortcut)
        guard status == noErr else {
            _ = unregister()
            return false
        }
        return true
    }

    func unregister() -> Bool {
        if let shortcut {
            guard UnregisterEventHotKey(shortcut) == noErr else { return false }
            self.shortcut = nil
        }
        if let handler, RemoveEventHandler(handler) == noErr { self.handler = nil }
        return true
    }
}

@MainActor
final class QuickCaptureController: ObservableObject {
    private static let preference = "TaskDeck.globalQuickCapture"
    @Published private(set) var shortcutEnabled = false
    @Published private(set) var shortcutFailed = false

    let draft = QuickCaptureDraft()
    private let store: TaskStore
    private let language: LanguageStore
    private let defaults: UserDefaults
    private let shortcut: any CaptureShortcut
    private var shortcutAction: AnyCancellable?
    private var panel: QuickCapturePanel?

    init(store: TaskStore, language: LanguageStore, defaults: UserDefaults = .standard,
         shortcut: any CaptureShortcut = GlobalCaptureShortcut()) {
        self.store = store
        self.language = language
        self.defaults = defaults
        self.shortcut = shortcut
        shortcutAction = NotificationCenter.default.publisher(for: .taskDeckCapturePressed)
            .sink { [weak self] _ in
                guard let self, self.shortcutEnabled else { return }
                self.present()
            }
    }

    func restoreShortcut() {
        if defaults.bool(forKey: Self.preference) { setShortcutEnabled(true) }
    }

    func setShortcutEnabled(_ enable: Bool) {
        guard enable != shortcutEnabled else { return }
        let success = enable ? shortcut.register() : shortcut.unregister()
        shortcutFailed = !success
        if success { shortcutEnabled = enable }
        defaults.set(shortcutEnabled, forKey: Self.preference)
    }

    func present() {
        if let panel, panel.isVisible {
            panel.makeKeyAndOrderFront(nil)
            return
        }

        let panel = QuickCapturePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: true)
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isFloatingPanel = true
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.setAccessibilityLabel(language.text("快速添加", "Quick Capture"))
        let view = MenuBarQuickAddView(draft: draft, close: { [weak panel] in panel?.orderOut(nil) })
            .environmentObject(store)
            .environmentObject(language)
            .environment(\.locale, language.current.locale)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        let content = NSHostingView(rootView: view)
        panel.contentView = content
        panel.setContentSize(content.fittingSize)
        panel.center()
        self.panel = panel
        panel.makeKeyAndOrderFront(nil)
    }
}

private final class QuickCapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        guard (firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        orderOut(nil)
    }
}

/// Both entry points share a single in-memory draft. Parsing never rewrites the text.
@MainActor
final class QuickCaptureDraft: ObservableObject {
    @Published var raw = "" { didSet { if raw != oldValue { timeChoice = .detected } } }
    @Published var parseDetails = true { didSet { timeChoice = .detected } }
    @Published var timeChoice: QuickEntry.TimeChoice = .detected
    @Published var direction = ""
    @Published var estimatedMinutes = 25
    @Published var priority: TaskPriority = .normal
    @Published private(set) var saveFailed = false

    private static let templateKey = "TaskDeck.quickTemplates.v1"
    @Published private(set) var templates = QuickEntry.templates(UserDefaults.standard.stringArray(forKey: QuickCaptureDraft.templateKey) ?? [])

    func saveTemplate() {
        guard templates.count < 20 else { return }
        templates = QuickEntry.templates([raw] + templates)
        UserDefaults.standard.set(templates, forKey: Self.templateKey)
    }

    func removeTemplate(_ text: String) {
        templates.removeAll { $0 == text }
        UserDefaults.standard.set(templates, forKey: Self.templateKey)
    }

    func detected(at date: Date) -> QuickEntry {
        parseDetails ? QuickEntry.parse(raw, now: date) : QuickEntry(title: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func preview(at date: Date) -> QuickEntry { detected(at: date).correctingTime(timeChoice) }

    func save(to store: TaskStore, at date: Date) -> Bool {
        let entry = preview(at: date)
        guard TaskItem.hasTitle(entry.title) else { return false }
        guard store.add(
            direction: entry.direction ?? direction,
            title: entry.title,
            estimatedMinutes: entry.estimatedMinutes ?? estimatedMinutes,
            priority: entry.priority ?? priority,
            dueAt: entry.dueAt,
            reminderEnabled: entry.reminderAt != nil,
            recurrence: entry.recurrence,
            deadlineDay: entry.deadlineDay,
            reminderAt: entry.reminderAt,
            availableAt: entry.availableAt
        ) != nil else {
            saveFailed = true
            return false
        }
        saveFailed = false
        raw = ""
        parseDetails = true
        return true
    }
}

private struct MenuBarQuickAddView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    @ObservedObject var draft: QuickCaptureDraft
    var close: (() -> Void)?
    @State private var reference = Date()
    @State private var didSave = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        let detected = draft.detected(at: reference)
        let entry = detected.correctingTime(draft.timeChoice)
        let canSave = TaskItem.hasTitle(entry.title)
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(language.text("快速添加", "Quick Capture"))
                    .font(.system(size: 15, weight: .black))
                Spacer()
                templateMenu
                Toggle(language.text("解析详情", "Parse details"), isOn: $draft.parseDetails)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10, weight: .semibold))
                    .help(language.text("关闭后，将整行作为任务名称。", "Turn off to keep the entire line as the title."))
                if let close {
                    Button(action: close) {
                        Image(systemName: "xmark").frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.text("关闭并保留草稿", "Close and keep draft"))
                }
            }
            if close == nil, !store.dailyTop.isEmpty {
                let picks = store.dailyTop
                HStack {
                    Label(language.text("今日重点", "Today's top 3"), systemImage: "star.fill")
                    Spacer()
                    Text(language.format("已完成 %d/%d", "%d/%d done", picks.filter(\.isCompleted).count, picks.count))
                }
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                .foregroundStyle(DeckTheme.cyan)
            }
            VStack(alignment: .leading, spacing: 6) {
                TextField(language.text("输入任务", "Enter a task"), text: Binding(
                    get: { draft.raw },
                    set: { reference = Date(); draft.raw = $0 }
                ))
                    .quickAddField()
                    .focused($titleFocused)
                    .onSubmit(save)
                    .accessibilityLabel(language.text("任务描述", "Task description"))
                Text(language.text("试试  明天下午三点开会 1小时 提前15分钟提醒", "Try  Tomorrow 3pm review 1 hour remind me 15 min before"))
                    .font(.system(size: 10))
                    .foregroundStyle(DeckTheme.muted)
            }

            preview(entry)
            VStack(alignment: .leading, spacing: 5) {
                Text(language.text("方向", "Direction").uppercased())
                    .font(.system(size: 8, weight: .black))
                    .foregroundStyle(DeckTheme.muted)
                DirectionInputField(
                    direction: entry.direction.map { .constant($0) } ?? $draft.direction,
                    directions: store.directions,
                    compact: true
                )
                .disabled(entry.direction != nil)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(language.text("预计时间", "Estimate").uppercased())
                    .font(.system(size: 8, weight: .black))
                    .foregroundStyle(DeckTheme.muted)
                DurationInputField(
                    estimatedMinutes: entry.estimatedMinutes.map { .constant($0) } ?? $draft.estimatedMinutes,
                    showsHint: false
                )
                .id(entry.estimatedMinutes)
                .disabled(entry.estimatedMinutes != nil)
            }

            Picker(language.text("优先级", "Priority"), selection: entry.priority.map { .constant($0) } ?? $draft.priority) {
                ForEach(TaskPriority.allCases) { item in
                    Text(item.title(in: language.current)).tag(item)
                }
            }
            .disabled(entry.priority != nil)
            .frame(maxWidth: .infinity)
            .font(.system(size: 10, weight: .medium))

            Button(action: save) {
                Label(language.text("添加任务", "Add Task"), systemImage: "plus")
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(DeckTheme.void)
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background(canSave ? DeckTheme.cyan : DeckTheme.muted)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .disabled(!canSave)

            Group {
                if draft.saveFailed {
                    TaskSaveFailureNotice()
                } else if didSave && draft.raw.isEmpty {
                    Label(language.text("已添加", "Task added"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(DeckTheme.lime)
                } else if detected.hasTime {
                    timePicker(detected)
                } else {
                    Text(entry.hasTokens
                         ? language.text("修改上方文字，或关闭解析以保留原文。", "Edit the line or turn off parsing to keep it as typed.")
                         : language.text("按回车添加。未指定日期的任务将进入收件箱。", "Return adds the task. Undated tasks go to Inbox."))
                        .foregroundStyle(DeckTheme.muted)
                }
            }
            .font(.system(size: 9, weight: .medium))
            .frame(height: 26, alignment: .topLeading)
        }
        .padding(16)
        .frame(width: 360)
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .onAppear {
            reference = Date()
            titleFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in reference = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in reference = Date() }
    }

    private var templateMenu: some View {
        let line = QuickEntry.templates([draft.raw]).first
        return Menu {
            Button(language.text("将当前原文存为模板", "Save current line as template")) {
                draft.saveTemplate()
            }
            .disabled(line == nil || draft.templates.count >= 20 || draft.templates.contains(line ?? ""))
            if !draft.templates.isEmpty {
                Section(language.text("本机模板", "On this Mac")) {
                    ForEach(draft.templates, id: \.self) { text in
                        Button(String(text.prefix(55))) { loadTemplate(text) }.help(text)
                    }
                }
                Menu(language.text("删除模板", "Delete template")) {
                    ForEach(draft.templates, id: \.self) { text in
                        Button(String(text.prefix(55))) { draft.removeTemplate(text) }.help(text)
                    }
                }
            }
            Section(language.text("试用示例", "Try an example")) {
                ForEach([
                    language.text("每周五下午四点写周报 30分钟", "Every Friday at 4pm write report 30 minutes"),
                    language.text("下周三之前完成论文初稿 6小时 高优先级", "By next Wednesday draft paper 6 hours high priority"),
                    language.text("撰写初稿 @明天/14:30 30m #设计 !1", "Draft @tomorrow/14:30 30m #Design !1")
                ], id: \.self) { text in
                    Button(text) { loadTemplate(text) }
                }
            }
        } label: {
            Text(language.text("模板", "Templates"))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .font(.system(size: 10, weight: .semibold))
        .help(language.text("最多保存 20 条本机模板。加载时会重新计算日期。", "Save up to 20 lines locally. Relative dates are recalculated when loaded."))
    }

    private func loadTemplate(_ text: String) {
        reference = Date()
        draft.raw = text
        draft.parseDetails = true
        titleFocused = true
    }

    private func timePicker(_ detected: QuickEntry) -> some View {
        Picker(language.text("时间含义", "Time meaning"), selection: $draft.timeChoice) {
            Text(language.text("自动识别", "Detected time")).tag(QuickEntry.TimeChoice.detected)
            if detected.canSwitchTime {
                Text(language.text("设为最早开始", "Use as earliest start")).tag(QuickEntry.TimeChoice.earliest)
                Text(language.text("设为计划时间", "Use as planned start")).tag(QuickEntry.TimeChoice.plan)
            }
            if detected.reminderAt != nil {
                Text(language.text("仅移除提醒", "Remove reminder only")).tag(QuickEntry.TimeChoice.noReminder)
            }
            if detected.deadlineDay != nil && detected.dueAt != nil {
                Text(language.text("仅移除截止日", "Remove deadline only")).tag(QuickEntry.TimeChoice.noDeadline)
            }
            Text(language.text("清除时间，放入收件箱", "Clear time and use Inbox")).tag(QuickEntry.TimeChoice.clear)
        }
        .controlSize(.small)
    }

    private func preview(_ entry: QuickEntry) -> some View {
        let direction = (entry.direction ?? draft.direction).trimmingCharacters(in: .whitespacesAndNewlines)
        let estimate = DailyPlan.duration(entry.estimatedMinutes ?? draft.estimatedMinutes)
        let priority = (entry.priority ?? draft.priority).title(in: language.current)
        let date = entry.dueAt?.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().locale(language.current.locale))
        var details: [String] = []
        if let earliest = entry.availableAt {
            details.append(language.text("最早可开始 ", "Earliest start ") + earliest.formatted(
                .dateTime.year().month().day().hour().minute().locale(language.current.locale)
            ))
        }
        if let deadline = entry.deadlineDay { details.append(language.text("截止 ", "Deadline ") + deadline) }
        if entry.recurrence != .none { details.append(entry.recurrence.title(in: language.current)) }
        if let reminder = entry.reminderAt {
            details.append(language.text("提醒 ", "Reminder ") + reminder.formatted(
                .dateTime.month(.abbreviated).day().hour().minute().locale(language.current.locale)
            ))
        }
        details.append(direction.isEmpty ? language.text("未分类", "Uncategorized") : direction)
        return VStack(alignment: .leading, spacing: 5) {
            Text(TaskItem.hasTitle(entry.title) ? entry.title : language.text("任务预览", "Task preview"))
                .font(.system(size: 12, weight: .bold))
                .lineLimit(1)
                .help(entry.title)
            HStack {
                Label(date.map { language.text("计划 ", "Planned ") + $0 } ?? TaskFilter.inbox.title(in: language.current),
                      systemImage: date == nil ? "tray" : "calendar")
                Spacer()
                Text("\(estimate) · \(priority)")
            }
            .foregroundStyle(DeckTheme.cyan)
            Text(details.joined(separator: " · "))
                .foregroundStyle(DeckTheme.muted)
                .lineLimit(2)
                .frame(height: 26, alignment: .topLeading)
                .help(details.joined(separator: " · "))
        }
        .font(.system(size: 10, weight: .semibold))
        .padding(10)
        .background(DeckTheme.panel, in: RoundedRectangle(cornerRadius: 8))
    }

    private func save() {
        // Let the text input system finish choosing an IME candidate first.
        guard (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        guard draft.save(to: store, at: reference) else { return }
        if let close {
            close()
        } else {
            titleFocused = true
            didSave = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { didSave = false }
        }
    }
}

private extension View {
    func quickAddField() -> some View {
        textFieldStyle(.plain)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(DeckTheme.border))
    }
}

@MainActor
private final class FocusHUDController: ObservableObject {
    private let expandedSize = NSSize(width: 640, height: 82)
    private let collapsedSize = NSSize(width: 88, height: 14)
    private let store: TaskStore
    private let notifications: NotificationManager
    private let focus: FocusStore
    private let language: LanguageStore
    private let experience: FocusExperienceController
    private let presentation = FocusHUDPresentationState()
    private var panel: FocusHUDPanel?
    private var cancellables: Set<AnyCancellable> = []

    init(
        store: TaskStore,
        notifications: NotificationManager,
        focus: FocusStore,
        language: LanguageStore,
        experience: FocusExperienceController
    ) {
        self.store = store
        self.notifications = notifications
        self.focus = focus
        self.language = language
        self.experience = experience
        presentation.isInteracting = { [weak self] in
            guard let panel = self?.panel, panel.isVisible else { return false }
            return panel.frame.contains(NSEvent.mouseLocation) || panel.attachedSheet != nil
                || NSApp.windows.contains { window in
                    window.isVisible && String(describing: type(of: window)).localizedCaseInsensitiveContains("popover")
                }
        }
        presentation.apply(mode: experience.hudVisibilityMode)

        focus.$active
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.synchronizeVisibility(animated: true)
            }
            .store(in: &cancellables)

        experience.$hudVisibilityMode
            .receive(on: RunLoop.main)
            .sink { [weak self] mode in
                guard let self else { return }
                self.presentation.apply(mode: mode)
                self.synchronizeVisibility(animated: true)
            }
            .store(in: &cancellables)

        presentation.$isExpanded
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.synchronizeVisibility(animated: true)
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.positionPanel(animated: false)
            }
            .store(in: &cancellables)
    }

    private func synchronizeVisibility(animated: Bool) {
        guard focus.active != nil, experience.hudVisibilityMode != .hidden else {
            panel?.orderOut(nil)
            return
        }

        let panel = panel ?? makePanel()
        self.panel = panel
        if !panel.isVisible { presentation.revealTemporarily() }
        positionPanel(animated: animated && panel.isVisible)
        panel.orderFrontRegardless()
    }

    private func makePanel() -> FocusHUDPanel {
        let size = targetSize
        let panel = FocusHUDPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.acceptsMouseMovedEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.isExcludedFromWindowsMenu = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .utilityWindow
        panel.setAccessibilityLabel(language.text("专注悬浮控制条", "Focus floating controls"))

        let content = FocusHUDView()
        .environmentObject(store)
        .environmentObject(notifications)
        .environmentObject(focus)
        .environmentObject(language)
        .environmentObject(experience)
        .environmentObject(presentation)
        .environment(\.locale, language.current.locale)

        let hostingView = NSHostingView(rootView: content)
        hostingView.frame = NSRect(origin: .zero, size: size)
        hostingView.autoresizingMask = [.width, .height]
        panel.contentView = hostingView
        return panel
    }

    private var targetSize: NSSize {
        experience.hudVisibilityMode == .onHover && !presentation.isExpanded
            ? collapsedSize
            : expandedSize
    }

    private func positionPanel(animated: Bool) {
        guard let panel, panel.isVisible || focus.active != nil else { return }
        let mouseLocation = NSEvent.mouseLocation
        let screen = (panel.isVisible ? panel.screen : nil)
            ?? NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
        guard let visibleFrame = screen?.visibleFrame else { return }
        let size = targetSize
        let topInset: CGFloat = experience.hudVisibilityMode == .onHover ? 0 : 6
        let frame = NSRect(
            x: visibleFrame.midX - size.width / 2,
            y: visibleFrame.maxY - size.height - topInset,
            width: size.width,
            height: size.height
        )
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(frame, display: true)
            }
        } else {
            panel.setFrame(frame, display: true)
        }
    }

}

private final class FocusHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct FocusHUDView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var presentation: FocusHUDPresentationState
    @EnvironmentObject private var language: LanguageStore
    @State private var isSwitcherPresented = false
    @State private var isSubtasksPresented = false
    @State private var switchSearch = ""

    var body: some View {
        ZStack {
            if experience.hudVisibilityMode == .onHover, !presentation.isExpanded,
               let active = focus.active {
                collapsedHUD(active)
            } else if let review = experience.pendingIdleReview {
                idleReviewHUD(review)
            } else if let currentBreak = experience.pomodoroBreak {
                breakHUD(currentBreak)
            } else if let active = focus.active {
                activeHUD(active)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onHover { isInside in
            presentation.hoverChanged(isInside)
        }
        .onReceive(NotificationCenter.default.publisher(for: .taskDeckOpenFocusSwitcher)) { _ in
            guard focus.active != nil,
                  experience.pendingIdleReview == nil,
                  experience.hudVisibilityMode != .hidden else { return }
            presentation.revealTemporarily()
            switchSearch = ""
            DispatchQueue.main.async { isSwitcherPresented = true }
        }
        .onChange(of: focus.active?.taskID) { _ in
            isSwitcherPresented = false
            isSubtasksPresented = false
            switchSearch = ""
        }
    }

    private var pinButton: some View {
        let pinned = experience.hudVisibilityMode == .always
        let action = pinned ? language.text("取消固定", "Unpin") : language.text("固定", "Pin")
        return Button {
            experience.hudVisibilityMode = pinned ? .onHover : .always
        } label: {
            VStack(spacing: 3) {
                Image(systemName: pinned ? "pin.fill" : "pin")
                    .font(.system(size: 12, weight: .semibold))
                Text(pinned ? language.text("已固定", "Pinned") : action)
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(pinned ? DeckTheme.cyan : DeckTheme.text)
            .frame(width: 46, height: 36)
            .background(pinned ? DeckTheme.cyan.opacity(0.12) : DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action)
        .accessibilityValue(pinned ? language.text("始终展开", "Always expanded")
                                  : language.text("自动收起", "Auto-hide"))
        .help(pinned ? language.text("取消固定，鼠标移开后收至屏幕顶部", "Unpin and tuck away when the pointer leaves")
                     : language.text("固定在屏幕顶部", "Keep expanded at the top of the screen"))
    }

    private func collapsedHUD(_ active: ActiveFocus) -> some View {
        Button { presentation.revealTemporarily() } label: {
            HStack(spacing: 6) {
                Capsule().fill(active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
                    .frame(width: 36, height: 3)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(DeckTheme.text)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DeckTheme.void.opacity(0.98))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(DeckTheme.cyan.opacity(0.32), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.text("展开专注悬浮栏", "Show focus controls"))
        .help(language.text("划过或点击展开", "Hover or click to reveal"))
    }

    private func activeHUD(_ active: ActiveFocus) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let elapsed = focus.elapsed(at: context.date)
            let target = focus.goalSeconds(for: active)
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    Button {
                        active.isPaused ? focus.resume() : focus.pause()
                    } label: {
                        Image(systemName: active.isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(DeckTheme.void)
                            .frame(width: 34, height: 34)
                            .background(active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help(active.isPaused
                        ? language.text("继续专注", "Resume focus")
                        : language.text("暂停专注", "Pause focus"))
                    .accessibilityLabel(active.isPaused
                        ? language.text("继续专注", "Resume focus")
                        : language.text("暂停专注", "Pause focus"))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
                                .frame(width: 6, height: 6)
                                .shadow(color: active.isPaused ? DeckTheme.lime : DeckTheme.cyan, radius: 4)
                            Text(experience.roundMessage ?? (active.isPaused
                                ? language.text("专注已暂停", "FOCUS PAUSED")
                                : language.text("专注进行中", "FOCUS ACTIVE")))
                                .font(.system(size: 7, weight: .black))
                                .tracking(0.9)
                                .foregroundStyle(experience.roundMessage == nil
                                    ? (active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
                                    : DeckTheme.warning)
                            Text("// \(displayDirection(active.direction).uppercased())")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(DeckTheme.muted)
                                .lineLimit(1)
                        }
                        if let block = focus.activeBlock {
                            BlockStatus(block: block, now: context.date, remaining: target - Int(elapsed))
                        }
                        Text(active.taskTitle)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(DeckTheme.text)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if let task = activeTask, !task.subtasks.isEmpty {
                        Button {
                            isSubtasksPresented.toggle()
                        } label: {
                            VStack(spacing: 1) {
                                Image(systemName: "checklist")
                                    .font(.system(size: 9, weight: .black))
                                Text("\(task.completedSubtaskCount)/\(task.subtasks.count)")
                                    .font(.system(size: 5.5, weight: .black))
                                    .monospacedDigit()
                            }
                            .foregroundStyle(task.completedSubtaskCount == task.subtasks.count
                                ? DeckTheme.lime
                                : DeckTheme.cyan)
                            .frame(width: 38, height: 34)
                            .background(DeckTheme.cyan.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(DeckTheme.cyan.opacity(0.22), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .popover(isPresented: $isSubtasksPresented, arrowEdge: .bottom) {
                            FocusSubtaskPopover(
                                taskID: task.id,
                                isPresented: $isSubtasksPresented
                            )
                        }
                        .help(language.text("勾选当前任务的子任务", "Check subtasks for the current task"))
                        .accessibilityLabel(language.format(
                            "打开子任务，已完成 %d 项，共 %d 项",
                            "Open subtasks, %d of %d completed",
                            task.completedSubtaskCount,
                            task.subtasks.count
                        ))
                    }

                    Button {
                        switchSearch = ""
                        isSwitcherPresented.toggle()
                    } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(DeckTheme.cyan)
                            .frame(width: 34, height: 34)
                            .background(DeckTheme.cyan.opacity(0.10))
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .stroke(DeckTheme.cyan.opacity(0.22), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $isSwitcherPresented, arrowEdge: .bottom) {
                        FocusTaskSwitcherPopover(
                            isPresented: $isSwitcherPresented,
                            searchText: $switchSearch
                        )
                    }
                    .help(language.text("切换专注任务（⌘⌥K）", "Switch focus task (⌘⌥K)"))
                    .accessibilityLabel(language.text("打开任务切换菜单", "Open task switcher"))

                    VStack(alignment: .trailing, spacing: 2) {
                        Text(focus.activeBlock == nil
                             ? formatDuration(Int(elapsed))
                             : (Int(elapsed) > target ? "+" : "") + FocusConsoleView.formatDuration(abs(target - Int(elapsed))))
                            .font(.system(size: 17, weight: .black))
                            .foregroundStyle(DeckTheme.text)
                            .monospacedDigit()
                        Text(focus.activeBlock == nil ? FocusConsoleView.goalLabel(target, language: language)
                             : (Int(elapsed) > target ? language.text("超时", "Overtime") : language.text("剩余", "Remaining")))
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(DeckTheme.muted)
                    }

                    if focus.activeBlock != nil { BlockExtensionButton() }
                    pinButton
                    FocusFinishButton(variant: .hud)
                }
                .padding(.horizontal, 14)
                .frame(height: 74)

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
            .focusHUDShell(stroke: active.isPaused ? DeckTheme.lime : DeckTheme.cyan)
        }
    }

    private func idleReviewHUD(_ review: IdleFocusReview) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "moon.zzz.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(DeckTheme.warning)
                .frame(width: 38, height: 38)
                .background(DeckTheme.warning.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 10))

            VStack(alignment: .leading, spacing: 3) {
                Text(language.text("检测到闲置时间", "IDLE TIME DETECTED"))
                    .font(.system(size: 8, weight: .black))
                    .tracking(0.8)
                    .foregroundStyle(DeckTheme.warning)
                Text(language.format(
                    "刚才的 %d 分钟是否计入专注时间？计时已暂停。",
                    "Count the last %d minutes as focus time? The timer is paused.",
                    max(1, review.durationSeconds / 60)
                ))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(DeckTheme.text)
                .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            pinButton
            Button(language.text("排除并继续", "Exclude & Resume")) {
                experience.resolveIdleReview(include: false)
            }
            .idleChoiceButton(accented: false)

            Button(language.text("计入并继续", "Count & Resume")) {
                experience.resolveIdleReview(include: true)
            }
            .idleChoiceButton(accented: true)
        }
        .padding(.horizontal, 14)
        .frame(height: 78)
        .focusHUDShell(stroke: DeckTheme.warning)
    }

    private func breakHUD(_ currentBreak: PomodoroBreak) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = currentBreak.remainingSeconds(at: context.date)
            let total = max(60, Int(currentBreak.endsAt.timeIntervalSince(currentBreak.startedAt)))
            HStack(spacing: 12) {
                Image(systemName: remaining > 0 ? "cup.and.saucer.fill" : "bell.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(DeckTheme.violet)
                    .frame(width: 38, height: 38)
                    .background(DeckTheme.violet.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 3) {
                    Text(remaining > 0
                        ? language.text("自动休息进行中", "POMODORO BREAK")
                        : language.text("休息结束", "BREAK COMPLETE"))
                        .font(.system(size: 8, weight: .black))
                        .tracking(0.9)
                        .foregroundStyle(DeckTheme.violet)
                    Text(currentBreak.taskTitle)
                        .font(.system(size: 10, weight: .bold))
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Text(formatDuration(remaining))
                    .font(.system(size: 18, weight: .black))
                    .monospacedDigit()

                pinButton
                Button(remaining > 0
                    ? language.text("结束休息", "End Break")
                    : language.text("继续专注", "Resume Focus")) {
                    experience.finishBreakAndResume()
                }
                .buttonStyle(.plain)
                .font(.system(size: 8, weight: .black))
                .foregroundStyle(DeckTheme.void)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(DeckTheme.violet)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .padding(.horizontal, 14)
            .frame(height: 78)
            .overlay(alignment: .bottomLeading) {
                GeometryReader { geometry in
                    Rectangle()
                        .fill(DeckTheme.violet)
                        .frame(width: geometry.size.width * (1 - Double(remaining) / Double(total)), height: 2)
                }
                .frame(height: 2)
            }
            .focusHUDShell(stroke: DeckTheme.violet)
        }
    }

    private func displayDirection(_ direction: String) -> String {
        direction == "未分类" ? language.text("未分类", "Uncategorized") : direction
    }

    private var activeTask: TaskItem? {
        guard let taskID = focus.active?.taskID else { return nil }
        return store.activeTasks.first { $0.id == taskID }
    }

    private func formatDuration(_ seconds: Int) -> String {
        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        let remaining = seconds % 60
        return hours > 0
            ? String(format: "%02d:%02d:%02d", hours, minutes, remaining)
            : String(format: "%02d:%02d", minutes, remaining)
    }
}

private struct FocusSubtaskPopover: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var language: LanguageStore
    let taskID: UUID
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("当前任务步骤", "Current Task Steps"))
                        .font(.system(size: 14, weight: .black))
                }
                Spacer()
                if let task {
                    Text("\(task.completedSubtaskCount)/\(task.subtasks.count)")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(task.completedSubtaskCount == task.subtasks.count
                            ? DeckTheme.lime
                            : DeckTheme.cyan)
                        .monospacedDigit()
                }
                Button { isPresented = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .black))
                        .frame(width: 26, height: 26)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("关闭子任务", "Close subtasks"))
            }

            if let task {
                Text(task.title)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DeckTheme.muted)
                    .lineLimit(1)

                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(task.subtasks) { subtask in
                            Button {
                                store.toggleSubtask(taskID: task.id, subtaskID: subtask.id)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: subtask.isCompleted
                                        ? "checkmark.square.fill"
                                        : "square")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(subtask.isCompleted ? DeckTheme.lime : DeckTheme.cyan)
                                    Text(subtask.title)
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(subtask.isCompleted ? DeckTheme.muted : DeckTheme.text)
                                        .strikethrough(subtask.isCompleted)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Spacer()
                                }
                                .padding(.horizontal, 10)
                                .frame(minHeight: 38)
                                .background(DeckTheme.panel)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(subtask.isCompleted
                                ? language.text("恢复子任务", "Restore subtask") + " " + subtask.title
                                : language.text("完成子任务", "Complete subtask") + " " + subtask.title)
                            .accessibilityValue(subtask.isCompleted
                                ? language.text("已完成", "Completed")
                                : language.text("未完成", "Incomplete"))
                        }
                    }
                }
                .frame(maxHeight: 260)
                .scrollIndicators(.never)

                Text(language.text(
                    "勾选只更新步骤状态；专注计时和主任务会继续保持当前状态。",
                    "Checking a step only updates that subtask; focus timing and the main task continue unchanged."
                ))
                .font(.system(size: 7, weight: .medium))
                .foregroundStyle(DeckTheme.muted)
            } else {
                Text(language.text("当前任务已不可用", "The current task is no longer available"))
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DeckTheme.muted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 28)
            }
        }
        .padding(16)
        .frame(width: 360)
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
    }

    private var task: TaskItem? {
        store.activeTasks.first { $0.id == taskID }
    }
}

private struct FocusTaskSwitcherPopover: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore
    @Binding var isPresented: Bool
    @Binding var searchText: String
    @FocusState private var searchIsFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(language.text("切换专注任务", "Switch Focus Task"))
                        .font(.system(size: 14, weight: .black))
                }
                Spacer()
                Button { isPresented = false } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .black))
                        .frame(width: 26, height: 26)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(DeckTheme.cyan)
                TextField(language.text("搜索任务或方向", "Search task or direction"), text: $searchText)
                    .textFieldStyle(.plain)
                    .focused($searchIsFocused)
                    .font(.system(size: 9, weight: .medium))
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(DeckTheme.muted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if candidates.isEmpty {
                        Text(language.text("没有可切换的待办任务", "No pending task to switch to"))
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(DeckTheme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                    } else {
                        if !recentTasks.isEmpty {
                            taskSection(
                                title: language.text("最近切换", "RECENT"),
                                tasks: recentTasks,
                                showsRecentShortcut: true
                            )
                        }
                        ForEach(directionGroups) { group in
                            taskSection(title: displayDirection(group.direction).uppercased(), tasks: group.tasks)
                        }
                    }
                }
            }
            .frame(height: 300)
            .scrollIndicators(.never)

            HStack {
                Text(language.text("选择任务会先保存当前专注时间片", "Selecting a task saves the current focus segment first"))
                Spacer()
                Text("⌘⌥K · " + language.text("打开", "OPEN") + "   ⌘⌥J · " + language.text("最近", "RECENT"))
            }
            .font(.system(size: 6.5, weight: .bold))
            .foregroundStyle(DeckTheme.muted)
        }
        .padding(16)
        .frame(width: 430)
        .background(DeckTheme.void)
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .onAppear { searchIsFocused = true }
    }

    private var candidates: [TaskItem] {
        guard let activeTaskID = focus.active?.taskID else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.focusCandidates.filter { task in
            guard task.id != activeTaskID else { return false }
            return query.isEmpty
                || task.title.localizedCaseInsensitiveContains(query)
                || task.direction.localizedCaseInsensitiveContains(query)
        }
    }

    private var recentTasks: [TaskItem] {
        guard searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return experience.recentTaskIDs
            .compactMap { id in candidates.first { $0.id == id } }
            .prefix(3)
            .map { $0 }
    }

    private var directionGroups: [TaskDirectionGroup] {
        let recentIDs = Set(recentTasks.map(\.id))
        return Dictionary(grouping: candidates.filter { !recentIDs.contains($0.id) }, by: \.normalizedDirection)
            .map { TaskDirectionGroup(direction: $0.key, tasks: $0.value) }
            .sorted { $0.direction.localizedCaseInsensitiveCompare($1.direction) == .orderedAscending }
    }

    private func taskSection(
        title: String,
        tasks: [TaskItem],
        showsRecentShortcut: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("// \(title)")
                .font(.system(size: 7, weight: .black))
                .tracking(0.8)
                .foregroundStyle(DeckTheme.cyan)
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                Button { switchTo(task) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: task.priority.symbol)
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(priorityColor(task.priority))
                            .frame(width: 24, height: 24)
                            .background(priorityColor(task.priority).opacity(0.09))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.title)
                                .font(.system(size: 9, weight: .bold))
                                .lineLimit(1)
                            Text("\(task.priority.title(in: language.current).uppercased()) · \(task.estimatedMinutes) MIN")
                                .font(.system(size: 6.5, weight: .bold))
                                .foregroundStyle(DeckTheme.muted)
                        }
                        Spacer()
                        if showsRecentShortcut && index == 0 {
                            Text("⌘⌥J")
                                .font(.system(size: 6.5, weight: .black))
                                .foregroundStyle(DeckTheme.muted)
                        }
                        Image(systemName: "arrow.right")
                            .font(.system(size: 7, weight: .black))
                            .foregroundStyle(DeckTheme.cyan)
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 40)
                    .background(DeckTheme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.format(
                    "切换到 %@，预计 %d 分钟，%@优先级",
                    "Switch to %@, estimated %d minutes, %@ priority",
                    task.title,
                    task.estimatedMinutes,
                    task.priority.title(in: language.current)
                ))
            }
        }
    }

    private func switchTo(_ task: TaskItem) {
        guard let current = store.focusCandidates.first(where: { $0.id == task.id }),
              focus.switchTo(current) else { return }
        experience.recordRecentTask(task.id)
        searchText = ""
        isPresented = false
    }

    private func displayDirection(_ direction: String) -> String {
        direction == "未分类" ? language.text("未分类", "Uncategorized") : direction
    }

    private func priorityColor(_ priority: TaskPriority) -> Color {
        switch priority {
        case .normal: return DeckTheme.cyan
        case .important: return DeckTheme.warning
        case .urgent: return DeckTheme.lime
        }
    }
}

private struct TaskDirectionGroup: Identifiable {
    let direction: String
    let tasks: [TaskItem]
    var id: String { direction }
}

private extension View {
    func focusHUDShell(stroke: Color) -> some View {
        self
            .background(DeckTheme.void.opacity(0.97))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(stroke.opacity(0.28), lineWidth: 1)
            )
            .padding(2)
    }

    func idleChoiceButton(accented: Bool) -> some View {
        self
            .buttonStyle(.plain)
            .font(.system(size: 8, weight: .black))
            .foregroundStyle(accented ? DeckTheme.void : DeckTheme.text)
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(accented ? DeckTheme.warning : DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if !accented { RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border) }
            }
    }
}
