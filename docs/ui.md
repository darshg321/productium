# UI structure

Views only render and call `AppModel`; logic is in core.

## v2.0 screens (plan_v2.0.md §5.11)

- v2.1 §4.1: five tabs, Today · Schedule · Board (`WhiteboardView(inTab:)`, its web view kept alive) · Tasks · Review;
  on iOS 26 the running session (or the streak and Start Next) is the tab bar accessory, with Pause and Stop; a tap
  opens `RunningSheet` with the full `RunningCard`, which Today shows itself only before iOS 26. Mood sits under the
  streak header from 4 am to noon, at the bottom after. Today's and Tasks' Whiteboard
  buttons are gone. §4.3: a task's Details section (`task_details_section.swift`) and Today's one mention of tasks
  starting soon without details (`DetailsMention`). §11.2: hold the Box's mic to talk (`VoiceButton`, `VoiceInput`:
  on-device speech, audio never kept); the Voice widget and control open `productium://voice` listening.
- Today (`today_view.swift`, `today_budget.swift`): v2.1 §6 the streak and today's XP (`TodayHeader`,
  `today_header.swift`; a tap opens `StreakSheet`: daily goal, commitment, freezes, days off), the running row, the
  Box, one alert at most (the runaway
  question, a setup problem or a deadline's decision, an approval, a question), `BudgetCard` (the one ring with the
  queue: the top item large with Start, then "When You're Ahead"), `GapStrip` (gaps to label: a guess, Choose, In
  Pieces, Not Sure), `CloseDayCard` in the evening (`CloseDaySheet`), then Start / Switch To. `SessionFeelCard`
  follows a stopped task session.
- Review (`ReviewView.swift`, `review_page.swift`) is one page: Am I on Pace (14 days of load, each deadline's
  runway), Where Did the Time Go (this week beside last, a row per course, required against open work, tracked /
  unlabelled / still open, trends by week), What Did We Learn (at most three findings, each with its evidence and one
  Apply), then Goals and Partner.
- Goals (`goals_view.swift`): the overall level and each goal's level and hours; limits apart.
- The Box (`BoxViews.swift`) echoes the message at once and shows the reply as it streams; a local command shows a
  chip with Undo; "Count toward …?" asks before an entry is linked to a look-alike task.
- Group (`group_view.swift`): budget progress, level, closed days and the shared streak; Nudge (a line) and a mute
  per person. Settings lost Goals' second screen and Celebrations.

## 11. UI structure (iOS design language, no custom chrome)

Four tabs (`RootView`): Today · Schedule · Tasks · Review; Settings is behind Review's gear. Day titles say Today,
Tomorrow or Yesterday, else the date; clock and duration text come from core (`TimeText`: "9:05"; `minutesLabel(m)`:
"1 hr 30 min", the one duration format on screen since v2.1).
- **Today** (`today_view.swift`, cards in `today_cards.swift` and `today_next.swift`), top to bottom: the date line
  with what Claude is doing in the background (`AppModel.aiWorking`), the running entry (or a paused session) as one
  row, the Box (compose field and thread: receipts, Approve / Decline, Undo, charts), the alert card (`AlertCard`, one
  at a time: setup problems with Fix · Not Now, Refresh Needed in the 2 days before the build's signature expires,
  then Heads Up deadline decisions, `FitDecisionView`: a deadline from a source (a quote, a file, the calendar) offers
  Ask for an Extension instead of Move Due a Day, which puts a request in the Box for Claude to draft the note and
  moves nothing; `FitDecisions.options`), approvals and inference questions; then "How far along?" after
  you stop unfinished task work (`ProgressAskCard`), from tonight's wind-down on the Tomorrow card (`TomorrowCard`,
  `"tomorrow"`, `TomorrowBrief`: up / leave-by and the first class, what's due with tests first, work planned), Next
  (`NextCard`, `"upnext"`: one recommended task with its reason, how to do the session under it (`NextAction.how`: the
  planner's instruction, else the first step), and up to two alternates; Not Now hides one for the day; a footnote
  with the rest of today's fixed points, `DayAnchors`: "Chem 13:10 · free from 19:40 · bed 22:30"), Start / Switch To
  (`StartList`, `"grid"`), mood (`MoodButtons`, v2.1 §9: four quadrants, energy × pleasantness, then an optional word;
  at most about three a day; a tap re-plans and a toast says what it changed, `MoodReplan.effect`), and Catch Up (`CatchUpCard`, `"gaps"`: untracked stretches and "Did these happen?"). Toolbar:
  Whiteboard (full screen) and Group. Tap the running timer to change when it started (`StartTimeSheet`); long press a
  start button for "5 · 10 · 15 · 30 min ago · Pick a Time".
- **Schedule** (`schedule_view.swift`, the grid in `day_grid.swift`): week strip + the day on an hour grid: Planned
  (left: the plan, series and calendar, overlaps in lanes) and What happened (right: every `TimeLog.past` slice).
  Past = tinted, assumed = paler, planned = dashed, untracked = dashed gray (tap to fill in), red now line. Swipe for
  days, pinch to zoom (`schedule.zoom`), drag an upcoming task session's handles in five-minute steps. Tap a block for
  the entry sheet; long press: It Happened / Everything Until Here / Start / Edit / Didn't Happen.
- **Tasks** (`TasksView.swift`): the Past Due card (Tomorrow · Done · Drop), a smart list with Add Task (`TaskEditor`,
  `task_editor.swift`: with 3+ finished tasks of the kind, "Your last 4 essays took 1.5× your first estimate" and a
  Use button, never applied by itself, `EstimateSuggestion`) and Edit; swipes Done / Start / Clear (asks why,
  `ClearSheet`) / Delete; a task sheet (`TaskDetailView`: first step, steps, the track record as time against
  estimates, Got the Extension for a sourced deadline, which moves the date and keeps the source's date as Extended
  From) with Start / Done / Clear / Delete. Toolbar:
  Whiteboard; Review Whiteboard Selections when the board sent some. The Box adds tasks too.
- **Review** (`ReviewView.swift`): the week's finding, what changed and one optional experiment (`WeekReviewCard`,
  `"week"`), the Weekly Note (`WeeklyNoteCard`, `"note"`: the insight pass's headline, wins, suggestions and patterns, and alarm proposals to
  Allow), Progress
  (`"progress"`: finished tasks and steps toward milestones, `SkillsProgressView`), Over Time (`"time"`: Day / Week /
  Month and Where Your Time Went with how it's known; tap a category for its entries, `DrillSheet`), Goals (`"goals"`,
  each over its calendar week or month), Mood (`"mood"`), Partner (`"group"`). There are no rings, scores, streaks, levels or
  recap on Review.
- **Entry sheet** (`EntrySheet.swift`): how to do a planned task session (`AppModel.sessionHow`), title, times, category picker (+ New), topics, note, place; Yes / No for
  assumed time; delete; "also move similar".
- **Settings** (`settings_root.swift`, one `settings_*.swift` file per screen): Claude (tokens or dollars used today;
  provider, key, AI usage) · Past Prompts | Sleep · Screen Time · Notifications (every prompt kind with its severity,
  Alarms Allowed, how much to interrupt, your alarms) | Goals · Categories · Activities (look-alike names to merge) ·
  Celebrations | Connections · Shortcuts & Automations · Places (where the week or month went by calendar week /
  month, named places) · What Productium Thinks (Changes with evidence and Revert, tidy-ups, routines) · About You |
  Backup & Restore (server recovery, the export folder, export, restore, feedback) · Keeping It Installed. The AI usage
  meter is in Settings' toolbar. There's no Debug or Privacy screen: telemetry and diagnostics are in every export.
- **Board notes**: what's put on the Board goes to the Inbox by itself (`refreshWhiteboard` → `take`, core `BoardNotes`):
  no selecting, no review. On every refresh, on `note` from the page while it's open, and from App Closed. The answer
  (`WhiteboardClient.took`) is the line the page shows under the note. Selections sent by hand still wait in Board Requests.
- **Whiteboard** (`whiteboard_view.swift`, full screen from Today or Tasks): the server's Excalidraw page in a web
  view, one synced canvas per device key; a browser pairs with a one-use code from the phone. Selections sent from
  the board become task approvals (`TaskApproval.save`) the phone reviews; receipts go back to the board. Server side:
  docs/server.md.
- **Group** (`group_view.swift`, from Today's toolbar or Review → Partner): below.
- Colour is never the only cue: each category has a symbol and a word; planned time is faint.

## 11b. Follow-through, good hours and the group

- `AdherenceLearner` (in `Personalization.swift`) reads each finished day once (`LearnedModel.learnedThrough`): every
  planned work session in `planHistory` against the time logged on its task that day (handed out to the task's
  sessions in order, so a different order isn't a miss) → done (≥80%) / partial / skipped → `adherence`, `focusMinutes`.
  The hour learns from how much happened in the session's window (30 min early to 2 h late, `onTimeScore`); work at
  hours nothing was planned for adds success to those hours (`recordWork`). `goodHours()` feeds the planner's
  energy curve and the weekly note's context ("Most reliable hours", adherence).
- Groups: `Leaderboard.swift` (posts, invite links), `group_activity.swift` (`GroupActivity`, `GroupPick`,
  `GroupQuest`) and productium-server's `board.py`. A group is a random id carried by the invite link
  (`productium://join?s=&g=&n=`; groups that name the retired Worker are read as the server,
  `ProductiumServer.current`); each member writes only their own row (random key, SHA-256 stored); rows expire after
  `Board.TTL`. Each member posts a display name and, per day for 7 days, the day's score parts (`BoardDay`) and their
  usual score, when changed, at most every 15 min, with a daily keepalive; nothing is ranked.
- The Group view shows each member's day like Schedule (Planned | What happened, `GroupDayGrid`), what's running and
  their pick: once a day a member picks a task for another (`GroupPickSheet`; the first pick stands), it shows on that
  member's Today with whether it fits, and finished picks fill the group's weekly quest ("N of M picked tasks done").
  Membership shares today's resolved schedule (titles, categories and times; calendar and sensor titles reduced to
  category names), current and last activity, and the day's Planned column. No raw entries, places, notes or task
  metadata. The snapshot uses a member-authenticated endpoint, expires at the member's local midnight, and is deleted
  on leave; writes are rate-limited to one every 30 s per member. The server keeps each member's last post of each day
  for `Board.HISTORY_DAYS` (`GET …/activity?at=<epoch>`), and the Group view swipes back through them.
- Friend quest (`FriendQuests.teams`, groups of 2–4): two members share one quest every week, three share one as a
  team, four pair up each of the three ways in turn; the target is `FriendQuests.perMember` per teammate.
