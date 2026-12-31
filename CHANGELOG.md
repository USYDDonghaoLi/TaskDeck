# Changelog / 更新日志

All notable TaskDeck changes are recorded here. Version numbers follow semantic versioning, while `CFBundleVersion` uses a monotonically increasing integer.

## 4.6.2 (Build 78) - Separate current deadlines from weekly promises

Weekly review and Markdown show the lead or delay against both deadlines, prioritizing open work at risk today. Unknown forecasts remain empty. Editing a deadline never rewrites a saved promise.

## 4.6.1 (Build 77) - Search more project orders

Compare deadline order with the best alternative tried or choose which project leads. Up to five projects can try up to 120 orders. The search budget falls for larger workspaces. The count describes the search, without guaranteeing an optimum.

## 4.6.0 (Build 76) - Review weekly commitments by project

Weekly review and Markdown compare project commitments, current bookings, saved focus and unscheduled work. Forecasts use existing bookings without refreshing external calendars. Missing records remain distinct from measured zero.

## 4.5.0 (Build 75) - Reuse projects and chain selected tasks

Use an existing project as a template with new IDs and deadline. Keep estimates and internal prerequisites without old bookings, reminders or focus history. Chain selected tasks in list order.

## 4.4.0 (Build 74) - Review project metadata and missing prerequisites on merge

Resolve names and delivery times once per project. Include missing prerequisites in the merge or confirm that dependent tasks should remain blocked. Cancel to leave the workspace unchanged.

## 4.3.0 (Build 73) - Compare competing projects against one calendar

Select open projects to compare two orders over shared capacity. Check individual and total shortfalls around locked time, other bookings and busy intervals. This comparison is read-only.

## 4.2.0 (Build 72) - Replan remaining work without rewriting history

Keep started blocks and recorded focus while replanning remaining work and affected successors. Stop project timers and review unaccounted past blocks first. Undo is limited to changes that have not started.

## 4.1.0 (Build 71) - Respect working windows in project forecasts

Project forecasts use the smart schedule’s weekday windows, exceptions, lunch and post-event buffer. Override the daily window for one forecast and choose continuous work or a minimum block length.

## 4.0.2 (Build 70) - Protect precise delivery times

Smart schedule compares task deadlines and project delivery times. Review the project, delivery time and projected delay before accepting late moves. Manual moves warn about late finishes too.

## 4.0.1 (Build 69) - Keep prerequisites in order during rescheduling

Smart schedule places prerequisites before urgent successors. Select an unscheduled prerequisite or book it first. Review project order warnings before manual moves.

## 4.0.0 (Build 68) - Preview project delivery before booking time

Open Projects and group one-time tasks with a precise deadline and prerequisites. Preview 14 days in one daily window, including weekends. Compare keeping other bookings with moving one eligible task when it helps. Check the latest start, work left at the deadline and projected finish. Review before applying, and undo within the open project view. The calculation uses separate trial hours and loaded calendar events, without updating external calendars. A missing prerequisite blocks suggestions. Project backups require version 4.

## 3.25.0 (Build 67) - Set working windows for each weekday

In Smart schedule, set windows such as 09:00-12:00, 14:00-18:00. Use quarter hours, a dash for off and a blank for inherited hours. Add preferred times by direction and up to 60 minutes after calendar events. Preferences can yield to available capacity.

## 3.24.0 (Build 66) - Separate routine work from interruptions

Include projected repeats when confirming your weekly plan. Generated occurrences matching the original series and day count once as routine work. The report and Markdown separate these minutes from interruptions. Old plans, opted-out weeks and completion-based repeats keep the previous treatment.

## 3.23.0 (Build 65) - Revise work left without rewriting history

Enter the minutes still needed when finishing focus, or choose Update work left from a Mac task menu or the Web editor. The new total adds whole minutes to recorded time rounded up. Original estimates, sessions and booked blocks stay intact. Use remaining-work scheduling to place the balance.

## 3.22.5 (Build 64) - Choose what a captured time means

Try “Draft available tomorrow at 3pm”. Preview the earliest start before saving, change it to a booking or clear just the time. Past days, past plan time and past deadline describe different filters. Ambiguous timed deadlines stay in the title.

## 3.22.4 (Build 63) - Review conflicts across planning tools

Review overlaps with bookings, loaded calendar events, repeating holds and extended running focus from the task editor and planner. Check the proposed time before confirming. A paused timer releases its extra hold. Quick capture still saves directly.

## 3.22.3 (Build 62) - Pause once before moving focus between devices

In Settings, choose Pause and hand off JSON to save one shared segment before transferring your workspace. Import replaces the destination after confirmation. Resume on one device only. If the download fails, export again while paused. Review overlapping or possibly duplicate history before merging.

## 3.22.2 (Build 61) - Restore focus from the saved point in time

Mac database backups now keep the matching block target. If the target is missing, check the fallback before resuming. Exporting an older browser recovery point preserves its snapshot time instead of counting the time since it was saved.

## 3.22.1 (Build 60) - Keep one-off timing changes out of the series

When editing a repeat, choose Only this occurrence to keep the usual reminder, earliest start and deadline on the next task. Choose This and future occurrences to reset those defaults. Existing exceptions without recorded defaults retain their stored timing. Check the next occurrence when updating an older series.

## 3.22.0 (Build 59) - Hand off the active focus block with its exact goal

Choose the handoff JSON export to carry a matching focus block and remaining seconds. The receiving device pauses by default. If the block no longer matches, the timer is restored without a block. Regular JSON omits block metadata.

## 3.21.0 (Build 58) - Respect earliest start times when planning

Set an earliest start and filter waiting tasks. Suggestions and automatic scheduling respect availability. Early manual plans and tight deadlines show a warning. Tasks leave Waiting when ready.

## 3.20.0 (Build 57) - Separate planned and unplanned focus in weekly reviews

Weekly reviews distinguish committed work, unplanned time and tasks without a timer record. Copy the selected week as Markdown on Mac or download it on Web.

## 3.19.0 (Build 56) - Change one occurrence without shifting future repeats

Change only this occurrence by default, or shift the series. Preview the next three dates. One-off edits preserve the usual reminder and deadline pattern.

## 3.18.0 (Build 55) - Repair future conflicts without moving past blocks

Repair future conflicts within a split task. Keep started and unaffected blocks in place and retain actual focus history. Locked and active tasks stay protected. If the repair cannot fit, the whole task stays put.

## 3.17.0 (Build 54) - Review focus extensions against upcoming plans

When extending a timer, check the next conflict and choose to stop at the gap boundary. Automatic planning avoids the running countdown until paused or finished.

## 3.16.4 (Build 53) - Keep distinct tasks with matching titles in batch previews

Batch entry keeps tasks with matching titles and different details selected. Exact matches with open tasks are skipped by default. Review the selection before adding.

## 3.16.3 (Build 52) - Check projected repeats across scheduling tools

Drag, batch rescheduling and budget changes flag projected repeats and suggest a free time on the same day. Pick the suggestion directly when moving an item.

## 3.16.2 (Build 51) - Keep original shared files separate from recovery points

The browser keeps the original file from the latest write-back separately from workspace recovery. Download or remove it in Settings. On Mac each original stays beside the shared file.

## 3.16.1 (Build 50) - Review active timers before restoring a snapshot

Imports pause a running timer at the snapshot by default. Review the interval before counting the gap. An unreliable timestamp requires a decision. Reopening the same workspace keeps a live timer running.

## 3.16.0 (Build 49) - Compare weekly commitments with current plans and actual focus

Capture this week’s commitments once in Weekly review. Compare the current and previous three weeks with the latest plan and recorded focus. See removed or reduced work and revisit tasks committed in multiple weeks. Missing weeks and untracked time are distinct from zero.

## 3.15.0 (Build 48) - Scope search and preview a pasted task list

Switch between local and global search and save the scope with a view. Paste up to 100 lines, review each match and skip probable duplicates. Reuse a checklist from a task. On Mac use Shift-Command-B. On the web paste into Quick add. Undo moves the last unchanged batch to Trash in this session.

## 3.14.0 (Build 47) - Combine independent edits during file review

Choose the source of the title, direction, notes, priority and checklist separately. Keep timing, estimates, completion and repeat settings together. Resolve deletion, identity differences and focus history as whole records. No timestamps are used to guess intent.

## 3.13.0 (Build 46) - Protect deadlines when rescheduling affected tasks

Preview affected tasks in Smart schedule and compare missed deadlines, unscheduled tasks and moves before applying. Deadline protection preserves started blocks and fixed repeat sources and temporarily accounts for remaining work and future repeats. Preview again after task, focus or calendar changes. Undo checks for changes too.

## 3.12.0 (Build 45) - Preview upcoming repeats and reserve their time

Dashed slots in Planner show projected repeats. Smart schedule reserves date-based repeats by default. Turn off Reserve future repeats to override. A completion-based estimate is informational only. Forecasts create no tasks, reminders or budget entries.

## 3.11.0 (Build 44) - Focus on individual time blocks and resume interrupted work

Select a time block in Planner to focus on that segment. Add five minutes from the timer or focus bar, checking loaded calendar conflicts first. End the segment separately from completing the task. Return to the same block to resume after switching.

## 3.10.2 (Build 43) - Check full time spans and busy calendars before moving tasks

Deadline checks use the last occupied second, including for a single block. An exact midnight finish belongs to the previous day. Batch and budget moves check loaded calendar availability. Without calendar data, only TaskDeck tasks are checked.

## 3.10.1 (Build 42) - Review individual additions and restore local goals

Review file-only items before merging. Select focus history explicitly after checking its duration. A partial selection updates only the local workspace and never replaces the source file. A browser recovery point keeps valid daily and weekly goals. Check the reset notice before importing a different workspace.

## 3.10.0 (Build 41) - File merge and focus bar controls

Use the pin on the focus bar to keep it expanded. When unpinned, it tucks into a small handle at the top after the pointer leaves for 1.2 seconds. Hover or click to reveal it. The handle hides the task title and the timer continues. Mac also supports Hidden in Focus settings. The web bar stays within the page.

Choose a TaskDeck JSON file in Settings. Review additions and choose a version of each conflict before merging. On Mac you can choose a shared folder. On Web, download a merged copy or confirm write-back in a compatible browser. A backup precedes changes. Finish timers on both devices first. Keep Trash entries until merging. Permanently deleted items may return from another copy.

## 3.9.0 (Build 40) - Weekly goals and review

Choose up to three weekly goals in Reports and carry unfinished ones forward. Review planned and tracked time by direction, focus by time of day, and four weeks of estimation error and late completions. Review open tasks without activity for 14 days. Weeks begin Monday. Trends compare completion with the current deadline or last planned day.

## 3.8.0 (Build 39) - Calendar availability and local iCalendar files

Smart scheduling avoids calendar conflicts. On Mac, allow access and choose calendars. On the web, import an .ics file up to 2 MB. Unsupported recurrence rules are reported. Export day or week blocks in iCalendar format, with titles hidden by default.

## 3.7.0 (Build 38) - Natural quick entry and custom repeats

Quick entry recognizes local phrases such as “tomorrow at 3pm team meeting 1h” and lets you use the original line. Save up to 20 local templates and recalculate relative dates on reuse. Repeat on selected weekdays or the last Monday–Friday day of each month. The next three dates assume on-time completion and ignore holidays.

## 3.6.0 (Build 37) - Daily priorities and batch edits

Pin today's priorities and start focus directly. Carry chosen items into tomorrow's priorities without changing their dates. The Mac menu bar and widget prioritize today's picks. Preview dates, direction and priority changes in batches. Active timers, split blocks and locks are protected. Carryover uses the last planned day. Budgets and widgets total each day’s parts. Deadline warnings use the last occupied second.

## 3.5.0 (Build 36) - Multi-day smart scheduling

Smart scheduling now supports a multi-day horizon, working hours, weekdays, lunch breaks, remaining time and bounded task splits. Lock fixed plans, preview moves and undo a batch. Timelines and budgets use individual blocks.

## 3.4.1 (Build 35) - Scheduling and backup fixes

Scheduling retries newly available slots. Morning review lists missed deadlines. Monthly plans return to their original day after a shorter month. Full backups carry the active focus goal. Browser imports preserve the local budget when absent from a file. Edit a sample to keep it and its focus history.

## 3.4.0 (Build 34) - Daily planning and review

Open Daily review next to the Today summary or through Commands. Morning plan shows carryover, deadlines, today's schedule and budget. Pick up to three open tasks without moving them. The picks retain completion progress for the day, reset at local midnight and stay on this device.

Evening review opens by default from 17:00 local time. Switch views anytime. Compare today's focus with current estimates, including tasks actually completed today. Untracked time differs from a recorded zero. Plan for tomorrow preselects unfinished scheduled tasks through today, except running or paused tasks. Review the proposed slots before confirming.

## 3.3.0 (Build 33) - Bilingual commands

Open Commands with ⌘K on Mac or Ctrl+K on the web. Search in Chinese or English, select with the arrow keys, press Enter to run or Escape to dismiss. An active or paused timer cannot be displaced by a command. Change the web language in the sidebar or Settings. Task titles, steps, notes and existing sample text retain their original language. Browser date controls may follow the system locale.

## 3.2.0 (Build 32) - Smart scheduling

Open Smart schedule from Planner or Daily budget. Select a date, work hours and tasks. Priority, deadline and original plan time determine the order. Each task needs its full estimate in a free slot starting on a local quarter hour. Active and paused tasks stay in place. Review deadlines, the projected daily budget and unplaced tasks before applying. Only plan times change. Undo the last batch in Smart schedule before reloading or quitting. A changed task or a new conflict at an old time blocks the entire undo.

## 3.1.1 (Build 31) - Safer imports and scheduling

Review the before and after counts before replacing data. Legacy lists replace tasks only and preserve focus history and budget. End active or paused timers before importing such a list. Mac backs up locally. Web keeps one recovery point in Settings, serializes writes across supported tabs and rejects stale saves. If storage is full, replacement fails without overwriting the old workspace.

Starting a time suggestion uses the remaining time as the session goal without editing the estimate. Budget moves warn about conflicts and late plans before saving.

## 3.1.0 (Build 30) - Mac and Web workspace refresh

- Put tasks first with a single Add task button, fine row separators and a compact Today summary. Expand the summary to see the daily budget and actual focus time.
- Choose 15, 30 or 60 minutes from the time menu alongside filters. Follow the active task in its highlighted row with a live timer and an overtime indicator.
- Refresh the Mac planner, reports, settings and task editor with clearer type and more consistent Chinese and English labels. Open Settings at the bottom of the sidebar.
- Open Web Settings for JSON transfers, daily budget and timer options. Web uses English and page shortcuts. Widgets, global capture and system notifications remain Mac features.
- Reuse the existing Mac database, browser workspace and JSON backup format. No reimport is needed.

## 3.0.0 (Build 29) - Local macOS widget repair

- Link the locally packaged WidgetKit extension through the extension service entry point. Reject an incorrect entry after stripping the executable.
- Display today's progress and open tasks without a development team. The sandboxed local widget can read one private display file and open a task in TaskDeck. Direct completion remains in the team-signed Xcode build.
- Use sample data in the gallery. Distinguish an expired or unavailable display file from an empty day. Test the two-day window, daylight saving transitions, row limits and privacy with synthetic fixtures.
- Request a persistent dark background, adapt foreground contrast to system rendering, and enlarge task titles, estimates and progress across all three widget sizes.
- Keep the existing database and backup format. Rebuild the standalone web trial at the same build number. Desktop widgets remain macOS-only.

## 3.0.0 (Build 26) - Day and Week Planner

- Arrange open tasks across all directions in a local day or Monday-based week. See overnight work on both days and overlapping tasks side by side.
- Preview a drag in 15-minute steps, choose an exact start or schedule work from the Inbox. Review the full interval before accepting an overlap, including conflicts outside the visible dates.
- Reject stale moves. Preserve the active timer, estimates, repeat rule, deadline and custom reminder. Plan-time reminders follow the new start.
- Compare scheduling behavior across five time zones in Swift and JavaScript. No new database migration, backup format or calendar permission is required.

## 2.10.0 (Build 25) - Independent Reminders

- Choose a custom reminder even without a plan. Keep plan-time alerts for existing scheduled work.
- Preserve custom alerts when manually rescheduling. Move them with a new or skipped occurrence using calendar days.
- Refresh Mac notification requests after permission changes, imports and restores. Web lists simultaneous reminders and retains undismissed alerts across a tab reload.
- Back up SQLite before the version 6 migration. Added an optional reminder instant to version 5 JSON and bidirectional transfer tests.

## 2.9.0 (Build 24) - Focus History

- Search records by task, direction or note and filter by period. Open a whole record even if the report shows only part of it.
- Add missing time, correct a range, edit a note or confirm a deletion. Undo the last manual change in the same workspace.
- Protect active and paused timers, reject overlaps and future ranges, and retain exact recorded durations for note-only edits.
- Exercise both directions of a Mac and Web history transfer, including cross-midnight work, adjacent records and a measured zero.

## 2.8.0 (Build 23) - Deadlines and Saved Views

- Separate the day you plan to work from the final deadline, including in the Inbox. Cards warn about past deadlines and late plans.
- Set an interval or repeat from completion. Skip an occurrence without marking it complete. New occurrences move both dates by the same number of calendar days.
- Save reusable searches, lists, directions, priority and date filters locally. Added deadline filters and filtering for time slot suggestions.
- Back up the SQLite database before adding schedule fields. Version 5 JSON keeps its existing format with optional schedule fields. Preserve the newer backup before re-exporting with an older app.
- Reject stale Mac editor, reschedule and widget actions after a skip. Existing out-of-range plan dates can be corrected without blocking unrelated work.

## 2.7.0 (Build 22) - Quick Capture and Time Slots

- Preview schedules, estimates, directions and priorities in a single line. Keep the literal title with one toggle.
- Added an opt-in Mac shortcut for Quick Capture. The menu bar remains available if another application owns the shortcut.
- Find up to three tasks for 15, 30 or 60 minutes, taking recorded focus and current estimates into account.
- Added shared checks for date parsing, daylight saving transitions, priority order and exact remaining seconds. Existing backups remain compatible.

## 2.6.0 (Build 21) - Estimate Review

- Added original estimates to Mac and Web. Revisions still change daily planning. Each new recurrence starts with the latest estimate.
- Compared lifetime focus with the original plan in day, week and month reports, Markdown and PDF. Untracked tasks stay visible and are excluded from the comparison. A recorded zero still counts.
- Added a backed-up SQLite migration and an optional version 5 JSON field. Legacy data uses the estimate available at upgrade. Both clients validate imported durations before writing.

## 2.5.0 (Build 20) - Daily Planning

- Added a standalone browser trial with sample tasks, daily planning, recurring work, focus tracking, activity, reports, and local JSON transfer. The web build follows the native version and tests backup compatibility with the Swift codec.

- Added a separate Inbox for unscheduled tasks, a one-click Today action and an Inbox shortcut (`⌘4`). The previous three shortcuts stay unchanged.
- Added Overdue, Tomorrow and a seven-day agenda. New tasks follow the selected Inbox, Today or Tomorrow view. Search still spans all tasks.
- Shared the same daily plan and pending order across the main window, desktop board and Widget. Unscheduled tasks, earlier backlog and future dates no longer change today's completion percentage.
- Added a daily budget stored in local preferences, adjustable from the plan or Settings. The default is eight hours. Finished work keeps its estimate. Actual focus is shown separately.
- Added overload warnings and an explicit action to move a selected task to tomorrow. No task moves automatically.
- Added coverage for time zones, daylight saving, midnight, stale writes, capacity, unplanned work and active focus. The database and archive formats are unchanged.

## 2.4.1 (Build 19) - Reliability

- Kept drafts and existing reminders when a create or edit fails, including menu bar captures.
- Made Widget completion idempotent. Task completion, closing the matching timer and generating a recurring task now share one transaction. Paused work is not counted twice.
- Reconciled reminder requests after Widget completion and app launch. Late completions skip missed recurrence dates, and postponing to next Monday always advances the date.
- Fixed the 12-week PDF heatmap and distinguished period focus from the lifetime focus of completed tasks in the app, Markdown and PDF. Adjacent periods no longer double-count completions at midnight.

## 2.4.0 (Build 18) - Focus Steps & Direction Suggestions

- Added a subtask progress control to the top focus HUD for checking or restoring steps without interrupting the timer.
- Kept the parent task and active focus state unchanged when a subtask is updated from the HUD.
- Replaced the task composer's direction chips with a searchable dropdown that prioritizes prefix matches and supports creating a new direction.
- Added the same searchable direction picker to Menu Bar Quick Add, with bilingual hints and VoiceOver descriptions.
- Added isolated regression coverage proving that HUD subtask changes persist without completing the task or stopping focus.

## 2.3.1 (Build 17) - Configurable Focus HUD

- Added Always Show, Show on Hover, and Hidden modes for the top focus HUD in Settings.
- Added a compact top-edge handle that expands into the full focus controls when hovered, then retracts after the pointer leaves.
- Kept open switcher and finish-action popovers visible while the pointer moves between the HUD and a menu.
- Preserved Always Show as the default for existing users and kept all task and focus data untouched.

## 2.3.0 (Build 16) - Focus Experience

- Decoupled stopping the timer from completing a task, with stop-only, complete, and switch-next actions plus an optional focus outcome note.
- Added a searchable task switcher grouped by direction, showing estimates and priorities while remembering recent switches.
- Added `⌘⌥K` to open the focus switcher and `⌘⌥J` to return to the most recent task.
- Added optional Pomodoro rounds with custom focus and break lengths, notifications, and opt-in automatic breaks.
- Added idle detection that pauses on return and asks whether the idle interval should count toward focus reports.
- Migrated SQLite to schema v3 by adding an optional focus-note column, with an automatic pre-migration backup and backward-compatible JSON archives.
- Added regression coverage for idle-time inclusion/exclusion and persisted focus outcome notes.

## 2.2.0 (Build 15) - Focus Task Switcher

- Added a task-switching menu to the top focus HUD with every other pending task.
- Allowed switching directly while the current timer is running or paused.
- Saved the current task's elapsed segment transactionally before starting the selected task.
- Displayed each target task's title, direction, and priority with bilingual help and VoiceOver labels.
- Added regression coverage proving that both tasks retain their separate focus durations after reopening the database.

## 2.1.0 (Build 14) - Top Focus HUD

- Added an automatic top-center floating focus controller that stays visible across macOS Spaces and full-screen apps.
- Displayed the current task, direction, elapsed time, target duration, paused state, and progress without reopening TaskDeck.
- Added one-click pause/resume and a complete-task action that safely finishes the current focus segment before completing the task.
- Preserved recurring-task generation, reminders, focus history, and the existing SQLite schema.
- Added bilingual labels, tooltips, and VoiceOver descriptions for the new controls.

## 2.0.0 (Build 13) - Flexible Focus Workflow

- Saved every paused focus interval as an independent segment and allowed switching to another task after pausing.
- Allocated cross-midnight focus sessions proportionally to each daily, weekly, and monthly report interval.
- Kept switching, pausing, and finishing focus updates transactional while preserving existing session history.
- Synchronized edits to a focused task's title, direction, and estimated time with the active focus console.
- Replaced custom duration steppers and quick-add presets with numeric minute/hour entry capped at 60 hours.
- Added a prominent restore action for completed tasks while retaining task fields, subtasks, and focus history.
- Added regression coverage for focus switching, day-boundary allocation, active estimate edits, duration limits, and task restoration.

## 1.9.2 (Build 12) - Reliable Language Switching

- Replaced the system segmented language picker with an explicit high-contrast Chinese/English selector.
- Fixed unreadable and unreliable language controls when macOS uses a light system appearance with TaskDeck's dark interface.
- Applied the same control to first-run onboarding and added localized selection state for VoiceOver.
- Reloaded Widget timelines immediately after a language change.
- Added isolated persistence coverage for changing and reopening the selected language.

## 1.9.1 (Build 11) - Focus History Safety

- Replaced full-history focus writes with guarded, transactional updates for starting, pausing, resuming, finishing, and discarding a timer.
- Preserved every existing focus session when a new session finishes.
- Prevented stale app windows from ending or overwriting a newer active focus timer.
- Added cross-window refresh notifications for task and focus changes.
- Added an isolated regression test covering preserved history and stale-window rejection.

## 1.9.0 (Build 10) - Quality & Onboarding

- Added a first-run bilingual onboarding experience for empty installations; existing users with tasks are never interrupted.
- Added keyboard navigation for Today (`⌘1`), All Tasks (`⌘2`), and Completed (`⌘3`) alongside the existing creation, search, clear-filter, and desktop-board shortcuts.
- Added VoiceOver labels and state descriptions to task, subtask, focus, report, filter, composer, sidebar, and desktop-board controls.
- Added a native standalone XCTest target to the shared Xcode scheme with isolated temporary-database coverage for persistence, subtasks, compound filters, Trash, backup restoration, and legacy JSON.
- Confirmed that tests and onboarding require no database migration and never read or modify the user's TaskDeck database.

## 1.8.0 (Build 9) - Precision Workflow

- Added persistent, checkable subtasks backed by the existing relational SQLite subtask table.
- Added subtask creation and editing in the task composer, inline completion/deletion on task cards, and recurring-task subtask templates.
- Added global search across task names, directions, notes, and subtask titles.
- Added compound priority and date filters for overdue, today, upcoming, and unscheduled work.
- Added a Menu Bar Extra for creating a task without opening the main window.
- Added app commands for new task (`⌘N`), global search (`⌘F`), clear filters (`⌘⌥F`), and desktop board (`⌘⇧D`).
- Upgraded JSON archives to schema v4 while retaining backward-compatible imports.

## 1.7.0 (Build 8) - Safety & Recovery

- Added a task Trash with one-click undo, restore, permanent deletion, and empty-trash controls.
- Added a database-backup browser with integrity status, task/focus counts, and bilingual restore confirmation.
- Added guarded restore: only managed TaskDeck backups are accepted, corrupt files are rejected, and the current database is backed up again before replacement.
- Migrated SQLite schema v1 to v2 with a non-destructive `deleted_at` column; existing tasks remain active and unchanged.
- Excluded trashed tasks from lists, reports, streaks, heatmaps, deep links, and Widget interactions.
- Added regression coverage for soft deletion, undo, SQLite v1 migration, safe restore, corrupt backups, and path validation.

## 1.6.0 (Build 7) - Public Release Preparation

- Added configurable production bundle identifiers and App Group identifiers.
- Added read-only migration from the previous local App Group SQLite database.
- Enabled Hardened Runtime for the app and Widget targets.
- Enabled App Sandbox for the Widget extension while retaining the direct-distribution host app's migration access.
- Added Universal Release archive, Developer ID export, app and DMG notarization, stapling, Gatekeeper validation, and SHA-256 generation.
- Added release-readiness and privacy-audit scripts.
- Added a bilingual privacy policy and public-release guide.
- Confirmed that task databases, JSON exports, credentials, certificates, user home paths, and email strings are excluded from the app bundle.

## 1.5.0 (Build 6) - SQLite & Settings

- Added the Settings window, Chinese/English switching, visible task editing, SQLite storage, automatic backups, and JSON import/export.
- Migrated tasks and focus history without deleting legacy JSON files.

## 1.4.0 (Build 5) - WidgetKit

- Added small, medium, and large WidgetKit widgets with App Intents and deep links.

## 1.3.0 (Build 4) - Localization

- Added Simplified Chinese and English interface support.

## 1.2.0 (Build 3) - Focus & Reports

- Added focus sessions, completion streaks, heatmaps, and PDF reports.

## 1.1.0 (Build 2) - Task Workflow

- Added task editing, priorities, notes, recurrence, postponement, and safer backups.

## 1.0.0 (Build 1)

- Initial local-first TaskDeck release.
