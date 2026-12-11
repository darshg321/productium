# Productium: architecture (read this first)

Productium is a calm iOS life planner for a high-school student. They tell it what is due (one Inbox box,
text or screenshots); a deterministic planner places study around school, sleep and free time; it learns the
student's routines and capacity; and it quiets scrolling. Claude interprets language and proposes behaviour
changes; **all scheduling is deterministic code on the phone**.

## Start here for a change

Read the migration rule below, then jump to the relevant area. The rest is reference, not required reading.

| Changing | Start here | Verify with |
|---|---|---|
| Task Done / Clear / Reopen | `BoxOps.swift` (shared transition), `TaskHistory.swift`; `App/Model/task_actions.swift` for UI | `BoxOpsTests`, `TaskHistoryTests` |
| Inbox, approvals, Undo | `AppModel.submit`, `Box.swift`, `BoxOps.swift`, `BoxSideOps.swift` (§4) | `BoxOpsTests`; Inbox evals for prompt/tool changes |
| Scheduling and tracked time | `Planner.swift` produces `Plan`; `PlanEntries` projects it; `Days.expand` and `TimeLog.past` read the editable timeline (§3.1, §3.4) | `PlannerTests`, `PlannerEntryTests`, `TimeLogTests` |
| Rings, score, Review | `DayRings.swift`, `Accountability.swift`, `ReviewView.swift` (§3.4) | `DayRingsTests`, `ReviewDataTests` |
| Stored data, exports, backups | Core `AppState.swift`, `Migrations.swift`, `Export.swift`; app `ExportService.swift` (§2, §8) | `MigrationTests`, `ExportTests` |
| iOS permissions, UI, notifications | `App/Services`, `App/Views`, `App/Intents`; app compilation runs on CI | `ios-compile`; targeted `scripts/test` scenario if needed |

## 0. Working on this repo (rules for people and AI agents)

- **Branches:** make every change on `dev` first and commit as you go (small commits, pushed to `dev` so CI compiles
  it and builds the `dev-build` pre-release; no release tag). Merge `dev` into `main` only once the `dev` build
  is green and the change has been checked with `scripts/test`. App code changes on `main` release the next patch (§10).
- **User data must migrate.** v1.6 (`AppState.schema = 8`) is the first version of the new line: older data is refused,
  not converted. Any change to stored data after it (AppState fields, Codable types, backups) bumps `schema`, adds a
  step to `Migrations.steps`, and extends `MigrationTests`, which decode the `state-1.6.json` fixture and check every
  field survives. Never fall back to a fresh state for a readable schema. Restores go through the same steps.
- **Docs:** only `README.md` (for people installing the app) and this file are in the repo. Plans (`*plan.md`) stay
  local and untracked.
- Core tests: `export PATH=$HOME/.local/swift/swift-6.2.1-RELEASE-ubuntu24.04/usr/bin:$PATH; cd Packages/ProductiumCore
  && swift build --build-tests && swift test --skip-build [--filter X]`. The App only compiles on CI (no Mac).
- Box evals without network: `cd scripts/inbox-eval && swift run -q H --v12-reference`.
- Productium server: `server/` (see §9a). Tests: `cd server && uv venv && uv pip install -r requirements.txt pytest &&
  .venv/bin/python -m pytest tests`. The `deploy` workflow runs the tests, then deploys on the Pi's self-hosted runner: a push to `dev` to
  preview.productium.darsh.app (`install.sh preview`: own user, data, service, port 8791), to `main` to productium.darsh.app.
  By hand: `rsync -a server/ pi:/tmp/productium-server-src/ && ssh pi sudo /tmp/productium-server-src/deploy/install.sh [preview]`.
- Dev app on the phone: Productium Dev (`com.darshg321.productium.dev.573BBB2JRN` once signed). Install / update over
  USB: download the `dev-build` IPA, sign with `flatpak run --filesystem=<dir> --command=plumesign
  dev.khcrysalis.PlumeImpactor sign --package <ipa> --apple-id --output <signed.ipa>` (the saved account and key are
  reused; don't use `--register-and-install`, it fails to find the phone), then `uvx pymobiledevice3 apps install
  <signed.ipa>`. Connect it to the server with `scripts/test/connect-server.sh` (app open).

### 0.1 Seeing the app: the test runner

Write a command script and run `scripts/test/sim.sh script.txt` (CI simulator, ~10 min) or
`scripts/test/device.sh [--wifi] script.txt` (the phone over USB, or the same Wi-Fi with `--wifi` after one USB install
from this computer; Productium Dev open), then read `shots/*.png`,
`dumps/*.txt` and `results.txt` under `test-runs/<time>/`. Add a scenario in `Scenarios.swift` (with a
`ScenarioTests` case) when a state can't be reached with commands.

Dev builds (`dev` branch → `dev-build` pre-release, "Productium Dev", bundle id `….productium.dev`, scheme
`productium-dev://`) install next to the real app with their own data. They read test scripts from
`Documents/test/commands.txt` (`App/Model/TestHooks.swift`), one command per line:

| Command | Does |
|---|---|
| `scenario <name>` | replace all data with a seeded state: `fresh`, `today`, `history`, `evening`, `alerts`, `leaderboard` (`Scenarios.swift`) |
| `reset` | empty state (onboarding) |
| `tab <today\|schedule\|tasks\|skills\|review\|group\|settings>` | switch tab (closes sheets) |
| `scroll <card>` | Review: `recap today stats week time screen goals work mood metrics pinned note`; Today: `grid gaps assumed ring upnext` |
| `review [recap]` | the Review tab; `recap` opens Your Week |
| `now <action>` | a Now Live Activity button: `stop`, `start:<title>`, `answer:<id>:<answer>`, `yes:<ref>`, `no:<ref>`, `task:<id>` |
| `backup` | write the daily backup now (needs a folder picked) |
| `open <url>` | any link, e.g. `productium-dev://gap` (pause sheet), an invite link |
| `say <text>` | the box (requires Claude; offline messages queue) |
| `start <title>` · `start-next` (what the pause sheet / Control Center do) · `stop` · `mood <1-5>` · `confirm-today` | the log |
| `approve` · `decline` · `answer <yes\|no\|skipped\|sick\|no-school>` · `dismiss` | cards and sheets |
| `refresh` · `replan` · `learn` · `leaderboard` | background work, on demand |
| `server` | the API key from `Documents/test/server-key.txt` (`connect-server.sh`) into the Keychain |
| `wait <s>` · `shot <name>` · `dump <name>` | timing, a screenshot (`shots/`), the state as text + JSON (`dumps/`) |

Results go to `results.txt` (`ok` / `ERR` per line, then `DONE`). Taps and typing aren't simulated: every action has
a command. Not reachable from inside the app: the Lock Screen / Live Activity, Control Center, notifications.

- **Setup after updates:** `AppModel.setupVersion` (standard defaults `setup.version`). When an update adds setup steps
  it's bumped, and onboarding runs once in `updating` mode with only the new pages (v1.7.4, version 4: what's new and
  the scrolling page with the per-kind automations). Test scenarios mark setup done.
- **Simulator (no phone, ~10 min):** `scripts/test/sim.sh [script.txt]` runs `.github/workflows/ui-test.yml` on a
  macOS runner and downloads everything to `test-runs/<time>/`. Default script: `smoke.txt` (every screen, every scenario).
- **iPhone over USB:** install the `dev-build` IPA with Impactor, open Productium Dev, then
  `scripts/test/device.sh [script.txt]` (pymobiledevice3 pushes the script and pulls the results).

## 1. Repo layout

```
Packages/ProductiumCore/   Pure Swift engine + tests. Builds and tests on Linux (swift test). ALL logic lives here.
  Sources/ProductiumCore/  see §3
  Tests/ProductiumCoreTests/  Fixtures.swift (Fx: Toronto-like calendar, Monday 2026-11-16, school 8:30-15:00, soccer)
App/                       SwiftUI app (iOS 17+, XcodeGen). Thin: views, services, intents, AppModel.
  Model/AppModel.swift     the one @Observable @MainActor model; owns AppState, calls core, persists, schedules
  Model/AppState.swift     Persistence (state.json), AboutMeStore, CallLogStore, RestorePreview
  Model/ExportService.swift builds/restores the format-5 export (permissions, notifications, files)
  Services/                ClaudeClient, HealthService, CalendarService, LocationService, MotionService,
                           NotificationService, SystemServices (AlarmScheduler, background refresh), UpdateChecker
  Intents/AppIntents.swift App Intents + `Friction` (Shortcuts-driven scroll sessions, standard defaults)
  Views/                   Today, Schedule(WeekView), Tasks, Skills, Review, Settings, Thinks, PastPrompts, Gap, Focus, Onboarding…
Shared/                    LocalStore (standard defaults, Application Support, friction keys)
project.yml                XcodeGen spec: one app target, free Apple ID, HealthKit the only capability
.github/workflows/ios.yml  CI (see §10)
scripts/                   install.sh (latest release or `--dev`, with Impactor), make-source.py
                           (SideStore source), inbox-eval (runs the real box prompt against the server)
server/                    productium-server (Python, FastAPI): leaderboard and sealed backups; Caddy site and
                           install script for the Pi in server/deploy (§9a)
source.json                static SideStore source; CI attaches a fresh one to each release
```

Rules of thumb: put logic in ProductiumCore with a test; views only render and call `AppModel`. The iOS target
cannot be compiled on Linux, so UI changes are verified only by the `ios-compile` CI job. Avoid mutating captured
`var`s inside `Task {}` (Swift concurrency errors); adding an enum case (e.g. `AIFeature`, `BlockKind`) means fixing
every exhaustive `switch` in `App/Views/Theme.swift` and core.

## 2. Data model (`AppState`, one Codable struct, persisted as `state.json` in Application Support)

`AppState.schema = 14` (v1.7.13; 8 is the v1.6 baseline). `AppState.init(from:)` decodes leniently, then
`Migrations.upgrade` runs one step per bump. State, restores and backups all go through it. Below 8 throws `BeforeBaseline`:
a restore says "This backup is from before 1.6", and a 1.5 state.json is moved to `state-pre-1.6.json` at launch
(onboarding says so). `MigrationTests` decode `Tests/…/Fixtures/state-1.6.json` (the `history` scenario; rewrite it
with `WRITE_FIXTURE=<path> swift test --filter MigrationTests/testWriteFixture` only at a schema bump) and check every
field survives. Main parts:

- **Time (Part 0 / B):** `entries: [Entry]` is everything timed: classes (repeating, `School › class`, spares and lunch
  `open`), calendar events (`source calendar`, id from the EventKit id), the planner's future blocks (`source plan`,
  renewed each replan, past ones kept), what you said live or afterwards (`source you`), Health sleep and workouts
  (`health`), and what the phone inferred (`sensor`: scroll sessions, walks, drives, estimated nights, phone use after
  bedtime). One-day edits of a series are `marks[day] = skipped` plus a detached one-off. `Days.expand` is the one
  view of time; `TimeLog.past` is the one "what happened" (resolved by `DayEntry.rank`: told > Health > scheduled >
  sensor > planned routine; Untracked fills the rest). `rules: [Rule]` change the planner for a while (`PlannerLimits`).
- **Tasks:** `items: [WorkItem]` (`state` open / done / dropped, `notBefore`, `maxMinutesPerDay`, `firstStep`,
  `category`), `taskHistory` (every ending: done / dropped / partly, kept after delete), `dayPlans` (what each day's
  first plan asked per task, for `Accountability`), `plan`, `planHistory`.
- **Categories (C):** `categories: CategoryTree` (stable ids, ≤3 levels, `group`, `yours`), `categoryRules` (learned
  title → category, your corrections win), `taxonomy: TaxonomyLog` (the tidy-up runs, revertible).
- **Places (E):** `trace: LocationTrace` (visits + coarse points, 180 days), `placeBook` (clustered places, names from
  you / entries / the map), entries' `placeId`. `places` / `visits` remain for the home geofence.
- **Sensing (N, A):** `inference: InferenceState` (learner, what was asked / applied, answers, alarm stops, the pending
  question), `health` (nights from `SleepNights`, merged field by field), `healthReads`, `motion`, `screen`,
  `screenAverages`, `scrollingApps`.
- **Doing (D, I):** `quickStarts` (the activity grid: templates, yours, the AI's; pins, aliases), `goals` (the tracking goal is built in), `prompts: PromptLog`, `outbox`, `approvals`.
- **Learning:** `learned`, `beliefs`, `policy`, `taper`, `changes: ChangeLog`, `patterns`.
- **Backup (v1.3 H):** `backup` (folder name, last write, last error); the folder's bookmark is in the Keychain.
- **Feedback:** `feedback` (notes typed in Settings → Backup & Restore; they travel in every export and backup).
  v1.7.4: All Feedback lists them by app version; tap to edit the text, swipe to delete.
- **AI / misc:** `conversation`, `archive`, `usage`, `draft`, `review`, `pinnedCharts`, `telemetry`, `prefs`,
  `integrations` (health, calendar, location, motion, alarms, notifications, reminders, photos), `rewards`.
- **Before you used it:** `AppState.trackingSince` (the first entry you told or the planner made, message, app open or
  task). Days before it keep Health and Screen Time (sleep and screenshots compare fine) but have no log: day scores,
  usuals, the week chart, the recap, goals' days met, the leaderboard and Where Your Time Went skip them
  (`AppModel.isTracked`, `trackedScore`).
- v1.7.6: `archive.conversations` is saved to `archive.json` (only when it changes) and left out of `state.json`, so
  the frequent saves stay small; `Persistence.load` puts it back (an older state.json with it inside still loads).
- Outside state: `about-me.md`, `ai-calls.json` (older AI diagnostics) and `ai-calls/` (one file per new request).
  Requests load only for the diagnostic UI or an export. Ring and Review memo keys keep revisions, not old copies of
  the log; memory warnings release transient UI caches. Also outside state: `UserDefaults` (scroll log, alarms, etc.),
  `drafts/` images and Keychain (API key, never exported).
- Gone in v1.2 (do not reintroduce): commitments, one-offs, events, exceptions, situations, markers, outcomes, the
  focus session, gap notes and `GapLog`, stored routines (read from the log by `Routine.fromLog`), `AlarmRule`,
  flashcards, reads.

## 3. ProductiumCore modules

| Area | Files | Role |
|---|---|---|
| Time | `Entry.swift`, `Days.swift`, `TimeLog.swift`, `Rules.swift`, `Timetable.swift`, `CalendarEntries.swift`, `EntryBuilder.swift`, `SleepNights.swift`, `CheckIns.swift` | entries, occurrences, the resolved log, sensor-built entries, nights from Health samples. |
| Planner | `Planner.swift`, `Routines.swift`, `SleepPolicy.swift`, `Palette.swift`, `Accountability.swift` | the plan from entries, rules, habits and at-risk tasks; day accounts and `DayScore`. |
| The box | `Box.swift`, `BoxOps.swift`, `BoxSideOps.swift`, `Outbox.swift`, `Approvals.swift`, `Conversation.swift`, `Query.swift`, `Reply.swift`, `AI.swift`, `Usage.swift`, `AboutMe.swift` | prompt, context, schema, applier (risk → Approve), the outbox, queries. |
| Categories | `Categories.swift`, `CategoryRules.swift`, `Taxonomy.swift`, `CategoryPalette.swift` | the tree, filing rules, the tidy-up pass. |
| Doing and seeing | `QuickStart.swift` (grid, templates, ranking, + `Habits`), `GridTidy.swift`, `Goals.swift`, `Ring.swift` (`RingModel`, `DayForecast`, `ForecastVerdict`, `UpNext`, `MoodMap`), `DayRings.swift` (+ `DayCompare`), `NowActivity.swift`, `TrackPrompts.swift`, `PromptSettings.swift`, `Nudges.swift`, `Alarms.swift`, `Rewards.swift`, `Metrics.swift` | the activity grid, goals, the three rings, the Now activity, prompts and their severities, notifications, alarms, celebrations. |
| Learning | `TaskHistory.swift`, `Patterns.swift`, `InsightPass.swift`, `ChangeLog.swift`, `Avoidance.swift`, `CapacityLearner.swift`, `Personalization.swift`, `Beliefs.swift` | track record, patterns, the quiet weekly pass. |
| Sensing | `Inference.swift`, `Places.swift`, `Motion.swift`, `Sleep.swift`, `Scrolling.swift`, `ScreenTime.swift`, `ScreenOCR.swift` (+ `ReminderMirror`, `ActivityToggle`), `HealthStatus.swift` | signals → inferences, places, Screen Time from OCR. |
| Review | `Recap.swift` (`PlannedShare`: how much of a day is planned; `WeekRecap`: Your Week; `OCRLines`: Vision boxes to rows), `DayRings.swift`, `Ring.swift` | |
| Support | `Models.swift`, `AppState.swift`, `Migrations.swift`, `Backup.swift`, `Export.swift`, `Telemetry.swift`, `Timeline.swift` (segments for the CSV), `TaskBoard.swift`, `Util.swift`, `ProductiumServer.swift` (the server address, moved addresses) | |

### 3.1 Planner (`Planner.swift`)

Deterministic earliest-deadline-first allocation into real free time. Steps: `buildDays` (per day: wake from
`WakePlanner`, bedtime = next wake − sleep need, work end = bedtime − wind-down, busy = routines, activities
(+buffer), events, locked blocks, dinner; free intervals; study cap and free-time floor from `Beliefs`
× `BehaviourPolicy` multipliers × today modifiers for short sleep/low mood) → `buildDemands` → `allocate`
(modes `.normal(span 3)`, `.wide`, `.crunch` (uses free time), then `borrowSleep`, then `displace` low-importance
work) → `finish` (adds wind-down, sleep, free/gap blocks, warnings, shortfalls).
- Tests/quizzes (`isMemoryBased`) become spaced retrieval sessions at expanding offsets (1,2,3,5,7,10,14,21 days
  before); long work is paced chunks released over days with a buffer before the due date.
- The allocator uses `TaskProgress.remaining`: the latest time-left answer less subsequent logged work, or the
  likely estimate less logged work. An open task that exhausts its estimate keeps a small follow-up session.
  `EstimateBounds` stores optional low/high totals beside the likely estimate in `WorkItem`. A shadow run uses
  higher estimates for deadlines within seven calendar days and records aggregate shortfalls, without replacing
  the plan. `TaskHistory` stores actual minutes and both the first estimate (if revised) and the final estimate.
- v1.8 week margin (`Planner.plan`): sessions of the last plan (`PlannerInput.previous`) are kept where they still fit,
  latest first, so work done early frees the nearest session; a fresh plan replaces it only if it squeezes less
  (`squeeze`: shortfall + sleep + free-time minutes). Work released to later days may start earlier (`Demand.floor`)
  only once its window's crunch fails. Low mood/short sleep lighten today only if that adds no squeeze. Work the
  high-estimate run (`conservative`) can only fit with free time, sleep or a shortfall is pulled into today's spare
  capacity (`margin`).
- Hard work scores into the student's real peak hours (`EnergyModel` alertness × learned hour reliability).
- Block length ≤ `BehaviourPolicy.maxBlockMinutes`; a break (`study.breakMinutes`) follows each block.
- v1.5 C1–C2: sessions are titled with the task's name only (no "· 2 of 3"). No session is cut shorter than
  `Planner.minSession` (30 min, reading 25) except a leftover; a second session of a task on the same day scores much
  lower; `mergeAdjacent` joins two sessions of a task with only a break between (up to 75 min or the day's rule cap).
- `FitDecisions` groups shortfalls by project and previews Cut Scope · Move Due a Day · Shorter Meals · Sleep Less.
  Acknowledgement is per deadline and severity band; snoozing lasts until the next day.
- B5 / v1.6 A6: Done or Clear (app or box) removes every untracked session of the task, planned or placed at a time
  (`Sessions.clearPlanned`, `isUnworkedPlan`), so Schedule keeps only what you tracked.
- v1.6 A1: `PlanEntries.replace` drops a past or running session nobody worked on when the plan moved it (its task is
  planned again, or it's gone from the plan); one whose task isn't planned again stays as planned, not done.
- v1.6 B5: `WorkItem.sessionMinutes` makes every session of a task that long (no halving, no merging).
- At-school errands (`WorkItem.isAtSchoolErrand`: `atSchool` flag, or chore starting ask/email/tell… with a
  teacher word) are not study: `placeErrands` puts one `.event` block (with `itemId`) inside school hours (a
  Lunch/break period if the timetable has one, else 10 min after school starts), before the due time, and
  `NudgePlanner` sends an "At school: …" reminder.
- Sleep is only shortened by an explicit decision (`WorkItem.sleepCutMinutes`, `SleepPolicy.allowance`).
  The minimum planned night is 5.5 hours. Extra work still has to fit before the deadline, around commitments,
  and within the user's session and quiet-hour limits.
- `Planner.merge` keeps today's past blocks. Block ids are stable hashes (`stableUUID`) so replans don't churn.
- v1.7.3: after midnight and before today's wake, the plan still has last night's wind-down and Sleep (`lastNight`,
  yesterday's ids), and `PlanEntries.replace` adds that Sleep even once its start has passed unless a night is logged.
  In `.crunch`, work that can only go on one day (due the day it can start) is limited by free time, not the day's
  study cap (the "heavy" warning still says so).
- v1.7.4: each chunk of paced work (`pacedChunks`) gets a `preferredDay`, its share of the days up to the buffer, so it
  isn't piled into the first free evenings. In `.normal` mode two sessions of one task are never under an hour apart
  (and `score` takes 0.8 off any start that close). A past-due task gets no blocks: Home's Past Due card offers
  Tomorrow (due at the end of tomorrow, `moveToTomorrow`) · Done · Drop (swipe right / left).
- `PlanHistory.record` (called from `AppModel.replan` before replacing the plan) snapshots finished days.

### 3.2 Learning and beliefs

- `Beliefs` (items + groups, defaults in `Beliefs.priors`): `study.schoolDayCapacity` 180, `freeDayCapacity` 300,
  `schoolDayFreeTime` 60, `freeDayFreeTime` 180, `focusMinutes` 40, `breakMinutes` 10, `routines.dinnerTime`
  18:30, `dinnerMinutes` 30, `sleep.chronotype`. Each `Belief`: value, `stated?`, samples, evidence, source,
  `prior`, `bindsTo` knob. Confidence: assumed → learning (1-2 samples) → learned (3+); stated; confirmed when
  stated ≈ learned. `effective` = stated until 3 samples. `CapacityLearner.learn` (75th percentile of the last 3
  weeks, shrunk toward the prior; focus length from finished blocks; dinner from markers).
- Routines are the first belief group but remain `Routine` structs: `minutes` = stated until 3 samples, then the
  median; `safeMinutes` (80th percentile) for wake planning; `RoutineLearner.learn` pairs the earliest start with
  the next end (marker ids in `learnedFrom` stop recounting) and runs the moment a pair completes
  (`AppModel.logMarker`, evidence routing, refresh).
- `MarkerLog.add` merges repeat markers (same activity+phase within 3 min: earliest time, best source);
  `MarkerCategory.infer` assigns categories from the activity name (never a blanket free).
- `LearnedModel`: Beta/EWMA stats from `BlockOutcome`s: adherence → `loadFactor`, per-hour reliability, focus
  minutes, chronotype from free-day sleep midpoints.
- `WorkDone.minutes` is THE work-done source (outcomes ∪ study check-in spans, overlap counted once, plus
  progress entries). Used by Review, `DayTotals.doneStudy`, `CapacityLearner.records`.

### 3.3 Sleep (A5–A7)

`SleepNights.build` picks one source per night (most asleep minutes; `inBed` when there are no stages: an iPhone
without a Watch); the longest cluster 18:00–15:00 is the night, other clusters ≥20 min are naps. `HealthDay.merged`
never clears a value (a locked-phone read comes back empty). Nights become `health` Sleep entries (estimates:
`sensor`), which outrank the planned Sleep. Phone use after bedtime becomes sensor Scrolling and moves the planned
Sleep's start. At 10:00, if nothing measured the night: "Slept about 23:20–7:05?" (`TrackPrompts.sleepQuestion`).
v1.7.4: a night you logged or corrected (a `you` Sleep entry ≥3 h, `SleepEstimator.yours`) beats Health and every
estimate in `SleepEstimator.fill` (source `checkIns`), so the planner's short-night check and the recap use it, and
the phone's sensor night for that morning is removed. Re-timing a `sensor` or `health` entry (box or entry sheet)
makes it `you`, and `EntryBuilder` never overwrites a `you` entry with its id (sleep, apps, phone after bedtime). A
sleep change re-runs `estimateSleep` before the replan. A phone-only estimate under 4 h is no night (a wake-up read as
the morning).

### 3.4 The log, the ring, the forecast

v1.6: `Days.superseding` also drops a past planned task session with tracked time over it, and a finished planned
Sleep under a measured night (one sleep a night). An estimated night starts after the last tracked entry in its first
half and phone use up to 30 min after it (`SleepEstimator`, `awake`). Phone use after bedtime is merged (15 min) and
kept from 2 min; a trim never leaves a sliver under a minute. Classes and calendar events are fixed (`TimeLog.isFixed`):
not in Did These Happen? and not asked on the Live Activity.
v1.5: `Days.expand` drops a planned trip or routine (a `plan` entry or unconfirmed series under Travel / Essentials)
when you tracked the same thing yourself (same category, any Travel counts as the same; overlapping or starting within
45 min; ≥3 min or running): the planned "Walk home" and the Walking you tracked are one walk (`Days.superseding`).
A stop under a minute after a start removes the entry ("Cancelled", a mis-tap). Work you finish (≥10 min, a task or
under Work, that happened: not skipped or a session placed ahead) asks how focused you were (v1.6: Unfocused · Focused →
`Entry.focus` 1–2, 0 = skipped; `TimeLog.unratedWork`, `focusMinutes`; Review → Focused Work). Unfocused minutes count
half in the Work ring and `DayScore` (`TimeLog.focusWeight`); Tracked time is unchanged. v1.7.3: a day's earlier ask for a task
is capped at the task's whole corrected estimate, so shortening a task lowers the Work ring's goal. Stopped from outside the app (Live Activity, a notification) it asks by
notification instead (`FOCUS_RATING`, `askFocusIfAway`). `TimeLog.focusStats` (focused share by part of day, 14 days)
feeds the insight pass ("Focus ratings") and How You Work.

`TimeLog.past` resolves a range; an Untracked slice of 15 minutes or less between two productive or essential things
(roots School, Work, Essentials, Travel, Sleep; v1.7.4: never next to scrolling or free time) becomes Transition
(Essentials › Transition, already confirmed, not editable). The tracking goal is no untracked waking stretch over 15
minutes (`TrackPrompts.goalMinutes`: the Tracked ring's gaps, Goals, Schedule's Untracked rows; "What are you up to?"
first asks at 12). `RingModel` sums it by group and level-2 category (actual + a forecast for the rest,
previous-period deltas, tracking gaps). `DayForecast`: the last 4 same weekdays + the last 7 days of the same type
(≥3 tracked days, or nothing), the median per category from this time of day on, today's fixed time (school,
calendar, the planned Sleep) as planned, the rest Untracked. `ForecastVerdict` names the 2 biggest differences that
have a direction (productive and at-least goals up; unproductive, at-most goals and Untracked down; free time and
essentials neither; Untracked never offsets a worse category). `DayScore` = tracked 30 + work 40 + deadlines 30 −
scrolling + on plan (v1.7.3, up to 5: the share of task work done inside that task's planned sessions; capped at 100),
always shown with its parts and your usual day. If no deadline was due, its part contributes 15 points.
The penalty grows with the same minutes and target as the Limit ring and caps at −30 at twice that target.
Productive work includes category time without a task; the Work target is the plan's ask or Study Settings'
daily target (60 min by default). Score, rings, Review and the leaderboard use the same resolved log.

`Days.expand` hides planned Sleep replaced by a measured or confirmed night and assumed routines overlapping it.
A confirmed night ends before the next activity logged, and a user log cuts overlapping sensor Scrolling, not
the reverse. The Inbox can also apply `schedule.tidy` to remove duplicate plan blocks and trim sensor entries.

v1.3 D: `DayRings` are three goals that close, drawn like Activity's rings (Work red, Tracked green, Limit cyan; thick,
nearly touching, shaded arcs): Work (focus-weighted productive minutes vs the target), Tracked
(share of waking time that's an entry; closes with ≤5 min missing) and Limit (unproductive minutes vs a daily at-most
goal, else the taper's limit, else 60; good when not closed). Same numbers as `DayScore`. `DayRings.usual` is the
median of the last 4 days of the same kind; `DayCompare` gives Review → Day's "Studying +40 min, Scrolling −25 min"
and the best / hardest hour.

### 3.4a The activity grid and the Now activity (v1.3 A, B)

- `QuickStartTemplate.all` (17; v1.5: one button per distinction worth comparing: Commute covers walking / the bus /
  driving as aliases, Studying covers homework, and `seedSubjects` adds "<subject> study" under Work › Studying for each
  class subject) seed the grid (onboarding unticks). Tiles have `origin`
  (template / you / ai), `symbol`, `pin` (a slot), `edited` (you renamed / recategorised / pinned: the AI leaves it),
  `aliases` (titles merged in). `ranked` scores each past start by time of day (σ 45 min), same kind of day (school /
  free + labels; other kinds ×0.25), weekday, place, "after what just ended", halving every 21 days; ties in template
  order; pinned tiles keep their slot; `top` = the 3 likeliest (notification actions, the Now activity, gap answers).
- `GridTidy` (A4): the insight pass's `grid` lines (add / merge / rename / hide) become `InsightChange.grid` in the
  `ChangeLog` (own cap 5 a run), refused for pinned or edited tiles, over 40 live tiles, or hiding one used in 30 days.
- `NowActivity.make`: running > question > untracked (≥10 min, awake) > assumed (a series occurrence now: "Still at
  School until 15:00?", with `then` = untracked from its end, shown once stale) > up next. v1.7.4: when fixed time
  (`TimeLog.isFixed`) follows within 10 min, `then` is that class instead ("Lunch, then more until 15:00",
  `fixedRun`), and an untracked card has `until` = the next fixed start with that class as `then`, so the Lock Screen
  never asks "What are you doing?" in class. A kind shows only when its
  severity is Live Activity. The app mirrors it into `NowAttributes` (Shared) and the widget draws it; buttons are
  `NowActionIntent(action:)` run in the app (`AppModel.nowAction`). Synced after every replan and on going inactive;
  updated in the background only when an activity exists. Starts and renewals happen when active; a failed start
  is retried when the scene next becomes active. iOS ends it at 8 h.
- v1.6: Pause (`PausedSession`, `AppState.paused`: the entry ends at the pause; Resume starts it again with the time
  left; Stop clears it; nothing about it is sent while paused) on the running row, the Live Activity and the running /
  session-end notifications. The session card shows "45 of 80 min", Pause · +15 · Done · Stop (icons when 4). Up Next
  and the untracked card offer the next most urgent task too (`nextTask`). In the 30 min before leaving for school the
  card counts down to it, and Leave notifications are only sent without the Live Activity. The daily cap keeps sleep
  and the morning summary first; with the Live Activity showing, session starts go first.
- v1.5 D1: a running task session's card counts down to the planned session's end (`NowCard.ends`), says what's next,
  and has Done (`done:<task>`) · +15 (`extend:<task>:15`) · Stop. `NowAttributes.ContentState.busy` shows "Sorting
  categories" etc. while Claude works in the background (also on Today's date line, `AppModel.aiWorking`).

### 3.5 Notifications and prompts

v1.3 E: `PromptSettings` (`Preferences.prompts`) gives each `PromptKind` a `Severity` (off, quiet, Live Activity,
notification, alarm; any kind can be any). `effective` turns
Alarm into a notification without `Integrations.alarms` ("Alarms Allowed") and Live Activity into a notification when
the Now activity isn't showing. `NudgePlanner.plan` and the app's final list are filtered by it; `NudgePlanner.alarms`
rings bedtime / leave / missed start only when set to Alarm; the wake alarm when `.wake` is Alarm; any other
notification whose kind is Alarm also rings (`PromptSettings.alarms(from:)`, `PlannedAlarm.Kind.prompt`). `NudgeSettings`
keeps only `level` and `arrivingHome` in use. The box sets one with `prompt.<kind>`.
`NudgePlanner.plan`: task starts (H4: first step · minutes, what it leads to), one lead-up, at most one follow-up
(none while you track something else; v1.5 D1: neither while the Live Activity shows), the running session's end
(`sessionEnd`, `SESSION_END`: +15 · +30 · Finish Tomorrow · Done, with the stand-up break after ~85 min of work folded
in), wind-down, bedtime, leave, deadlines, check-in, intentions. No "How did it go?". D2: the app keeps at most
`NudgePlanner.dailyCap` (8) a day, least important dropped first (`capped`; alarms aren't counted), and logs what it
dropped. v1.7.3: starts and leave-bys count as on the Live Activity only until it ends (`RunningActivity.showingUntil`,
8 h after it started); later ones are sent as notifications. There's no expiry notification (the Home card still warns 2 days ahead). `TrackPrompts`: "What are you up to?" at 25 min untracked then every 30; quiet in sleep, wind-down,
planned study and before wake; stops after 2 ignored that day; past stretches asked once in the past tense; the top 3
start buttons are its actions. The running entry's passive notification every 10 min. Categories live in core
(`NotificationCategory`); copy may invite a reply only with a text field (`testReplyCopyHasTextField`). Alarms:
`AlarmPlanner.desired` = entries' approved alarm alerts (the wake alarm is the planned Sleep's end, titled "Leave by …"
on school mornings) + bedtime / leave / missed start; the reconciler diffs with the device.

## 4. The box (Part 0, O6–O8)

- `AppModel.submit` saves each message (including screenshots) to the outbox before sending it to Claude. Offline
  messages can be retried from the Inbox and retry on launch and refresh; duplicate failed sends reuse the item.
  Subscription limits defer sending until reset. Start buttons still work offline. `BoxReceipt.honest` reports failed
  and partial changes. A correction can set `revise_previous`: undo the preceding turn, then apply the replacement ops.
- Sonnet: `BoxPrompt.system()` (fixed, < 6,900 characters, cached), `BoxContext.make` (Settings, About Me, the
  running entry, the series, yesterday … +7 days with refs and flags, open tasks, track record, goals, places, rules,
  the category tree and recent streak days with untracked minutes), forced tool `BoxSchema.result` (`ops`, `reply`, `gap`, `queries`, `facts`), lenient
  `BoxResult.read`. Later turns send a context delta (`ConversationPolicy`).
- Ops include `quick_start.add`, `category.move` (also files same-title logs), `schedule.tidy`, and subtasks on
  `task.add` / `task.change`. The box can change `assumeRoutines` or `planSleep` after approval. Cancelling a task
  session in its first minute leaves the task open. Refs `e…`, `e…@day`, `t…`, `u…`, `g…`, `p…`, category ids. Editing a planned block
  makes it yours; one in the future is still a planned session (`DayEntry.isPlannedSession`) until it's tracked. v1.6:
  `entry.start` named like an open task starts the task (`TaskMatch`: stems, typos); `task.add` that repeats an open
  task due the same day is added to it (`TaskMatch.twin`, "Added to Data Test"; v1.7.3: not when under 2/3 of the words
  match and each title has a word the other lacks, "ASIC reel" ≠ "Film Icey reel"); task work is filed under Work ›
  Studying › subject (`CategoryTree.studyNode`); "dinner" is a setting (routines.dinnerTime). Manual task entry
  keeps an exact title/due-day check; inferred tasks use `TaskMatch.twin`. `BoxApplier.risk` holds (never refuses) removing a whole series, ≥1 h of your own logged time, or
  a new alarm: one Approve / Decline (`AppState.approvals`). Receipts are day by day; Undo restores the snapshot.
- Queries (F): `TimeQuery` run on the phone; `{q1.total}` etc. filled by code; `ChartCard`; Pin to Review re-runs live.
- Evals (`scripts/inbox-eval/run.sh`): `--v12` real prompts + everyday, A1–A3, nouns, warnings, K1
  actions and exceptions; filter `v177` for the new short messages and corrections. `--v12-reference` checks
  the reference ops offline; `--v12-nothing` checks that doing nothing fails. Also: `--v12q` 6 query cases; `--taxonomy`; `--insight`.

## 5. Behaviour change (Sonnet insight pass, applied quietly)

- `InsightPass.trigger` (`AppModel.insightPass(force:asked:)`): weekly with the review, or ≤1/day when a task is put
  off ≥3× or <50% of planned is done 3 days running, or when the student asks ("Why do I keep putting things
  off?"). One Sonnet call at low effort returns the Weekly Note (the only visible output), changes, and about-me
  Inferred/Patterns lines. There is no approval step, no Today card and no toast.
- `ChangeLog` (`AppState.changes`): each change (knob, starter step, if-then intention, ≤1 belief group, about-me
  line) is applied at once and logged with reason, evidence, from → to and model. Settings → What Productium Thinks
  → Changes lists them with **Revert**, **Never Change This** (pin) and **Allow** (undo a pin). Safety is in code:
  Registry ranges and max steps, ≤1 change per target per 7 days, ≤3 per run, never sleep need/floor/trade-offs,
  never `(you)` lines or student-written data, no retry for 30 days after a revert. v1.0 `proposals` migrate
  (approved → applied, rejected → declined).
- `Avoidance`: `WorkItem.deferralLog` events (snoozed, cantToday, skipped, neverStarted, dueMoved with the
  student's words); "Put off 3×" on rows and in the box context.
- `BehaviourPolicy` (Tier 2 values): maxBlockMinutes, capacityMultiplier, freeTimeMultiplier,
  followUpShiftMinutes, intentions.

## 6. Scrolling and Screen Time

- Shortcuts drive `Friction` (App Intents: Pause Before Scrolling / Should I pause? / Closed a
  Distracting App / Probably Stopped Scrolling / plan queries). `ScrollLog` (`Scrolling.swift`, stored in
  standard defaults) keeps `ScrollSession{app, openedAt, endedAt, endSource, confirmedUntil, checkInAt}`. Opening a
  scrolling app ends another's session; other signals end it (`closed`, `otherApp`, `productium`, `lockProxy`:
  charger/alarm/Focus, `checkIn`, `checkInIgnored`, `estimated`). A session with no end is credited the median of
  that app's observed sessions (prior 8 min, cap 30), marked estimated. `calibrate` stores per-app over-count
  factors from screenshots ("Shortcuts over-counts Instagram ~1.4×").
- v1.7.4 screen time by kind: Shortcut Input never passed the app's name (the 1.7.3 save: 932 "Opened an App" calls,
  all `""` or `"App"`), so time is counted per `AppKind` (Scrolling, Messaging, Video, Games, Other Apps) from a pair of
  automations per kind: "App is opened" → **App Opened** (`AppOpenedIntent`, Kind, optional App) and "App is closed" →
  **App Closed** (`AppClosedIntent`). For scrolling apps the open side is Pause Before Scrolling (its Kind parameter,
  default Scrolling). `ScrollLog.opened(_:app:at:)` ends whatever was open and starts that kind's session (`ScrollSession.kind`;
  the same kind already open, or the pause's opening within 15 s, is the same stretch); `closed(_:app:at:)` ends it only
  when the open session is that kind. Unnamed sessions are called by the kind's title. `AppKinds.category(…, kind:)`:
  your own filing first, then Scrolling (a named scrolling app still gets Scrolling › the app), Scrolling › Video /
  Games, Messaging, or no entry for Other Apps. Older sessions without a kind count as scrolling when they were
  (`countsAs`). Settings → Screen Time lists the automations and, per kind, when it last opened and closed
  (`lastHeard`). The old "Opened an App" still logs a typed name; a run without one is remembered (`appLiteralSeen`)
  and Settings says to delete it. If legacy actions arrive without any category action in the last 24 h, Setup
  Problems links to the new guide. A pause with no kind still records Scrolling. E3: OCR rows that are a stray time or symbol aren't apps
  (`ScreenOCR.isAppName`); a reading whose apps add up to over 24 h is refused. `EntryBuilder.apps` writes sessions as
  `sensor` entries (assumed until confirmed; anything told wins) on every open / close / stop intent and on
  foreground. `screenDays` gives each finished day its apps and kinds (a total once a non-scrolling kind is logged);
  sessions are kept 35 days (`prune`).
- `ScrollingApps` (`ScreenTime.swift`): `state.scrollingApps` decides what counts; defaults social/video/games on.
  `ScreenDay.recomputed`, `addsUp`, `mismatch`, `merged(with:)`; `ScreenReceipt` formats receipts.
- `ScreenTaper`: week 1 measures; then the limit drops ~10% a week toward a goal derived from the baseline
  (Mondays, held after a tough week).
- There is no app blocking or Screen Time API use (needs a paid account, see §14): Shortcuts and screenshots only.

## 7. Places, signals, inferences (E, N)

- `LocationService`: visits and significant changes always (Always permission, `location` background mode), a
  `CLBackgroundActivitySession` while an entry runs, coarse points ≤1 per 5 min into `LocationTrace`, reverse geocoding
  to name new places (a landmark iOS knows there, else the street address; never the nearest business). `PlaceBook.cluster`
  (150 m, centre = mean of its visits); names: yours > what you logged there (≥3, ≥60%) > the address. Settings → Places
  lists every place with where its name came from; tap to rename. Open visits are bounded by the next arrival or
  a reliable trace point outside their radius. `EntryBuilder.places` uses the most overlap, but Home evidence
  wins for Sleep or overnight entries. The v1.7.5 migration repairs assignments based on stale open visits.
- `Signals.make`: visits, motion spans, pedometer counts per walk, pickups, the charger, alarm stops (the alarm's Stop
  runs `AlarmStoppedIntent`), workouts, Health nights. `InferenceEngine.run`: plan vs reality ("You're at home, but
  school's on until 3. What happened?" Sick · No school today · Skipped), left early, missing the usual, walks
  (cadence → band), drives, wake (first of alarm stop, Health, first pickup, unplug, first movement), arrival (a place
  where one activity dominates), workouts. Bands: ≥0.8 logs itself as `sensor` time, ≥0.5 asks (one at a time,
  contradictions first; a Home card and a notification with one-tap answers + one text reply), else a hint.
  `InferenceLearner`: 5 yeses move a kind up a band, 3 noes down. Answers go through the box's applier and the
  Weekly Note.

## 8. Export / backup (`Export.swift`, `ExportService.swift`)

v1.3 H / v1.6.1: twice a day (refresh, launch; `BackupFiles.interval` 12 h, the day's file is replaced)
`AppModel.backupIfDue` writes the export to a folder: with none picked, the app's
own Documents/Backups (Files → On My iPhone, `UIFileSharingEnabled`; kept out of the export's `files`; lost if the app
is deleted); or a folder you pick (iCloud Drive; `BackupService`, security-scoped bookmark in the Keychain so a
reinstall can find it), `Productium-YYYY-MM-DD.json`,
newest six kept (`BackupFiles`). Onboarding offers "Restore from Friday's backup" when the remembered folder has one,
else a file picker. Restores go through the migrations.
v1.6.1: each backup is also sent to the server (`ServerBackup`, App): zlib-compressed, sealed with AES-GCM under
SHA-256("productium-backup:" + the API key), `PUT /v1/backup` (the server keeps 6 per key and can't read them). The
API key lives in the Keychain, which survives an uninstall, so a fresh install's onboarding offers "Restore from
Friday's server backup" when there's no folder backup (`serverBackupToOffer`). A new key can't open older copies.
When it last worked or failed is in standard defaults (`backup.serverAt`, `backup.serverError`; Settings → Backup).
Local and server copies are due independently after 12 hours, checked on launch, foreground and background refresh.
iOS decides when to grant background execution; the next launch or foreground catches a missed check.

An operator can stage a separate encrypted replacement using
`python -m productium_server.backup_proposal <sha256-of-device-key> <sealed-pbk1>` on the server as its service user.
`GET /v1/backup/proposal?after=<timestamp>` only returns the calling device's pending proposal. Regular uploads don't
replace it. The phone shows when it was staged and requires an explicit accept or decline. Accept saves a local
`Before Server Restore.json` checkpoint before replacing state; decline leaves state unchanged.

One JSON file, `format: productium-export`, `version: 5` (v1.6; older formats and states are refused): full `AppState` (with your
feedback), `aboutMe`,
`callLog`, `sharedDefaults`, `appDefaults`, `files` (every file in the container/Documents not otherwise
represented, base64, includes `drafts/` and `last-ai-error.txt`), pending/delivered notifications, permission
statuses, device info, server snapshots. `ExportFiles.keep` decides which files go in and come back (relative paths
only; never Library, Backups/, an absolute path or a `state-*.json` copy). `RestoreDefaults.skipped` are defaults
about this install (`location.askedAlways`, the alarms ledger, a run in progress) that a restore never copies. Telemetry and the call log are trimmed to seven days in exports. The app keeps three recent days of telemetry
in memory and the remainder in `telemetry.json`. API key excluded. A test checks every
`AppState` property is exported (`ExportTests.populated()` must set any new field) and that round-trip is
identical except `exportedAt`. Restore previews, then replaces (saving `state-before-restore.json`, which exports
leave out).

## 9. AI routing, cost, server

- Server: claude-server on the Raspberry Pi (separate, general-purpose repo `../claude-server`), reached through the
  Productium server at `https://productium.darsh.app` (§9a; `ClaudeClient.defaultURL`, `ProductiumServer`). It's the
  only address (v1.6.1): Settings → Claude and onboarding ask only for the API key. Anthropic-compatible `/v1/messages` with images, `output_config.effort`,
  `cache_control ttl 1h`, `/v1/subscription`, `/v1/usage` (with the key's token limits, shown in Settings → AI Usage).
  `ClaudeClient` (App) sends, retries once, logs every call (`AICall`) to `AICallLog` (kept in full).
- The category tidy-up (`TaxonomyPass`, v1.5): at most every 4 hours (foreground or background refresh) when 3+
  things you logged went into Other or new / thin leaves, else weekly; ops merge / rename / move / create and `file`
  (a title in Other → an existing node, its entries move and `CategoryRules` learns it). Splits only where you'd
  compare (study per subject); ways of getting somewhere are one Travel. Its runs are revertible.
- `AIFeature.route`: box, project steps (breakdown), the weekly note / insight pass and the category tidy-up → Sonnet /
  low effort. Only output tokens count toward the daily budget (`UsageLedger`, default 10k); over budget, background
  AI waits (the box always works). Screenshots ≤1280 px.
- v1.7.4 Hack Club AI: Settings → AI Usage → Provider picks the Productium server or Hack Club AI
  (`AIProvider`, standard defaults `ai.provider`; its key in the Keychain as `hackclub.key`, checked against
  `/proxy/v1/stats`). Requests are built as Anthropic Messages and translated by `HackClubAI.body` to
  `/proxy/v1/chat/completions` (system with `cache_control`, images as data URLs, tool use ↔ `tool_calls` / `tool`
  messages, schema → `response_format`, effort → `reasoning.effort`), and `HackClubAI.reply` turns the answer back
  into an Anthropic message, so history and the ledger are unchanged. Same model: the family alias maps to
  `anthropic/claude-sonnet-5.5` (opus / haiku / fable likewise). There the budget is dollars, not tokens: each record
  is priced from Hack Club's per-token prices (`HackClubAI.dollars`, records with an `anthropic/…` model), and once
  $1 is spent in a day everything waits (`AppModel.aiAllowed`, `ClaudeClient.overBudget` → `AIError.overBudget`; Hack
  Club's own cap is $3, 402). Backups, the leaderboard and server usage still use the Productium server
  (`serverConfigured`).
- Everything user-facing the model returns is validated by code; never trust model numbers over data (e.g.
  scrolling minutes).

## 9a. The Productium server (v1.6.1, `server/`)

One public address, `https://productium.darsh.app` (Porkbun CNAME to `productium.duckdns.org`, which old builds still use), on the Pi: the router forwards 443 to the Pi's 8920 (UPnP,
`pi-web-upnp.timer`), DuckDNS keeps the name on the home IP (`duckdns-productium.timer`, token in
`/etc/duckdns/productium.env`), and Caddy (`server/deploy/productium.caddy`, imported from `/etc/caddy/Caddyfile`)
gets the certificate and routes:

- `/v1/g/*`, `/v1/backup*` → productium-server (`127.0.0.1:8790`, `productium_server/`: `board.py` leaderboard rows in
  SQLite, `backups.py` sealed blobs per key, `app.py`). Backups are filed under the SHA-256 of the device's
  claude-server key, checked with claude-server's `/v1/usage` (cached 10 min); 40 MB at most, newest 6 kept.
- every other `/v1/*`, `/health`, `/llms.txt` → claude-server (`127.0.0.1:8787`, streaming flushed), so any
  claude-server client can use the address. claude-server itself is general: it binds to localhost, is on the tailnet
  only (`tailscale serve`, Funnel off) and knows nothing about Productium. Keys still authenticate everything and their
  limits apply: requests per minute / day and tokens per day / 7 days (`keys add|set … --tokens N --tokens-week N`;
  0 = none). `CLAUDE_SERVER_DEFAULT_TOKENS_5H` and per-key `--tokens-5h` add a rolling five-hour output-token cap.
  It is a local proxy for subscription usage, not a reservation of Anthropic capacity.
- anything else → the install page (`/var/www/productium`, re-signed by `/opt/productium-ota`).

`server/deploy/install.sh` (root, idempotent) installs the code to `/opt/productium-server` with its own venv and the
`productium-server` systemd unit (data in `/var/lib/productium-server`, settings in `/etc/productium-server.env`), puts
the Caddy site in place, validates and reloads Caddy (keeping the old site if the new one is invalid) and checks
`/health` on the Pi.

## 10. Build, CI, release, install

- `core-tests` runs on Linux. On a release or dev-build run its unsigned device build is the iOS compile check;
  CI skips the redundant simulator compile. `ios-compile` still checks runs that aren't compiling or reusing an IPA.
  The `ui-test` workflow builds while the simulator boots.
- `ios-free-ipa` runs after core tests pass. The next `1.7` patch after `v1.7.6` is `v1.7.7`. On **main**, it releases only when `App/`, `Shared/`, `Packages/`,
  `Widgets/`, or `project.yml` differ from the last release tag. The quoted `settings.base.MARKETING_VERSION` in
  `project.yml` sets the major.minor (e.g. `"1.7"`). CI uses the highest patch tag in that series + 1, or starts
  at `.0` for a new series. Change that setting only to start a new major/minor series.
  main: creates the `v<x.y.z>` release and updates `source.json`. dev: replaces the rolling `dev-build` pre-release
  (`Productium-dev.ipa`) without creating a version tag. CI passes the full version as `MARKETING_VERSION` and the
  run number as `CURRENT_PROJECT_VERSION`;
  unsigned device build; the widget extension, then the app (with the HealthKit entitlement), ad-hoc signed.
  Every build carries both icons (`ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS`). The dev release also has
  `build-key.txt` (`scripts/build_key.sh`: a hash of the App, Shared, Packages, Widgets and project.yml trees,
  excluding package tests). On a
  push to main whose key matches it, `ios-compile` is skipped and `ios-free-ipa` downloads `Productium-dev.ipa` and
  makes it the release app (`scripts/release_from_dev.sh`: bundle ids, name, URL scheme, icon, version and build
  number in the Info.plists, ad-hoc signed again) instead of building; if that fails it builds from source.
  `concurrency: release-<branch>`. Local toolchain: `export PATH=$HOME/.local/swift/swift-6.2.1-RELEASE-ubuntu24.04/usr/bin:$PATH`.
- Variable `BUNDLE_PREFIX` (currently `com.darshg321`) forms bundle ids `<prefix>.productium[.extension]`.
- Install (free Apple ID, Linux): `scripts/install.sh` (latest release, or `--dev`, signed with Impactor), or SideStore
  with the source `https://github.com/darshg321/productium/releases/latest/download/source.json` (needs a public
  repo). Free signing lasts 7 days; SideStore refreshes it; the app reads its own expiry (`Signature`). Free
  account limits: 3 apps, 10 App IDs / 7 days, no Family Controls, no time-sensitive entitlement, App Groups fail in
  Impactor (so none are used: the widget extension takes a second App ID and gets its data from the Live Activity).
- `AppUpdate`: `UpdateChecker` asks the public GitHub releases API once a day; Settings → Keeping It Installed shows
  version/build and "vX is available".
- Permissions: HealthKit (read sleep/steps/daylight/resting HR/workouts, write State of Mind), EventKit, Location (Always),
  Motion, Notifications, AlarmKit, background refresh.

## 11. UI structure (iOS design language, no custom chrome)

Tabs: Today · Schedule · Tasks · Review · Settings; token meter top right.
- **Today (v1.3 C1, "now"):** the box (a compose field; thread with receipts, Approve / Decline, Undo, charts; typing
  stays in the view and is saved when it pauses, and Today's 30 s clock holds while the box has the keyboard), alerts,
  the question card. The running entry is one row above the box (round icon, "Started h:mm" or its goal line, elapsed,
  + (15 / 30 more minutes, finish tomorrow) and Done for a task, red Stop); tap "Started" to correct the start (B2), and
  long press a start button for "5 · 10 · 15 · 30 min ago · Pick a Time" (B1). Below: Start / Switch To, a segmented Suggested · Work · Essentials · Free over a list of
  start buttons (Suggested = the 4 likeliest, the first marked "Usual now"; the others by category group, 6 each; All
  opens every button and the hidden ones; long press: rename / recategorise, hide), mood, "What were you doing?" (closed untracked
  stretches today, tiles as answers), "Did these happen?" (a queue, oldest first, the next one peeking out below
  (`PeekStack`); Heads Up warnings queue the same way), the focus question, Rings (swipe back through earlier days,
  `RingPager` over `ringDays`; tap: the day's categories), Up Next (time and length, ⋯: +15 / +30 min). Section titles sit above their cards (Health / Fitness style, `SectionHeader`,
  `TitledCard`). v1.7.4: tap the running timer to change when it started (`StartTimeSheet`); a Past Due card under
  the alerts. Seed categories have colours (School orange, Essentials green, Travel brown, Scrolling pink…).
- **Schedule:** week strip (D1 / D2 under rotating-timetable days, `Rotation`) + the day as Calendar draws it: blocks to scale on an hour grid (overlaps side by side), a
  red now line, scrolled to the hour before now. Past = tinted with a colour bar, assumed = paler, planned = dashed
  outline, untracked stretches = dashed gray (tap: pick any open task or a start button). v1.7.3: swipe the grid for
  the next / previous day; pinch to zoom the hours (`schedule.zoom`, 0.5–3×). v1.7.4: Planned (left) is the plan, series
  and calendar at their real times, overlaps in lanes (`DayEntryList.lanes`); What happened (right) is every
  `TimeLog.past` slice, planned things that happened included. Due items in a card above. Tap a block for the
  entry sheet (the planned Sleep opens Sleep settings); long press: It Happened / Everything Until Here / Start / Edit /
  Didn't Happen.
- **Tasks:** smart list; swipes Done / Start / Clear (asks why) / Delete; a read-only task sheet (first step, the
  track-record warning) with Start / Done / Clear / Delete. No "+" or forms: the box does it (K1).
- **Review (v1.3):** one page, every stat, no drilling in: Your Week (a banner opening `RecapView`, full-screen cards
  for the last 7 days from `WeekRecap`, one report with charts), Today (rings beside your usual, the day score in one
  line, what changed, best / hardest hour, patterns), At a Glance (`StatTile`s: tomorrow planned (`PlannedShare`), work,
  tracked, unproductive, screen time, deadlines, sleep, mood), This Week (scores, rings per day, vs the last 4 weeks),
  Where Your Time Went (Day / Week / Month, `TimeBreakdown`: a Screen Time–style bar and rows; tap for entries), Screen
  Time (today per app, grouped Scrolling / Messaging / Other), Goals, How You Work, Mood by Time of Day, Life Metrics,
  Pinned, Leaderboard, the Weekly Note (+ alarm proposals to Allow).
- **Entry sheet (C4 / O11):** title, times, category picker (+ New), topics, note, place; Yes / No for assumed time;
  delete; "also move similar".
- **Settings (K4):** Claude · Past Prompts · AI Usage | Sleep · Screen Time · Notifications (every prompt kind with its
  severity, Alarms Allowed, how much to interrupt, your alarms) | Goals · Categories · Celebrations | Connections ·
  Shortcuts · Places (where the week went, named places) · What Productium Thinks (Changes with evidence and Revert,
  tidy-ups, routines) · About You | Backup & Restore (the daily folder, export, restore, feedback) · Keeping It
  Installed. There's no Debug screen: the telemetry and diagnostics are in every export.
  There's no Privacy screen.
- Colour is never the only cue: each category has a symbol and a word; each ring has its word and number; forecast /
  planned time is faint.

## 11b. Follow-through, good hours and the leaderboard

- `AdherenceLearner` (in `Personalization.swift`) reads each finished day once (`LearnedModel.learnedThrough`): every
  planned work session in `planHistory` against the time logged on its task that day (handed out to the task's
  sessions in order, so a different order isn't a miss) → done (≥80%) / partial / skipped → `adherence`, `focusMinutes`.
  The hour learns from how much happened in the session's window (30 min early to 2 h late, `onTimeScore`); work at
  hours nothing was planned for adds success to those hours (`recordWork`). `goodHours()` feeds the planner's
  energy curve, the weekly note's context ("Most reliable hours", adherence) and Review → How You Work.
- Leaderboard: `Leaderboard.swift` (payload, ranking, invite links) and productium-server's `board.py` (§9a, the same
  API the Cloudflare Worker had before 1.6.1; groups and invites that name the Worker are read as the server,
  `ProductiumServer.current`). A group is a random id carried by the invite link
  (`productium://join?s=&g=&n=`); each member writes only their own row (random key, SHA-256 stored); rows expire
  after 60 days. Shared: a display name and, per day for 7 days, score, tracked %, work minutes, deadlines met /
  missed, scrolling minutes, plus your usual (median score of the 4 weeks before). Measures: Score, vs Usual, Work,
  Tracked, Least Scrolling. Posts when changed, at most every 15 min, with a daily keepalive.
- Group (from Today’s toolbar): membership automatically shares today's rings, current and last activity, and resolved schedule
  (titles, categories and times). Calendar and sensor titles are reduced to category names. No raw entries, places,
  notes or task metadata. This snapshot uses a separate, member-authenticated endpoint, expires at the member's
  local midnight, and is deleted on leave. Writes are rate-limited to one every 30 s per member. v1.7.3: it also
  carries the day's Planned column (`GroupActivity.planned`, `DayEntry.showsAsPlanned`), and a member's day is drawn
  like Schedule (Planned | What happened, `GroupDayGrid`). v1.7.6: the server also keeps each member's last post of
  each day for 14 days (`group_activity_days`; `GET …/activity?at=<epoch>` returns each member's day containing it),
  and the Group view swipes back through them.

## 11c. Dev builds and the test runner

- `dev` builds are a separate app: `<prefix>.productium.dev`, "Productium Dev", `AppIconDev`, scheme `productium-dev`
  (`AppInfo`: links, the Reminders list and calendar are named after the build; dev never writes to Health). CI sets
  APP_ID / APP_NAME / APP_SCHEME / APP_ICON from the branch.
- `TestHooks` (dev only) runs `Documents/test/commands.txt`: scenarios (`Scenarios.swift`, tested in `ScenarioTests`),
  tabs, links, box text, start / stop, approvals, questions, scrolling to cards, screenshots and text dumps.
  `scripts/test/sim.sh` runs a script on a CI simulator (`ui-test.yml`, under lldb so a crash leaves a backtrace) and
  downloads `test-runs/<time>/`; `scripts/test/device.sh` does the same on a USB iPhone. See §0.1.

## 12. Evidence the design rests on (one line each)

Spaced retrieval beats cramming (Cepeda 2006). Unpacking tasks reduces underestimation (Kruger & Evans 2004), so
estimates are corrected per kind. Teens need 8-10 h (AASM); study time bought with sleep hurts next-day
performance, so sleep is borrowed only for deadline-critical production work. Implementation intentions ~double
follow-through (Gollwitzer & Sheeran 2006). Plans that are repeatedly missed erode self-efficacy, so the app
plans less after misses and uses streaks only with freezes (see §F). Breaks help (Biwer 2023). Scheduled leisure feels like work, so
free time is a floor, not a block. Friction cuts app opens (Grüning 2023), taper gradually. Procrastination is
mood repair (Sirois & Pychyl 2013), so respond with easier entry, not pressure. Ariely & Wertenbroch 2002
(imposed deadlines) is deliberately not relied on (replication failed).

### F. Evidence for the rewards (v1.1 F1: checked on 2026-11-18; keep = use, weaker = use lightly, drop = not used)

- Immediate rewards raise intrinsic motivation (Woolley & Fishbach, JPSP 2016): **keep, weaker**. A 2022 follow-up
  (Liu et al., Frontiers in Psychology) re-ran it and found the effect, but by the same line of authors; it also raised
  a misattribution concern. Celebrations fire at the moment of Done, but nothing depends on the effect being large.
- Motivating uncertainty (Shen, Fishbach & Hsee, JCR 2015): **weaker**. Only the original (four studies, a
  water-drinking task) was found; no replication. The seeded surprise stays small (15% of small moments become
  medium) and can be turned down (F6).
- Peak-end rule (Kahneman et al. 1993), progress principle (Amabile & Kramer 2011), goal gradient (Kivetz, Urminsky &
  Zheng, JMR 2006), endowed progress (Nunes & Drèze, JCR 2006): **keep, weaker**. Original studies, mostly consumer
  settings; no replication found by search. Used as framing (what moved, what's left, free time next), never as a hook.
- Fresh start effect (Dai, Milkman & Riis, Management Science 2014): **keep, weaker**. Archival field studies; a
  2015 Psychological Science follow-up (five studies) supports it. No independent replication found.
- Temptation bundling (Milkman, Minson & Volpp, Management Science 2014): **weaker**. Effect faded over the study
  (N = 226); a later, larger study (N = 6,792) found a smaller effect. "After this: 2 h free" is shown, no more.
- Self-monitoring helps goal attainment (Harkin et al., Psychological Bulletin 2016): **keep**. Meta-analysis of 138
  RCTs (N = 19,951), d+ = 0.40; larger when progress is recorded physically or made public. The Life Metrics dashboard.
- Expected tangible rewards undermine intrinsic motivation, informational praise doesn't (Deci, Koestner & Ryan,
  Psychological Bulletin 1999, 128 studies): **keep (contested)**. Cameron & Pierce dispute it. No points or coins;
  celebrations say what you did.
- Broken streaks reduce later engagement (Silverman & Barasch, JCR 2023, seven studies): **keep, softened (v1.7
  decision, asked for by the student)**. One streak is allowed: days with ≥80% of waking time tracked. Every 6 h of
  active work (tracked task or Work time, not classes or other fixed time) earns a freeze (at most 2 banked) that
  keeps the streak over a missed day, and a broken streak shows the longest and this month's count, never just 0.
  Everything else stays counts that can't break ("focused on 14 days this month") and cumulative milestones.
  Review computes this from the log (`TrackingStreak`).
- The Zeigarnik memory effect does not hold (Ghibellini & Meier 2025 meta-analysis, 37 studies, recall ratio 0.99);
  the Ovsiankina resumption tendency does (about 67% resume): **drop Zeigarnik, keep Ovsiankina**. The next step is
  named and "resume" is offered; nothing relies on unfinished tasks nagging.
- Identity messages (Bryan et al. 2011): **drop**. Gerber et al. 2016 found no difference between noun and verb wording
  in a large field experiment (the original authors dispute the test). Not used.
- Comparing with others: **drop**. Only comparisons with your own past.
- Grayscale cuts screen time: **keep**. A pre-registered randomised field experiment (Zimmermann & Sobolev 2023,
  Cyberpsychology, Behavior, and Social Networking, N = 112) found an immediate drop in measured screen time, larger
  early than time limits. Other trials exist (a 2024 study, N = 84, and a medical-student crossover whose reporting
  couldn't be verified). Shortcuts' **Set Color Filters** action exists, so the recipe "Grayscale While You Scroll" is
  in `ShortcutsGuideView` (turn on when the apps open, off when they close; "Is Closed" can miss Home).
- Breaking up sitting (v1.1 H6 stand-up breaks): **weaker**. A 2022 meta-analysis of in-class activity-break RCTs
  (nine studies) found more movement but **no effect on cognition**, so the reminder is framed as a short walk and is
  optional (Settings → Notifications), not as a focus booster.
- Morning light (H6 daylight nudge): **weaker for this use**. A 2026 JAMA Pediatrics RCT (16-19 year olds, two
  weeks of bright-light glasses in the morning plus evening blue-blocking and a sleep schedule) shifted circadian
  timing earlier and added about 47 min of weeknight sleep, but it was a package with devices, so the nudge only
  suggests ten minutes outside on days with nothing fixed.

## 13. Status and known loose ends

- Goals (schema 14): one Goals screen (`GoalsEditor`, Settings, setup and Skills) holds life goals with their
  milestones, linked tasks and targets (`Goal.lifeGoalId`; a target with none is an everyday target). Each top-level
  goal is a skill (`TrackingStreak.goalMinutes`: time on its or its milestones' tasks and in its targets' categories,
  `skillLevel(_:in:)` adds 40 XP per goal or milestone done). XP is work and goal time (1 per 6 min), tracked days,
  targets met per finished day or full week (`targetsMet`, 10 XP) and goals completed. Today and Review show
  cumulative level progress and the tracking streak in place of the daily grade. Setup reopens once per release for
  existing users, with an optional Goals step that never creates goals on its own.
- Schedule uses finger-driven day paging, a searchable list by category for logging gaps, and five-minute drag handles for
  moving upcoming task sessions within their day. Equal-time matching Planned/Happened blocks share one block.
  The planner uses entered estimates, not learned estimate multipliers, with a final pass for smaller usable gaps
  before reporting a shortfall. Home asks to confirm only resolved stretches of at least 15 minutes and does not
  ask about a clipped scrolling entry. Sleep settings batch rapid changes before replanning.

- v1.7.13 (from the 1.7.11 notes in the `darsh` backup): places with the same name within 1.5 km merge
  (`PlaceBook.mergeSameNames`, at refresh and on rename). A Live Activity question always has a second answer (No when
  only Yes is left). Celebrations show every moment (small ones for 2 s) and one from the Lock Screen or background
  shows at the next open (`AppModel.present`, within 3 h). Where Your Time Went: no animation on selecting a bar,
  rounder bars, each category's share. Telemetry: Health isn't read while the phone is locked, the backup-proposal
  check logs its error (offline is info), a Live Activity visibility failure that will be retried is debug.

- Next: the Live Activity has one row of controls at most (`NowActivity.controls`: the card's buttons, else mood,
  else up to 3 starts); running and paused show a large timer with round Pause / Done / Stop, and tapping opens the
  question or box instead of an Other button. `AppModel.progress` (one `TrackingStreak`, refreshed when entries
  change) feeds Skills, Today's level card, the streak in the Schedule / Tasks / Review toolbars and the Live
  Activity; a new level or streak week is a reward moment (`progress.level` / `progress.streak` in defaults), and a
  work session's XP shows while running and when stopped. Group pages through days by swiping and opens from Review.
  UI: no capsule buttons or sparkles; system controls and round icon buttons only.

- v1.7.7: all Inbox messages go through Claude; start buttons still work instantly. Immediate corrections can undo and
  replace the previous turn. “Done getting ready” uses the gap after the last finished log, never trims Sleep.
  Live Activity: no overrun prompt; paused has no timer; start retries on a visibility error. Covered inferences are
  suppressed (≥50% of the interval); only today's questions appear live and earlier ones show their day in Today.
  Planner: open project steps follow creation/due order, including overdue steps. Schedule and Group share `DayGrid`.
  Motion keeps 14 days; telemetry keeps 3 days in memory and 7 in export; exports include 7 days of AI calls.
  Performance warnings measure thread CPU time. Phone checks remain: card height with starts, day slide, Group past
  days, and time from a one-line Inbox submission to start.

- v1.7.6 (from the 1.7.4/1.7.5 notes in the `darsh` backup, `plan_v1.7.6.md`): the Inbox lists only failed, deferred
  or stale messages as not sent (`Outbox.pending(now:)`), and a message sent while another was going out follows
  it (`untried`). Schedule: week arrows open the week's first day, days slide in from the side they're on, the day's
  rows and slices are memoised (`ScheduleDayData`). Live Activity: mood buttons in place of the rings when no mood
  in 4 h (`NowCard.mood`, action `mood:N`), and a second row of starts (`NowCard.starts`, up to 4 from the start
  row); a running card has Pause and Stop. Untracked gaps of 15 min or less don't count against the Tracked ring,
  the score or the streak (`TimeLog.countsAsUntracked`). Work time has one rule (`TimeLog.isWork`) for the ring,
  score and `WorkDone`. Lunch and dinner are planned every day at learned times (`routines.lunchTime`, learned
  from anything logged under Food), unless a meal of yours is within 90 min. Old Screen Time automations that keep
  running (≥5 a day) keep the setup card up, naming them. Backups encode off the main thread; `DateFormatter.local`
  is cached.
  Also: only productive things are suggested (Home's Suggested, the Live Activity's starts) or planned as habits
  (`Habits.detect`); Meals is Food (schema 11 renames it and the Eating button, with Eating / Cooking / Preparing food
  as aliases); the taxonomy pass runs once something new sits in Other, a broad node or a thin leaf, else daily, sees
  every recent title with where it's filed, takes up to 12 ops and accepts names or paths for ids.

- v1.7.4 (from the 1.7.3 feedback and telemetry in the `darsh` server backup): your corrected sleep wins (§3.3),
  pull-to-refresh waits only for the phone's own data (`pullToRefresh`: sensors, log, plan; the backup, outbox and
  Claude passes carry on after the spinner), screen time by kind of app (§6), no Transition next to scrolling, the Live
  Activity's next card is the next class (§3.4a), Schedule's two columns, tap the timer to move the start, All
  Feedback, spread-out paced work and the Past Due card (§3.1). Needs a CI compile and a device check: the Lock
  Screen card through a class change, the new automations firing in Settings → Screen Time.

- v1.6.1: the Productium server (§9a) is live on the Pi and the only server for Claude, the leaderboard and server
  backups; backups twice a day; token limits on claude-server keys (keys `dev`, `darsh`, `fei`, 40k tokens a day).
  1.6.0 builds point at the Tailscale address (tailnet only now) and the old Worker: update them. The rest of the v1.7
  work is in `v1.7_plan.md`.

- v1.6: the clean baseline (schema 8, format 5, older refused, a 1.5
  state.json set aside), the Schedule / task fixes above, Pause, Unfocused / Focused, setup problems on Today
  (`SetupProblems`: Location not Always, notifications off, "App" from the automation; Fix · Not Now, once a day) and
  permissions asked again at launch and after a restore (`checkPermissions`), swipeable queues (`PeekStack` onLeft /
  onRight), None of These, fixes taken in front while Location is While Using become visits (`LocationTrace.stays`),
  calendar events filed by the class or task they name and tests in class not hidden (`CalendarEntries.classifier`),
  Back Up Now waits for one write and says its size, archived screenshots kept once and a week of telemetry in exports
  (`forExport`), dates on tasks, Review's pull-to-refresh refreshes the data, unnamed pause sessions count as
  scrolling and the pause sheet doesn't end them, days over 24 h aren't a Screen Time number, "X for the past N min",
  and outbox replies older than 6 h wait for Send / Discard in the box. Task work under a class is refiled to Work ›
  Studying › subject at refresh (`refileStudy`), buttons named for a finished task are hidden, the session card has the
  first step and due day (`NowCard.detail`), no session under 30 min goes before school, and Scrolling's detail lists
  each day's source. Device script: `scripts/test/v16.txt`.

- v1.5 (on `dev`): see the sections above. Also: `AppModel.refresh` runs one at a time and at most every 15 s
  (`force` for pull-to-refresh, the test runner and Settings), unlocking only refreshes when the app is in front or the
  last refresh is 30 min old, and the background refresh runs the taxonomy pass. Today's heavy reads (start buttons,
  rings per day, today's log) are memoised per minute and per log change (`AppModel.memo`, `MemoKey`; array equality is
  O(1) when nothing changed) and log `lifecycle.perf` when one takes ≥100 ms. A run that never reached the background
  logs `lifecycle.unclean_exit` with the 20 events before it at the next launch (`app.runActive`). Wake and sleep are
  settings in your words (`wake` "7:30" / "9:00 free days" turns off working back from the first class; `sleep` "9h";
  `rotation` "today 2"), Settings → Sleep says when Health has no sleep, calendar events are filed by title through
  `CategoryRules` (`CalendarEntries.merge(classify:)`). Places: each gets its street address (`Place.address`, a few
  per refresh), Settings → Places ranks them by time (Day / Week / Month) under a map, places can be merged, and Today
  asks what a place visited twice or more is called (one at a time, `placesToName`; ✕ = never ask). Finishing or
  clearing a task can be undone (the toast's Undo, Tasks → Not Done, or the box: task change text "reopen"); its
  track-record entry goes with it. Not done: screenshots in the
  Shortcuts guide.

- v1.3 / v1.4 are released: core for M, A, B, D, E, H and the C2 comparisons is done with tests;
  the app side is written but only compiles on CI. To check on the phone: the Now activity from the Lock Screen
  (including starting it from a `LiveActivityIntent` in the background) and uninstall → reinstall → restore.

- v1.2 is built end to end and released as v1.2.x. Core tests green on Linux; the box evals pass on Sonnet
  (40/40, queries 6/6, the taxonomy and insight passes). App code compiles only on CI.
- **D5 Live Activity and M10 controls** are in the `ProductiumWidgets` extension (a second free App ID; no App Group,
  so the activity carries its own state). The running entry shows on the Lock Screen and in the Dynamic Island with a
  Stop button; Control Center / Action button controls: Stop tracking, Start next, Tell Productium (iOS 18). The
  running notification (D6) is only scheduled when Live Activities are off. Check on the phone after a SideStore install.
- Not done, and why: **M1 Focus filter**: the Shortcuts "When Focus turns on → Start Activity" automation is the path.
  **M7** is wired only for entries that `CategoryRules` leaves in Other: on iOS 26 with Apple Intelligence on,
  `OnDeviceModel.categorise` files them (not into School) and teaches `CategoryRules` the answer; otherwise they stay in
  Other until the box or the taxonomy pass files them.
- ScreenOCR reads the iOS 18 layouts (written by hand) and iOS 26's Week view (from real screenshots, 1.4.1): "Last
  Week's Average", "Total Screen Time" (a week view's apps are weekly totals, scaled to a day by average ÷ total,
  `ScreenDay.dailyFactor`; averages saved wrongly by 1.4.0 are repaired on load), Pickups' average, and "First Used
  After Pickup" counts ignored. Vision boxes are joined into rows (`OCRLines`).

## 14. If there is a paid Apple Developer account (not planned; what it would add and simplify)

v1.1 builds for a free Apple ID only. The last paid-capable code is in git history: tag `paid-build-final` (local; push it to keep it on GitHub). If a paid account ($99/yr Apple Developer Program) is ever
available, this is what it unlocks, roughly in order of value.

**Screen Time measured instead of reported (Family Controls; development entitlement is automatic on a paid team.
TestFlight / App Store also need Apple's Family Controls Distribution approval for each target).**
- `DeviceActivityMonitor` threshold events give per-app minutes without screenshots, e.g. one event every 5 min per
  selected app, written to shared storage. Note: `DeviceActivityReport` views can show exact usage, but their data
  can't leave the report extension, so numbers for the planner come from threshold events, not the report.
- `ManagedSettings` shields: real blocking during focus blocks and wind-down. A shield action ("Go back anyway") can
  replace the Shortcuts "Pause Before Scrolling" automation.
- Unlock limits and the `ScreenTaper` daily limit can be enforced, not just suggested.
- **Simplifies (could delete or demote):**
  - the Shortcuts-driven `Friction` session inference: `ScrollLog`, `endSource` guessing, `estimated` sessions,
    per-app `calibrate` factors
  - most of `ShortcutsGuideView`
  - screenshot parsing for screen time (keep only as a fallback)
  - the `syncScreen` merge rules between screenshots, Shortcuts estimates and measured data, which become one
    source
- Needs back: the 4 extensions (Monitor, Report, Shield, ShieldAction), the App Group, `ScreenTimeService`,
  `Shared/ScreenShield.swift`.

**App Groups → widgets, Live Activities, Control Center controls.**
- Home / Lock Screen widgets (now / next block, today's progress) and interactive widget buttons (Start Focus,
  Done) through App Intents.
- Live Activity + Dynamic Island for the focus timer and "leave by" countdown (`Shared/BlockActivity.swift`).
  (Likely doable free (v1.2 M.0a): a Live Activity needs only the widget extension and its own App ID; untested here,
  see §13. The v1.2 build ships the passive running notification instead.)
- Control Center / Action button controls (iOS 18+) for "Tell Productium" and Start Focus.

**Time-sensitive notifications.** Block starts, leave-by and bedtime break through Focus without asking the student
to allow Productium in each Focus. That simplifies onboarding and the Focus recipe in `ShortcutsGuideView`.

**No 7-day signing.**
- **Delete:** `Signature` expiry tracking, the onboarding `keepAlive` page, expiry housekeeping notifications
  (`NotificationService.scheduleHousekeeping`), and the SideStore / Impactor refresh instructions.
- **Distribution:** TestFlight (90-day builds, install with a link) or the App Store replaces SideStore and
  `source.json`.
- **App limits:** no 3-app / 10-App-ID limit, so a UI test runner and extensions are easy to install.
- **CI:** one signed CI job using the App Store Connect API (`scripts/asc.py` in git history registers devices and
  certs from Linux). The free-spec rewrite isn't needed.

**Other capabilities a paid team gets.**
- **iCloud / CloudKit:** automatic backup and sync of `state.json` and about-me across devices. This replaces the
  manual export / import as the main backup.
- **Push notifications (APNs):** the claude-server can wake the app for reliable rescheduling of alarms and nudges
  (helps the v1.1 alarm issues) and deliver server-side nudges.
- **Associated domains:** universal links (shared deep links), and Sign in with Apple for the server instead of a key.
- **Critical alerts** need a further, separate Apple approval. Not expected.

**Unchanged either way:** HealthKit, EventKit, Location, Motion, AlarmKit, App Intents / Shortcuts, background
refresh and local notifications all work with a free Apple ID.

## 15. Day rules and alarms (v1.2)

- `DayRule` is unchanged and lives inside `Repeat` and `Rule.days`; `DayRuleBook` keeps sequences (A/B over school
  days) and labels (`no-school` is set by `Days.skip` on School).
- Alarms are entries' `alert`s (`Alert.alarm`, `approved`). The box's new alarms wait for Allow; the insight pass can
  only propose one (`InsightPass.proposals` → `AppState.approvals`, in the Weekly Note and Settings → Alarms).
  Turning one off never needs approval. Allow turns Full-Screen Alarms on if it was off.
