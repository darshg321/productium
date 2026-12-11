# The log, rings, the Now activity and notifications

What happened (`TimeLog.past`) and what's shown and sent from it.

### 3.4 The log and the rings

Every reader of the log calls `TimeLog.past(_ input: TimeLog.Input, in:now:calendar:)`; `AppState.logInput(in:)` builds
the input (entries, day rules, home arrivals from `AppState.homeArrivals(in:)`), so Mixed Home Time and labelled days
are the same in the log, the score, goals, the Box's goal lines and prompts. `AppState.past(in:now:calendar:)` is the
shorthand. It resolves a range: every entry except planned task sessions (they count once started, said done or
confirmed), ranked by `DayEntry.rank`, with Untracked gaps. An Untracked slice of `TimeLog.transitionMinutes` or less
between two productive or essential things (roots School, Work, Essentials, Travel, Sleep; never next to scrolling or
free time) becomes Transition (Essentials › Transition, already confirmed, not editable). After getting home, two or
more short things in a row are one Mixed Home Time stretch; an arrival alone leaves the time unknown.

- `Days.superseding` drops a past planned task session with tracked time over it, a finished planned Sleep under a
  measured night (one sleep a night), and a planned trip or routine (a `plan` entry or unconfirmed series under
  Travel / Essentials) when you tracked the same thing yourself (same category, any Travel counts as the same;
  overlapping or starting within 45 min; ≥3 min or running): the planned "Walk home" and the Walking you tracked are
  one walk.
- An estimated night starts after the last tracked entry in its first half and phone use up to 30 min after it
  (`SleepEstimator`, `awake`). Phone use after bedtime is merged (15 min) and kept from 2 min; a trim never leaves a
  sliver under a minute. Classes and calendar events are fixed (`TimeLog.isFixed`): not in Did These Happen? and not
  asked on the Live Activity.
- A stop under `TimeLog.mistapSeconds` after a start removes the entry ("Cancelled", a mis-tap). Older entries may
  carry `Entry.focus` (1–2): unfocused minutes count half in the Work ring and `DayScore` (`TimeLog.focusWeight`);
  nothing asks for a rating. After you stop unfinished task work, Today asks once how far along it is
  (`TaskProgress.toAsk`, `ProgressAskCard`). A day's earlier ask for a task is capped at the task's whole corrected
  estimate, so shortening a task lowers the Work ring's goal. `TimeLog.focusStats` feeds the insight pass.
- The tracking goal is no untracked waking stretch over `TrackPrompts.goalMinutes` (the Tracked ring's gaps, Goals,
  Schedule's Untracked rows; "What are you up to?" first asks after `TrackPrompts.firstAfter`).
- `RingModel` (Review's Where Your Time Went) sums the log by group and level-2 category: actual minutes, what's still
  planned in the range, the previous period, tracking gaps.
- `DayScore` (`Accountability.swift`) = tracked 30 + work 40 + deadlines 30 − scrolling + on plan (up to 5: the share
  of task work done inside that task's planned sessions; capped at 100). If no deadline was due, its part contributes
  15 points; a dropped task's deadline doesn't count. The scrolling penalty grows with the same minutes and target as
  the Limit ring and caps at −30 at twice that target. Productive work includes category time without a task; the Work
  target is the plan's ask or Study Settings' daily target. Score, rings and the group posts use the same resolved log.
- `DayRings` are three goals that close (Work red, Tracked green, Limit cyan): Work (focus-weighted productive minutes
  vs the target), Tracked (share of waking time that's an entry; closes with ≤5 min missing) and Limit (unproductive
  minutes vs a daily at-most goal, else the taper's limit, else an hour; good when not closed). Same numbers as
  `DayScore`.

`Days.expand` hides planned Sleep replaced by a measured or confirmed night and assumed routines overlapping it.
A confirmed night ends before the next activity logged, and a user log cuts overlapping sensor Scrolling, not
the reverse. The Inbox can also apply `schedule.tidy` to remove duplicate plan blocks and trim sensor entries.

### 3.4a The activity grid and the Now activity

- `QuickStartTemplate.all` (one button per distinction worth comparing: Commute covers walking / the bus / driving as
  aliases, Studying covers homework, and `seedSubjects` adds "<subject> study" under Work › Studying for each class
  subject) seeds the grid (onboarding unticks). Tiles have `origin` (template / you / ai), `symbol`, `pin` (a slot),
  `edited` (you renamed / recategorised / pinned: the AI leaves it), `aliases` (titles merged in; `ActivityIdentity.key`
  makes "Get ready" and "Getting ready" one button). `ranked` scores each past start by time of day (σ 45 min), same
  kind of day (school / free + labels; other kinds ×0.25), weekday, place, "after what just ended", halving every 21
  days; ties in template order; pinned tiles keep their slot; `top` = the 3 likeliest (notification actions, the Now
  activity, gap answers).
- `GridTidy`: the insight pass's `grid` lines (add / merge / rename / hide) become `InsightChange.grid` in the
  `ChangeLog` (own cap a run), refused for pinned or edited tiles, a full grid, or hiding one used in 30 days.
- `NowActivity.card` picks one card, first that applies: running > paused > question > automatic log (a sensor log
  going on or ended within `NowActivity.autoShownFor`: Delete · Keep) > untracked (≥ `NowActivity.untrackedAfter`
  min, awake, outside quiet hours) > assumed (a series occurrence now: "Still at School until 15:00?", with `then` =
  untracked from its end, shown once stale) > leave for school (within 30 min) > up next. When fixed time
  (`TimeLog.isFixed`) follows within 10 min, `then` is that class instead ("Lunch, then more until 15:00", `fixedRun`),
  and an untracked card has `until` = the next fixed start with that class as `then`, so the Lock Screen never asks
  "What are you doing?" in class. A kind shows only when its severity is Live Activity. One row of controls at most
  (`NowActivity.controls`: the card's buttons, else mood, else starts).
- The app mirrors it into `NowAttributes` (`Shared/now_activity_attributes.swift`) and the widget draws it; buttons
  are `NowActionIntent(action:)` (`Shared/now_activity_intents.swift`) run in the app (`AppModel.nowAction`; actions
  are `NowAction`). Synced after every replan and on going inactive; updated in the background only when an activity
  exists. Starts and renewals happen when active; a failed start is retried when the scene next becomes active. iOS
  ends it at 8 h.
- Pause (`PausedSession`, `AppState.paused`: the entry ends at the pause; Resume starts it again with the time left;
  Stop clears it; nothing about it is sent while paused) is on the running row, the Live Activity and the session-end
  notification. A running task session's card counts down to the planned session's end (`NowCard.ends`), says what's
  next, and has Done · +15 · Stop. Up Next and the untracked card offer the next most urgent task too (`nextTask`).
  `NowAttributes.ContentState.busy` shows "Sorting categories" etc. while Claude works in the background
  (`AppModel.busy`, `BusyJob`; also on Today's date line, `AppModel.aiWorking`).

### 3.5 Notifications and prompts

`PromptSettings` (`Preferences.prompts`) gives each `PromptKind` a `Severity` (off, quiet, Live Activity, notification,
alarm; any kind can be any). `effective` turns Alarm into a notification without `Integrations.alarms` ("Alarms
Allowed"); a Live Activity prompt isn't sent as a notification. `NudgePlanner.plan` and the app's final list
(`NudgeFilter`) are filtered by it; `NudgePlanner.alarms` rings bedtime / leave / missed start only when set to Alarm;
the wake alarm when `.wake` is Alarm; any other notification whose kind is Alarm also rings
(`PromptSettings.alarms(from:)`, `PlannedAlarm.Kind.prompt`). `NudgeSettings` holds only `level` and `arrivingHome`.
Notification ids core plans start with `NudgeID.ownedPrefixes`; the app replaces all of them on each schedule (one at
a time), only when the planned set changed, and clears them when notifications are off. The box sets one with
`prompt.<kind>`; rule mutes are `NudgeMute`.

`NudgePlanner.plan`: task starts (first step · minutes, what it leads to), one lead-up, at most one follow-up (none
while you track something else or while the Live Activity shows), the running session's end (`sessionEnd`,
`SESSION_END`: +15 · +30 · Finish Tomorrow · Done, with the stand-up break after ~85 min of work folded in),
wind-down, bedtime, leave, deadlines, check-in, intentions, the morning brief and Sunday's weekly review. The app
keeps at most `NudgePlanner.dailyCap` a day, least important dropped first (`capped`; alarms aren't counted; sleep and
the morning summary first, and with the Live Activity showing, session starts), and logs what it dropped. Starts and
leave-bys count as on the Live Activity only until it ends (`RunningActivity.showingUntil`, 8 h after it started);
later ones are sent as notifications. There's no expiry notification (Today's alert card warns 2 days ahead).

`TrackPrompts`: "What are you up to?" after `TrackPrompts.firstAfter` minutes untracked, then every
`TrackPrompts.every`; quiet in sleep, wind-down, planned study, before wake and in quiet hours; stops after
`TrackPrompts.maxIgnored` ignored that day; past stretches asked once in the past tense; the top 3 start buttons are
its actions. Nothing is sent for the running entry (the Live Activity and Today show it). Categories and actions live
in core (`NotificationCategory`, `NotificationAction`); copy may invite a reply only with a text field
(`testReplyCopyHasTextField`). Alarms: `AlarmPlanner.desired` = entries' approved alarm alerts (the wake alarm is the
planned Sleep's end, titled "Leave by …" on school mornings) + bedtime / leave / missed start; `AlarmScheduler`
(App `alarm_scheduler.swift`) diffs with the device.
