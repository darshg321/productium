# Planner, learning and sleep

How the plan is made (`Planner.swift`) and what it learns.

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
(modes `.today`, `.normal(span 3)`, `.wide`, `.crunch` (uses free time), then `borrowSleep`, then `displace` low-importance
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
- Errands (`TaskPurpose.errand`: a chore, or an unkinded task starting with an errand verb like ask / email / print) are
  filed under Essentials, not study (`CategoryTree.purposeNode`); `NudgePlanner` sends an "At school: …" reminder for
  one planned at school.
- `place` scores at most 24 candidate starts per free interval, 15 minutes apart, or spread evenly over a longer
  interval so a whole free day is considered.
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
- Routines are the first belief group but remain `Routine` structs read from the log (`Routine.fromLog`): `minutes`
  is the median of the samples (else the default); `safeMinutes` (80th percentile) for wake planning.
- `CheckIns.derive` turns the log into instants (starts and ends) for the estimators that work on them.
- `LearnedModel`: adherence → `loadFactor`, per-hour reliability, focus minutes, chronotype from free-day sleep
  midpoints (`AdherenceLearner`, one finished day at a time).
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
