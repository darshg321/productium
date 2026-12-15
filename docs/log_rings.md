# The log, rings, the Now activity and notifications

What happened (`TimeLog.past`) and what's shown and sent from it.

## v2.0: gaps, levels and three notifications (plan_v2.0.md §5.1, §5.6, §5.9)

- A gap stays a gap. Mixed Home Time, Transition and the Other category are gone (migration step 18); `TimeLog.Input`
  is `{entries, book}`. A gap is labelled in one tap, in pieces (`gap_pieces.swift`: dividers, "shower 20, dinner 30,
  then asic", a guess from what you usually do then) or left Unlabelled on purpose (`CategoryTree.unlabelled`, never
  counted as free time). `TimeLog.tally` gives tracked / unlabelled / open minutes.
- Phone use inside a class, a trip, sleep or a running entry is an overlay (`TimeLog.overlays`): it takes none of
  that block's time and still counts against the limit. Sensed messaging under 10 minutes isn't logged.
- An entry left running far past any plausible length is ended (`runaway.swift`); the real end is asked once.
- Close the Day (`close_day.swift`; v2.1: the evening deck, sensing.md): what's still open is labelled or left Unlabelled, mood, energy and one optional
  line are kept (`DayLedger.reflections`), and the day is stored as closed (`DayLedger.closed`).
- Levels (`levels.swift`): 1 XP is one minute of tracked work. `Levels.refresh` keeps each day's hours in
  `AppState.ledger.days` (re-read only when that day's entries change); each goal that is time to put in is a skill
  (`Levels.skills`), with an overall level, milestones at fixed hours, and small capped bonuses shown apart
  (`Levels.award`). v2.1 §6.1: the streak counts lit days (`DayLedger.lit`): one real thing lights a day
  (`Streaks.LitBy`: `Streaks.litMinutes` of work, a queue item done, `Streaks.queueItemDone`, or the day confirmed).
  A day is settled three days on (`Streaks.settle`): a missed one is repaired by double the minimum within
  `Streaks.repairDays` (`DayLedger.repaired`), else a freeze (one per six hours of work, `Streaks.maxFreezes` held)
  keeps it; planned days off (`DayLedger.daysOff`) keep it without counting. A gold flame when no freeze or repair was
  needed (`Streaks.isPerfect`); a commitment (`DayLedger.streakGoal`, `Streaks.goals`). The daily goal is
  `Preferences.dailyWorkTarget` in XP (`DailyGoal`: Casual 30 · Regular 60 · Serious 120 · Intense 180; low energy or a
  rough day asks three quarters, `DailyGoal.today`); today's XP is `Levels.today`; a stopped work session pops
  `Levels.sessionLine`. The group's progress posts lit days (in its `closed` field).
- v2.1 §6.3: three daily quests from your own data (`DailyQuests.make`, the same three all day; `status`), each a
  bonus (`XPBonus.Kind.quest`, keyed by the quest) and all three a small extra; game bonuses have their own cap.
  §11.3: a night on target (in bed within `SleepGame.onTimeMinutes` of the planned bedtime, asleep what you need) lights
  `DayLedger.sleepLit`: the sleep streak, the Sleep skill and "Sleep +30", kept apart from work XP. §11.4: terms typed
  once (`Preferences.terms`) are seasons (`Seasons.recap`: season XP and level, hours per skill, best week, longest
  streak, badges; the last two weeks are exam season with a review quest). Review shares the week as an image.
- Notifications (`NudgePlanner.plan`): Morning at wake (silent: the budget and the first item, and how you feel with
  the four mood quadrants as its buttons, `NotificationCategory.morning`; just the mood on a day with nothing asked),
  Free Now once a day (when a free window opens with budget left and nothing running; `PromptLog.freeNowAt`), Close
  the Day at wind-down, and a deadline only when it needs a decision. Bedtime and leaving (Live Activity by default)
  are pushed unless an activity is up to show them (v2.1: there usually is none). Lead-ups, session end, still-up,
  daylight, if-then reminders and Welcome home are gone.
  `PromptKind.shown` is what Settings lists. The daily cap counts deliveries (`PromptLog.sent`).

### 3.4 The log and the rings

Every reader of the log calls `TimeLog.past(_ input: TimeLog.Input, in:now:calendar:)`; `AppState.logInput(in:)` builds
the input (entries, day rules), so labelled days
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
- v2.1 §8: no Live Activity is the normal state. `NowActivity.make` picks a card only while it changes what you'd do
  in the next minutes, first that applies: a work session running (`NowCard.xpBefore` / `xpGoal`: the widget fills
  today's XP toward the goal live) > paused > a class ending within 10 min into free time with work left ("Chem ends
  in 8 min", Start the top item; `then` = Free Now) > leaving for school (within 20 min) > bedtime (within 30 min) >
  Free Now (for 15 min after the queue's first free window opens, `NudgePlanner.queueForecast`). Leave, bedtime and
  Free Now show unless their prompt is Off. iOS starts an activity only from the app or an intent, so each of these is
  also a push. Questions, untracked and assumed time, automatic logs, up next, the rings, mood and starts are gone.
- The app mirrors it into `NowAttributes` (`Shared/now_activity_attributes.swift`) and the widget draws it; buttons
  are `NowActionIntent(action:)` (`Shared/now_activity_intents.swift`) run in the app (`AppModel.nowAction`; actions
  are `NowAction`). Synced after every replan and on going inactive; updated in the background only when an activity
  exists. Starts and renewals happen when active; a failed start is retried when the scene next becomes active. iOS
  ends it at 8 h.
- Pause (`PausedSession`, `AppState.paused`: the entry ends at the pause; Resume starts it again with the time left;
  Stop clears it; nothing about it is sent while paused) is on the running row, the Live Activity and the session-end
  notification. A running task session's card counts down to its share of today's queue (`NowCard.ends`), says
  what's next, and has Pause · Done · Stop.
- v2.1 §7: Home and Lock Screen widgets (`Widgets/home_widgets.swift`): Streak, Today (XP ring, the top item with
  Start, a running timer with Stop) and Mood (the four quadrants, logged without opening the app). Streak and Today
  read `WidgetSnapshot` (`Shared/widget_snapshot.swift`), written to the App Group by `AppModel.writeWidgetSnapshot`
  on each Now sync; the group's name is read from the embedded profile (the signer names it
  `group.<app id>.<team id>`). Without one they say to open the app.

### 3.5 Notifications and prompts

`PromptSettings` (`Preferences.prompts`) gives each `PromptKind` a `Severity` (off, quiet, Live Activity, notification,
alarm; any kind can be any). `effective` turns Alarm into a notification without `Integrations.alarms` ("Alarms
Allowed"); a Live Activity prompt is sent as a notification unless an activity is up to show it (`liveUntil`). `NudgePlanner.plan` and the app's final list
(`NudgeFilter`) are filtered by it; `NudgePlanner.alarms` rings bedtime / leave / missed start only when set to Alarm;
the wake alarm when `.wake` is Alarm; any other notification whose kind is Alarm also rings
(`PromptSettings.alarms(from:)`, `PlannedAlarm.Kind.prompt`). `NudgeSettings` holds only `level`.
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
