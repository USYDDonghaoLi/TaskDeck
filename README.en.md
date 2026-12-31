# TaskDeck

English | [简体中文](README.md)

## Try TaskDeck in a browser

[Open TaskDeck Web](https://taskdeck.frostblast.cn/) · [Read the changelog](CHANGELOG.md)

TaskDeck ships a native macOS client and a companion web app. With Node.js 22.13+ and the system zip utility, run `node scripts/build_web.mjs` in the repository root and open `outputs/web/index.html`. Try the sample tasks, focus timer and reports. **Remove sample data** keeps the tasks you created.

Switch between English and Simplified Chinese in the sidebar or Settings. Press `N` to add a task or `/` to search. Open **Settings** at the bottom of the sidebar for **Workspace settings** and JSON transfers. On phones, open the top-left menu first. Keep the page open for reminders. Desktop widgets, system notifications and global shortcuts are Mac features.

## 4.6.2 updates · Separate current deadlines from weekly promises

Weekly review and Markdown show the lead or delay against both deadlines, prioritizing open work at risk today. Unknown forecasts remain empty. Editing a deadline never rewrites a saved promise.

## 4.6.1 updates · Search more project orders

Compare deadline order with the best alternative tried or choose which project leads. Up to five projects can try up to 120 orders. The search budget falls for larger workspaces. The count describes the search, without guaranteeing an optimum.

## 4.6.0 updates · Review weekly commitments by project

Weekly review and Markdown compare project commitments, current bookings, saved focus and unscheduled work. Forecasts use existing bookings without refreshing external calendars. Missing records remain distinct from measured zero.

## 4.5.0 updates · Reuse projects and chain selected tasks

Use an existing project as a template with new IDs and deadline. Keep estimates and internal prerequisites without old bookings, reminders or focus history. Chain selected tasks in list order.

## 4.4.0 updates · Review project metadata and missing prerequisites on merge

Resolve names and delivery times once per project. Include missing prerequisites in the merge or confirm that dependent tasks should remain blocked. Cancel to leave the workspace unchanged.

## 4.3.0 updates · Compare competing projects against one calendar

Select open projects to compare two orders over shared capacity. Check individual and total shortfalls around locked time, other bookings and busy intervals. This comparison is read-only.

## 4.2.0 updates · Replan remaining work without rewriting history

Keep started blocks and recorded focus while replanning remaining work and affected successors. Stop project timers and review unaccounted past blocks first. Undo is limited to changes that have not started.

## 4.1.0 updates · Respect working windows in project forecasts

Project forecasts use the smart schedule’s weekday windows, exceptions, lunch and post-event buffer. Override the daily window for one forecast and choose continuous work or a minimum block length.

## 4.0.2 updates · Protect precise delivery times

Smart schedule compares task deadlines and project delivery times. Review the project, delivery time and projected delay before accepting late moves. Manual moves warn about late finishes too.

## 4.0.1 updates · Keep prerequisites in order during rescheduling

Smart schedule places prerequisites before urgent successors. Select an unscheduled prerequisite or book it first. Review project order warnings before manual moves.

## 4.0.0 updates · Preview project delivery before booking time

Open Projects and group one-time tasks with a precise deadline and prerequisites. Preview 14 days in one daily window, including weekends. Compare keeping other bookings with moving one eligible task when it helps. Check the latest start, work left at the deadline and projected finish. Review before applying, and undo within the open project view. The calculation uses separate trial hours and loaded calendar events, without updating external calendars. A missing prerequisite blocks suggestions. Project backups require version 4.

## 3.25.0 updates · Set working windows for each weekday

In Smart schedule, set windows such as 09:00-12:00, 14:00-18:00. Use quarter hours, a dash for off and a blank for inherited hours. Add preferred times by direction and up to 60 minutes after calendar events. Preferences can yield to available capacity.

## 3.24.0 updates · Separate routine work from interruptions

Include projected repeats when confirming your weekly plan. Generated occurrences matching the original series and day count once as routine work. The report and Markdown separate these minutes from interruptions. Old plans, opted-out weeks and completion-based repeats keep the previous treatment.

## 3.23.0 updates · Revise work left without rewriting history

Enter the minutes still needed when finishing focus, or choose Update work left from a Mac task menu or the Web editor. The new total adds whole minutes to recorded time rounded up. Original estimates, sessions and booked blocks stay intact. Use remaining-work scheduling to place the balance.

## 3.22.5 updates · Choose what a captured time means

Try “Draft available tomorrow at 3pm”. Preview the earliest start before saving, change it to a booking or clear just the time. Past days, past plan time and past deadline describe different filters. Ambiguous timed deadlines stay in the title.

## 3.22.4 updates · Review conflicts across planning tools

Review overlaps with bookings, loaded calendar events, repeating holds and extended running focus from the task editor and planner. Check the proposed time before confirming. A paused timer releases its extra hold. Quick capture still saves directly.

## 3.22.3 updates · Pause once before moving focus between devices

In Settings, choose Pause and hand off JSON to save one shared segment before transferring your workspace. Import replaces the destination after confirmation. Resume on one device only. If the download fails, export again while paused. Review overlapping or possibly duplicate history before merging.

## 3.22.2 updates · Restore focus from the saved point in time

Mac database backups now keep the matching block target. If the target is missing, check the fallback before resuming. Exporting an older browser recovery point preserves its snapshot time instead of counting the time since it was saved.

## 3.22.1 updates · Keep one-off timing changes out of the series

When editing a repeat, choose Only this occurrence to keep the usual reminder, earliest start and deadline on the next task. Choose This and future occurrences to reset those defaults. Existing exceptions without recorded defaults retain their stored timing. Check the next occurrence when updating an older series.

## 3.22.0 updates · Hand off the active focus block with its exact goal

Choose the handoff JSON export to carry a matching focus block and remaining seconds. The receiving device pauses by default. If the block no longer matches, the timer is restored without a block. Regular JSON omits block metadata.

## 3.21.0 updates · Respect earliest start times when planning

Set an earliest start and filter waiting tasks. Suggestions and automatic scheduling respect availability. Early manual plans and tight deadlines show a warning. Tasks leave Waiting when ready.

## 3.20.0 updates · Separate planned and unplanned focus in weekly reviews

Weekly reviews distinguish committed work, unplanned time and tasks without a timer record. Copy the selected week as Markdown on Mac or download it on Web.

## 3.19.0 updates · Change one occurrence without shifting future repeats

Change only this occurrence by default, or shift the series. Preview the next three dates. One-off edits preserve the usual reminder and deadline pattern.

## 3.18.0 updates · Repair future conflicts without moving past blocks

Repair future conflicts within a split task. Keep started and unaffected blocks in place and retain actual focus history. Locked and active tasks stay protected. If the repair cannot fit, the whole task stays put.

## 3.17.0 updates · Review focus extensions against upcoming plans

When extending a timer, check the next conflict and choose to stop at the gap boundary. Automatic planning avoids the running countdown until paused or finished.

## 3.16.4 updates · Keep distinct tasks with matching titles in batch previews

Batch entry keeps tasks with matching titles and different details selected. Exact matches with open tasks are skipped by default. Review the selection before adding.

## 3.16.3 updates · Check projected repeats across scheduling tools

Drag, batch rescheduling and budget changes flag projected repeats and suggest a free time on the same day. Pick the suggestion directly when moving an item.

## 3.16.2 updates · Keep original shared files separate from recovery points

The browser keeps the original file from the latest write-back separately from workspace recovery. Download or remove it in Settings. On Mac each original stays beside the shared file.

## 3.16.1 updates · Review active timers before restoring a snapshot

Imports pause a running timer at the snapshot by default. Review the interval before counting the gap. An unreliable timestamp requires a decision. Reopening the same workspace keeps a live timer running.

## 3.16.0 updates · Compare weekly commitments with current plans and actual focus

Capture this week’s commitments once in Weekly review. Compare the current and previous three weeks with the latest plan and recorded focus. See removed or reduced work and revisit tasks committed in multiple weeks. Missing weeks and untracked time are distinct from zero.

## 3.15.0 updates · Scope search and preview a pasted task list

Switch between local and global search and save the scope with a view. Paste up to 100 lines, review each match and skip probable duplicates. Reuse a checklist from a task. On Mac use Shift-Command-B. On the web paste into Quick add. Undo moves the last unchanged batch to Trash in this session.

## 3.14.0 updates · Combine independent edits during file review

Choose the source of the title, direction, notes, priority and checklist separately. Keep timing, estimates, completion and repeat settings together. Resolve deletion, identity differences and focus history as whole records. No timestamps are used to guess intent.

## 3.13.0 updates · Protect deadlines when rescheduling affected tasks

Preview affected tasks in Smart schedule and compare missed deadlines, unscheduled tasks and moves before applying. Deadline protection preserves started blocks and fixed repeat sources and temporarily accounts for remaining work and future repeats. Preview again after task, focus or calendar changes. Undo checks for changes too.

## 3.12.0 updates · Preview upcoming repeats and reserve their time

Dashed slots in Planner show projected repeats. Smart schedule reserves date-based repeats by default. Turn off Reserve future repeats to override. A completion-based estimate is informational only. Forecasts create no tasks, reminders or budget entries.

## 3.11.0 updates · Focus on individual time blocks and resume interrupted work

Select a time block in Planner to focus on that segment. Add five minutes from the timer or focus bar, checking loaded calendar conflicts first. End the segment separately from completing the task. Return to the same block to resume after switching.

## 3.10.2 updates · Check full time spans and busy calendars before moving tasks

Deadline checks use the last occupied second, including for a single block. An exact midnight finish belongs to the previous day. Batch and budget moves check loaded calendar availability. Without calendar data, only TaskDeck tasks are checked.

## 3.10.1 updates · Review individual additions and restore local goals

Review file-only items before merging. Select focus history explicitly after checking its duration. A partial selection updates only the local workspace and never replaces the source file. A browser recovery point keeps valid daily and weekly goals. Check the reset notice before importing a different workspace.

## 3.10.0 updates

Use the pin on the focus bar to keep it expanded. When unpinned, it tucks into a small handle at the top after the pointer leaves for 1.2 seconds. Hover or click to reveal it. The handle hides the task title and the timer continues. Mac also supports Hidden in Focus settings. The web bar stays within the page.

Choose a TaskDeck JSON file in Settings. Review additions and choose a version of each conflict before merging. On Mac you can choose a shared folder. On Web, download a merged copy or confirm write-back in a compatible browser. A backup precedes changes. Finish timers on both devices first. Keep Trash entries until merging. Permanently deleted items may return from another copy.

## 3.9.0 updates

Choose up to three weekly goals in Reports and carry unfinished ones forward. Review planned and tracked time by direction, focus by time of day, and four weeks of estimation error and late completions. Review open tasks without activity for 14 days. Weeks begin Monday. Trends compare completion with the current deadline or last planned day.

## 3.8.0 updates

Smart scheduling avoids calendar conflicts. On Mac, allow access and choose calendars. On the web, import an .ics file up to 2 MB. Unsupported recurrence rules are reported. Export day or week blocks in iCalendar format, with titles hidden by default.

## 3.7.0 updates

Quick entry recognizes local phrases such as “tomorrow at 3pm team meeting 1h” and lets you use the original line. Save up to 20 local templates and recalculate relative dates on reuse. Repeat on selected weekdays or the last Monday–Friday day of each month. The next three dates assume on-time completion and ignore holidays.

## 3.6.0 updates

Pin today's priorities and start focus directly. Carry chosen items into tomorrow's priorities without changing their dates. The Mac menu bar and widget prioritize today's picks. Preview dates, direction and priority changes in batches. Active timers, split blocks and locks are protected. Carryover uses the last planned day. Budgets and widgets total each day’s parts. Deadline warnings use the last occupied second.

## 3.5.0 updates

Smart scheduling now supports a multi-day horizon, working hours, weekdays, lunch breaks, remaining time and bounded task splits. Lock fixed plans, preview moves and undo a batch. Timelines and budgets use individual blocks.

## 3.4.1 updates

Scheduling retries newly available slots. Morning review lists missed deadlines. Monthly plans return to their original day after a shorter month. Full backups carry the active focus goal. Browser imports preserve the local budget when absent from a file. Edit a sample to keep it and its focus history.

## 3.4.0 updates

Open Daily review next to the Today summary or through Commands. Morning plan shows carryover, deadlines, today's schedule and budget. Pick up to three open tasks without moving them. The picks retain completion progress for the day, reset at local midnight and stay on this device.

Evening review opens by default from 17:00 local time. Switch views anytime. Compare today's focus with current estimates, including tasks actually completed today. Untracked time differs from a recorded zero. Plan for tomorrow preselects unfinished scheduled tasks through today, except running or paused tasks. Review the proposed slots before confirming.

## 3.3.0 updates

Open Commands with ⌘K on Mac or Ctrl+K on the web. Search in Chinese or English, select with the arrow keys, press Enter to run or Escape to dismiss. An active or paused timer cannot be displaced by a command. Change the web language in the sidebar or Settings. Task titles, steps, notes and existing sample text retain their original language. Browser date controls may follow the system locale.

## 3.2.0 updates

Open Smart schedule from Planner or Daily budget. Select a date, work hours and tasks. Priority, deadline and original plan time determine the order. Plans start on a local quarter hour. Choose full or remaining time, and enable splitting to use multiple openings. Locked tasks and active or paused timers stay in place. Review deadlines, the projected daily budget and unplaced tasks before applying. Only plan times change. Undo the last batch in Smart schedule before reloading or quitting. A changed task or a new conflict at an old time blocks the entire undo.

## 3.1.1 updates

Review the before and after counts before replacing data. Legacy lists replace tasks only and preserve focus history and budget. Finish any running or paused timer at the destination before importing or restoring. A full backup can still bring a timer from another device. Mac backs up locally. Web keeps one recovery point in Settings, serializes writes across supported tabs and rejects stale saves. If storage is full, replacement fails without overwriting the old workspace.

Starting a time suggestion uses the remaining time as the session goal without editing the estimate. Budget moves warn about conflicts and late plans before saving.

## The 3.1.0 workspace

Both clients use a dark workspace with fine separators and monospaced timers. **Today** shows the completion count, planned time and remaining budget in one line. Click the summary for details. Start focus with the play button. The active row stays highlighted and shows a `+` when a countdown runs over.

Upgrading reuses the local Mac database and the web workspace in the same browser at the same site. No reimport is needed. Data does not sync automatically. Back up both workspaces before moving data. Finish timers before merging. Use Replace only to overwrite the destination.

See [web features, cross-platform checks and site integration](docs/WEB.md).

## Plan a day or week

Open **Planner** or press `⇧⌘L` on Mac. **Day** and **Week** show open tasks across all directions. Weeks start on Monday. Select an Inbox task to give it a start time.

Drag a block on its starting day to snap to 15 minutes. Select a task to enter a precise time. Review the proposed interval and choose **Move anyway** to accept an overlap. Cancel to leave the original plan intact.

Each block counts toward its own starting day, including when it spans midnight. Moving a block preserves its deadline, custom reminder and active timer. Smart scheduling can use calendars selected on Mac or busy times imported on Web.

## Set a reminder independently

Leave reminders off, use the plan time or choose a custom date and time, including in the Inbox. Manual rescheduling keeps a custom reminder in place. A planned reminder follows the schedule. New or skipped occurrences advance custom reminders and deadlines with the plan.

Mac uses authorized system notifications. Keep the web page open to see reminders, including simultaneous ones. Use version 2.10.0 or newer on both clients when transferring custom reminders.

## Correct your focus history

Open **Activity report → Focus history** on Mac or **Reports → Focus history** on the web. Filter by period or search a task, direction or note. Add missed time to an existing task, correct a range or edit a note. A note edit preserves the recorded seconds. Changing the timestamps recomputes the duration. Edits apply to the whole record even when reports split it across midnight.

Sessions may touch but cannot overlap. Manual time must be in the past and clear of an active or paused timer. Deletion requires confirmation. Undo the latest manual change in the current workspace before importing or restoring a backup.

## Plan around a deadline

The plan controls daily capacity and reminders set to the plan time. An independent deadline stays put when you reschedule a task or move it into the Inbox. Task rows flag late plans and past deadlines.

Repeat every 1–99 days, weeks or months, or on weekdays. Count from the planned day or from completion. **Skip once** advances the plan and deadline without recording a completion.

On Mac, choose **Priority** and **Date** beside search, then use the bookmark to save the list, direction, search and filters. On the web, open **Filters** to apply or save a view. Relative dates update each day. Views stay on the current device. Keep the latest JSON backup before downgrading.

## Capture a task and fill a gap

Type `Draft @tomorrow/14:30 30m #Design !1` in the Mac menu bar or below the web task list. Check the preview and press Return to schedule an urgent 30-minute Design task for 2:30 PM tomorrow. Turn off parsing to keep the whole line. On Mac, enable **Global Quick Capture** (`⌃⌥⌘N`) under **Settings → Task editing**.

Clear the search field and open **Time available** on Mac or **Available time** on the web in Today or a direction. Choose 15, 30 or 60 minutes to see up to three suggestions that fit your priority and date filters. Suggestions subtract recorded focus from the current estimate. Select the same duration to hide them. Starting focus keeps the scheduled date. See the [syntax and matching rules](docs/WEB.md#quick-entry).

## Review your estimates

Suppose you plan 60 minutes, revise that to 90 and record 85 minutes of focus. Your daily budget uses 90 minutes. The completion report compares all 85 recorded minutes with the original 60 and shows +25 minutes (+42%). Only completed tasks with recorded focus count toward the comparison. An explicit zero counts. Tasks with no sessions appear as untracked.

Older tasks use the estimate available at upgrade or import. Each new occurrence of a repeating task starts with its own estimate.

## Install on your Mac after forking

Local packaging requires an Apple Silicon Mac, Swift 6 and a macOS SDK. Xcode Command Line Tools are sufficient. The app supports macOS 13 or later. Desktop widgets require macOS 14 or later. Install the full Xcode app for the team-signed project build.

1. Open the [TaskDeck repository](https://github.com/USYDDonghaoLi/TaskDeck) and click **Fork** in the upper-right corner to copy it to your GitHub account.
2. In Terminal, clone your fork and build a local test bundle (replace `YOUR_GITHUB_USERNAME` with your GitHub username):

   ```bash
   git clone https://github.com/YOUR_GITHUB_USERNAME/TaskDeck.git
   cd TaskDeck
   zsh scripts/package_app.sh
   ```

3. When the build finishes, use Finder to move `outputs/TaskDeck.app` into Applications. If you already have TaskDeck installed, export a JSON backup from Settings, quit the app, and choose Replace. Avoid keeping multiple app copies with the same name. Replacing the app does not delete the task database in your user data folder.
4. On first launch, if macOS shows a security warning, confirm that you trust the code in your fork, then right-click the app and choose Open. If macOS asks for access to TaskDeck's shared data folder, allow it so the app can read tasks and focus history.

The script creates an **ad-hoc signed bundle for local testing only**. No paid developer account is needed. Launch the app, right-click the desktop, choose Edit Widgets and search for TaskDeck. Click a task title in a medium or large widget to open it in the app. Distribution requires appropriate signing and notarization. Forking does not grant redistribution or commercial-use rights. See Public Repository below.

TaskDeck is a local-first, hacker-inspired native macOS app for task execution and focus tracking. Built with SwiftUI, it brings long-term directions, precise next actions, time estimates, focus sessions, and review reports into one workspace.

## Public Repository

This repository is public to document TaskDeck's design, implementation, and ongoing evolution. It contains source code, tests, documentation, and privacy-safe demo material only. Personal task databases, focus history, JSON exports, automatic backups, signing certificates, and local release configuration are excluded from Git tracking.

- Use [GitHub Issues](https://github.com/USYDDonghaoLi/TaskDeck/issues) for ordinary bugs and feature ideas.
- Follow [SECURITY.md](SECURITY.md) to report vulnerabilities or possible privacy exposures privately. Do not open a public issue for sensitive reports.
- Public visibility makes the source viewable; it does not by itself grant permission to copy, modify, distribute, or use the code commercially. No open-source license has been selected yet.

## Features

### Daily planning

- Open Inbox with `⌘4` to review menu bar captures and other unscheduled tasks. Click the calendar-plus button to add a task to today’s plan.
- Today counts scheduled work only. Older open tasks appear in Overdue. Tomorrow and Next 7 Days show pending work, with the seven-day window starting today.
- Expand the Today summary and select **Budget**, or open **Settings → Task editing**. Adjust the eight-hour default in 15-minute steps. If over budget, use **Move to tomorrow** to reschedule a task for 09:00.
- Completed tasks keep their planned time for the day. Focused includes time spent today on all tasks, including the running timer. Reports use the actual completion date and show cumulative time per completed task.

See the [product research and roadmap](docs/PRODUCT_ROADMAP.md) in Chinese.

### Tasks, focus and reports

- Create tasks with a direction, a precise action, and an estimated duration
- Match existing directions from a searchable dropdown when creating or editing a task, or create a new direction inline
- Split work into individually checkable subtasks; recurring tasks receive a fresh incomplete copy
- Use the pencil on a task row to edit its name, estimate, priority, notes and schedule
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
- Open a task from its widget title. The Xcode build also supports direct completion through App Intents with team signing and a configured App Group
- Keep tasks and focus history in SQLite. The local test widget has read-only access to a small display file
- Create a backup before every change and retain the latest 30 recoverable databases
- Move tasks to Trash first, with immediate undo, later restoration, and explicit permanent deletion
- Browse automatic backups, check integrity, and safely restore task and focus data in Settings
- Search task names, directions, notes, and subtasks globally, then combine priority and date filters
- Add tasks from the macOS menu bar without opening the main window first
- Press `⌘N` to add, `⌘↩` to save, `⌘F` to search and `⌥⌘F` to clear search and filters. Use `⌘1/2/3/4` for Today, All Tasks, Completed and Inbox respectively
- See bilingual onboarding only on an empty first installation; users with existing tasks are never interrupted
- Navigate task, subtask, focus, report, filter, composer, sidebar, and desktop-board controls with descriptive VoiceOver labels
- Run the native XCTest target against isolated temporary databases for core safety and compatibility coverage
- Import or export a complete JSON archive under **Settings → Data and backups**
- Switch between Simplified Chinese and English in Settings, with the preference remembered locally
- Support Hardened Runtime, Universal binaries, Developer ID, Apple notarization, and a public DMG release pipeline
- Audit every release for bundled task data, JSON, certificates, email addresses, and local build paths

## Privacy and Data

TaskDeck does not upload task content. Since 1.5, tasks, focus history and the active timer live in one SQLite database inside the App Group. Team-signed widgets use this App Group. The local package writes `~/Library/Application Support/TaskDeck/Widget/Today.json` with the language, dates, counts and display fields of up to six open tasks for each of today and tomorrow. See [Privacy](PRIVACY.md).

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

The local packaging script checks the widget entry point. Gallery previews use sample tasks. Once added, the widget shows local tasks. The running app updates the display file when tasks or dates change. If the app stays closed past both days, the widget displays `Tasks unavailable`. Relaunch TaskDeck to refresh it. macOS controls refresh timing. To build a widget with direct completion, follow these steps.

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
3. Choose **Add task** (`⌘N`), enter the task name and press `⌘↩` to save. Use the play button to start focusing.
4. Choose **Finish focus** in the overlay to stop, complete the task or switch to the next one. You can add a note before finishing.
5. Press `⌘⌥K` for the searchable, direction-grouped switcher or `⌘⌥J` to return to a recent task.
6. Use the pencil on a task row to change its name, estimated duration or priority.
7. Open **Settings** (`⌘,`) at the bottom of the sidebar to change language. Under **Focus settings**, choose how the focus overlay appears. Hover mode leaves a small handle at the top edge that expands when the pointer enters.
8. Settings also contains Pomodoro and idle-detection options, Trash, backup restore, JSON import/export, and the data-folder shortcut.
9. Use **Activity report** to review daily, weekly or monthly results, copy Markdown or export a PDF.
10. Open **Desktop board** (`⇧⌘D`) for an always-on-top compact view.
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

The current version is TaskDeck 4.6.2 (Build 78).

TaskDeck is an actively evolving personal vibe-coding project. The public repository does not include tasks created by its author or users, and automated privacy checks run for every contribution.
