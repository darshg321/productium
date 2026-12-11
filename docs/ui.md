# UI structure

Views only render and call `AppModel`; logic is in core.

## 11. UI structure (iOS design language, no custom chrome)

Four tabs: Today · Schedule · Tasks · Review; Settings is behind Review's gear. The AI usage meter is top right.
- **Today** (`HomeView.swift`), top to bottom: what Claude is doing in the background, the running entry (or a paused
  session) as one row above the Box, the Box (compose field and thread: receipts, Approve / Decline, Undo, charts),
  alerts (Heads Up, Past Due), approvals and the question card; then "How far along?" after you stop unfinished task
  work (`ProgressAskCard`), Next (`NextCard`, `.id("upnext")`: one recommended task with its reason and up to two
  alternates), Start / Switch To (`StartList`, `"grid"`), mood, and Catch Up (`"gaps"`: untracked stretches and "Did
  these happen?"). Toolbar: Whiteboard (full screen) and Group. Tap the running timer to change when it started
  (`StartTimeSheet`); long press a start button for "5 · 10 · 15 · 30 min ago · Pick a Time".
- **Schedule** (`WeekView.swift`): week strip + the day on an hour grid: Planned (left: the plan, series and calendar,
  overlaps in lanes) and What happened (right: every `TimeLog.past` slice). Past = tinted, assumed = paler, planned =
  dashed, untracked = dashed gray (tap to fill in), red now line. Swipe for days, pinch to zoom (`schedule.zoom`).
  Tap a block for the entry sheet; long press: It Happened / Everything Until Here / Start / Edit / Didn't Happen.
- **Tasks:** smart list with Add Task (`TaskEditor`) and Edit; swipes Done / Start / Clear (asks why) / Delete; a task
  sheet (first step, steps, the track-record warning) with Start / Done / Clear / Delete. The Box adds tasks too.
- **Review** (`ReviewView.swift`): the week's finding, what changed and one optional experiment (`WeekReviewCard`,
  `"week"`), the Weekly Note (`"note"`: the insight pass's headline, wins, suggestions, patterns, and alarm proposals to
  Allow), Progress (`"progress"`: finished tasks and steps toward milestones, `SkillsProgressView`), Over Time (`"time"`:
  Day / Week / Month and Where Your Time Went with how it's known; tap a category for its entries, `DrillSheet`), Goals
  (`"goals"`), Mood (`"mood"`), Partner (`"group"`). There are no rings, scores, streaks, levels or recap on Review.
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
