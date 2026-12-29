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

## Stage a trial for FrostBlast

The web ZIP contains only `taskdeck/app/index.html`. It is a component of the site. Uploading it as the entire home project would omit the homepage and product page.

To stage the new version locally, use the public folder containing both `index.html` and `taskdeck/index.html`.

```sh
node scripts/build_web.mjs --site-root "$PUBLIC_HOME"
```

The command writes just the app within that site. Keep the home card linked to `./taskdeck/app/`, the product page linked to `./app/` and the file in the host project's packaging list. Verify both entry points and the retained GitHub and product links before release. For a dedicated subdomain, the same standalone HTML can be served at its root. Moving between origins does not migrate stored data.

Website rollout uses the host project's own validation and release process. GitHub CI builds the web archive without deploying to the site.
