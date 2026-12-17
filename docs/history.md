# History

How it got here, by version. Current behaviour is in the other docs; this is only the record.

## v2.1 (autopilot and a game worth playing: `plan_v2.1.md`, in progress)

**Phase 1, front and centre (schema 21)**
- The streak counts lit days: 15 minutes of work, a queue item done or the day confirmed lights one, with a flame
  animation; repair within two days, two freezes, planned days off, a gold flame, a commitment (7 → 14 → 30 → 100).
- A daily goal in XP (Casual · Regular · Serious · Intense) leads Today with the streak (`TodayHeader`); a stopped
  work session pops its XP; the Live Activity fills today's XP toward the goal.
- The Live Activity shows only when useful (a work session, paused, a class ending into free time, leaving, bedtime,
  Free Now); leave and bedtime are pushed when no activity is up, so there are five notifications a day by default.
  Untracked, assumed and question prompts are quiet by default.
- Mood: four quadrants and a word; the morning notification asks it; a low-energy day asks three quarters of the goal
  and puts light items first, and the toast says so.
- Widgets: Streak, Today and Mood, through an App Group (to be confirmed with Impactor and SideStore).

**Phase 2, autopilot on the phone (schema 22)**
- Sensors draft, you confirm: weak sensed time and gaps (with what you usually do) are drafts, confirmed in the evening
  deck (swipe right / fix / not sure), which replaces Close the Day's form; skipped ones become guesses at midnight.
  Today shows "N drafts to confirm" in place of the gap strip, Catch Up and the question card; nothing is asked by
  notification.
- A daily reality check measures autopilot (Review: right N of M, per source).
- Phone Trigger: charger at night and Sleep Focus start Sleep; home or school Wi-Fi ends the trip; a quiet automation
  shows on Today.

**Phase 3, autopilot on the laptop**
- `productium-desk` (scripts/desk): windows, idle time, Firefox history, rules, then Claude (a screenshot only when the
  text is ambiguous) label each 5 minutes; stretches reach the phone through the server as sensor time or drafts.
  Only tracked results leave the laptop. Drifting inside a work session earns no XP and gets a desktop notification.

**Phase 4, voice and the Board (schema 23)**
- Five tabs with the Board in the middle; the iPad can install it (manifest, icon, offline service worker), the Pencil
  draws while fingers pan, and another device pairs from the page.
- Details after a task is added: 2–4 questions by kind on the Board's Today panel or the task screen; the estimate is
  redone from your own minutes per page or question; Today mentions tasks starting soon without details.
- Hold the mic to say what happened and what's due; the Voice widget and control open the app listening.

**Phase 5, the game wider (schema 24)**
- Three daily quests on Today; studying now with Join and a bonus for studying together; the weekly friend quest with
  prewritten nudges; commitments the group sees, kept or missed; each member's week, season and (if shared) sleep.
- Sleep is part of the game: tonight's target in the deck, the sleep streak, the Sleep skill, a bonus per night.
- Seasons by school term: season XP and level, badges, the recap card, exam season; the week as a shareable image.

**Phase 6, the iOS pass (the Rest split was dropped)**
- Today in the order header → running → one alert → queue → drafts → the Box → quests; the floating tab bar shrinks
  on scroll (iOS 26); "queue" on screen where it said "budget"; Close the Day's nudge points at the deck.
- `scripts/test/screens.txt` walks every screen in light, dark and the largest text size (`appearance`, `textsize`
  test commands) for review; onboarding in four screens and the List/Form restyle wait for that review.
- After the first screenshot run: rows stack at the accessibility text sizes (`AdaptiveStack`); the week strip, hour
  labels, chart axes and the queue ring stop growing where their geometry is fixed; Schedule opens at the current hour
  (its scroll targets all sat at midnight); the queue is titled Queue and doesn't offer Start for what's running; a
  goal's name and progress are kept apart; the Board's empty state has an Add Key action; no "sleep streak 0".
- Darsh's review: one duration format everywhere ("25 min", "2 hr 30 min"; the planner goldens changed only in that);
  on iOS 26 Today drops the running card for the tab bar accessory (now with Pause, and a tap for the full controls);
  mood comes first on Today in the morning.
- Setup in four screens (`OnboardingView`, setup version 6): your week (timetable photo, the server key inline, restore),
  sleep, the group, then widgets + autopilot with the laptop's pairing code last; people already set up see the last
  screen once. Goals come from the two-week suggestion, activities keep their defaults, scrolling apps are in Settings →
  Screen Time, and Keep It Installed is a one-time Today card (`KeepInstalledCard`). Test command `setup N`, with
  `scroll setupend` for the bottom of a screen; `textsize` reaches setup too. The group screen's button says Skip
  until you're in one.
- The Board on the phone (it flashed white, then went black and ignored touches in v2.0): the bundle's names carry a
  content hash (the old `app.js` was served immutable, so a web view kept its first copy for a year); the page has an
  error boundary and reports errors and `ready` to the app; a web process that dies is rebuilt once, then the Board
  says so instead of staying black. CI opens the real Board: `ui-test.yml` `local_server` runs a copy of the server
  with a throwaway key (`scripts/test/fake_upstream.py`) and `scripts/test/board.txt` waits on the page (`board N`).

## v1.9 (cleanup: `plan_v1.9.md`)

No new features: bugs a full read of the code found, dead code removed, one implementation per job, files split by
what they hold, and docs an agent can afford to read.

**For users**
- Data safety: an unreadable or not-yet-readable `state.json` is set aside or waited for, never overwritten with an
  empty state; a backup from a newer build is refused; a failed telemetry read no longer blocks saving. Schema 17
  retires dead fields (`Migrations.retired`).
- Box fixes: `entry change` with `ref@date` edits the right entry; removing a task removes its steps and their
  sessions; reverting a category tidy-up only undoes the newest run; merged or removed categories are remapped
  everywhere (tasks, buttons, goals, rules); a date-only due is the end of that day; "23:00–07:00" ends the next day.
  Steps inherit their parent's topics and Not Before, and Box subtasks chain one after another (`prerequisiteStep`).
- Logged work now counts where `completedMinutes` used to be read (deadline nudges, insight context, Tasks). Mixed
  Home Time is counted by every reader of the log, Box goal lines included. Location fixes worse than 200 m are
  dropped. Places' Week / Month and the Goals card use the calendar week / month.
- Text: clock times read "9:05", not "09:05", in next-action reasons; durations "1 hr 30 min"; day titles say
  "Yesterday". Sleep need "8.5 h" is stored as 510 min. The taxonomy prompt states its real 12-op limit. A median
  of an even count is the upper middle everywhere (routine minutes, typical scrolling, the Screen Time taper's
  baseline).
- Removed: streak, levels, XP, the Box's streak line and the Live Activity flame (milestones stay); pinned charts;
  the Recap banner; the place-naming card. The Weekly Note is back on Review.
- Notifications off clears ours; `intent.` notifications are ours too; two toasts no longer clear each other's Undo.
- Faster and lighter: the planner's forecast is computed in the replan; plan effects (notifications, calendar
  export) are skipped when nothing changed; the export is built off the main thread; backups run only from the slow
  half of a refresh and a failed upload waits an hour. Start Focus goes through the Box's start path; Not Today is
  Finish Tomorrow.
- Server: one auth and body path; an oversized Whiteboard body gets 413 (the page drops it instead of retrying);
  Caddy's Whiteboard cap is 12 MiB; failed Create Task ops can be retried; old pushes, ops and conflicts are pruned;
  a failed Whiteboard build stops the deploy.
- After the cleanup, in the same release:
  - Today: the Next row says how to do the session (the planner's instruction or the first step); one line of the
    day's fixed points ("Chem 13:10 · free from 19:40 · bed 22:30"); a Tomorrow card from wind-down (wake, leave-by,
    first class, what's due, planned work); a mood tap says what it changed. The task editor suggests an estimate
    from your last 3+ tasks of that kind (never applied by itself); the track-record line states times, not drops.
  - A sourced deadline is never moved for you: Doesn't Fit offers Ask for an Extension (a Box draft to the teacher),
    and Got the Extension moves the due date while keeping the original as "Extended From".
  - Data: a save from a newer build shows "Update the app" and is never touched; one unreadable element drops only
    itself, not its whole list; Lock Screen, notification and background actions save before they finish; a Box send
    can't get the app killed in the background; nothing replans or touches alarms before onboarding / first unlock.
  - GPS runs only when moving is plausible (leaving, commuting, travel, near dismissal), capped at 45 min a window;
    plans follow the device's time zone (series keep their clock time; everything replans on a zone change);
    DST-day windows keep their clock times.
  - AI: Hack Club caches the conversation, has thinking headroom, retries a truncated reply with a higher limit, and
    refines on Sonnet; old screenshots aren't re-sent once the cache can't be reused; offline Box evals run in CI.
  - Server and Whiteboard: Caddy logs drop keys and auth headers; a push keeps its valid elements and names the
    refused ones (per-element cap 512 KiB); the page splits pushes, backs off, pauses while hidden, revokes its
    session on Disconnect; sessions lapse after 90 idle days; images are cached by hash. On phones the board opens
    on a locked text tool with a + button for a quick note.

**For agents**
- AGENTS.md is the only always-read file; DESIGN.md became `docs/` (current behaviour only; history here).
- App: `AppModel.swift` split into one extension file per job; App code persists through
  `commit(.save | .replan, log:, toast:)`; `Persistence` lives in `persistence.swift`; backups in
  `backup_coordinator.swift`; server requests through `ServerHTTP`; Settings, Today and Schedule split into
  `settings_*`, `today_view` / `today_cards`, `schedule_view`. Shared: `now_activity_attributes` /
  `now_activity_intents`.
- Core: `BoxOps` split per noun (`box_ops_*`); `Planner` into `planner_days` / `planner_demands`; files renamed for
  what they hold (`ai_response`, `loose_json`, `structured_repair`, `model_text`, `knobs`, `behaviour_policy`, `refs`,
  `event_match`, `routines`, `wake_planner`, `work_done`, `plan_history`, `screen_ocr`, `reminder_mirror`,
  `activity_toggle`); logic moved out of the App into core with tests. One helper per job: `DayKeys.key`,
  `TimeText`, `minutesLabel`, `[Int].median`, `Days.endOfDay`, `WorkItem.step(of:…)`, `removeTask`,
  `TracePoint.isUsable`, the lenient decoder, `ExportBundle` coders. `TimeLog.past` takes a `TimeLog.Input`
  (`state.logInput(in:)`). `Migrations.steps` are named and checked for a contiguous chain.
- Tests filed by module (no per-release files); server tests share `conftest.py`; `smoke.txt` fails on an unknown
  scroll id. CI: one composite action (`.github/actions/app_setup`), `scripts/adhoc_sign.sh`, cached builds; the
  server's port and limits are in `defaults.py` and fill one Caddy template (`site.caddy`); Python pinned in
  `server/.python-version`.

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


## v1.8 (from `plan_v1.8.md` §0 Progress)

Working order: §9 step 1 (stop the noise) → step 2 (trustworthy actual time) → step 3 (resilient plan) → step 4. Nothing is committed yet.

**Done**
- **Recovery (§8 Backups).** `Recovery` + `SetupProblems`: the nag only shows when there's no recent server copy (3 days) *and* no export folder; it opens Backup settings, not a folder picker. Onboarding's iCloud folder page is gone. Settings → Backup & Restore leads with **Server Recovery** status; the folder is an optional **Export Folder** (existing folders kept).
- **Heads Up → one decision per deadline (§4).** `FitDecisions` (`fit_decisions.swift`) groups `plan.shortfalls` by project, says “At the current estimate, you're X short for “Y” by Friday”, and offers Cut Scope · Move Due a Day · Shorter Meals · Sleep Less, each re-planned to say whether it fits. Keep Plan acknowledges per severity band (re-alerts only when worse); Not Today snoozes for the day. The planner no longer emits a warning per step; the remaining notes (short night, heavy day, moved time) moved to Settings → Study → Planner Notes. Box context gets “Doesn't fit”.
- **Sleep is never cut automatically (§4).** `SleepPolicy.allowance` only allows what you chose for that task (`WorkItem.sleepCutMinutes`), hard floor 5.5 h (`hardFloorMinutes`). `WorkItem.mealMinutes` shortens planned meals until that task is due. Settings' “Small Sleep Trade-offs” toggle is gone.
- **Planner honesty fix.** A project step that fell short used to silently drop every later step (no blocks, no shortfall). Later steps are now planned after it or reported short.
- **Meaningful replans (§9.1).** The `replan` event logs `moved` (`PlanChange.moved`: future task sessions added/removed/moved ≥15 min) and `decisions` instead of the full warning text.
- **Notifications (§8).** Defaults: Morning Brief (before planned wake, only today's tasks to keep pace, skipped when none, one stable id per day), Sunday **Weekly Review** at 10:00 (“You spent N hours being productive this week”, the same work total as Review, only once the 7 days are finished, links to Review), your alarms and reminders. Session starts, leave, bedtime → Live Activity; deadlines, check-ins, follow-ups, wind-down, sleep check, daylight, stand-up → quiet. A Live Activity prompt no longer falls back to a push; the repeating running-entry notification is gone. Stored per-kind choices are kept.

- **One activity identity (§3).** `ActivityIdentity.key` reduces each word to its stem (inflection only; similar spelling never merges). Button lookup, the Box's button match, ranking/last use, habits and arrival guesses use it, so “Get ready” starts Getting ready and history under either wording counts once. Schema 15 migration merges duplicate buttons into the edited/pinned one, else the template, else the most used; the other is hidden and its title kept as an alias (entries keep their original words). The planner's routine is now called “Getting ready”. Checked on both real exports: one Getting ready button with “Get ready” as alias.
- **Purpose, not subject (§3, study inflation).** `CategoryTree.purposeNode` + `TaskPurpose`: tests, reading, practice, homework → Studying › subject; essays, projects, applications → Work › Projects; chores and errand verbs (“ask/email/tell …”) → Essentials. Used at capture (Box entry/start/task add/change) and by the refresh refile, which only moves code-chosen filings (yours stay). Box reference evals 48/48.
- **Commute (§3).** While Using fallback records the walk home too (`SchoolCommute.walks`: longest walk ≥5 min starting within an hour after the last class). In the resolver a sensor trip beats sensor app use over the same minutes; phone use alone is still logged and no walk is invented.
- **Automatic logs on the Live Activity with Delete (§3).** New `NowKind.auto` card (after a question, before untracked): the latest unanswered sensor log going on or ended in the last 15 min, “Logged automatically · 15:10–15:30”, Delete · Keep. Deleting any sensor/Health entry (Live Activity, entry sheet or Box) now records a rejection (a skipped mark) so rebuilds don't resurrect it; the Live Activity delete shows “Deleted X” with Undo in Today.

- **Mixed Home Time (§3).** After getting home, two or more short things in a row (each under 15 min) are one Mixed Home Time stretch; a 15+ min activity stays separate; an arrival alone leaves the time unknown. Getting home is a homeward commute's end or a location visit at Home after being elsewhere (`LocationTrace.homeArrivals`, one split stay counts once); `AppState.past` passes it, and the app's log, Week, rings, metrics and group schedule use it. The Box prompt repairs “ate, showered, texted, then math at 6” in one pass.
- **Similar activities and the automatic-log audit (§3, §9).** Settings → Activities lists look-alike names in one category (“Math HW” / “Math homework”) with a preview of how many logs move, Merge · Keep Separate, and Undo for each merge. Automatic logs kept vs deleted over 30 days (`AutoLogAudit`, ≥10 logs); below 95% the app stops adding more on its own.
- **Commute each way (§3).** To school and home from school are learned separately (outliers, plans and deleted trips left out) and What Productium Thinks shows each one's usual range. A trip the phone recorded with its direction counts that way even outside the usual window (staying late). Without Always Location, the walk closest to that direction's usual range is the commute; a long wander or a short hop isn't.

- **Screen Time screenshot capture retired (§8).** The Photos watcher, on-phone OCR, the “looks like homework” offer, the Screenshots toggle and the Photos usage string are gone. Legacy screen-time history and the core parser stay for old data and exports. The Box's op schema no longer offers `screen_time` (an old op still applies); not yet run through the network evals.
- **Logged work now counts, and Today asks how far along after you stop (§4).** Found that logged task time never reduced what the planner still planned (`completedMinutes` was never written; e.g. Hamlet 360 min estimate with 84 min logged was still planned at 360). `TaskProgress.remaining`: your last answer minus work logged since, else estimate minus logged, and an open task past its estimate keeps 15 min until you answer. After you stop ≥10 min of task work (never while it's running, once per session, within 3 h), Today shows **How far along is X?** Just Started · About Half · Nearly Done · Done · Set Time Left · skip. A choice keeps your estimate as the total unless the time taken implies more; a typed time left is used as is; the first estimate is kept (`WorkItem.originalEstimate`, shown in the task). Task rows/detail and the Box context show time left. The focus question remains only for non-task work and no longer sends a notification.

- **Native task editing and estimate ranges (§4).** Tasks can add and edit offline, with due time, Not Before, first action, notes and low/likely/high total minutes. The likely plan still uses the approved estimate less logged work; the conservative run uses the same allocator and checks deadlines over the next seven calendar days. `estimate_forecast` records aggregate likely/conservative shortfalls only; no schedule, history or notification changes from that run. Completion history keeps original/revised estimates and logs actual time without double-counting overlapping sessions on a task.
- **Planner constraints (§4).** Same-day review no longer drops work beyond the first 45 minutes. Not Before after the deadline now reports a shortfall. Overnight commitments block work after midnight; even an explicit sleep cut has to respect anchors, quiet hours and session limits. The planned sleep floor is 5.5 hours even if a saved preference is lower.

- **Source-linked approval, one task writer (§4, §6).** `TaskApproval.save` (`task_intake.swift`) is the only writer for the native editor and Whiteboard selections: source links, deadline candidates with quote/precision/time zone (conflicting dates must be chosen; unsupported quotes are dropped), ordered steps with done-when and ranges, retries return the same receipt, refinements add steps without touching completed ones. Whiteboard (web + `WKWebView`, pairing, review/decline, receipts back to the board) opens from Today and Tasks; Skills tab removed.
- **Week margin (§4).** Work spread over later days now starts earlier when its window can't hold it, instead of a false shortfall (`Demand.floor`, tried only after the window's crunch fails). A low-mood or short-night day is lighter only if that adds no shortfall, sleep or free-time crunch; otherwise today keeps its load with “Hard day, but the week has no room to move work…”.
- **Smallest-neighborhood replanning (§4).** Replan passes the last plan's future sessions (`PlannerInput.previous`); each task keeps them where they still fit, latest first, so doing B before A frees B's nearest session and leaves A's untouched (moved 1 vs 3 in the test). A fresh plan replaces it only when it squeezes less (shortfall, sleep or free-time minutes), e.g. a new urgent task.
- **Pull forward when the week is short (§4).** The high-estimate run now runs inside `Planner.plan`; work it can only fit with free time, sleep or a shortfall is pulled into today's spare capacity (within caps, prerequisites and the mood-adjusted load). With enough margin, today's freed time stays free.

- **Review, progress and partner (§7).** Review leads with one computed finding (sample sizes, thin data said plainly), what changed, one optional experiment and its follow-up; then Progress, the time breakdown, goals, mood and Partner. Progress counts finished tasks and steps toward permanent milestones, any order, never minutes; the old streak and levels are gone from tabs, the Live Activity, onboarding and celebration copy, and a fully tracked day no longer celebrates. Group: full shared schedules, one binding pick a day per member (who picked it, whether it fits, what it counts toward) and a shared weekly quest instead of ranks.

**Next:** Device validation of Whiteboard and Live Activity (needs the phone). Watch `replan` ms: a plan can now take up to ~6 allocation runs (kept/fresh × hard-day × margin), Darsh's median replan was 73 ms on v1.7.13.
