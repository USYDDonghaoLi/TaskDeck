# TaskDeck Web

The browser edition is a working trial of the macOS planner. It runs from one HTML file. It contains its own CSS, SVG and JavaScript, with no external fonts, trackers, accounts or backend.

## Try it locally

From the repository root with Node.js 22.13+ and the system `zip` and `unzip` utilities installed, run

```sh
node scripts/build_web.mjs
```

Open `outputs/web/index.html` in a modern browser. For a stable storage origin, serve that folder over HTTPS. Local-file storage behavior varies by browser. Opening `web/index.html` directly skips bundling and version substitution.

The first visit includes sample tasks and sample activity. Select **Remove sample data** in the sidebar or **Sample data** on a phone. This also removes edits and time recorded against the examples. Tasks you add separately survive. JSON backups omit sample tasks and their history.

- Press **N** to create a task, **/** to search or click a task title to edit it. The Inbox holds unscheduled work. The seven-day view starts today.
- Adjust the daily budget with the pencil on Today. Over budget, select which open tasks to move to tomorrow at 9 AM. Completed work retains its estimate.
- Start a timer on any open task. Use the timer settings to choose a fixed goal, a task estimate or a stopwatch. Goals allow overtime. You can check steps, pause, resume, or finish with a note and optionally switch tasks.
- Reports group actual focus by task and list completions and notes for a day, Monday-based week or month. Download Markdown or print to PDF through the browser.

### Estimate review

Choose a day, week or month in **Reports**. The period determines which completions appear. For each completed task the comparison uses all recorded sessions, including earlier days. The separate period total includes time on unfinished tasks. The percentage compares the difference in seconds with the original estimate and rounds to the nearest whole percent, with ties away from zero. The summary compares the sums for tracked completions only.

The optional `originalEstimatedMinutes` key extends version 5 JSON. When absent, both clients take the estimate in the file as the starting point. Older clients may drop this key if they re-export a backup. Keep the original file during a downgrade.

## Personal data and compatibility

**Import & export** transfers TaskDeck JSON backups between clients. Import replaces local tasks, history and timer after confirmation. Export a backup first. Pause the timer before moving to a different device to avoid recording the same work twice. There is no background sync. Each browser origin has its own data. A web backup also stores the browser's daily budget. The native client manages its budget in local preferences.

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

The builder takes its version from native packaging and checks the Xcode targets and example release settings. The archive test compiles the actual Swift codec, exercises paused and running timers, and verifies Mac → web → Mac round trips including edits. Extend both clients and the corresponding fixtures whenever shared behavior changes.

## Serve TaskDeck on its own subdomain

The web build creates `outputs/TaskDeck-Web.zip` with exactly one file, `index.html`, at the archive root. It matches `outputs/web/index.html`. Deploy this ZIP only to the dedicated static hosting project for [taskdeck.frostblast.cn](https://taskdeck.frostblast.cn/). If the host expects an unpacked directory, use a clean directory containing only that file.

Keep the FrostBlast homepage and product page in their own project. Both should link to [https://taskdeck.frostblast.cn/](https://taskdeck.frostblast.cn/). Keep a single hosted copy of the app so that both links open the same workspace.

Before switching from an older address, export a JSON backup there. Open the new address, back up any existing workspace, then import the old backup. Browser storage stays with the original origin, and importing replaces the destination workspace.

After an authorized release, verify the root URL and both entry links on desktop and mobile. Add a task and reload the page to check persistence. GitHub CI builds and checks the archive. Publishing the site and changing DNS are separate operations.

**Mac App Store or commercial launch only.** During planning, check whether EdgeOne Makers permits the intended commercial use of TaskDeck Web and review current limits and costs. Any paid upgrade requires the owner’s approval.
