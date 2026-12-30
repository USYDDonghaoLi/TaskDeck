# TaskDeck

English | [简体中文](README.md)

## Try TaskDeck in a browser

[Open TaskDeck Web](https://taskdeck.frostblast.cn/) · [Read the changelog](CHANGELOG.md)

TaskDeck ships a native macOS client and a companion web app. With Node.js 22.13+ and the system zip utility, run `node scripts/build_web.mjs` in the repository root and open `outputs/web/index.html`. Try the sample tasks, focus timer and reports. **Remove sample data** keeps the tasks you created.

Web data stays in the current browser. Transfer JSON backups manually through **Import & export**. Imports replace the workspace. Reminders require an open page.

See [web features, cross-platform checks and site integration](docs/WEB.md).

## Plan a day or week

Open **Planner** or press `⇧⌘L` on Mac. **Day** and **Week** show open tasks across all directions. Weeks start on Monday. Select an Inbox task to give it a start time.

Drag a block on its starting day to snap to 15 minutes. Select a task to enter a precise time. Review the proposed interval and choose **Move anyway** to accept an overlap. Cancel to leave the original plan intact.

Blocks use the current estimate and split at midnight. Daily budgets count the full estimate on the starting day. Moving a block preserves its deadline, custom reminder and active timer. Conflict checks cover tasks in TaskDeck, including meetings you enter manually. Neither client reads the system calendar.

## Set a reminder independently

Leave reminders off, use the plan time or choose a custom date and time, including in the Inbox. Manual rescheduling keeps a custom reminder in place. A planned reminder follows the schedule. New or skipped occurrences advance custom reminders and deadlines with the plan.

Mac uses authorized system notifications. Keep the web page open to see reminders, including simultaneous ones. Use version 2.10.0 or newer on both clients when transferring custom reminders.

## Correct your focus history

Open focus history in the report area. Filter by period or search a task, direction or note. Add missed time to an existing task, correct a range or edit a note. A note edit preserves the recorded seconds. Changing the timestamps recomputes the duration. Edits apply to the whole record even when reports split it across midnight.

Sessions may touch but cannot overlap. Manual time must be in the past and clear of an active or paused timer. Deletion requires confirmation. Undo the latest manual change in the current workspace before importing or restoring a backup.

## Plan around a deadline

The plan controls daily capacity and reminders set to the plan time. An independent deadline stays put when you reschedule a task or move it into the Inbox. Cards flag late plans and past deadlines.

Repeat every 1–99 days, weeks or months, or on weekdays. Count from the planned day or from completion. **Skip once** advances the plan and deadline without recording a completion.

Use the bookmark beside Mac search or **Filters** on the web to save your list, direction, search and filters. Relative dates update each day. Views stay on the current device. Keep the latest JSON backup before downgrading.

## Capture a task and fill a gap

Type `Draft @tomorrow/14:30 30m #Design !1` in the Mac menu bar or below the web task list. Check the preview and press Return to schedule an urgent 30-minute Design task for 2:30 PM tomorrow. Turn off parsing to keep the whole line. On Mac, you can enable the global shortcut `⌃⌥⌘N` in Settings.

Choose 15, 30 or 60 minutes in Today or a direction. Suggestions subtract recorded focus from the current estimate and rank urgent tasks first. Starting focus keeps the task's scheduled date. See the [syntax and matching rules](docs/WEB.md#quick-entry).

## Review your estimates

Suppose you plan 60 minutes, revise that to 90 and record 85 minutes of focus. Your daily budget uses 90 minutes. The completion report compares all 85 recorded minutes with the original 60 and shows +25 minutes (+42%). Only completed tasks with recorded focus count toward the comparison. An explicit zero counts. Tasks with no sessions appear as untracked.

Older tasks use the estimate available at upgrade or import. Each new occurrence of a repeating task starts with its own estimate.

## Install on your Mac after forking

You need an Apple Silicon Mac and the full Xcode app with Swift 6. The main app supports macOS 13+, while desktop widgets require macOS 14+. The current local packaging script builds for Apple Silicon only. Complete Xcode's license and component setup before your first build.

1. Open the [TaskDeck repository](https://github.com/USYDDonghaoLi/TaskDeck) and click **Fork** in the upper-right corner to copy it to your GitHub account.
2. In Terminal, clone your fork and build a local test bundle (replace `YOUR_GITHUB_USERNAME` with your GitHub username):

   ```bash
   git clone https://github.com/YOUR_GITHUB_USERNAME/TaskDeck.git
   cd TaskDeck
   zsh scripts/package_app.sh
   ```

3. When the build finishes, use Finder to move `outputs/TaskDeck.app` into Applications. If you already have TaskDeck installed, export a JSON backup from Settings, quit the app, and choose Replace. Avoid keeping multiple app copies with the same name. Replacing the app does not delete the task database in your user data folder.
4. On first launch, if macOS shows a security warning, confirm that you trust the code in your fork, then right-click the app and choose Open. If macOS asks for access to TaskDeck's shared data folder, allow it so the app can read tasks and focus history.

The script creates an **ad-hoc signed bundle for local testing only**; a paid Apple Developer membership is not needed for this step, but the desktop widget may not appear in the widget gallery. For a reliably available widget, configure the same Development Team for both targets as described under Build below. To distribute the app to others, use the proper signing and notarization workflow rather than sharing this test build. Forking does not itself grant redistribution or commercial-use rights; see Public Repository below.

TaskDeck is a local-first, hacker-inspired native macOS app for task execution and focus tracking. Built with SwiftUI, it brings long-term directions, precise next actions, time estimates, focus sessions, and review reports into one workspace.

## Public Repository

This repository is public to document TaskDeck's design, implementation, and ongoing evolution. It contains source code, tests, documentation, and privacy-safe demo material only. Personal task databases, focus history, JSON exports, automatic backups, signing certificates, and local release configuration are excluded from Git tracking.

- Use [GitHub Issues](https://github.com/USYDDonghaoLi/TaskDeck/issues) for ordinary bugs and feature ideas.
- Follow [SECURITY.md](SECURITY.md) to report vulnerabilities or possible privacy exposures privately. Do not open a public issue for sensitive reports.
- Public visibility makes the source viewable; it does not by itself grant permission to copy, modify, distribute, or use the code commercially. No open-source license has been selected yet.

## Features

### Daily planning

- Open Inbox with `⌘4` to review menu bar captures and other unscheduled tasks. Select Today on a task card to schedule it.
- Today counts scheduled work only. Older open tasks appear in Overdue. Tomorrow and Next 7 Days show pending work, with the seven-day window starting today.
- Use Budget on the plan card or Settings → Task Editing to adjust the local eight-hour default in 15-minute steps. When over budget, choose a task under Move to tomorrow to reschedule it for 09:00.
- Completed tasks keep their planned time for the day. Focused includes time spent today on all tasks, including the running timer. Reports use the actual completion date and show cumulative time per completed task.

See the [product research and roadmap](docs/PRODUCT_ROADMAP.md) in Chinese.

### Tasks, focus and reports

- Create tasks with a direction, a precise action, and an estimated duration
- Match existing directions from a searchable dropdown when creating or editing a task, or create a new direction inline
- Split work into individually checkable subtasks; recurring tasks receive a fresh incomplete copy
- Use the visible pencil on a task card to edit its name, estimate, priority, notes, and schedule
- Repeat tasks daily, on weekdays, weekly, or monthly
- Postpone a task by one hour, until tomorrow, or until next Monday
- Receive reminders through macOS notifications
- Start, pause, resume, and finish a focus session for a specific task
- End focus without completing, end and complete, or end and switch to the next task, with an optional outcome note
- Show the top focus HUD always, reveal it from a compact top-edge handle on hover, or hide it entirely
- Check or restore the active task's subtasks directly from the top focus HUD without interrupting the timer
- Optionally enable a Pomodoro timer with custom focus/break lengths, round alerts, and automatic breaks
- Ask whether returned idle time should count, keeping focus reports accurate
- Track the current completion streak and a 12-week activity heatmap
- Generate daily, weekly, and monthly completion and focus summaries
- Copy a Markdown report or export a polished one-page PDF report
- Use a compact always-on-top task board across macOS Spaces
- Add native WidgetKit desktop widgets: small for today's progress, medium for the top three tasks, and large for direction, task, and estimate
- Complete tasks directly in a widget with App Intents and deep-link to the matching task in the app
- Share tasks, focus history, and the Widget through one local SQLite database
- Create a backup before every change and retain the latest 30 recoverable databases
- Move tasks to Trash first, with immediate undo, later restoration, and explicit permanent deletion
- Browse automatic backups, check integrity, and safely restore task and focus data in Settings
- Search task names, directions, notes, and subtasks globally, then combine priority and date filters
- Add tasks from the macOS menu bar without opening the main window first
- Use `⌘N` for new task, `⌘F` for search, `⌘⌥F` to clear filters, `⌘1/2/3/4` to switch task flows, `⌘⇧D` for the desktop board, `⌘⌥K` for the focus switcher, and `⌘⌥J` for the recent task
- See bilingual onboarding only on an empty first installation; users with existing tasks are never interrupted
- Navigate task, subtask, focus, report, filter, composer, sidebar, and desktop-board controls with descriptive VoiceOver labels
- Run the native XCTest target against isolated temporary databases for core safety and compatibility coverage
- Import or export a complete JSON archive from the Settings window
- Switch between Simplified Chinese and English in Settings, with the preference remembered locally
- Support Hardened Runtime, Universal binaries, Developer ID, Apple notarization, and a public DMG release pipeline
- Audit every release for bundled task data, JSON, certificates, email addresses, and local build paths

## Privacy and Data

TaskDeck does not upload task content. Starting in 1.5, tasks, focus history, and the active timer live in a single SQLite database inside the App Group. The app and Widget use transactional access to that database:

```text
~/Library/Group Containers/group.local.taskdeck.shared/TaskDeck/
├── taskdeck.sqlite3
└── Backups/
    ├── Database/       # pre-change backups; latest 30 retained
    └── Legacy/         # an extra copy of pre-migration JSON

~/Library/Application Support/TaskDeck/
├── tasks.json            # preserved legacy file after migration
├── focus-sessions.json   # preserved legacy file after migration
└── focus-runtime.json    # preserved legacy file after migration
```

Upgrading does not delete existing tasks. On the first 1.5 launch, TaskDeck imports the 1.4 shared `tasks.json` first, then the focus JSON files. It never moves, overwrites, or deletes those originals. JSON import also backs up the current database before replacing data.

Version 1.6 also adds a read-only SQLite migration from the development App Group to a registered production App Group. Tasks, focus history, and an active timer are copied on first launch while the old database remains byte-for-byte untouched. Version 1.7 moves deleted tasks to Trash and adds integrity-checked database restoration. Its migration only adds an optional column and does not delete existing tasks. Version 1.8 activates the already-reserved relational subtask table, so no destructive migration is required. Version 1.9 does not change the database schema; XCTest always uses temporary directories, and onboarding neither reads nor changes tasks. Version 2.3 only adds an optional outcome-note column to focus history and creates a database backup before migrating. Pomodoro, idle-detection, and recent-task preferences stay on the Mac. See [PRIVACY.md](PRIVACY.md) for the complete privacy policy.

## Requirements

- macOS 13.0 or later for the main app
- macOS 14.0 or later for the native desktop widget
- Apple Silicon Mac (the current packaging script targets arm64)
- Swift 6 toolchain (source builds only)

## Build

```bash
zsh scripts/check_logic.sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project TaskDeck.xcodeproj -scheme TaskDeck \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO test
zsh scripts/package_app.sh
```

You can also select `Product → Test` (`⌘U`) in Xcode. The same XCTest suite writes only to system temporary directories and removes its fixtures afterward.

The app bundle is written to `outputs/TaskDeck.app`; the distributable archive is written to `outputs/TaskDeck-macOS.zip`.

`scripts/package_app.sh` creates an ad-hoc signed bundle for local testing. macOS requires an Apple Development or distribution signature before a Widget extension is reliably exposed in the system widget gallery. For a fully signed Widget build:

1. Install the full Xcode app and open `TaskDeck.xcodeproj`.
2. Select the same Development Team for the TaskDeck and TaskDeckWidget targets under Signing & Capabilities.
3. Keep and register the `group.local.taskdeck.shared` App Group, then run the TaskDeck scheme.

The project already contains the Widget target, embed phase, App Sandbox, App Group, and App Intents configuration. Use this Xcode project to Archive a future Mac App Store build.

### Public website distribution

```bash
cp scripts/release.env.example scripts/release.env
cp scripts/privacy_denylist.txt.example scripts/privacy_denylist.txt
zsh scripts/check_release_readiness.sh
zsh scripts/release_taskdeck.sh
```

The public pipeline produces an arm64 + x86_64 Universal app, exports with Developer ID, notarizes and staples both the app and DMG, runs Gatekeeper and privacy checks, and creates a SHA-256 checksum. Follow the detailed [public release guide](docs/PUBLIC_RELEASE.md).

## Getting Started

If a local test archive is in a synced folder, copy the ZIP to an unsynced local folder before extracting it. A file provider can attach Finder metadata that interferes with strict signature verification.

1. Unzip `TaskDeck-macOS.zip` and move `TaskDeck.app` into Applications.
2. On first launch, if macOS displays a security confirmation, right-click the app and choose Open.
3. Add a precise task and use its play button to start focusing.
4. Use End Focus in the HUD to stop only, complete the task, or switch next, and optionally record an outcome.
5. Press `⌘⌥K` for the searchable, direction-grouped switcher or `⌘⌥J` to return to a recent task.
6. Use the pencil on a task card to change its name, estimated duration, or priority.
7. Open Settings to change language and set the top focus HUD to Always Show, Show on Hover, or Hidden. Hover mode leaves a small handle at the top edge and expands the full controls when the pointer enters it.
8. Settings also contains Pomodoro and idle-detection options, Trash, backup restore, JSON import/export, and the data-folder shortcut.
9. Review daily, weekly, or monthly results and export a PDF from the report panel.
10. Open the desktop board for an always-on-top compact view.
11. Right-click the desktop, choose Edit Widgets, search for TaskDeck, and pick a small, medium, or large widget.

## Project Layout

```text
Sources/TaskDeck/   SwiftUI application source
WidgetExtension/    WidgetKit and App Intents extension source
Assets/             Application metadata
TaskDeck.xcodeproj/ Signable and archivable Xcode project
scripts/            Build and logic-check scripts
outputs/            User guides, release notes, and sample reports
```

## Version

Current version: TaskDeck 3.0.0 (Build 26).

TaskDeck is an actively evolving personal vibe-coding project. The public repository does not include tasks created by its author or users, and automated privacy checks run for every contribution.
