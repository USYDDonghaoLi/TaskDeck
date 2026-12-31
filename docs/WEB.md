# TaskDeck Web

TaskDeck Web 4.6.2 (Build 78) is a bilingual English and Simplified Chinese trial of the macOS planner. It runs from one HTML file. It contains its own CSS, SVG and JavaScript, with no external fonts, trackers, accounts or backend.

### 4.6.2 · Separate current deadlines from weekly promises

Weekly review and Markdown show the lead or delay against both deadlines, prioritizing open work at risk today. Unknown forecasts remain empty. Editing a deadline never rewrites a saved promise.

### 4.6.1 · Search more project orders

Compare deadline order with the best alternative tried or choose which project leads. Up to five projects can try up to 120 orders. The search budget falls for larger workspaces. The count describes the search, without guaranteeing an optimum.

### 4.6.0 · Review weekly commitments by project

Weekly review and Markdown compare project commitments, current bookings, saved focus and unscheduled work. Forecasts use existing bookings without refreshing external calendars. Missing records remain distinct from measured zero.

### 4.5.0 · Reuse projects and chain selected tasks

Use an existing project as a template with new IDs and deadline. Keep estimates and internal prerequisites without old bookings, reminders or focus history. Chain selected tasks in list order.

### 4.4.0 · Review project metadata and missing prerequisites on merge

Resolve names and delivery times once per project. Include missing prerequisites in the merge or confirm that dependent tasks should remain blocked. Cancel to leave the workspace unchanged.

### 4.3.0 · Compare competing projects against one calendar

Select open projects to compare two orders over shared capacity. Check individual and total shortfalls around locked time, other bookings and busy intervals. This comparison is read-only.

### 4.2.0 · Replan remaining work without rewriting history

Keep started blocks and recorded focus while replanning remaining work and affected successors. Stop project timers and review unaccounted past blocks first. Undo is limited to changes that have not started.

### 4.1.0 · Respect working windows in project forecasts

Project forecasts use the smart schedule’s weekday windows, exceptions, lunch and post-event buffer. Override the daily window for one forecast and choose continuous work or a minimum block length.

### 4.0.2 · Protect precise delivery times

Smart schedule compares task deadlines and project delivery times. Review the project, delivery time and projected delay before accepting late moves. Manual moves warn about late finishes too.

### 4.0.1 · Keep prerequisites in order during rescheduling

Smart schedule places prerequisites before urgent successors. Select an unscheduled prerequisite or book it first. Review project order warnings before manual moves.

### 4.0.0 · Preview project delivery before booking time

Open Projects and group one-time tasks with a precise deadline and prerequisites. Preview 14 days in one daily window, including weekends. Compare keeping other bookings with moving one eligible task when it helps. Check the latest start, work left at the deadline and projected finish. Review before applying, and undo within the open project view. The calculation uses separate trial hours and loaded calendar events, without updating external calendars. A missing prerequisite blocks suggestions. Project backups require version 4.

### 3.25.0 · Set working windows for each weekday

In Smart schedule, set windows such as 09:00-12:00, 14:00-18:00. Use quarter hours, a dash for off and a blank for inherited hours. Add preferred times by direction and up to 60 minutes after calendar events. Preferences can yield to available capacity.

### 3.24.0 · Separate routine work from interruptions

Include projected repeats when confirming your weekly plan. Generated occurrences matching the original series and day count once as routine work. The report and Markdown separate these minutes from interruptions. Old plans, opted-out weeks and completion-based repeats keep the previous treatment.

### 3.23.0 · Revise work left without rewriting history

Enter the minutes still needed when finishing focus, or choose Update work left from a Mac task menu or the Web editor. The new total adds whole minutes to recorded time rounded up. Original estimates, sessions and booked blocks stay intact. Use remaining-work scheduling to place the balance.

### 3.22.5 · Choose what a captured time means

Try “Draft available tomorrow at 3pm”. Preview the earliest start before saving, change it to a booking or clear just the time. Past days, past plan time and past deadline describe different filters. Ambiguous timed deadlines stay in the title.

### 3.22.4 · Review conflicts across planning tools

Review overlaps with bookings, loaded calendar events, repeating holds and extended running focus from the task editor and planner. Check the proposed time before confirming. A paused timer releases its extra hold. Quick capture still saves directly.

### 3.22.3 · Pause once before moving focus between devices

In Settings, choose Pause and hand off JSON to save one shared segment before transferring your workspace. Import replaces the destination after confirmation. Resume on one device only. If the download fails, export again while paused. Review overlapping or possibly duplicate history before merging.

### 3.22.2 · Restore focus from the saved point in time

Mac database backups now keep the matching block target. If the target is missing, check the fallback before resuming. Exporting an older browser recovery point preserves its snapshot time instead of counting the time since it was saved.

### 3.22.1 · Keep one-off timing changes out of the series

When editing a repeat, choose Only this occurrence to keep the usual reminder, earliest start and deadline on the next task. Choose This and future occurrences to reset those defaults. Existing exceptions without recorded defaults retain their stored timing. Check the next occurrence when updating an older series.

### 3.22.0 · Hand off the active focus block with its exact goal

Choose the handoff JSON export to carry a matching focus block and remaining seconds. The receiving device pauses by default. If the block no longer matches, the timer is restored without a block. Regular JSON omits block metadata.

Both clients read archive versions 1 through 10. Version 9 preserves series timing and version 10 preserves projects. Ordinary backups use version 5 by default, 6 when they need a one-off recurrence origin, and 7 when any task has an earliest start. An explicit handoff with a valid block uses version 8 and preserves all other task fields. Use the same release on both devices. Pause the source timer before transferring to avoid running two copies. Import the file as a backup, review the replacement and resume on the receiving device. A merge does not hand off a running timer. The file does not link the two workspaces.

### 3.21.0 · Respect earliest start times when planning

Set an earliest start and filter waiting tasks. Suggestions and automatic scheduling respect availability. Early manual plans and tight deadlines show a warning. Tasks leave Waiting when ready.

### 3.20.0 · Separate planned and unplanned focus in weekly reviews

Weekly reviews distinguish committed work, unplanned time and tasks without a timer record. Copy the selected week as Markdown on Mac or download it on Web.

### 3.19.0 · Change one occurrence without shifting future repeats

Change only this occurrence by default, or shift the series. Preview the next three dates. One-off edits preserve the usual reminder and deadline pattern.

### 3.18.0 · Repair future conflicts without moving past blocks

Repair future conflicts within a split task. Keep started and unaffected blocks in place and retain actual focus history. Locked and active tasks stay protected. If the repair cannot fit, the whole task stays put.

### 3.17.0 · Review focus extensions against upcoming plans

When extending a timer, check the next conflict and choose to stop at the gap boundary. Automatic planning avoids the running countdown until paused or finished.

### 3.16.4 · Keep distinct tasks with matching titles in batch previews

Batch entry keeps tasks with matching titles and different details selected. Exact matches with open tasks are skipped by default. Review the selection before adding.

### 3.16.3 · Check projected repeats across scheduling tools

Drag, batch rescheduling and budget changes flag projected repeats and suggest a free time on the same day. Pick the suggestion directly when moving an item.

### 3.16.2 · Keep original shared files separate from recovery points

The browser keeps the original file from the latest write-back separately from workspace recovery. Download or remove it in Settings. On Mac each original stays beside the shared file.

### 3.16.1 · Review active timers before restoring a snapshot

Imports pause a running timer at the snapshot by default. Review the interval before counting the gap. An unreliable timestamp requires a decision. Reopening the same workspace keeps a live timer running.

### 3.16.0 · Compare weekly commitments with current plans and actual focus

Capture this week’s commitments once in Weekly review. Compare the current and previous three weeks with the latest plan and recorded focus. See removed or reduced work and revisit tasks committed in multiple weeks. Missing weeks and untracked time are distinct from zero.

### 3.15.0 · Scope search and preview a pasted task list

Switch between local and global search and save the scope with a view. Paste up to 100 lines, review each match and skip probable duplicates. Reuse a checklist from a task. On Mac use Shift-Command-B. On the web paste into Quick add. Undo moves the last unchanged batch to Trash in this session.

### 3.14.0 · Combine independent edits during file review

Choose the source of the title, direction, notes, priority and checklist separately. Keep timing, estimates, completion and repeat settings together. Resolve deletion, identity differences and focus history as whole records. No timestamps are used to guess intent.

### 3.13.0 · Protect deadlines when rescheduling affected tasks

Preview affected tasks in Smart schedule and compare missed deadlines, unscheduled tasks and moves before applying. Deadline protection preserves started blocks and fixed repeat sources and temporarily accounts for remaining work and future repeats. Preview again after task, focus or calendar changes. Undo checks for changes too.

### 3.12.0 · Preview upcoming repeats and reserve their time

Dashed slots in Planner show projected repeats. Smart schedule reserves date-based repeats by default. Turn off Reserve future repeats to override. A completion-based estimate is informational only. Forecasts create no tasks, reminders or budget entries.

### 3.11.0 · Focus on individual time blocks and resume interrupted work

Select a time block in Planner to focus on that segment. Add five minutes from the timer or focus bar, checking loaded calendar conflicts first. End the segment separately from completing the task. Return to the same block to resume after switching.

### 3.10.2 · Check full time spans and busy calendars before moving tasks

Deadline checks use the last occupied second, including for a single block. An exact midnight finish belongs to the previous day. Batch and budget moves check loaded calendar availability. Without calendar data, only TaskDeck tasks are checked.

### 3.10.1 · Review individual additions and restore local goals

Review file-only items before merging. Select focus history explicitly after checking its duration. A partial selection updates only the local workspace and never replaces the source file. A browser recovery point keeps valid daily and weekly goals. Check the reset notice before importing a different workspace.

### 3.10.0 · File merge and focus bar controls

Use the pin on the focus bar to keep it expanded. When unpinned, it tucks into a small handle at the top after the pointer leaves for 1.2 seconds. Hover or click to reveal it. The handle hides the task title and the timer continues. Mac also supports Hidden in Focus settings. The web bar stays within the page.

Choose a TaskDeck JSON file in Settings. Review additions and choose a version of each conflict before merging. On Mac you can choose a shared folder. On Web, download a merged copy or confirm write-back in a compatible browser. A backup precedes changes. Finish timers on both devices first. Keep Trash entries until merging. Permanently deleted items may return from another copy.

### 3.9.0 · Weekly goals and review

Choose up to three weekly goals in Reports and carry unfinished ones forward. Review planned and tracked time by direction, focus by time of day, and four weeks of estimation error and late completions. Review open tasks without activity for 14 days. Weeks begin Monday. Trends compare completion with the current deadline or last planned day.

### 3.8.0 · Calendar availability and local iCalendar files

Smart scheduling avoids calendar conflicts. On Mac, allow access and choose calendars. On the web, import an .ics file up to 2 MB. Unsupported recurrence rules are reported. Export day or week blocks in iCalendar format, with titles hidden by default.

### 3.7.0 · Natural quick entry and custom repeats

Quick entry recognizes local phrases such as “tomorrow at 3pm team meeting 1h” and lets you use the original line. Save up to 20 local templates and recalculate relative dates on reuse. Repeat on selected weekdays or the last Monday–Friday day of each month. The next three dates assume on-time completion and ignore holidays.

### 3.6.0 · Daily priorities and batch edits

Pin today's priorities and start focus directly. Carry chosen items into tomorrow's priorities without changing their dates. The Mac menu bar and widget prioritize today's picks. Preview dates, direction and priority changes in batches. Active timers, split blocks and locks are protected. Carryover uses the last planned day. Budgets and widgets total each day’s parts. Deadline warnings use the last occupied second.

### 3.5.0 · Multi-day smart scheduling

Smart scheduling now supports a multi-day horizon, working hours, weekdays, lunch breaks, remaining time and bounded task splits. Lock fixed plans, preview moves and undo a batch. Timelines and budgets use individual blocks.

### 3.4.1 · Scheduling and backup fixes

Scheduling retries newly available slots. Morning review lists missed deadlines. Monthly plans return to their original day after a shorter month. Full backups carry the active focus goal. Browser imports preserve the local budget when absent from a file. Edit a sample to keep it and its focus history.

### 3.4.0 · Daily planning and review

Open Daily review next to the Today summary or through Commands. Morning plan shows carryover, deadlines, today's schedule and budget. Pick up to three open tasks without moving them. The picks retain completion progress for the day, reset at local midnight and stay on this device.

Evening review opens by default from 17:00 local time. Switch views anytime. Compare today's focus with current estimates, including tasks actually completed today. Untracked time differs from a recorded zero. Plan for tomorrow preselects unfinished scheduled tasks through today, except running or paused tasks. Review the proposed slots before confirming.

### 3.3.0 · Bilingual commands

Open Commands with ⌘K on Mac or Ctrl+K on the web. Search in Chinese or English, select with the arrow keys, press Enter to run or Escape to dismiss. An active or paused timer cannot be displaced by a command. Change the web language in the sidebar or Settings. Task titles, steps, notes and existing sample text retain their original language. Browser date controls may follow the system locale.

### 3.2.0 · Smart scheduling

Open Smart schedule from Planner or Daily budget. Select a date, work hours and tasks. Priority, deadline and original plan time determine the order. Plans start on a local quarter hour. Choose full or remaining time, and enable splitting to use multiple openings. Locked tasks and active or paused timers stay in place. Review deadlines, the projected daily budget and unplaced tasks before applying. Only plan times change. Undo the last batch in Smart schedule before reloading or quitting. A changed task or a new conflict at an old time blocks the entire undo.

### 3.1.1 · Safer imports and scheduling

Review the before and after counts before replacing data. Legacy lists replace tasks only and preserve focus history and budget. Finish any running or paused timer at the destination before importing or restoring. A full backup can still bring a timer from another device. Mac backs up locally. Web keeps one recovery point in Settings, serializes writes across supported tabs and rejects stale saves. If storage is full, replacement fails without overwriting the old workspace.

Starting a time suggestion uses the remaining time as the session goal without editing the estimate. Budget moves warn about conflicts and late plans before saving.

## Transfer between devices

1. Finish running and paused timers. Export both workspaces separately and keep those original copies.
2. In Settings choose **Merge a local copy** for a saved TaskDeck JSON. Use **Open a shared JSON file** if the browser supports writing files. On Mac you may select a shared folder.
3. Check the incoming counts and choose a side for every conflict. New overlapping focus sessions and competing open successors of one repeating task must be reviewed on the original devices first. Keep one open successor and move its duplicate to Trash before retrying.
4. Confirm merge. To update the other device, explicitly choose write-back or download the combined file and merge it there. If a file changes, reopen it and review again. A local merge can succeed even if file write-back fails.
5. To recover, use the previous workspace in browser Settings or the Mac database backup from before the merge. A later import or merge can replace the browser recovery point. Keep independent copies.

## Try it locally

From the repository root with Node.js 22.13+ and the system `zip` and `unzip` utilities installed, run

```sh
node scripts/build_web.mjs
```

Open `outputs/web/index.html` in a modern browser. For a stable storage origin, serve that folder over HTTPS. Local-file storage behavior varies by browser. Opening `web/index.html` directly skips bundling and version substitution.

The first visit includes sample tasks and sample activity. Select **Remove sample data** in the sidebar or **Sample data** on a phone. This also removes edits and time recorded against the examples. Tasks you add separately survive. JSON backups omit sample tasks and their history.

- With the page focused and the cursor outside an input, press `N` to add a task or `/` to search. Click a task title to edit it. The Inbox holds unscheduled work. The seven-day view starts today.
- **Today** shows completions, planned time and time left or over budget in one line. Expand it for the daily budget and actual focus. Use the pencil to edit the budget. If over budget, choose which open tasks to move to tomorrow at 9 AM. Completed work retains its estimate.
- Start a timer from a task row. The highlighted row mirrors the timer and shows a `+` for overtime. Choose a fixed goal, a task estimate or a stopwatch under **Settings → Timer settings**. You can check steps, pause, resume, or finish with a note and optionally switch tasks.
- Open **Reports** in the sidebar to review focus by task, completions and notes for a day, Monday-based week or month. Download Markdown or print to PDF through the browser.

### Planner

Open **Planner** above the task list. Pick **Day** or **Week**, use the arrows or enter a date. Weeks start on Monday. The timeline includes open tasks from all directions even when the list is filtered. Select a day heading to zoom in.

- Drag the starting block to preview a move in 15-minute steps. On touch screens use the handle where available. For short or crowded blocks, select the task in **On the plan**. You can enter a date and time without dragging. Choose an **Inbox** task to schedule it directly.
- Review the proposed start, finish and overlapping tasks. **Move anyway** accepts the listed overlaps. Adjacent tasks are allowed. If another tab has changed the workspace, reload and review the latest plan first. Cancel leaves the task unchanged.
- A split task can have several blocks. A block spanning midnight appears on both days. The budget counts each block on its start date. A move keeps the deadline, custom reminder, active timer and focus history. Plan-time reminders follow the new start.
- Dates and times are local. A clock change can shorten or extend a day. Invalid local times are rejected and repeated minutes use the first occurrence for new placements. Select Calendar to import local busy times for smart scheduling.

Mac uses the **Planner** toolbar button or `⇧⌘L`. The Mac preview appears beside the timeline. Web uses a separate confirmation form. Both use the existing backup format.

### Reminders

Select **Off**, **At plan time** or **Custom date & time**. An Inbox task can have a custom reminder. Moving the task into the Inbox turns off a plan-time reminder. A custom reminder stays fixed across manual rescheduling. A repeat or skip shifts it by the same number of local calendar days as the plan. A past date stays visible without ringing again.

Keep this page open. The browser lists simultaneous reminders together. Dismiss the banner to clear them. A reload of the same tab can recover undismissed alerts. A new tab skips past alerts. No browser or push permission is needed. macOS uses system notifications when authorized.

This release used version 5 backups. The optional `reminderAt` stores a UTC instant to the second. With `reminderEnabled` on and no custom time, a scheduled task uses its plan. Older clients may show a custom reminder at plan time, drop an Inbox reminder or omit the custom value on export. Keep an original backup when downgrading.

### Focus history

Open **History** in Activity or **Focus history** in Reports to see full records. On Mac, use **Activity report → Focus history**. Search by task, direction or note. Filters include records that touch the selected period. The history week starts on Monday. Mac weekly reports follow the system calendar. Report totals use only the portion of a record inside the report period.

- **Add record** attaches past work to a task outside Trash, including completed work. Select a task and enter the actual local start and end. The web editor suggests the most recent free 25-minute gap. Sample history is excluded from exports.
- **Edit** opens the original record. A note-only edit preserves the exact duration, including a measured zero. Turn on the time control to change a range. Changing timestamps recalculates elapsed seconds, including across midnight and daylight saving changes.
- New intervals may meet at an endpoint. They cannot overlap an existing positive-length interval, even for a different task. Finish a running or paused timer before correcting records from its time span.
- Confirm **Delete** to remove a record. The task stays intact. Undo is available for the latest manual change while that workspace remains open and the change is still safe. It is cleared on reload or import, on Mac backup restore and on external browser workspace changes.

### Deadlines, repeats and saved views

Set **Deadline** with or without a plan. This is a local calendar day, so it survives a change of time zone. Plan dates and times control the daily budget, the Overdue list and plan-time reminders. Moving a task to the Inbox removes its schedule and repeat rule and keeps its deadline. To find late tasks across lists, open **All tasks → Filters → Past deadline**.

Choose daily, weekly or monthly with an interval from 1 to 99, or weekdays. The default advances from the original plan to the first future occurrence. Repeating from completion uses the local completion day and preserves the planned time. Months without the target day use their last day. **Skip once** moves the existing task along the planned cadence, even for completion-based repeats. End an active or paused timer first. A successor or skip moves the deadline by the calendar-day change in the plan. Manual edits and budget deferrals leave the deadline alone.

**Filters** applies priority and date together. **Past plan time** includes open tasks scheduled earlier today. **Past deadline** compares whole days. Enter an optional name to save the list, direction, search, filters and web sort order. A search spans all non-deleted tasks. Reopening a view recomputes relative dates. Removing a view leaves tasks intact. On Mac use the bookmark in the search toolbar. Views belong to local preferences and stay out of backups.

JSON version 5 adds optional `deadlineDay`, `recurrenceInterval` and `recurrenceFromCompletion`. The defaults are no deadline, one unit and planned-day recurrence. Keep the new backup if you need to use an older client that may discard unknown fields on re-export.

### Quick entry

Try `Draft @tomorrow/14:30 30m #Design !1`. Separate details with spaces and check the preview before submitting. **Use as typed** keeps the entire line as the title. The Mac menu bar and Quick Capture panel share a draft. Clear **Parse details** there to keep the original wording.

| Detail | Examples | Behavior |
| --- | --- | --- |
| Schedule | `@today`, `@tomorrow/14:30`, `@2027-01-05`, `@inbox` | Uses local time, defaulting to 09:00. Inbox removes the date. The aliases `@今天`, `@明天` and `@收件箱` work too. |
| Estimate | `15m`, `2h`, `1h30m` | One minute through 60 hours. |
| Direction | `#Design`, `#Work-2` | Start with a letter. Use the full editor for names containing spaces. |
| Priority | `!1`, `!2`, `!3` | Urgent, important and normal respectively. |

Repeated fields, impossible dates, nonexistent local times and unrecognized tokens stay in the title. If the line consists entirely of tokens, it becomes a literal title. Without a schedule, Mac Quick Capture and Web Inbox create an unscheduled task. Web Tomorrow selects tomorrow. Other web quick entries default to today. Reminders are off unless the preview shows a recognized reminder.

The optional Mac shortcut `Control-Option-Command-N` works while the app is running. If the shortcut is taken, use the menu bar. Web shortcuts work only with the page focused.

### Time available

Clear the search field. In Today or a direction, open **Available time** (clock icon) and select 15, 30 or 60 minutes. Choose the same duration again to hide suggestions. **Filters** narrows the results by priority and date. TaskDeck considers open tasks scheduled today or earlier and the Inbox. It skips the active task, including a paused timer. It subtracts lifetime recorded seconds from the latest estimate, excludes nonpositive results and shows up to three tasks that fit. Remaining minutes round up for display. Ties after priority use the earliest scheduled time, then the longest remaining work. Unscheduled tasks follow dated ones at the same priority. Starting a recommendation keeps the existing schedule and daily budget.

### Estimate review

Choose a day, week or month in **Reports**. The period determines which completions appear. For each completed task the comparison uses all recorded sessions, including earlier days. The separate period total includes time on unfinished tasks. The percentage compares the difference in seconds with the original estimate and rounds to the nearest whole percent, with ties away from zero. The summary compares the sums for tracked completions only.

The optional `originalEstimatedMinutes` key extends version 5 JSON. When absent, both clients take the estimate in the file as the starting point. Older clients may drop this key if they re-export a backup. Keep the original file during a downgrade.

## Personal data and compatibility

Open **Settings** at the bottom of the sidebar. On phones, open the top-left menu first. In **Workspace settings**, select **Export JSON** or choose a file under **Import a TaskDeck JSON backup**. On Mac, use **Settings → Data and backups**.

Updating in the same browser profile and origin retains the existing workspace. Mac reuses its local database. Neither update requires a JSON import. Import replaces local tasks, history and timer after confirmation. Export a backup first. Pause the timer before moving to a different device to avoid recording the same work twice. There is no background sync. Each browser origin has its own data. A web backup also stores the browser's daily budget. The native client manages its budget in local preferences.

The trial uses browser storage. Private browsing, storage limits or clearing site data can affect persistence. Avoid shared profiles. The app displays reminders only while open, subject to browser timer throttling. macOS widgets, menu bar capture, global shortcuts, idle detection, desktop overlays, system notifications, automatic database backups and native PDF formatting remain native features. The web timer supports focus goals without automatic break cycles.

## Verify both clients

```sh
node scripts/build_web.mjs
node --test web-tests/*.test.mjs
zsh scripts/check_web_parity.sh
zsh scripts/check_logic.sh
zsh scripts/check_pdf_report.sh
zsh scripts/check_repository_privacy.sh
```

Run the TaskDeck scheme tests on macOS with full Xcode. For the optional desktop and mobile smoke test, install Playwright and Chromium in a development environment, or point `NODE_PATH` and `CHROME_PATH` to an existing installation. Run `node web-tests/browser.mjs`. The test uses a temporary browser profile and synthetic tasks.

The builder takes its version from native packaging and checks the Xcode targets and example release settings. The archive test compiles the actual Swift codec, exercises paused and running timers, and verifies Mac → web → Mac round trips including edits. It also compares quick entry and recommendations in Shanghai and Los Angeles, including both daylight saving transitions. Extend both clients and the corresponding fixtures whenever shared behavior changes.

The timeline parity suite compares local dates, wall-clock slots, clipping, columns and conflict identities between both clients in Shanghai, Los Angeles, Lord Howe, São Paulo and Apia. Keep the following manual checks on a local synthetic workspace.

1. At desktop width, drag a 09:00 start down by exactly two and a half hour rows. Check for 11:30, cancel, and verify the original start. Repeat across columns in Week.
2. Place a 25-minute Inbox task at 23:53. Verify the next day shows the continuation through 00:18. Verify the weekly list counts it once.
3. Keep a conflict preview open and change the other task in a second tab. Confirm the stale preview cannot overwrite the second edit. Reload and check both times.
4. At phone width, schedule without dragging, inspect the entire proposal, and check that only the timeline needs horizontal scrolling.

## Serve TaskDeck on its own subdomain

The web build creates `outputs/TaskDeck-Web.zip` with exactly one file, `index.html`, at the archive root. It matches `outputs/web/index.html`. Deploy this ZIP only to the dedicated static hosting project for [taskdeck.frostblast.cn](https://taskdeck.frostblast.cn/). If the host expects an unpacked directory, use a clean directory containing only that file.

Keep the FrostBlast homepage and product page in their own project. Both should link to [https://taskdeck.frostblast.cn/](https://taskdeck.frostblast.cn/). Keep a single hosted copy of the app so that both links open the same workspace.

Before switching from an older address, export a JSON backup there. Open the new address, back up any existing workspace, then import the old backup. Browser storage stays with the original origin, and importing replaces the destination workspace.

After an authorized release, verify the root URL and both entry links on desktop and mobile. Add a task and reload the page to check persistence. GitHub CI builds and checks the archive. Publishing the site and changing DNS are separate operations.

**Mac App Store or commercial launch only.** During planning, check whether EdgeOne Makers permits the intended commercial use of TaskDeck Web and review current limits and costs. Any paid upgrade requires the owner’s approval.
