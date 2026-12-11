Keep your changes as low impact as possible. You do not need to give me a summary of changes. Try to reference other parts of the codebase to ensure your changes are consistent with the existing code style and practices. Keep your responses concise and focused.

Read all context and instructions carefully before making changes. Code may be manually modified between messages. Do not suggest code that has been deleted or is no longer relevant.

Do not add comments unless they are absolutely necessary for clarity. Your code should describe what it does, not comments. If you do add comments, ensure they are clear, concise, and relevant to the code they accompany (with a goal of under 100 characters for all comments). Do not add huge blocks of comments.

If asked to change the requirements or behavior of a feature, make sure previous implementations that you suggested are also updated to reflect the new requirements. Always ask questions when needed.

File names should follow the following guidelines:
- All lowercase
- `_` as space separator for file names
- `-` as a space separator for dates in file names

(Older files are PascalCase; rename one only when splitting or moving it anyway.)

Do not touch README.md.

Only call visual inspection or tests when absolutely necessary.

Do not excessively build and push when not necessary to.

## What Productium is

A calm iOS life planner for a high-school student. One Inbox box (text or screenshots) says what's due; a
deterministic planner on the phone places study around school, sleep and free time; it learns routines and capacity
and quiets scrolling. Claude interprets language and proposes changes; all scheduling is code on the phone.

## Repo map

```
Packages/ProductiumCore/   All logic (pure Swift, builds and tests on Linux). Sources/ProductiumCore, Tests/ProductiumCoreTests
                           (Fixtures.swift: `Fx`, an America/Vancouver calendar, Monday 2026-11-16, school 8:30–15:00)
App/                       The iOS app (SwiftUI, iOS 17+, XcodeGen): Model/ (AppModel and its extensions, Persistence in
                           AppState.swift, ExportService, TestHooks), Services/ (Claude, Health, Calendar, Location, Motion,
                           Notifications, alarms and background refresh, backups), Intents/, Views/. Views only render and
                           call `AppModel`.
Widgets/                   The widget extension: the Now Live Activity and controls
Shared/                    Code in both targets: RunningActivity (the activity's attributes), LocalStore, AppInfo
server/                    productium-server (Python, FastAPI): leaderboard, sealed backups, Whiteboard; server/web is the
                           Whiteboard page (Excalidraw, esbuild); server/deploy has install.sh, Caddy sites, the deploy hook
scripts/test/              The dev-build test runner: sim.sh (CI simulator), device.sh (USB/Wi-Fi phone), smoke.txt
scripts/inbox-eval/        Box evals against the real prompt (`run.sh`; `swift run -q InboxEval --v12-reference` offline)
.github/workflows/         ios.yml (core tests, app compile, dev/main builds and releases), ui-test.yml, deploy.yml
project.yml, source.json   XcodeGen spec (app + widget targets); the SideStore source
docs/                      Reference, read on demand (index below)
```

## Changing something: start here, verify with

| Changing | Start here | Verify with |
|---|---|---|
| Task Done / Clear / Reopen / Delete | `BoxOps.swift` (shared transitions), `TaskHistory.swift`; `App/Model/task_actions.swift` | `BoxOpsTests`, `TaskHistoryTests` |
| Inbox, approvals, Undo | `AppModel.submit`, `Box.swift`, `BoxOps.swift`, `BoxSideOps.swift` (docs/box_ai.md) | `BoxOpsTests`; inbox evals for prompt changes |
| Scheduling | `Planner.swift` → `Plan`; `PlanEntries` projects it (docs/planner.md) | `PlannerTests`, `PlannerEntryTests` |
| Tracked time | `TimeLog.past` (pass `homeArrivals:`), `Days.expand` (docs/log_rings.md) | `TimeLogTests` |
| Rings, score, Review | `DayRings.swift`, `Accountability.swift`, `weekly_review.swift`, `ReviewView.swift` | `DayRingsTests`, `ReviewDataTests` |
| Categories | `Categories.swift` (`CategoryRetire` when one goes), `Taxonomy.swift`, `CategoryRules.swift` | `TaxonomyTests`, `categories_tests` |
| Notifications, alarms | `Nudges.swift`, `TrackPrompts.swift`, `PromptSettings.swift`, `Alarms.swift`; `NotificationService` | `NudgeTests`, `AlarmTests` |
| Stored data, exports, backups | `AppState.swift`, `Migrations.swift`, `Export.swift`; App `AppState.swift` (Persistence), `ExportService` (docs/data_model.md, docs/backup.md) | `MigrationTests`, `ExportTests` |
| Group, leaderboard | `Leaderboard.swift`, `group_activity.swift`; `server/productium_server/board.py` | `LeaderboardTests`; server tests |
| Whiteboard | `server/productium_server/whiteboard.py`, `server/web/src/main.jsx`; `App/Views/whiteboard_view.swift` | server tests (`test_whiteboard.py`) |
| Server, deploy | `server/productium_server/app.py`, `server/deploy/install.sh` (docs/server.md) | server tests |
| iOS permissions, UI, intents | `App/Services`, `App/Views`, `App/Intents` (docs/ui.md) | the `ios-compile` CI job; `scripts/test` if needed |

## Commands (on pop-os)

```bash
# Core (Linux): build and run every test, or one class
export PATH=$HOME/.local/swift/swift-6.2.1-RELEASE-ubuntu24.04/usr/bin:$PATH
cd Packages/ProductiumCore && swift build --build-tests && swift test --skip-build [--filter BoxOpsTests]
# A real export: READ_EXPORT=/path/save.json swift test --skip-build --filter MigrationTests (docs/backup.md)

# Server
cd server && .venv/bin/python -m pytest tests        # first time: uv venv && uv pip install -r requirements.txt pytest

# Box evals (offline reference answers; run.sh asks the model, against preview unless CS_URL says otherwise)
cd scripts/inbox-eval && swift run -q InboxEval --v12-reference
```

The App and widget targets only compile on CI (no Mac). Check App edits by reading them against the core API you
changed, then let `ios-compile` confirm.

## Rules that bite

- **Stored data must migrate.** Any change to what's stored (AppState fields, Codable types, backups) bumps
  `AppState.schema`, adds a named step to `Migrations.steps` and extends `MigrationTests` (the `state-1.6.json`
  fixture must lose nothing but `Migrations.retired`). Never fall back to a fresh state for a readable schema; a newer
  schema is refused. Codable enum cases that old saves may hold stay, with a one-line comment.
- **Logic goes in core with a test**, in the test file named for its module (not a per-release file).
- Adding an enum case (`AIFeature`, `BlockKind`, …) means fixing every exhaustive `switch`, App included.
- Avoid mutating captured `var`s inside `Task {}` in the App (Swift concurrency errors on CI).
- Constants live in code; point to them, don't copy them: schema `AppState.schema`, setup `AppModel.setupVersion`,
  nudge cap `NudgePlanner.dailyCap`, tracking goal `TrackPrompts.goalMinutes`, server limits in `server/` and Caddy.

## Branches and releases

Work on `dev` (commit and push only when asked). A push to `dev` builds the `dev-build` pre-release (Productium Dev,
a separate app) and deploys the server to preview; merging to `main` releases the next patch and deploys production
(docs/ci_release.md). Merge only once the dev build is green and the change has been checked with `scripts/test`.

## Docs (docs/, read on demand)

| File | What |
|---|---|
| testing.md | The dev-build test runner and its commands, scenarios |
| data_model.md | `AppState`, migrations, day rules and alarms |
| planner.md | The planner, learning, beliefs, sleep |
| log_rings.md | The log (`TimeLog.past`), rings, the Now activity, notifications and prompts |
| box_ai.md | The Box, the insight pass, AI routing and cost |
| sensing.md | Scrolling, Screen Time, places, inferences |
| backup.md | Export, backups, restore; reading a user's server backup |
| server.md | productium-server, Whiteboard, Caddy, deploy |
| ci_release.md | CI, dev builds, releases, install |
| ui.md | Screens and what's on them |
| evidence.md | The research behind design choices |
| history.md | What changed in each version (not current behaviour) |
| paid_account.md | What a paid developer account would change |

Plans (`plan_v*.md`) are working notes, not documentation.
