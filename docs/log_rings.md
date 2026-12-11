# The log, rings, the Now activity and notifications

What happened (`TimeLog.past`) and what's shown and sent from it.

### 3.4 The log, the ring, the forecast

v1.6: `Days.superseding` also drops a past planned task session with tracked time over it, and a finished planned
Sleep under a measured night (one sleep a night). An estimated night starts after the last tracked entry in its first
half and phone use up to 30 min after it (`SleepEstimator`, `awake`). Phone use after bedtime is merged (15 min) and
kept from 2 min; a trim never leaves a sliver under a minute. Classes and calendar events are fixed (`TimeLog.isFixed`):
not in Did These Happen? and not asked on the Live Activity.
v1.5: `Days.expand` drops a planned trip or routine (a `plan` entry or unconfirmed series under Travel / Essentials)
when you tracked the same thing yourself (same category, any Travel counts as the same; overlapping or starting within
45 min; ≥3 min or running): the planned "Walk home" and the Walking you tracked are one walk (`Days.superseding`).
A stop under 3 minutes after a start removes the entry ("Cancelled", a mis-tap; `TimeLog.mistapSeconds`). Entries
rated before 1.9 keep `Entry.focus` (1–2): unfocused minutes count half in the Work ring and `DayScore`
(`TimeLog.focusWeight`); nothing asks for a rating any more. After you stop unfinished task work, Today asks once how far
along it is (`TaskProgress.toAsk`, `ProgressAskCard`). A day's earlier ask for a task is capped at the task's whole
corrected estimate, so shortening a task lowers the Work ring's goal. `TimeLog.focusStats` feeds the insight pass.

`TimeLog.past` resolves a range (callers pass `homeArrivals:` from `AppState.homeArrivals(in:)` so Mixed Home Time is
the same in the log, the score, goals and prompts); an Untracked slice of 15 minutes or less between two productive or essential things
(roots School, Work, Essentials, Travel, Sleep; v1.7.4: never next to scrolling or free time) becomes Transition
(Essentials › Transition, already confirmed, not editable). The tracking goal is no untracked waking stretch over 15
minutes (`TrackPrompts.goalMinutes`: the Tracked ring's gaps, Goals, Schedule's Untracked rows; "What are you up to?"
first asks at 12). `RingModel` sums it by group and level-2 category (actual + a forecast for the rest,
the previous period, tracking gaps). Removed in 1.9: `DayForecast`: the last 4 same weekdays + the last 7 days of the same type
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
holds only `level` and `arrivingHome`. Notification ids core plans start with `NudgeID.ownedPrefixes`; the app replaces all
of them on each schedule (one at a time), only when the planned set changed, and clears them when notifications are off. The box sets one with `prompt.<kind>`.
`NudgePlanner.plan`: task starts (H4: first step · minutes, what it leads to), one lead-up, at most one follow-up
(none while you track something else; v1.5 D1: neither while the Live Activity shows), the running session's end
(`sessionEnd`, `SESSION_END`: +15 · +30 · Finish Tomorrow · Done, with the stand-up break after ~85 min of work folded
in), wind-down, bedtime, leave, deadlines, check-in, intentions. No "How did it go?". D2: the app keeps at most
`NudgePlanner.dailyCap` (8) a day, least important dropped first (`capped`; alarms aren't counted), and logs what it
dropped. v1.7.3: starts and leave-bys count as on the Live Activity only until it ends (`RunningActivity.showingUntil`,
8 h after it started); later ones are sent as notifications. There's no expiry notification (the Home card still warns 2 days ahead). `TrackPrompts`: "What are you up to?" at 12 min untracked then every 30; quiet in sleep, wind-down,
planned study and before wake; stops after 2 ignored that day; past stretches asked once in the past tense; the top 3
start buttons are its actions. Nothing is sent for the running entry (the Live Activity and Today show it). Categories live in core
(`NotificationCategory`); copy may invite a reply only with a text field (`testReplyCopyHasTextField`). Alarms:
`AlarmPlanner.desired` = entries' approved alarm alerts (the wake alarm is the planned Sleep's end, titled "Leave by …"
on school mornings) + bedtime / leave / missed start; the reconciler diffs with the device.
