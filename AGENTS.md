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

A calm iOS life planner for a high-school student. One loop: track, plan, follow, review. One Inbox box (text or
screenshots) says what happened and what's due; a deterministic planner on the phone levels the work into a daily
budget and an ordered queue around school, sleep and free time (no clock times for work); hours become levels; it
learns routines and capacity and quiets scrolling. Claude interprets language and proposes changes; all scheduling
is code on the phone.

## Repo map

```
Packages/ProductiumCore/   All logic (pure Swift, builds and tests on Linux). Sources/ProductiumCore, Tests/ProductiumCoreTests
                           (Fixtures.swift: `Fx`, an America/Vancouver calendar, Monday 2026-11-16, school 8:30–15:00).
                           One file per job; docs/planner.md lists them by area.
App/                       The iOS app (SwiftUI, iOS 17+, XcodeGen). Views only render and call `AppModel`.
  Model/                   AppModel.swift (its stored properties), then one extension file per job: planning (`replan`),
                           plan_effects, lifecycle_refresh, box_actions (`submit`), task_actions, tracking_actions,
                           drafts_and_save (`commit`, `save`), sensor_refresh, insight_actions, …; persistence.swift
                           (`Persistence`), ExportService, TestHooks
  Services/                ClaudeClient, server_http (`ServerHTTP`: every request to the server), Health, Calendar,
                           Location, Motion, Notifications, alarm_scheduler, background_refresh, backup_coordinator
                           (`backupIfDue`; with BackupService, ServerBackup), running_activity, whiteboard_client
  Views/                   today_view + today_budget + today_cards, schedule_view, TasksView, goals_view, ReviewView +
                           review_page, settings_*.swift, …
  Intents/                 App Intents (Shortcuts, scrolling automations)
Widgets/                   The widget extension: the Now Live Activity and controls
Shared/                    Code in both targets: now_activity_attributes (`NowAttributes`), now_activity_intents
                           (`NowActionIntent`, …), LocalStore (`LocalStore.Key`), AppInfo
server/                    productium-server (Python, FastAPI): the group, sealed backups, Whiteboard. server/web is the
                           Whiteboard page (Excalidraw, esbuild); server/deploy has install.sh, site.caddy, the deploy hook
scripts/test/              The dev-build test runner: sim.sh (CI simulator), device.sh (USB/Wi-Fi phone), smoke.txt,
                           board.txt (the Board end to end: `-f local_server=true`)
scripts/inbox-eval/        Box evals against the real prompt (`run.sh`; `swift run -q InboxEval --v12-reference` offline)
scripts/desk/              productium-desk, the laptop agent (v2.1 §3): `productium_desk.py`, `install.sh`, its user service
.github/                   workflows/ios.yml (core tests, app compile, dev/main builds and releases), ui-test.yml,
                           deploy.yml; actions/app_setup (app identity, entitlements, xcodegen)
project.yml, source.json   XcodeGen spec (app + widget targets); the SideStore source
docs/                      Reference, read on demand (index below)
```

## Changing something: start here, verify with

Tests are named by class (`--filter <Class>`); `grep -rn "class <Class>" Packages/ProductiumCore/Tests` finds one.

| Changing | Start here | Verify with |
|---|---|---|
| Task Done / Clear / Reopen / Delete | `box_ops_tasks.swift` (`removeTask`), `TaskHistory.swift`; App `task_actions.swift` | `BoxOpsTests`, `TaskHistoryTests` |
| Inbox, approvals, Undo | `AppModel.submit` (`box_actions.swift`), `local_command.swift` (the no-model lane), `Box.swift`, `message_stream.swift` (streaming, `BoxRouting`), `BoxOps.swift` (`BoxApplier`) and `box_ops_*.swift` per noun, `BoxSideOps.swift` (docs/box_ai.md) | `BoxOpsTests`, `BoxTests`, `MessageStreamTests`; inbox evals for prompt changes |
| Reading model replies | `ai_response.swift`, `loose_json.swift`, `structured_repair.swift`, `model_text.swift` | `AIResponseTests` |
| Scheduling | `planner_level.swift` (leveling: a budget and a queue per day), `Planner.swift`, `planner_days.swift`, `planner_demands.swift` → `Plan.days`; `day_standing.swift`; `PlanEntries`; App `planning.swift`, `plan_effects.swift` (docs/planner.md) | `PlannerTests` (`LevelingTests`), `PlannerGoldenTests`, `PlannerEntryTests` |
| Tracked time | `TimeLog.past(state.logInput(in:), …)` (a `TimeLog.Input`), `Days.expand`, `gap_pieces.swift`, `close_day.swift`, `runaway.swift` (docs/log_rings.md) | `TimeLogTests`, `GapPiecesTests` |
| Levels, goals, Review | `levels.swift` (`Levels`, `Streaks`, `DayLedger`), `Goals.swift`, `review_page.swift`, `courses.swift`, `Accountability.swift`, `work_done.swift`; App `day_actions.swift`, `goals_view.swift`, `ReviewView.swift` | `LevelsTests`, `ReviewPageTests`, `DayRingsTests`, `WorkDoneTests` |
| Settings the Box and insight pass change | `knobs.swift` (`Registry`, `Knobs`), `behaviour_policy.swift`, `Dump.swift` | `KnobsTests` |
| Routines, wake, sleep | `routines.swift`, `wake_planner.swift`, `SleepPolicy.swift`, `SleepNights.swift` | `LearningTests`, `SleepNightTests`, `PlannerTests` |
| Categories | `Categories.swift` (`CategoryRetire` when one goes), `Taxonomy.swift`, `CategoryRules.swift` | `TaxonomyTests`, `CategoriesTests` |
| Notifications, alarms | `Nudges.swift`, `nudge_filter.swift`, `TrackPrompts.swift`, `PromptSettings.swift`, `Alarms.swift`; App `NotificationService`, `alarm_scheduler.swift` | `NudgeTests`, `NudgeFilterTests`, `AlarmTests` |
| Stored data, exports, backups | `AppState.swift`, `Migrations.swift`, `Export.swift`, `Backup.swift`; App `persistence.swift`, `ExportService`, `backup_coordinator.swift` (docs/data_model.md, docs/backup.md) | `MigrationTests`, `ExportTests` |
| Group | `Leaderboard.swift`, `group_activity.swift`, `group_progress.swift` (progress, nudges, picks); `server/productium_server/board.py` | `LeaderboardTests`; server tests |
| Whiteboard, braindump notes | `server/productium_server/whiteboard.py` (`collect`), `server/web/src/main.jsx`, `notes.js`; core `board_notes.swift`; App `whiteboard_actions.swift`, `whiteboard_view.swift` | server tests (`test_whiteboard.py`), `npm test` in server/web, `BoardNotesTests` |
| The laptop agent | `scripts/desk/productium_desk.py`, `install.sh` (docs/sensing.md) | `server/.venv/bin/python -m pytest scripts/desk` |
| Server, deploy | `server/productium_server/app.py`, `defaults.py` (port, limits), `server/deploy/install.sh`, `site.caddy` (docs/server.md) | server tests |
| CI, release | `.github/workflows/ios.yml`, `.github/actions/app_setup`, `scripts/adhoc_sign.sh` (docs/ci_release.md) | a push to `dev` |
| iOS permissions, UI, intents | `App/Services`, `App/Views`, `App/Intents` (docs/ui.md) | `productium-build`; `scripts/test` if needed |

App code that changes state ends with `commit(.save | .replan, log:, toast:)` (`drafts_and_save.swift`): the log
line, the toast, then a save or a replan (which saves). Don't pick `save()` / `replan()` by hand after a mutation.

## Commands (on pop-os)

```bash
# Core (Linux): build and run every test, or one class. Use the Swift version of ios.yml's core-tests container
# (its toolchain is unpacked under ~/.local/swift).
export PATH=$HOME/.local/swift/swift-6.2.1-RELEASE-ubuntu24.04/usr/bin:$PATH
cd Packages/ProductiumCore && swift build --build-tests && swift test --skip-build [--filter BoxOpsTests]
# A real export: READ_EXPORT=/path/save.json swift test --skip-build --filter MigrationTests (docs/backup.md)

# Server (Python version: server/.python-version, the Pi's)
cd server && .venv/bin/python -m pytest tests        # first time: uv venv && uv pip install -r requirements.txt pytest

# Box evals (offline reference answers; run.sh asks the model, against preview unless CS_URL says otherwise)
cd scripts/inbox-eval && swift run -q InboxEval --v12-reference

# App and widgets: compile the working tree for iPhone, uncommitted changes included (about 10-20 s after an edit)
productium-build            # debug; `release` builds as CI does, `test` runs CI's core-tests job, `ci` is test + release
```

`productium-build` (`~/.local/bin`, not in the repo) uses CI's Xcode and Swift versions through xtool. Run it after
every App, Shared, Widgets or project.yml edit instead of pushing to find compile errors; `ci` before a push you were
asked for.
- Builds run in a copy: don't run `xtool` or `xcodegen` in the repo. IPAs land in `~/.local/opt/productium-build/`.
- Read its warnings. "used CI's App Intents index" means it can't index a new intent feature yet: Shortcuts and buttons
  need a push to `dev`. "CI built with Xcode…" means its versions need updating to CI's.
- It doesn't publish, and there's no simulator: releases and `ui-test.yml` stay on CI. Install on the phone only when asked.

## Rules that bite

- **Stored data must migrate.** Any change to what's stored (AppState fields, Codable types, backups) bumps
  `AppState.schema`, adds a named step to `Migrations.steps` and extends `MigrationTests` (the `state-1.6.json`
  fixture must lose nothing but `Migrations.retired`). Never fall back to a fresh state for a readable schema; a newer
  schema is refused. Codable enum cases that old saves may hold stay, with a one-line comment.
- **Logic goes in core with a test**, in the test file named for its module (not a per-release file).
- Adding an enum case (`AIFeature`, `BlockKind`, …) means fixing every exhaustive `switch`, App included.
- Avoid mutating captured `var`s inside `Task {}` in the App (Swift concurrency errors on CI).
- Constants live in code; point to them, don't copy them: schema `AppState.schema`, setup `AppModel.setupVersion`,
  nudge cap `NudgePlanner.dailyCap`, tracking goal `TrackPrompts.goalMinutes`, server port and body limits
  `server/productium_server/defaults.py` (install.sh fills the Caddy site from it), Swift version ios.yml's container.

## Branches and releases

Work on `dev` (commit and push only when asked). A push to `dev` builds the `dev-build` pre-release (Productium Dev,
a separate app) and deploys the server to preview; merging to `main` releases the next patch and deploys production
(docs/ci_release.md). Merge only once the dev build is green and the change has been checked with `scripts/test`.

## Docs (docs/, read on demand)

| File | What |
|---|---|
| testing.md | The dev-build test runner and its commands, scenarios |
| data_model.md | `AppState`, migrations, day rules and alarms |
| planner.md | Core files by area; the planner, learning, beliefs, sleep |
| log_rings.md | The log (`TimeLog.past`), rings, the Now activity, notifications and prompts |
| box_ai.md | The Box, the insight pass, AI routing and cost |
| sensing.md | Scrolling, Screen Time, places, inferences |
| backup.md | Export, backups, restore; reading a user's server backup |
| server.md | productium-server, Whiteboard, Caddy, deploy |
| ci_release.md | CI, dev builds, releases, install |
| ui.md | Screens and what's on them; Whiteboard and Group in the app |
| evidence.md | The research behind design choices |
| history.md | What changed in each version (not current behaviour) |
| paid_account.md | What a paid developer account would change |

Plans (`plan_v*.md`) are working notes, not documentation.
