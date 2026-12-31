import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var notifications: NotificationManager
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var experience: FocusExperienceController
    @EnvironmentObject private var language: LanguageStore
    @EnvironmentObject private var quickCapture: QuickCaptureController

    @State private var statusMessage = ""
    @State private var statusIsError = false
    @State private var sharedFile: SharedFileSelection?
    @State private var backups: [DatabaseBackupInfo] = []
    @State private var showAllBackups = false

    var body: some View {
        ZStack {
            DeckTheme.void.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    languagePanel
                    editingPanel
                    focusExperiencePanel
                    dataPanel
                    trashPanel
                    backupPanel

                    if !statusMessage.isEmpty {
                        Label(
                            statusMessage,
                            systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                        )
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(statusIsError ? DeckTheme.warning : DeckTheme.lime)
                        .padding(.horizontal, 13)
                        .frame(minHeight: 36)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                }
                .padding(24)
            }
        }
        .frame(width: 700, height: min(700, max(420, (NSScreen.main?.visibleFrame.height ?? 780) - 80)))
        .foregroundStyle(DeckTheme.text)
        .environment(\.colorScheme, .dark)
        .environment(\.locale, language.current.locale)
        .onAppear(perform: refreshBackups)
        .sheet(item: $sharedFile) { selection in
            SharedFileReview(selection: selection, message: importErrorMessage) {
                notifications.reconcileTaskReminders()
                refreshBackups()
            }
        }
    }

    private var header: some View {
        Text(language.text("设置", "Settings"))
            .font(.system(size: 21, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var languagePanel: some View {
        settingsPanel(
            title: language.text("界面语言", "Interface language"),
            subtitle: language.text("主窗口、悬浮窗口和小组件会同步更新。", "The app, desktop board and widget update together.")
        ) {
            LanguageSelector(selection: $language.current)
                .frame(width: 280)
                .accessibilityLabel(language.text("界面语言", "Interface language"))
        }
    }

    private var editingPanel: some View {
        settingsPanel(
            title: language.text("任务编辑", "Task editing"),
            subtitle: language.text(
                "点击任务右侧的铅笔可修改名称、预计时长和优先级。任务 ID 与历史记录不变。",
                "Use the pencil to edit a task’s name, estimate or priority while keeping its ID and history."
            )
        ) {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: Binding(
                    get: { quickCapture.shortcutEnabled },
                    set: { quickCapture.setShortcutEnabled($0) }
                )) {
                    Label(language.text("全局快速添加", "Global Quick Capture") + "  ⌃⌥⌘N", systemImage: "keyboard")
                }
                .toggleStyle(.switch)
                .font(.system(size: 12, weight: .medium))
                if quickCapture.shortcutFailed {
                    Text(quickCapture.shortcutEnabled
                         ? language.text("暂时无法关闭快捷键，请重试。", "Could not release the shortcut. Try again.")
                         : language.text("快捷键不可用，可能已被占用。仍可从菜单栏快速添加。", "Shortcut unavailable or already in use. Quick Capture is still available from the menu bar."))
                        .foregroundStyle(DeckTheme.warning)
                } else {
                    Text(language.text(
                        "TaskDeck 运行时，可从其他应用直接打开快速添加面板。",
                        "Open Quick Capture from other apps while TaskDeck is running."
                    ))
                    .foregroundStyle(DeckTheme.muted)
                }
            }
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
            Divider()
            DailyBudgetEditor()
        }
    }

    private var dataPanel: some View {
        settingsPanel(
            title: language.text("数据与备份", "Data and backups"),
            subtitle: language.text(
                "任务和专注记录保存在本机 SQLite 数据库。每次修改前自动备份，保留最近 30 份。",
                "Tasks and focus history share SQLite. TaskDeck keeps the latest 30 pre-change backups."
            )
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    dataMetric(value: "\(store.activeTasks.count)", label: language.text("任务", "Tasks"))
                    dataMetric(value: "\(focus.sessions.count)", label: language.text("专注记录", "Focus sessions"))
                    dataMetric(value: "\(store.trashedTasks.count)", label: language.text("回收站", "Trash"))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(language.text("数据库位置", "Database location"))
                        .font(.system(size: 11))
                        .foregroundStyle(DeckTheme.muted)
                    Text(store.databaseURL.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(DeckTheme.text)
                        .help(store.databaseURL.path)
                        .textSelection(.enabled)
                        .lineLimit(2)
                }

                if store.tasks.contains(where: { $0.availableAt != nil }) {
                    Text(language.text("含最早开始时间的备份需要 TaskDeck 3.21 或更高版本。",
                                       "Backups with earliest starts require TaskDeck 3.21 or later."))
                        .font(.caption)
                        .foregroundStyle(DeckTheme.muted)
                } else if store.tasks.contains(where: { $0.recurrenceOriginAt != nil }) {
                    Text(language.text("含单次改期的备份需要 TaskDeck 3.19 或更高版本。",
                                       "Backups with one-off moves require TaskDeck 3.19 or later."))
                        .font(.caption)
                        .foregroundStyle(DeckTheme.muted)
                }

                HStack(spacing: 10) {
                    Button { exportJSON() } label: {
                        Label(language.text("导出 JSON", "Export JSON"), systemImage: "square.and.arrow.up")
                            .settingsAction(accented: true)
                    }
                    .buttonStyle(.plain)

                    Button(action: importJSON) {
                        Label(language.text("导入 JSON", "Import JSON"), systemImage: "square.and.arrow.down")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSWorkspace.shared.open(store.databaseURL.deletingLastPathComponent())
                    } label: {
                        Label(language.text("打开数据目录", "Open data folder"), systemImage: "folder")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)
                }

                if let timer = focus.active, focus.activeBlock == nil || focus.transferableBlock(tasks: store.tasks) != nil {
                    let block = focus.transferableBlock(tasks: store.tasks)
                    let action = timer.isPaused ? language.text("导出交接 JSON", "Export handoff JSON")
                                                : language.text("暂停并交接 JSON", "Pause and hand off JSON")
                    let suffix = block.map { language.format(" · 第 %d/%d 段", " · Block %d/%d", $0.number, $0.count) } ?? ""
                    Button { exportJSON(timer: timer, block: block) } label: {
                        Label(action + suffix, systemImage: "square.and.arrow.up.on.square")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)
                    Text(language.text("保存时暂停本机计时。请先备份另一端，再用「导入 JSON」替换其工作区。只在一端继续计时。",
                                       "Saving pauses this timer. Back up the other device before using Import JSON to replace its workspace. Resume on one device only."))
                        .font(.caption).foregroundStyle(DeckTheme.muted)
                } else if focus.activeBlock != nil {
                    Text(language.text("当前排期与专注段不匹配。普通 JSON 仅保留计时和目标。",
                                       "The schedule no longer matches this block. A regular backup preserves the timer and goal."))
                        .font(.caption).foregroundStyle(DeckTheme.muted)
                }

                Divider()
                Button(action: chooseSharedFile) {
                    Label(language.text("跨设备合并", "Merge across devices"), systemImage: "arrow.triangle.merge")
                        .settingsAction(accented: true)
                }
                .buttonStyle(.plain)
                Text(language.text(
                    "选择 JSON 或文件夹以打开或创建 TaskDeck-shared.json。手动核对后再合并，文件不会上传。",
                    "Choose JSON or a folder to open or create TaskDeck-shared.json. Review each transfer locally. No upload."
                ))
                .font(.system(size: 12))
                .foregroundStyle(DeckTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var trashPanel: some View {
        settingsPanel(
            title: language.text("回收站", "Trash"),
            subtitle: language.text(
                "删除的任务会保留在这里；恢复不会改变任务 ID、完成记录或专注历史。永久删除仍会先创建数据库备份。",
                "Deleted tasks stay here. Restoring preserves IDs, completion records, and focus history. Permanent deletion still creates a database backup first."
            )
        ) {
            VStack(alignment: .leading, spacing: 9) {
                if store.trashedTasks.isEmpty {
                    Label(language.text("回收站为空", "Trash is empty"), systemImage: "trash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DeckTheme.muted)
                } else {
                    ForEach(store.trashedTasks.prefix(8)) { task in
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .lineLimit(1)
                                Text(task.deletedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
                                    .font(.system(size: 11))
                                    .foregroundStyle(DeckTheme.muted)
                            }
                            Spacer()
                            Button(language.text("恢复", "Restore")) { restoreTask(task) }
                                .buttonStyle(.plain)
                                .foregroundStyle(DeckTheme.cyan)
                                .font(.system(size: 12, weight: .medium))
                            Button(language.text("永久删除", "Delete forever")) { confirmPermanentDelete(task) }
                                .buttonStyle(.plain)
                                .foregroundStyle(DeckTheme.warning)
                                .font(.system(size: 12, weight: .medium))
                        }
                        .padding(.vertical, 4)
                    }
                    if store.trashedTasks.count > 8 {
                        Text(language.format("另有 %d 个任务未显示", "%d more tasks are not shown", store.trashedTasks.count - 8))
                            .font(.system(size: 11))
                            .foregroundStyle(DeckTheme.muted)
                    }
                    Button(action: confirmEmptyTrash) {
                        Label(language.text("清空回收站", "Empty trash"), systemImage: "trash.slash")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var backupPanel: some View {
        settingsPanel(
            title: language.text("数据库备份", "Database backups"),
            subtitle: language.text(
                "只显示 TaskDeck 自动生成的 SQLite 备份。恢复前会校验完整性，并额外保存当前数据库。",
                "Only TaskDeck's automatic SQLite backups are shown. Integrity is checked and the current database is backed up again before restoration."
            )
        ) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Button(action: refreshBackups) {
                        Label(language.text("刷新列表", "Refresh"), systemImage: "arrow.clockwise")
                            .settingsAction(accented: true)
                    }
                    .buttonStyle(.plain)
                    Button {
                        NSWorkspace.shared.open(store.databaseURL.deletingLastPathComponent().appendingPathComponent("Backups/Database"))
                    } label: {
                        Label(language.text("打开备份目录", "Open backup folder"), systemImage: "folder")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)
                }

                if backups.isEmpty {
                    Text(language.text("还没有自动备份；首次修改数据后会出现在这里。", "No automatic backup yet. One appears after the first data change."))
                        .font(.system(size: 12))
                        .foregroundStyle(DeckTheme.muted)
                } else {
                    ForEach(backups.prefix(showAllBackups ? backups.count : 10)) { backup in
                        HStack(spacing: 10) {
                            Image(systemName: backup.isValid ? "externaldrive.fill.badge.checkmark" : "externaldrive.badge.xmark")
                                .foregroundStyle(backup.isValid ? DeckTheme.lime : DeckTheme.warning)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(backup.createdAt.formatted(date: .abbreviated, time: .standard))
                                    if backup.url.lastPathComponent.contains("-json-import-") {
                                        Text(language.text("导入前", "Before import"))
                                            .foregroundStyle(DeckTheme.cyan)
                                    }
                                }
                                .font(.system(size: 12, weight: .medium))
                                Text(backupDescription(backup))
                                    .font(.system(size: 11))
                                    .foregroundStyle(DeckTheme.muted)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(language.text("恢复", "Restore")) { confirmRestore(backup) }
                                .buttonStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(DeckTheme.cyan)
                                .disabled(!backup.isValid)
                        }
                        .padding(.vertical, 3)
                    }
                    if backups.count > 10 {
                        Button(showAllBackups ? language.text("收起", "Show fewer")
                               : language.text("显示全部备份", "Show all backups")) {
                            showAllBackups.toggle()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(DeckTheme.cyan)
                    }
                }
            }
        }
    }

    private var focusExperiencePanel: some View {
        settingsPanel(
            title: language.text("专注体验", "Focus settings"),
            subtitle: language.text(
                "这些设置不会修改已有专注记录。",
                "These settings leave existing focus records unchanged."
            )
        ) {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(language.text("顶部专注悬浮窗", "Focus overlay"))
                        .font(.system(size: 11))
                        .foregroundStyle(DeckTheme.muted)

                    HStack(spacing: 8) {
                        ForEach(FocusHUDVisibilityMode.allCases) { mode in
                            hudModeButton(mode)
                        }
                    }
                }

                Rectangle().fill(DeckTheme.border).frame(height: 1)

                Toggle(language.text("启用番茄钟与完成提醒", "Enable Pomodoro rounds and alerts"), isOn: $experience.pomodoroEnabled)
                    .toggleStyle(.switch)
                    .font(.system(size: 12, weight: .medium))

                HStack(spacing: 18) {
                    focusDurationField(
                        title: language.text("专注时长", "Focus length"),
                        value: $experience.focusMinutes,
                        range: 1...180
                    )
                    focusDurationField(
                        title: language.text("休息时长", "Break length"),
                        value: $experience.breakMinutes,
                        range: 1...60
                    )
                }
                .disabled(!experience.pomodoroEnabled)
                .opacity(experience.pomodoroEnabled ? 1 : 0.5)

                Toggle(language.text("完成一轮后自动暂停并开始休息", "Automatically pause and start a break after each round"), isOn: $experience.autoStartBreak)
                    .toggleStyle(.switch)
                    .font(.system(size: 12, weight: .medium))
                    .disabled(!experience.pomodoroEnabled)

                Rectangle().fill(DeckTheme.border).frame(height: 1)

                Toggle(language.text("启用闲置检测", "Enable idle detection"), isOn: $experience.idleDetectionEnabled)
                    .toggleStyle(.switch)
                    .font(.system(size: 12, weight: .medium))

                focusDurationField(
                    title: language.text("连续闲置多久后询问", "Ask after this much idle time"),
                    value: $experience.idleThresholdMinutes,
                    range: 1...120
                )
                .disabled(!experience.idleDetectionEnabled)
                .opacity(experience.idleDetectionEnabled ? 1 : 0.5)

                if notifications.authorizationStatus == .denied {
                    Label(
                        language.text(
                            "系统通知权限已关闭；应用内提醒仍然有效。",
                            "System notifications are disabled; in-app alerts still work."
                        ),
                        systemImage: "bell.slash"
                    )
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(DeckTheme.warning)
                } else if notifications.authorizationStatus == .notDetermined {
                    Button {
                        notifications.requestAuthorization()
                    } label: {
                        Label(language.text("允许专注提醒", "Allow focus notifications"), systemImage: "bell.badge")
                            .settingsAction()
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func hudModeButton(_ mode: FocusHUDVisibilityMode) -> some View {
        let isSelected = experience.hudVisibilityMode == mode
        return Button {
            experience.hudVisibilityMode = mode
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: mode.symbol)
                        .font(.system(size: 12, weight: .medium))
                    Text(mode.title(in: language.current))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                Text(mode.detail(in: language.current))
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
                    .lineLimit(2, reservesSpace: true)
            }
            .foregroundStyle(isSelected ? DeckTheme.cyan : DeckTheme.text)
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 66, alignment: .topLeading)
            .background(isSelected ? DeckTheme.cyan.opacity(0.08) : DeckTheme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isSelected ? DeckTheme.cyan.opacity(0.7) : DeckTheme.border, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(mode.title(in: language.current))
        .accessibilityHint(mode.detail(in: language.current))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(isSelected
            ? language.text("已选择", "Selected")
            : language.text("未选择", "Not selected"))
    }

    private func focusDurationField(
        title: String,
        value: Binding<Int>,
        range: ClosedRange<Int>
    ) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(DeckTheme.muted)
                HStack(spacing: 5) {
                    TextField("", value: value, format: .number)
                        .textFieldStyle(.plain)
                        .accessibilityLabel(title)
                        .multilineTextAlignment(.trailing)
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .frame(width: 44, height: 26)
                        .padding(.horizontal, 6)
                        .background(DeckTheme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(DeckTheme.border))
                    Text(language.text("分钟", "min"))
                        .font(.system(size: 11))
                        .foregroundStyle(DeckTheme.muted)
                }
            }
            Stepper("", value: value, in: range)
                .labelsHidden()
                .accessibilityLabel(title)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func settingsPanel<Content: View>(
        title: String,
        subtitle: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Rectangle().fill(DeckTheme.border).frame(height: 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(DeckTheme.muted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dataMetric(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .semibold, design: .monospaced))
                .foregroundStyle(value == "0" ? DeckTheme.muted : DeckTheme.text)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(DeckTheme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exportJSON(timer: ActiveFocus? = nil, block: FocusBlockTransfer? = nil) {
        do {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.canCreateDirectories = true
            let kind = timer != nil ? "handoff" : "backup"
            panel.nameFieldStringValue = "TaskDeck-\(kind)-\(Self.fileDateFormatter.string(from: Date())).json"
            panel.title = language.text("导出 TaskDeck 数据", "Export TaskDeck Data")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            let data: Data
            if let timer {
                data = try store.exportHandoff(focusStore: focus, expected: timer, block: block)
            } else {
                data = try store.exportArchive(focusStore: focus)
            }
            try data.write(to: url, options: .atomic)
            showStatus(timer == nil ? language.text("JSON 导出完成。", "JSON export completed.")
                                    : language.text("本机已暂停，交接 JSON 已导出。", "Timer paused. Handoff JSON exported."), isError: false)
        } catch {
            let message = error is TaskDeckImportError
                ? language.text("请核对当前计时后重试。", "Check the current timer and retry.") : error.localizedDescription
            let hint = timer != nil && focus.active?.isPaused == true
                ? language.text(" 计时已暂停，可重试或继续。", " The timer is paused. Retry or resume.") : ""
            showStatus(language.text("导出失败：", "Export failed: ") + message + hint, isError: true)
        }
    }

    private func chooseSharedFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .folder]
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = language.text("选择 TaskDeck JSON 或共享文件夹", "Select a TaskDeck JSON file or shared folder")
        guard panel.runModal() == .OK, let selected = panel.url else { return }
        let url = selected.hasDirectoryPath ? selected.appendingPathComponent("TaskDeck-shared.json") : selected
        do {
            if selected.hasDirectoryPath && !FileManager.default.fileExists(atPath: url.path) {
                let alert = NSAlert()
                alert.messageText = language.text("创建 TaskDeck-shared.json？", "Create TaskDeck-shared.json?")
                alert.informativeText = language.text(
                    "任务、回收站和专注记录会以明文保存在此文件夹。请仅使用受信任的位置。",
                    "Tasks, Trash and focus history will be readable in this folder. Use a trusted location."
                ) + "\n" + url.path
                alert.addButton(withTitle: language.text("创建", "Create"))
                alert.addButton(withTitle: language.text("取消", "Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
                // Take a consistent SQLite snapshot after the user confirms creation.
                let empty = try TaskDeckArchiveCodec.encode(TaskDeckArchive(tasks: [], focusSessions: [], activeFocus: nil))
                let snapshot = try store.previewImport(empty).before
                guard snapshot.active == nil else { throw TaskDeckMergeError.timer }
                let data = try TaskDeckArchiveCodec.encode(TaskDeckArchive(
                    tasks: snapshot.tasks, focusSessions: snapshot.sessions, activeFocus: nil
                ))
                _ = try TaskDeckArchiveCodec.decode(data)
                try data.write(to: url, options: .withoutOverwriting)
                NSWorkspace.shared.activateFileViewerSelecting([url])
                return
            }
            let bytes = try TaskDeckSharedFile.read(url)
            let merge = try TaskDeckFileMerge(data: bytes, preview: store.previewImport(bytes))
            sharedFile = SharedFileSelection(url: url, bytes: bytes, merge: merge)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = language.text("未合并，工作区保持不变", "No merge. The workspace is unchanged.")
            alert.informativeText = importErrorMessage(error)
            alert.runModal()
        }
    }

    private func importJSON() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = language.text("选择 TaskDeck JSON", "Choose a TaskDeck JSON File")
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let raw = try store.previewImport(data)
            guard let choice = reviewTimer(raw.after.active, at: raw.snapshotAt) else { return }
            let preview = try raw.resolvingTimer(choice)
            guard confirmImport(preview) else { return }
            try store.importArchive(preview, focusStore: focus)
            notifications.reconcileTaskReminders()
            refreshBackups()
            showStatus(
                language.text("导入完成。可从「数据库备份」恢复导入前的内容。",
                              "Import complete. Restore the previous workspace from Database backups."),
                isError: false
            )
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = language.text("未导入，原数据已保留", "Import stopped. Your data is unchanged.")
            alert.informativeText = importErrorMessage(error)
            alert.addButton(withTitle: language.text("知道了", "OK"))
            alert.runModal()
        }
    }

    private func importErrorMessage(_ error: Error) -> String {
        if let problem = error as? TaskDeckMergeError {
            let chinese: String
            switch problem {
            case .unstable: chinese = "请选择带固定任务及步骤 ID 和创建日期的 TaskDeck 导出文件。"
            case .timer: chinese = "请先结束两端运行或暂停的计时，再共享文件。"
            case .unresolved: chinese = "请为每一组字段或整条记录选择来源。"
            case .invalidChain: chinese = "合并会造成重复任务循环关联或共用下一项，请重新核对两份数据。"
            case .changed: chinese = "共享文件已变化，请重新选择并核对最新内容。"
            case .splitSeries(let title): chinese = "重复任务会出现两条待办。请保留已关联的版本，或将多余的一条移到回收站后再合并。\(title)"
            case .duplicateSteps: chinese = "合并后包含重复的步骤 ID，请核对两份文件。"
            case .overlap: chinese = "两端记录的专注时段有重叠，请先核对并修正记录。"
            case .missingPrerequisites: chinese = "请核对缺失的前置任务，或确认保留阻塞状态。"
            case .incompleteSeries: chinese = "请一起选择关联的重复任务，或跳过整组任务。"
            case .partialWrite: chinese = "部分合并仅更新本机，原共享文件保持不变。"
            case .cannotWrite: chinese = "无法安全更新共享文件，请另行导出新的 JSON。"
            }
            return language.text(chinese, problem.localizedDescription)
        }
        guard let failure = error as? TaskDeckImportError else { return error.localizedDescription }
        switch failure {
        case .unsupportedSchema:
            return language.text("不支持此备份格式，请先更新 TaskDeck。", failure.localizedDescription)
        case .destinationTimer:
            return language.text("请先结束本机正在运行或暂停的专注，再导入或恢复。", failure.localizedDescription)
        case .invalidTimerTask:
            return language.text("备份中的计时必须对应同一文件内未完成且未移入回收站的任务。", failure.localizedDescription)
        case .stalePreview:
            return language.text("预览后本机数据已变更，请重新选择文件并核对。", failure.localizedDescription)
        case let .backupFailed(reason):
            return language.text("无法保存导入前的数据库备份。\n" + reason, failure.localizedDescription)
        }
    }

    private func timerDescription(_ timer: ActiveFocus?) -> String {
        guard let timer else { return language.text("无", "None") }
        let state = timer.isPaused ? language.text("已暂停", "Paused") : language.text("计时中", "Running")
        let title = timer.taskTitle.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let shortTitle = title.count > 24 ? String(title.prefix(23)) + "…" : title
        return state + " · " + shortTitle
    }

    private func reviewTimer(_ timer: ActiveFocus?, at date: Date?) -> SnapshotChoice? {
        guard let timer, !timer.isPaused else { return .pause }
        let snapshot = TimerSnapshot(active: timer, capturedAt: date, now: Date())
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = language.text("备份中仍有计时", "Running timer in this copy")
        if let date, snapshot.reliable {
            let stamp = DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .medium)
            alert.informativeText = stamp + "\n" + language.format(
                "快照已用 %d 秒，相隔 %d 分钟。继续计时将计入此间隔。",
                "At snapshot: %d seconds. Gap: %d minutes. Continuing includes the gap.",
                Int(snapshot.savedSeconds), Int(snapshot.now.timeIntervalSince(date) / 60))
            alert.addButton(withTitle: language.text("暂停在快照时刻", "Pause at snapshot"))
        } else {
            alert.informativeText = language.text("快照时间缺失或异常。请选择只保留此前已累计的时长，或继续从原起点计时。",
                                                   "Snapshot time is missing or inconsistent. Keep only time already saved or count from the original start.")
            alert.addButton(withTitle: language.text("取消", "Cancel"))
            alert.addButton(withTitle: language.text("仅保留已累计时长", "Keep only saved time"))
            alert.addButton(withTitle: language.text("继续计时", "Keep running"))
            switch alert.runModal() {
            case .alertSecondButtonReturn: return .savedOnly
            case .alertThirdButtonReturn: return .keepRunning
            default: return nil
            }
        }
        alert.addButton(withTitle: language.text("继续计时", "Keep running"))
        alert.addButton(withTitle: language.text("取消", "Cancel"))
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .pause
        case .alertSecondButtonReturn: return .keepRunning
        default: return nil
        }
    }

    private func confirmImport(_ preview: TaskDeckImportPreview) -> Bool {
        let before = preview.before
        let after = preview.after
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = preview.isLegacy
            ? language.text("用旧版任务列表替换本机任务？", "Replace tasks with a legacy list?")
            : language.text("用完整备份替换本机数据？", "Replace this workspace with a full backup?")
        let scope = preview.isLegacy
            ? language.text("仅替换任务和回收站，保留专注记录与本机预算。",
                            "Only tasks and Trash change. Focus history and the Mac budget stay intact.")
            : language.text("替换任务、回收站、专注记录和计时。本机预算不变。",
                            "Tasks, Trash, focus history and the timer will be replaced. The Mac budget stays unchanged.")
        var rows = [
            language.text("当前 → 导入后", "Current → After import"),
            language.format("任务　%d → %d", "Tasks   %d → %d", before.taskCount, after.taskCount),
            language.format("回收站　%d → %d", "Trash   %d → %d", before.trashCount, after.trashCount),
            language.format("专注记录　%d → %d", "Focus records   %d → %d", before.sessions.count, after.sessions.count),
            language.text("计时　", "Timer   ") + timerDescription(before.active) + " → " + timerDescription(after.active)
        ]
        if let active = after.active {
            if let block = preview.focusBlock {
                let running = active.runningSince.map { max(0, Date().timeIntervalSince($0)) } ?? 0
                let remaining = max(0, block.goalSeconds - Int(active.accumulatedSeconds + running))
                let span = remaining % 60 == 0 ? language.format("%d 分钟", "%d min", remaining / 60)
                    : language.format("%d 分 %d 秒", "%d min %d s", remaining / 60, remaining % 60)
                rows.append(language.format("第 %d 段，共 %d 段 · 剩余 %@", "Block %d of %d · %@ remaining",
                                            block.number, block.count, span))
            } else {
                rows.append(language.text("没有匹配的分段信息。将保留计时，按普通专注恢复。",
                                          "No matching block. The timer will be restored as a regular focus session."))
            }
        }
        let recovery = language.text("替换前会自动备份。可在「设置 → 数据库备份」中恢复标有「导入前」的备份。",
                                     "TaskDeck backs up first. Restore a “Before import” copy in Settings → Database backups.")
        let picks = language.text("替换后会重置今日重点和周目标。这些选择不随 JSON 迁移。",
                                  "Replacement resets daily priorities and weekly goals. These choices are not in the JSON file.")
        alert.informativeText = [scope, picks, rows.joined(separator: "\n"), recovery].joined(separator: "\n\n")
        alert.addButton(withTitle: language.text("替换并导入", "Replace and import")).hasDestructiveAction = true
        alert.addButton(withTitle: language.text("取消", "Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func restoreTask(_ task: TaskItem) {
        guard let restored = store.restore(task) else { return }
        notifications.schedule(for: restored)
        refreshBackups()
        showStatus(language.text("任务已恢复。", "Task restored."), isError: false)
    }

    private func confirmPermanentDelete(_ task: TaskItem) {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = language.text("永久删除这个任务？", "Delete this task forever?")
        alert.informativeText = language.text(
            "任务会从当前数据库移除，但操作前生成的自动备份仍可用于恢复。",
            "The task is removed from the current database, but the automatic pre-change backup remains available."
        )
        alert.addButton(withTitle: language.text("永久删除", "Delete forever"))
        alert.addButton(withTitle: language.text("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.permanentlyDelete(task)
        refreshBackups()
        showStatus(language.text("任务已永久删除；安全备份已保留。", "Task deleted permanently; the safety backup was retained."), isError: false)
    }

    private func confirmEmptyTrash() {
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = language.text("清空回收站？", "Empty Trash?")
        alert.informativeText = language.format(
            "将从当前数据库永久删除 %d 个任务。TaskDeck 会先生成自动备份。",
            "%d tasks will be removed from the current database. TaskDeck creates an automatic backup first.",
            store.trashedTasks.count
        )
        alert.addButton(withTitle: language.text("清空", "Empty trash"))
        alert.addButton(withTitle: language.text("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.emptyTrash()
        refreshBackups()
        showStatus(language.text("回收站已清空；安全备份已保留。", "Trash emptied; the safety backup was retained."), isError: false)
    }

    private func refreshBackups() {
        do {
            backups = try store.listBackups()
        } catch {
            backups = []
            showStatus(language.text("备份列表读取失败：", "Could not read backups: ") + error.localizedDescription, isError: true)
        }
    }

    private func confirmRestore(_ backup: DatabaseBackupInfo) {
        guard let choice = reviewTimer(backup.timer, at: backup.createdAt) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = language.text("恢复这个数据库备份？", "Restore this database backup?")
        alert.informativeText = language.text(
            "当前任务、回收站和专注状态将替换为备份中的内容。恢复前会再次保存当前数据库。今日重点和周目标不在数据库备份中，恢复时会重置。",
            "Current tasks, Trash, and focus state will be replaced by the backup. The current database is saved again before restoration. Daily priorities and weekly goals are outside the backup and reset on restore."
        )
        if let active = backup.timer {
            let snapshot = TimerSnapshot(active: active, capturedAt: backup.createdAt, now: Date())
            if let goal = backup.goal, let (timer, _) = try? snapshot.resolve(choice) {
                let running = timer.runningSince.map { max(0, Date().timeIntervalSince($0)) } ?? 0
                let remaining = Int(max(0, Double(goal.seconds) - floor(timer.accumulatedSeconds + running)))
                let label = goal.block.map { language.format("第 %d 段，共 %d 段", "Block %d of %d", $0.number, $0.count) }
                    ?? language.text("普通专注", "Regular focus")
                alert.informativeText += "\n\n" + label + language.format(" · 剩余 %d 分 %d 秒", " · %d min %d s remaining",
                                                                        remaining / 60, remaining % 60)
            } else {
                alert.informativeText += "\n\n" + language.text(
                    "此备份没有匹配的专注目标。计时会保留，目标按整项任务的估时计算。",
                    "No matching focus goal in this backup. The timer will use the full task estimate and keep its elapsed time.")
            }
        }
        alert.addButton(withTitle: language.text("恢复备份", "Restore Backup"))
        alert.addButton(withTitle: language.text("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try store.restoreBackup(backup, focusStore: focus, choice: choice)
            notifications.reconcileTaskReminders()
            refreshBackups()
            showStatus(language.text("数据库恢复完成；恢复前状态也已备份。", "Database restored; the pre-restore state was also backed up."), isError: false)
        } catch {
            showStatus(language.text("恢复失败：", "Restore failed: ") + importErrorMessage(error), isError: true)
        }
    }

    private func backupDescription(_ backup: DatabaseBackupInfo) -> String {
        if let error = backup.validationError {
            return language.text("备份无效：", "Invalid backup: ") + error
        }
        let size = ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file)
        let reason = backup.url.lastPathComponent.contains("-file-merge-") ? language.text("合并前 · ", "Before merge · ") : ""
        return reason + language.format(
            "%d 个任务 · %d 条专注 · %@",
            "%d tasks · %d focus sessions · %@",
            backup.taskCount ?? 0,
            backup.focusSessionCount ?? 0,
            size
        )
    }

    private func showStatus(_ message: String, isError: Bool) {
        statusMessage = message
        statusIsError = isError
    }

    private static let fileDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
}

private extension View {
    func settingsAction(accented: Bool = false) -> some View {
        self
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(accented ? DeckTheme.cyan : DeckTheme.text)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background(accented ? DeckTheme.cyan.opacity(0.09) : DeckTheme.panelRaised)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if !accented {
                    RoundedRectangle(cornerRadius: 8).stroke(DeckTheme.border)
                }
            }
    }
}

private struct SharedFileSelection: Identifiable {
    let id = UUID()
    let url: URL
    let bytes: Data
    let merge: TaskDeckFileMerge
}

private struct SharedFileReview: View {
    @EnvironmentObject private var store: TaskStore
    @EnvironmentObject private var focus: FocusStore
    @EnvironmentObject private var language: LanguageStore
    @Environment(\.dismiss) private var dismiss
    let selection: SharedFileSelection
    let message: (Error) -> String
    let applied: () -> Void

    @State private var choices: [String: TaskDeckFileMerge.Choice] = [:]
    @State private var skippedTasks: Set<UUID> = []
    @State private var keepBlocked = false
    @State private var chosenSessions: Set<UUID> = []
    @State private var updateFile = false
    @State private var feedback = ""
    @State private var completed = false
    @State private var warning = false

    private var merge: TaskDeckFileMerge { selection.merge }
    private var partial: Bool { !skippedTasks.isEmpty || chosenSessions.count != merge.newSessions.count }
    private var outbound: Bool { !partial && (merge.localOnly > 0 || choices.values.contains(.local)) }
    private var addedDuration: String {
        let seconds = merge.newSessions.reduce(0) { $0 + (chosenSessions.contains($1.id) ? $1.durationSeconds : 0) }
        return duration(seconds)
    }
    private func duration(_ seconds: Int) -> String {
        String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    var body: some View {
        let links = merge.projectReview(choices, excludingTasks: skippedTasks)
        let warnings = merge.historyWarnings(choices)
        let blocked = warnings.values.first { $0.replacing || chosenSessions.contains($0.incoming.id) }
        VStack(alignment: .leading, spacing: 14) {
            Text(language.text("核对合并内容", "Review merge")).font(.title2.bold())
            Text(selection.url.path).lineLimit(2).textSelection(.enabled).font(.caption.monospaced())
            if !completed {
                Text(language.format(
                    "新增 %d 个任务、%d 条专注  ·  本机独有 %d  ·  相同 %d  ·  冲突 %d",
                    "+%d tasks, +%d focus records  ·  %d local only  ·  %d identical  ·  %d conflicts",
                    merge.newTasks.count - skippedTasks.count, chosenSessions.count, merge.localOnly, merge.identical, merge.conflicts.count + merge.projectChanges.count
                )).font(.headline)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(merge.projectChanges) { change in projectChange(change) }
                        additions(warnings)
                        if !links.missing.isEmpty { missingLinks(links) }
                        ForEach(merge.conflicts) { item in conflict(item) }
                        Text(language.text(
                            "仅回收站标记会传递删除状态。永久删除的记录可能从另一份副本重新出现。合并前自动备份本机数据库，预算各自保留。",
                            "Only a Trash marker carries a deletion. Permanently removed records may return from another copy. A database backup precedes local changes. Budgets stay separate."
                        )).foregroundStyle(DeckTheme.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let blocked {
                    Text(blocked.incoming.taskTitle + " · " + historyMessage(blocked) +
                         language.text("。请取消选择或改用本机记录。", ". Deselect it or keep the local record."))
                        .font(.caption).foregroundStyle(DeckTheme.warning).lineLimit(3)
                }
                if partial {
                    Text(language.text("部分合并仅更新本机，原共享文件保持不变。",
                                       "Partial merges only change this device. The shared file stays intact."))
                        .font(.caption).foregroundStyle(DeckTheme.cyan)
                } else if merge.localOnly > 0 || !merge.conflicts.isEmpty || !merge.projectChanges.isEmpty {
                    Toggle(language.text(
                        "如有本机变更，一并更新共享文件。原 JSON 将另存到同一文件夹。",
                        "Also update the shared file if needed. Save the original JSON in the same folder."
                    ), isOn: $updateFile)
                }
            }
            if !feedback.isEmpty {
                Text(feedback).foregroundStyle(warning ? DeckTheme.warning : DeckTheme.lime).textSelection(.enabled)
            }
            HStack {
                Spacer()
                Button(completed ? language.text("完成", "Done") : language.text("取消", "Cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !completed {
                    Button(updateFile && outbound ? language.text("合并并写回", "Merge and update") : language.text("仅本机合并", "Merge locally")) {
                        commit()
                    }
                    .disabled(blocked != nil || (!links.missing.isEmpty && !keepBlocked)
                              || !merge.projectChanges.allSatisfy { choices[$0.id] != nil }
                              || !merge.conflicts.allSatisfy { $0.resolved(by: choices) })
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .onChange(of: choices) { _ in keepBlocked = false }
        .onChange(of: skippedTasks) { _ in keepBlocked = false }
        .frame(width: 570, height: completed ? nil : min(520, max(360, (NSScreen.main?.visibleFrame.height ?? 750) - 180)))
        .foregroundStyle(DeckTheme.text)
        .background(DeckTheme.void)
        .environment(\.colorScheme, .dark)
    }

    private func projectChange(_ change: TaskDeckFileMerge.ProjectChange) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.text("项目名称和交付时间", "Project name and deadline")).font(.headline)
            Text(language.text("所有成员使用同一来源。任务内容和前置关系仍可单独核对。",
                               "Applies to all members. Check task details and prerequisites separately."))
                .font(.caption).foregroundStyle(DeckTheme.muted)
            Text(language.text("本机 · ", "This device · ") + change.local.name + " · "
                 + change.local.deadlineAt.formatted(date: .numeric, time: .standard))
            Text(language.text("文件 · ", "File · ") + change.file.name + " · "
                 + change.file.deadlineAt.formatted(date: .numeric, time: .standard))
            Picker(language.text("项目来源", "Project source"), selection: $choices[change.id]) {
                Text(language.text("选择来源", "Choose source")).tag(TaskDeckFileMerge.Choice?.none)
                Text(language.text("本机", "This device")).tag(TaskDeckFileMerge.Choice?.some(.local))
                Text(language.text("文件", "File")).tag(TaskDeckFileMerge.Choice?.some(.file))
            }.pickerStyle(.segmented)
            Divider()
        }
    }

    private func missingLinks(_ links: TaskDeckFileMerge.LinkReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(language.text("任务 ← 缺失的前置任务", "Task ← Missing prerequisite"))
                .font(.headline).foregroundStyle(DeckTheme.warning)
            Text(links.missing.prefix(10).joined(separator: "\n")).font(.caption)
            if links.missing.count > 10 {
                Text(language.format("另有 %d 项", "%d more", links.missing.count - 10))
            }
            if !links.include.isEmpty {
                Button(language.format("补选 %d 项前置任务", "Include %d prerequisites", links.include.count)) {
                    skippedTasks.subtract(links.include)
                }
            }
            Toggle(language.text("确认保留阻塞状态，稍后修复前置关系", "Keep blocked and repair links later"),
                   isOn: $keepBlocked).toggleStyle(.checkbox)
        }
    }

    private func historyMessage(_ warning: TaskDeckFileMerge.HistoryWarning) -> String {
        let reason = warning.duplicate ? language.text("疑似重复", "Possible duplicate") : language.text("时段重叠", "Time overlap")
        return reason + language.text(" · 本机 ", " · Local ") + warning.local.taskTitle + " · " + warning.local.startedAt.formatted()
    }

    @ViewBuilder private func additions(_ warnings: [UUID: TaskDeckFileMerge.HistoryWarning]) -> some View {
        if !merge.newTasks.isEmpty || !merge.newSessions.isEmpty {
            Text(language.text("仅文件中存在 · 新增专注时长 +", "Only in this file · Added focus time +") + addedDuration)
                .font(.headline).monospacedDigit()
            Text(language.text("任务与专注记录分别选择。勾选的专注记录将计入报告。",
                               "Choose tasks and focus records separately. Check records to add their time to reports."))
                .font(.caption).foregroundStyle(DeckTheme.muted)
            HStack {
                Button(language.text("全选", "Select all")) {
                    skippedTasks.removeAll()
                    chosenSessions = Set(merge.newSessions.map(\.id))
                }
                Button(language.text("全不选", "Clear selection")) {
                    skippedTasks = Set(merge.newTasks.map(\.id))
                    chosenSessions.removeAll()
                    updateFile = false
                }
            }
            ForEach(merge.newTasks) { item in
                Toggle(isOn: Binding(get: { !skippedTasks.contains(item.id) }, set: { value in
                    if value { skippedTasks.remove(item.id) }
                    else { skippedTasks.insert(item.id); updateFile = false }
                })) {
                    VStack(alignment: .leading) {
                        Text((item.isDeleted ? language.text("回收站 · ", "Trash · ") : "") + item.title)
                        Text(language.text("任务创建于 · ", "Task created · ") + item.createdAt.formatted())
                            .font(.caption).foregroundStyle(DeckTheme.muted)
                    }
                }.toggleStyle(.checkbox)
            }
            ForEach(merge.newSessions) { row in
                Toggle(isOn: Binding(get: { chosenSessions.contains(row.id) }, set: { value in
                    if value { chosenSessions.insert(row.id) }
                    else { chosenSessions.remove(row.id); updateFile = false }
                })) {
                    VStack(alignment: .leading) {
                        Text(row.taskTitle)
                        if let warning = warnings[row.id] {
                            Text(historyMessage(warning)).font(.caption).foregroundStyle(DeckTheme.warning)
                        }
                        Text(language.text("专注 · ", "Focus · ") + row.startedAt.formatted() + " · " + duration(row.durationSeconds))
                            .font(.caption).monospacedDigit().foregroundStyle(DeckTheme.muted)
                    }
                }.toggleStyle(.checkbox)
            }
        }
    }

    private func mergeLabel(_ field: String) -> String {
        switch field {
        case "title": return language.text("标题", "Title")
        case "notes": return language.text("备注", "Notes")
        case "direction": return language.text("方向", "Direction")
        case "priority": return language.text("优先级", "Priority")
        case "subtasks": return language.text("子任务", "Steps")
        case "plan": return language.text("估时、排期与重复", "Estimate, schedule and repeats")
        case "record": return language.text("整条记录", "Whole record")
        case "estimatedMinutes": return language.text("预计分钟", "Estimate (min)")
        case "originalEstimatedMinutes": return language.text("初始预计分钟", "Original estimate (min)")
        case "dueAt": return language.text("计划开始", "Planned start")
        case "plannedBlocks": return language.text("分段时间块", "Time blocks")
        case "scheduleLocked": return language.text("已锁定", "Locked")
        case "deadlineDay": return language.text("截止日", "Deadline")
        case "reminderEnabled": return language.text("提醒已开启", "Reminders enabled")
        case "reminderAt": return language.text("提醒时间", "Reminder time")
        case "recurrence": return language.text("重复规则", "Repeat rule")
        case "recurrenceInterval": return language.text("重复间隔", "Repeat interval")
        case "recurrenceFromCompletion": return language.text("按完成日重复", "Repeat after completion")
        case "availableAt": return language.text("最早可开始", "Earliest start")
        case "project": return language.text("项目与前置任务", "Project and prerequisites")
        case "seriesTiming": return language.text("系列时间", "Series timing")
        case "recurrenceOriginAt": return language.text("原重复时间", "Original repeat time")
        case "recurrenceAnchorDay": return language.text("每月基准日", "Monthly anchor day")
        case "completedAt": return language.text("完成时间", "Completed")
        case "generatedNextTaskID": return language.text("下一项任务 ID", "Next task ID")
        case "deletedAt": return language.text("移至回收站时间", "Moved to Trash")
        case "createdAt": return language.text("创建时间", "Created")
        case "taskTitle": return language.text("任务标题", "Task title")
        case "taskID": return language.text("任务 ID", "Task ID")
        case "startedAt": return language.text("开始时间", "Started")
        case "endedAt": return language.text("结束时间", "Ended")
        case "durationSeconds": return language.text("专注秒数", "Focus (seconds)")
        case "note": return language.text("专注备注", "Session note")
        default: return field
        }
    }

    private func display(_ value: String, field: String) -> String {
        if value.isEmpty { return language.text("（空）", "(empty)") }
        if field == "priority", let priority = TaskPriority(rawValue: value) { return priority.title(in: language.current) }
        if ["scheduleLocked", "reminderEnabled", "recurrenceFromCompletion"].contains(field) {
            if value == "true" { return language.text("是", "Yes") }
            if value == "false" { return language.text("否", "No") }
        }
        return value
    }

    private func conflict(_ item: TaskDeckFileMerge.Conflict) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Divider()
            let trash = language.text("回收站 · ", "Trash · ")
            Text(item.isTask ? language.text("任务", "Task") : language.text("专注记录", "Focus record")).font(.headline)
            Text(language.text("本机 · ", "This device · ") + (item.localDeleted ? trash : "") + item.localTitle)
            Text(language.text("文件 · ", "File · ") + (item.fileDeleted ? trash : "") + item.fileTitle)
            if item.parts.count > 1 {
                HStack {
                    Button(language.text("本条全用本机", "Use this device for all fields")) {
                        for part in item.parts { choices[item.choiceID(part)] = .local }
                    }
                    Button(language.text("本条全用文件", "Use file for all fields")) {
                        for part in item.parts { choices[item.choiceID(part)] = .file }
                    }
                }
            } else if item.parts == [.record] {
                Text(language.text("涉及回收站、记录身份或专注历史时，请保留同一来源的完整记录。",
                                   "Trash, identity and focus conflicts require one whole record."))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
            }
            ForEach(item.parts, id: \.self) { part in
                conflictGroup(item, part)
            }
        }
    }

    private func conflictGroup(_ item: TaskDeckFileMerge.Conflict, _ part: TaskDeckFileMerge.Part) -> some View {
        let heading = mergeLabel(part.rawValue)
        let changes = item.differences.filter { part == .record || TaskDeckFileMerge.Part.group(for: $0.field) == part }
        return VStack(alignment: .leading, spacing: 6) {
            Text(heading).font(.subheadline.bold()).foregroundStyle(DeckTheme.cyan)
            if part == .plan {
                Text(language.text("时间块、提醒、完成状态和后继任务随同一份计划保留。",
                                   "Blocks, reminders, completion and successor links stay with the selected plan."))
                    .font(.caption).foregroundStyle(DeckTheme.muted)
            }
            ForEach(changes, id: \.field) { change in
                VStack(alignment: .leading, spacing: 2) {
                    if part == .record || part == .plan {
                        Text(mergeLabel(change.field)).font(.caption.bold())
                    }
                    Text(language.text("本机 · ", "This device · ") + display(change.local, field: change.field))
                    Text(language.text("文件 · ", "File · ") + display(change.file, field: change.field))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            Picker(language.text("保留", "Keep"), selection: $choices[item.choiceID(part)]) {
                Text(language.text("选择来源", "Choose source")).tag(TaskDeckFileMerge.Choice?.none)
                Text(language.text("本机", "This device")).tag(TaskDeckFileMerge.Choice?.some(.local))
                Text(language.text("文件", "File")).tag(TaskDeckFileMerge.Choice?.some(.file))
            }.pickerStyle(.segmented).accessibilityLabel(heading)
        }
        .padding(.vertical, 6)
    }

    private func commit() {
        do {
            let skippedSessions = Set(merge.newSessions.map(\.id)).subtracting(chosenSessions)
            let result = try merge.resolve(choices, excludingTasks: skippedTasks, excludingSessions: skippedSessions, keepBlocked: keepBlocked)
            try TaskDeckSharedFile.check(selection.url, expected: selection.bytes)
            try store.importArchive(result, focusStore: focus)
            let changed = result.before != result.after
            if changed { applied() }
            completed = true
            warning = false
            if updateFile && outbound {
                do {
                    try TaskDeckSharedFile.update(selection.url, expected: selection.bytes, data: merge.sharedData(result))
                    feedback = language.text("已合并并更新共享文件。", "Merged and updated the shared file.")
                } catch {
                    warning = true
                    feedback = language.text(
                        "本机数据已保存，共享文件未更新。请重新核对后再试。\n",
                        "Local data was saved. The shared file was not updated. Review it again before retrying.\n"
                    ) + message(error)
                }
            } else {
                feedback = changed
                    ? language.text("已合并。可从「数据库备份」恢复原工作区。", "Merged. Restore the previous workspace from Database backups.")
                    : language.text("本机内容无变化。", "No changes on this device.")
            }
        } catch {
            warning = true
            feedback = message(error)
        }
    }
}
