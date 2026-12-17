# Planner, learning and sleep

How the plan is made (`Planner.swift`) and what it learns. The first table is the map of core files by area.

## v2.0: a budget and a queue (plan_v2.0.md §5.4)

The planner no longer searches for clock times for work. `planner_level.swift` levels what every required task still
needs over the days before its buffer (earliest deadline first, the least loaded day first, under each day's cap) and
gives each day a `DayBudget` in `Plan.days`: `share` (minutes of required work; today's is measured as the day began,
so it doesn't move as you work), `done`, `cap`, `asks` (the share by task) and an ordered `queue` of `QueueItem`s.
Today's budget is always `share − done`; work on anything required counts, in any order, and comes off that task's
later days. Unmet minutes are spread over the days left; a day may rise a fifth past its cap (`isStretched`); what
still can't fit is a shortfall and one `FitDecision` (Trim It / Move Due a Day or Ask for an Extension / Drop It).
When not everything fits, what matters most keeps its time (`best`, triage). `Plan.blocks` still holds fixed things
at their times; work blocks are the queue poured into free time as a forecast (`pour`) and never become entries
(`PlanEntries.from`). Removed: `pacedChunks` release days, the crunch, sleep-borrowing and displacement passes,
`score`, `keepPrevious`, `locked`, `pullForwardMinutes`, `previous`.

- Required vs open: `WorkItem.undated` (no deadline) is open work: never leveled, listed in `Plan.open` ("When
  you're ahead"). `openEnded` (no estimate) with a deadline takes a daily share (`dailyMinutes`, else its recent pace).
- Balance: the queue takes goals in turn by their weekly targets (`ordered`, `goalKey`); what's due by tomorrow leads;
  a group member's pick for today leads everything (`PlannerInput.first`).
- `day_standing.swift` (`DayStandings.make`): Today's one line ("Still on pace", or exactly what slipped), the forecast
  ("At this pace: done by 18:10"; Today stopped showing it in v2.1, less is more), what is waiting when open work is started early, and the one offer once the budget
  is met (`AheadOffer`: "Get ahead: … (35 min)" with what it buys, or the top open item).
- Judged by minutes: `AdherenceLearner.judge` compares what a day asked of each task with what was put into it, at any
  hour and in any order; `Accountability.asked` reads `DayBudget.asks`; `Sessions.pending` is only sessions you pinned;
  `Planner.merge` keeps no unworked forecast block. Good hours come from when work happened.
- One splitter (`task_split.swift`, Opus medium at intake) for anything 90 minutes or more or with a source document;
  steps are the queue's units. `SessionFeels` (Easier / As Expected / Harder on stop) resizes what's left.
- The gate: `READ_EXPORT=<export> swift test --filter MigrationTests` also replays three weeks of budgets
  (`testReplaysTheBudgetOverAnExport`).

## 3. ProductiumCore modules

| Area | Files | Role |
|---|---|---|
| Time | `Entry.swift` (`DayKeys`, `EntryRef`, `PlanEntries`), `Days.swift`, `TimeLog.swift`, `Rules.swift`, `DayRule.swift`, `DayRuleText.swift`, `Timetable.swift`, `CalendarEntries.swift`, `calendar_deadlines.swift`, `calendar_deadline_kind.swift`, `event_match.swift` (`EventMatch`: calendar duplicates), `EntryBuilder.swift`, `CheckIns.swift` (`CheckIns`, `Sessions`), `Timeline.swift` (segments for the CSV), `Pause.swift`, `school_commute.swift`, `school_departure.swift` | entries, occurrences, the resolved log, sensor-built entries, the commute. |
| Planner | `Planner.swift` (inputs, the allocation passes, `finish`), `planner_days.swift` (`buildDays`), `planner_demands.swift` (`buildDemands`, paced chunks), `routines.swift` (`Routine`), `wake_planner.swift` (`WakePlanner`), `SleepPolicy.swift`, `Palette.swift`, `fit_decisions.swift`, `plan_change.swift`, `plan_history.swift` (`PlanHistory`), `Accountability.swift` (day accounts, `DayScore`) | the plan from entries, rules, habits and at-risk tasks. |
| Tasks | `Models.swift` (`WorkItem`, `Plan`, `Preferences`, …), `task_intake.swift` (`TaskApproval`), `task_refinement.swift`, `task_progress.swift`, `task_estimates.swift`, `step_progress.swift`, `TaskBoard.swift`, `TaskHistory.swift`, `TaskMatch.swift`, `next_action.swift`, `life_goal.swift`, `Goals.swift` (`Goal`: a measurable target), `scrolling_goal.swift` | tasks, steps, estimates, what's next, goals. |
| The box | `Box.swift`, `BoxOps.swift` (`BoxApplier`) with `box_ops_entries`, `box_ops_tasks`, `box_ops_categories`, `box_ops_rules_goals_places`, `box_ops_parsing`, `BoxSideOps.swift`, `refs.swift` (`Ref`), `clock_text.swift` (`ClockText`: times in the model's text), `Outbox.swift`, `Approvals.swift`, `Conversation.swift`, `Query.swift`, `local_command.swift`, `activity_text.swift`, `Dump.swift` (`DumpState`: what Settings and the insight pass change), `knobs.swift` (`Registry`, `Knobs`), `settings_line.swift`, `AboutMe.swift` | prompt, context, schema, applier (risk → Approve), the outbox, queries, settings. |
| AI plumbing | `AI.swift`, `ai_response.swift` (`AIResponse`), `loose_json.swift`, `structured_repair.swift`, `model_text.swift`, `Usage.swift`, `hack_club_ai.swift`, `deepseek_ai.swift`, `subscription_block.swift`, `subscription_reset.swift`, `busy_job.swift`, `ProductiumServer.swift` (the server address, moved addresses) | requests, reading replies, routing, cost. |
| Categories | `Categories.swift` (`CategoryTree`, `TaskPurpose`, `CategoryRetire`), `CategoryRules.swift`, `Taxonomy.swift` | the tree, filing rules, the tidy-up pass. |
| Doing and seeing | `QuickStart.swift` (the grid, templates, ranking, `Habits`), `activity_identity.swift`, `GridTidy.swift`, `Ring.swift` (`RingModel`), `DayRings.swift`, `Metrics.swift`, `NowActivity.swift`, `now_action.swift`, `activity_toggle.swift`, `TrackPrompts.swift`, `PromptSettings.swift`, `Nudges.swift`, `nudge_filter.swift`, `nudge_mute.swift`, `notification_action.swift`, `Alarms.swift`, `reminder_mirror.swift`, `Rewards.swift`, `group_activity.swift`, `Leaderboard.swift` | the grid, rings, the Now activity, prompts and their severities, notifications, alarms, celebrations, the group. |
| Learning | `Beliefs.swift`, `CapacityLearner.swift`, `Personalization.swift` (`LearnedModel`, `EnergyModel`, `AdherenceLearner`), `free_day_midpoints.swift`, `behaviour_policy.swift`, `Patterns.swift`, `InsightPass.swift`, `insight_input.swift`, `Insights.swift`, `ChangeLog.swift`, `Avoidance.swift`, `Evidence.swift`, `Wellbeing.swift`, `work_done.swift` (`WorkDone`), `weekly_review.swift` (`WeekReview` → `WeekSummary`) | track record, patterns, the quiet weekly pass, Review's week. |
| Sensing | `Inference.swift`, `inference_entries.swift`, `Places.swift`, `location_need.swift` (when GPS runs), `Motion.swift`, `Sleep.swift`, `SleepNights.swift`, `sleep_markers.swift`, `HealthStatus.swift`, `Scrolling.swift`, `scroll_friction.swift`, `ScreenTime.swift`, `ScreenTaper.swift`, `screen_ocr.swift` (legacy Screen Time screenshots) | signals → inferences, places, nights, scrolling. |
| Support | `AppState.swift`, `state_queries.swift`, `Migrations.swift`, `lenient_decode.swift`, `Backup.swift`, `Export.swift`, `Telemetry.swift`, `SetupProblems.swift`, `AppVersion.swift`, `time_text.swift` (`TimeText`: clock and duration text), `Util.swift`, `Scenarios.swift` (test runner states) | |

### 3.1 Planner (`Planner.swift`)

Deterministic earliest-deadline-first allocation into real free time. `buildDays` (per day: wake from `WakePlanner`,
bedtime = next wake − sleep need, work end = bedtime − wind-down, busy = routines, activities (+buffer), events,
locked blocks, meals; free intervals; study cap and free-time floor from `Beliefs` × `BehaviourPolicy` multipliers ×
today's modifiers for short sleep or low mood) → `buildDemands` → `allocate` → `finish` (wind-down, sleep, free and gap
blocks, warnings, shortfalls). `allocateBatch` runs five passes, each placing with a `Mode`:
1. `placeEarlyOrKept`: work pulled forward (`released`, `margin`) goes today (`.today`); the rest keeps the last plan's
   slots where they still fit (`keepPrevious`).
2. `.normal(span: 3)` (within three days of the earliest start, sessions of one task at least an hour apart), then `.wide`.
3. `placeCrunched` (`.crunch`): free time may be used; work released to later days may start earlier (`Demand.floor`).
4. `borrowSleep`, only within what you chose for the task (`WorkItem.sleepCutMinutes`, `SleepPolicy.allowance`).
5. `displaceOrFallShort`: takes less important work's time, or records the shortfall.

- Tests and quizzes (`isMemoryBased`) become spaced retrieval sessions at expanding offsets before the date; long work
  is paced chunks (`pacedChunks`) released over the days before a buffer, each with a `preferredDay`.
- The allocator plans `TaskProgress.remaining`: the latest time-left answer less work logged since, else the likely
  estimate less logged work; an open task past its estimate keeps a small follow-up session. `EstimateBounds` keeps
  optional low/high totals beside the likely estimate.
- `Planner.planned` keeps the last plan (`PlannerInput.previous`) where it still fits, latest first, so work done early
  frees the nearest session; a fresh plan replaces it only if it squeezes less (`squeeze`: shortfall + sleep +
  free-time minutes). A low-mood or short-night day is lighter only if that adds no squeeze (`lightened`). Work the
  high-estimate run (`conservative`, deadlines within seven calendar days) can only fit with free time, sleep or a
  shortfall is pulled into today's spare capacity (`margin`). `planWithForecast` returns the plan and that run's
  forecast; `AppModel.replan` (App `planning.swift`) logs it as `estimate_forecast`.
- Steps (`WorkItem.step(of:title:minutes:after:)`) take their parent's topics and Not Before and chain through
  `prerequisiteStep`, whether the Box, the task editor / Whiteboard (`TaskApproval`) or refinement adds them; a step is
  planned after the one before.
- Hard work scores into the student's real peak hours (`EnergyModel` alertness × learned hour reliability).
- Block length ≤ `BehaviourPolicy.maxBlockMinutes`; a break (`study.breakMinutes`) follows each block.
- Sessions are titled with the task's name only. No session is shorter than `Planner.minSession` except a leftover; a
  second session of a task on the same day scores much lower; `mergeAdjacent` joins two sessions of a task with only
  a break between. `WorkItem.sessionMinutes` makes every session of a task that long (no halving, no merging).
- `place` scores at most 24 candidate starts per free interval, 15 minutes apart, or spread evenly over a longer
  interval so a whole free day is considered.
- In `.crunch`, work that can only go on one day (due the day it can start) is limited by free time, not the day's
  study cap.
- `FitDecisions` groups shortfalls by project and previews Cut Scope · Move Due a Day · Shorter Meals · Sleep Less.
  Acknowledgement is per deadline and severity band; snoozing lasts until the next day.
- Done or Clear (app or box) removes every untracked session of the task, planned or placed at a time
  (`Sessions.clearPlanned`, `isUnworkedPlan`), so Schedule keeps only what you tracked.
- `PlanEntries.replace` drops a past or running session nobody worked on when the plan moved it (its task is planned
  again, or it's gone from the plan); one whose task isn't planned again stays as planned, not done.
- Errands (`TaskPurpose.errand`: a chore, or a chore/unkinded task whose first word is an errand verb like ask / email
  / print) are filed under Essentials, not study (`CategoryTree.purposeNode`); `NudgePlanner` sends an "At school: …"
  reminder for one planned at school.
- Sleep is only shortened by an explicit decision; the planned night never goes under `SleepPolicy.hardFloorMinutes`.
  Extra work still has to fit before the deadline, around commitments, and within session and quiet-hour limits.
- `Planner.merge` keeps today's past blocks. Block ids are stable hashes (`stableUUID`) so replans don't churn.
- After midnight and before today's wake, the plan still has last night's wind-down and Sleep (`lastNight`, yesterday's
  ids), and `PlanEntries.replace` adds that Sleep even once its start has passed unless a night is logged.
- A past-due task gets no blocks: the Past Due card on Tasks offers Tomorrow (due at the end of tomorrow,
  `moveToTomorrow`) · Done · Drop (swipe right / left).
- `PlanHistory.record` (from `AppModel.replan`, before replacing the plan) snapshots finished days.
- What follows a replan (notifications, the calendar export, alarms, the Live Activity) is `applyPlanEffects`
  (App `plan_effects.swift`); what's scheduled is compared with the last run and left alone when nothing changed.
- Time zones: plans follow the phone's current zone (`AppModel.cal` is `Calendar.current`). The timetable and every
  series are local clock times: after a zone change (`followTimeZone`, also on `significantTimeChangeNotification` /
  `NSSystemTimeZoneDidChange`, foreground and refresh) `Days.rezone` moves each series (not Calendar's, not one-offs)
  so it reads the same on the new clock, then everything is replanned and rescheduled. Notification and pre-AlarmKit
  alarm triggers carry the zone they were made in, so one never fires at the same clock time in another zone.
- DST: day arithmetic is calendar arithmetic (`cal.date(byAdding: .day…)`, `bySettingHour`; windows like "18:00 the
  evening before to 14:00" use `Days.clock`), so school, routines, meals, wakes, quiet hours and nudges keep their clock
  times on the days the clocks change. Sleep is planned as time asleep, so that night's bedtime moves an hour on the
  clock instead (`DSTPlannerTests`).

### 3.2 Learning and beliefs

- `Beliefs` (items + groups, defaults in `Beliefs.priors`: study capacity and free time per kind of day, focus and
  break minutes, meal times, chronotype). Each `Belief`: value, `stated?`, samples, evidence, source, `prior`,
  `bindsTo` knob. Confidence: assumed → learning (1-2 samples) → learned (3+); stated; confirmed when stated ≈
  learned. `effective` = stated until 3 samples. `CapacityLearner.learn`: the 75th percentile over
  `CapacityLearner.window` days, shrunk toward the prior; focus length from finished blocks; lunch and dinner times
  from meals you logged under Food.
- Routines are the first belief group but remain `Routine` structs read from the log (`Routine.fromLog`): `minutes`
  is the median of the samples (`[Int].median`: the upper middle for an even count), else the default; `safeMinutes`
  (80th percentile) for wake planning.
- `CheckIns.derive` turns the log into instants (starts and ends) for the estimators that work on them.
- `LearnedModel`: adherence → `loadFactor`, per-hour reliability, focus minutes, chronotype from free-day sleep
  midpoints (`free_day_midpoints.swift`; `AdherenceLearner`, one finished day at a time).
- `WorkDone.minutes` is the one work-done number: `TimeLog.isWork` time in the resolved log (overlap counted once) plus
  progress told to the box. Used by Review, `DayTotals`, `CapacityLearner`.

### 3.3 Sleep

`SleepNights.build` picks one source per night (most asleep minutes; `inBed` when there are no stages: an iPhone
without a Watch); the longest cluster 18:00–15:00 is the night, other clusters ≥20 min are naps. `HealthDay.merged`
never clears a value (a locked-phone read comes back empty). Nights become `health` Sleep entries (estimates:
`sensor`), which outrank the planned Sleep. Phone use after bedtime becomes sensor Scrolling and moves the planned
Sleep's start. At 10:00, if nothing measured the night: "Slept about 23:20–7:05?" (`TrackPrompts.sleepQuestion`).
A night you logged or corrected (a `you` Sleep entry ≥3 h, `SleepEstimator.yours`) beats Health and every estimate in
`SleepEstimator.fill` (source `checkIns`), so the planner's short-night check uses it, and the phone's sensor night
for that morning is removed. Re-timing a `sensor` or `health` entry (box or entry sheet) makes it `you`, and
`EntryBuilder` never overwrites a `you` entry with its id (sleep, apps, phone after bedtime). A sleep change re-runs
`estimateSleep` (App `sensor_refresh.swift`, markers from `SleepMarkers`) before the replan. A phone-only estimate
under 4 h is no night (a wake-up read as the morning). Sleep need is stored in minutes (`Preferences.sleepNeedMinutes`; the `sleep` setting takes "9", "8.5 h" or "510 min").
