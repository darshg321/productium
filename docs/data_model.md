# Data model

`AppState` (core `AppState.swift`) is everything stored. Changing it: AGENTS.md → migrations.

## v2.1 (schemas 21–22)

- 21: the streak counts lit days: closed days and days with the minimum of work are lit; at most two freezes are held.
  New in `DayLedger`: `lit`, `repaired`, `daysOff`, `streakGoal`.
- 22: `checks` (`RealityCheck`), `Entry.confidence` (nil before: no old entry is a draft).
- 23: `WorkItem.details` (`TaskDetails`) and `needsDetails` (open tasks are marked once), `TaskRecord.detailKind` /
  `units` (estimates learn per unit, `TaskDetailEstimates`).
- 24: `DayLedger.sleepLit`, `XPBonus.key`, `Preferences.terms` / `shareSleep`, `AppState.commitments`.

## v2.0 (schemas 18–20)

- 18: every task has a category; follow-through starts over (it was judged by blocks). 19: Other, Transition and Mixed
  Home Time are retired (time filed there is `unlabelled`), Work › Projects is a seed, twin categories and tiles (two
  wordings of one name) merge. 20: life goals, if-then reminders, the screen-time taper, celebrations, the Review
  experiment, the weekly note and the score board are retired (`Migrations.retired`); a daily time target becomes a
  weekly one.
- New: `ledger` (`DayLedger`: closed days, freezes, bonuses, each day's hours, reflections, milestones), `findings`
  (`ReviewFinding`), `runaway`, `leaderboard.muted` / `nudgesSeen` / `picks`, `prompts.sent` / `freeNowAt`,
  `Plan.days` / `open`, `WorkItem.undated` / `openEnded` / `dailyMinutes` / `goalId`, `QuickStart.goalId`,
  `Entry.feel`.

## 2. Data model (`AppState`, one Codable struct, persisted as `state.json` in Application Support)

The current schema is `AppState.schema`; the oldest readable one is `Migrations.oldest`. `AppState.init(from:)` decodes leniently, then
`Migrations.upgrade` runs one named step per bump (`MigrationTests` checks the chain is unbroken). A schema newer than this
build's throws `NewerSchema` (a restore is refused, not emptied); a newer state.json (`Migrations.newer`) stays in place,
blocks saving for the whole run and the app shows only "Update the app to open it" (`Persistence.newerSchema`). Fields
that fail to decode are reported (`DecodeReport`) and state.json is kept as `state-unread-<time>.json`; the arrays of
user data (`entries`, `items`, …) decode element by element (`lossy`), so a bad element is dropped and reported as
"entries (1 of 450 dropped)" instead of emptying its array. An unreadable state.json is moved aside, and one that can't
be read yet (before first unlock) blocks saving until it can (`Persistence.blocked`); while blocked or before onboarding
`AppModel.canAct` is false, so refresh, replan and the plan's effects (notifications, alarms) don't run on the empty
state. Background work (Live Activity buttons, notification actions, background refresh, Health's observer, a box
send's background task) ends with `saveNow()` before telling iOS it's done. Fields a migration stopped storing are listed in
`Migrations.retired`. State, restores and backups all go through it. Below `Migrations.oldest` throws `BeforeBaseline`:
a restore says "This backup is from before 1.6", and a 1.5 state.json is moved to `state-pre-1.6.json` at launch
(onboarding says so). `MigrationTests` decode `Tests/…/Fixtures/state-1.6.json` (the `history` scenario; rewrite it
with `WRITE_FIXTURE=<path> swift test --filter MigrationTests/testWriteFixture` only at a schema bump) and check every
field survives. Main parts:

- **Time:** `entries: [Entry]` is everything timed: classes (repeating, `School › class`, spares and lunch
  `open`), calendar events (`source calendar`, id from the EventKit id), the planner's future blocks (`source plan`,
  renewed each replan, past ones kept), what you said live or afterwards (`source you`), Health sleep and workouts
  (`health`), and what the phone inferred (`sensor`: scroll sessions, walks, drives, estimated nights, phone use after
  bedtime). One-day edits of a series are `marks[day] = skipped` plus a detached one-off. `Days.expand` is the one
  view of time; `TimeLog.past` is the one "what happened" (resolved by `DayEntry.rank`: told > Health > scheduled >
  sensor > planned routine; Untracked fills the rest). `rules: [Rule]` change the planner for a while (`PlannerLimits`).
- **Tasks:** `items: [WorkItem]` (`state` open / done / dropped, `notBefore`, `maxMinutesPerDay`, `firstStep`,
  `category`), `taskHistory` (every ending: done / dropped / partly, kept after delete), `dayPlans` (what each day's
  first plan asked per task, for `Accountability`), `plan`, `planHistory`.
- **Categories:** `categories: CategoryTree` (stable ids, ≤3 levels, `group`, `yours`), `categoryRules` (learned
  title → category, your corrections win), `taxonomy: TaxonomyLog` (the tidy-up runs, revertible).
- **Places:** `trace: LocationTrace` (visits + coarse points, 180 days), `placeBook` (clustered places, names from
  you / entries / the map), entries' `placeId`. `places` / `visits` remain for the home geofence.
- **Sensing:** `inference: InferenceState` (learner, what was asked / applied, answers, alarm stops, the pending
  question), `health` (nights from `SleepNights`, merged field by field), `healthReads`, `motion`, `screen`,
  `screenAverages`, `scrollingApps`.
- **Doing:** `quickStarts` (the activity grid: templates, yours, the AI's; pins, aliases), `goals` (targets; the
  tracking goal is built in), `lifeGoals` (long-term goals and milestones), `prompts: PromptLog`, `outbox`,
  `approvals`, `paused`, `moods`.
- **Learning:** `learned`, `beliefs`, `policy`, `taper`, `changes: ChangeLog`, `patterns`, `experiment`.
- **Backup:** `backup` (folder name, last write and file, last error); the folder's bookmark is in the Keychain.
- **Feedback:** `feedback` (notes typed in Settings → Backup & Restore; they travel in every export and backup).
  All Feedback lists them by app version; tap to edit the text, swipe to delete.
- **AI / misc:** `conversation`, `archive`, `usage`, `draft`, `review` (the Weekly Note, `WeeklyReview`), `telemetry`,
  `prefs`, `integrations` (health, calendar import / export, location, motion, alarms, notifications, reminders),
  `rewards`, `leaderboard`.
- **Before you used it:** `AppState.trackingSince` (the first entry you told or the planner made, message, app open or
  task). Days before it keep Health and Screen Time (sleep and screenshots compare fine) but have no log: day scores,
  usuals, the week chart, goals' days met, the leaderboard and Where Your Time Went skip them
  (`AppModel.isTracked`).
- `archive.conversations` is saved to `archive.json` (only when it changes) and left out of `state.json`, so
  the frequent saves stay small; `Persistence.load` puts it back (an older state.json with it inside still loads).
- Outside state: `about-me.md`, `ai-calls.json` (older AI diagnostics) and `ai-calls/` (one file per new request).
  Requests load only for the diagnostic UI or an export. Ring and Review memo keys keep revisions, not old copies of
  the log; memory warnings release transient UI caches. Also outside state: `UserDefaults` (scroll log, alarms, etc.),
  `drafts/` images and Keychain (API key, never exported).
- Not stored, on purpose (do not reintroduce): commitments, one-offs, events, exceptions, situations, markers,
  outcomes, a focus session, gap notes, stored routines (read from the log by `Routine.fromLog`), alarm rules,
  flashcards, reads, streaks, levels, XP, pinned charts.

## 15. Day rules and alarms

- `DayRule` is unchanged and lives inside `Repeat` and `Rule.days`; `DayRuleBook` keeps sequences (A/B over school
  days) and labels (`no-school` is set by `Days.skip` on School).
- Alarms are entries' `alert`s (`Alert.alarm`, `approved`). The box's new alarms wait for Allow; the insight pass can
  only propose one (`InsightPass.proposals` → `AppState.approvals`, in the Weekly Note and Settings → Alarms).
  Turning one off never needs approval. Allow turns Full-Screen Alarms on if it was off.
