# v1.7.6 plan

Source: the `darsh` server backup (exported 2026-12-01 20:48Z, app 1.7.5 build 84), 53 feedback notes. Notes from
1.7.4 and earlier were planned in `v1.7.4_plan.md` / `plan_v1.7.5.md` and shipped in 1.7.4–1.7.5. That leaves 3 new
notes (A–C below), plus two asked for directly (D, H). E–G come from reading through the app for repeated code, inefficiencies and likely glitches.

## Status (2026-12-01, not committed)

Done, core tests green (456) and server tests green: A, B1–B3, C (+ C5), D, E1, E3–E6, F1–F5, G2 (old intents hidden
from the action list), H1–H5. App, widget and group code is written but only compiles on CI.
Not done: B4 / G1 (one grid for Schedule and Group; a risky refactor without a compiler), E2 (telemetry cap in memory),
E7 (the clock helpers make different formats on purpose), G3 (renaming version-named files), H3's refiling of a
timetable lunch under Meals (the planner now treats an open "Lunch" period as lunch instead).

## A. Inbox says "Not sent" right after sending (1.7.5)

Feedback: "says not sent immediately after sending a prompt to the box, even though it does send".

Cause: `submit` puts every message in the outbox before sending. 1.7.5 changed `DumpBox` (`BoxViews.swift:20`) from
`outbox.stale(now:)` to `outbox.pending()`, which returns every item, including the one being sent. The item is
removed only when `dump` succeeds, so "Not sent … Retry / Delete" shows for the whole Claude call. Telemetry agrees:
20:07–20:18Z, three `box.submitted ok=true outbox=0`.

Related: if a second message is sent while the first is still sending (`busy.contains("dump")`), `submit` returns
false with no error. The draft is cleared because the item is queued, but nothing sends it until the next
foreground or refresh.

Work:
1. `Outbox.pending()` → only items that failed or were deferred (`lastError != nil || retryAt != nil`) or are stale.
   While a message is sending, the Inbox header shows "Sending…" (it says "Reading…" now) and the "Not sent" row
   isn't shown.
2. After `dump` finishes, send anything queued while it was busy (`flushOutbox()` for items with no attempts).
3. Tests in `OutboxTests`: a just-added item isn't pending; a failed one is; a deferred one is.

## B. Schedule navigation (1.7.5)

Feedback: "swipe to past day schedules on group tab, also an animation for swiping through days on schedule, also
clicking the arrows on the schedule to go forward and back a week should bring you to the first day of the new week
rather than the day you're currently on +7".

Work:
1. Week arrows: `WeekStrip.shift` (`WeekView.swift:122`) sets `selected` to the new `weekStart`, not `selected + 7`.
   Swiping the strip does the same.
2. Day swipe animation: `ScheduleView.step` only animates the state change, so the grid redraws in place. Give
   `DayEntryList` `.id(day)` and a `.transition(.asymmetric(insertion: .move(edge:), removal: .move(edge:)))` based
   on the swipe direction (also for tapping a day in the strip and Today). Better: let the grid follow the finger
   while dragging (`offset` from the drag's `translation.width`, then snap).
3. Group tab, past days:
   - Server (`board.py`): `group_activity` keeps one row per member (the latest, with an expiry). Add a day key
     (`grp, member, day`), keep 14 days, `GET …/activity?day=YYYY-MM-DD`. Server tests.
   - App: `GroupActivity` is already a full day (`dayStart` / `dayEnd`). On day change, post the finished day once
     more so its final state is kept.
   - `group_view.swift`: a day picker (same `WeekStrip` or a smaller one) and a swipe on `GroupDayGrid` / the member
     cards, with the same animation as Schedule. Past days show the rings and the full grid, no "Tracking".
4. Share one grid: `GroupDayGrid` is a second copy of Schedule's two-column grid (hour lines, blocks, now line, column
   header). Take the drawing out of `DayEntryList.grid` into a view both use, so zoom, line-up fixes and the swipe
   apply to both.

## C. Mood on the Live Activity (1.7.4)

Feedback: "add mood selection to liveactivity".

`NowActionIntent` takes an action string; `nowAction` (`AppModel+V13.swift:51`) handles them. The notification
check-in already has 😊 / 😐 / 😔.
Work:
1. A `mood:N` action → `logMood(N, …)` (with Health State of Mind as now).
2. `NowActivity` adds a mood card or row: shown when no mood is logged in the last ~4 h and the card isn't a
   question or a session end. Three buttons (😔 😐 😊) or five if they fit (`NowButtons` drops labels at ≥4 buttons).
   After tapping, the row goes away until the next window.
3. Maybe also at the end of a work session ("How did that go?") next to the focus rating.
4. Core test: the card offers mood when none in 4 h and not after one is logged.
5. (asked 2026-12-01) "expand the live notification, and let me start multiple different activities through it":
   title, subtitle and timer share the top row so a second row fits: up to 4 starts from the start row (pinned
   first), on every card but questions and "What are you doing?" (its buttons are starts already). A running card
   gets Pause and Stop instead of one start button. The Dynamic Island shows the same row.

## D. Short gaps don't count against the Tracked ring (asked 2026-12-01)

"don't count gaps under 15 minutes as untracked for the ring".

Now: `DayLog` counts every untracked slice in `untrackedMinutes` (`Accountability.swift:49`). The Tracked ring
(`DayRings.swift:66`), `DayScore.tracked` (`Accountability.swift:145`) and the 80% streak all use that number.
Since 1.7.4, `TimeLog.transitions` only fills gaps of 15 min or less when both sides are productive or essential, so
short gaps next to scrolling, breaks or anything else still count.

Work:
1. `untrackedMinutes` leaves out untracked slices under 15 min (`TimeLog.transitionMinutes`), whatever is on
   either side. They still show as untracked in Schedule (tap to fill), and Transition stays as it is.
2. The ring, `DayScore`, the streak, Review, the leaderboard row and the group rings all read this number, so they
   change together. `trackedClosed` (≤5 min untracked) follows.
3. Tests: a 10 min gap between Scrolling and Work doesn't lower the ring; a 20 min gap counts in full.

## E. Inefficiencies (battery, lag, cold launches)

Evidence: 148 launches in 7 days (10 on 12-01 alone, between 35 foregrounds), so iOS often kills the app in the
background. The state is ~5 MB of JSON (`archive.conversations` 3.7 MB, `telemetry` 650 KB, `motion` 136 KB,
`entries` 125 KB); a backup is 9.3 MB (also `callLog` 4.1 MB).

1. **Every save encodes the whole state.** `AppModel.save()` (`AppModel.swift:164`) encodes and writes ~5 MB, debounced
   by 400 ms. It's called on most changes, including each location trace point (`onPoint`, line 208) and every
   `replan()`, even when the plan hash didn't change (line 400). Work: move `archive.conversations` out of
   `state.json` into its own file (like `ai-calls/`), loaded only by Past Prompts and exports; save trace points
   with the next normal save rather than on their own; skip `save()` in the unchanged-plan path unless something
   changed. Log `storage.save` duration and size in `perf` once a day to check.
2. **Memory / cold launches.** Same move cuts what's decoded at launch and kept in memory. Also cap `telemetry` in
   memory (a week is exported; keep less on the phone) and check `AppState.firstUse` (`AppState.swift:201`), which
   walks every archived turn.
3. **Schedule recomputes everything on each redraw.** `DayEntryList.body` (`WeekView.swift:155`) runs `Days.expand`,
   `TimeLog.past`, the `worked` set (planned × slices) and, in the dialog, `startButtons` on every render. Pinching
   changes `pinch` every frame, so the whole day is rebuilt per frame (zoom lag). Work: memoise the day's rows,
   slices and gaps by (day, log revision, minute) like Today's `memo`, and keep the pinch in a separate view so only
   the grid scales.
4. **`WeekStrip`** works out `Rotation.day` (scans entries) and due dots (scans items) for 7 days on every render.
   Work out once per week and log revision.
5. **`DateFormatter.local`** (`Util.swift:9`) makes a new formatter on every call (45 call sites, several in loops:
   box context, nudges, `TimeLog.clock`). Cache by format + time zone.
6. **Two work-minute counts.** 1.7.5 made the score and rings count productive category time
   (`Accountability.swift:53`). `WorkDone.minutes` ("the one answer", `WorkDone.swift:41`) still counts only
   task and Studying time, and feeds Metrics, Insights, Rewards and `CapacityLearner`. So Review charts, the
   insight pass and learned capacity disagree with the Work ring. Work: one function for both (focus-weighted where
   the ring is), with a test that the ring and `WorkDone` agree.
7. **Clock text in three places**: `TimeLog.clock` (24 h), `Nudges.clock` (12 h by hand), `Inference.clock12`. One
   helper with a 12 h / 24 h choice.

## F. Likely glitches

1. **Old and new Screen Time automations both fire.** On 12-01 the phone sent 97 `OpenedAppIntent app=""`, 36
   `ClosedDistractingAppIntent`, 26 `PauseBeforeScrollingIntent` and one new `AppOpenedIntent kind=video`. The 1.7.5
   Setup Problems card hides once *any* category intent fires in 24 h, so a half-migrated setup never shows it
   again. Work: show it while legacy intents keep arriving (e.g. more than 5 a day), and say which ones are left.
2. **Question card "Something Else" → Send** (`HomeView.swift:455`) resolves the question and submits but doesn't
   clear `other` or close the field. If the submit is queued (A), the text stays and can be sent twice.
3. **Live Activity renewal** (`V12Services.swift:233`): with no `startedKey` saved (fresh install, restore, an
   activity started by an older build) `started` is 0, so the first foreground ends and restarts the activity.
   Treat 0 as "just started" (save it on first sight).
4. **Schedule "Today" button** is hidden when `day` is today, even if the strip shows another week (after B1 the
   arrows change `day`, so check the button shows whenever the strip isn't on this week).
5. **Backup on the main actor.** `backupIfDue` builds the 9 MB backup in `backupData()` and writes it with
   `BackupService.write` (check which parts run off the main actor); on failure it builds the whole backup a second
   time for the server. Reuse the data, and run the write detached.

## G. Repeated code to fold together

- `GroupDayGrid` vs `DayEntryList.grid` (B4).
- `OpenedAppIntent` / `AppOpenedIntent`, `ClosedDistractingAppIntent` / `AppClosedIntent`: the old ones are only for
  old automations. Make them call the new code path, and drop them from the Shortcuts list (`AppShortcut`).
- Version-named files (`AppModel+V12/V13/V16.swift`, `V12Services.swift`, `SettingsV12.swift`): rename by what they
  hold (`AppModel+now_activity.swift`, `live_activity.swift`, …) as they're touched. No logic changes.
- Work minutes (E6) and clock helpers (E7).

## H. Lunch planned every day (asked 2026-12-01)

Now: the planner adds only Dinner by itself (`Planner.swift:277`, from `routines.dinnerTime` / `dinnerMinutes`,
only when school days are set and you haven't put a meal on that day). Lunch is in the plan only if the timetable
has a lunch period. Your one "Lunch" (11-21) was a one-off filed under School, marked open. Your logged meals
("Eating", 7–13 min at 9:05, 11:27, 15:17 and evenings) don't lead to a planned lunch.

Work:
1. Learn `routines.lunchTime` / `lunchMinutes` like dinner: from Meals entries between 11:00 and 14:30. Before there's
   enough data, use 12:00 for 30 min.
2. Plan a Lunch block (`kind: .meal`, `stableId("m", "lunch", day)`) every day, free days too, not just school days.
   Same for Dinner: drop the `!prefs.schoolDays.isEmpty` check.
3. School days: a timetable lunch period is the lunch. File it under Meals, not School, and keep `open` so light
   work can still go there. Don't add a second one.
4. A meal you log near the planned time (±45 min) confirms it, like other planned routines. A meal you add yourself
   for that day replaces the learned one (the `ownMeal` check, per meal rather than per day).
5. `assumeRoutines == false` turns off assumed meals too. A Settings → Sleep-style row for lunch time and length.
6. Tests: lunch on a free day and a school day; a timetable lunch isn't doubled; a logged lunch takes the place of the
   planned one.

## Order and checks

A → B1–B2 → C → D → H → E6 (core, tests) → F1–F3 → E1–E5 → B3–B4 (server + group) → F4–F5 → G. `swift test` in
`Packages/ProductiumCore` after each core step, `server/tests` for B3, `scripts/test/sim.sh` once at the end. Then
DESIGN.md (§13 status for 1.7.5 and 1.7.6, box outbox, Live Activity mood, group days, storage split) and version 1.7.6.

## Still to check on the phone from 1.7.5

The Inbox no longer shows the doubled "Something else", sleep stays at Home, the day score with no tasks, Claude's
5-hour limit message, and the Live Activity starting after a background failure.

## I. Asked 2026-12-01 (done)

- The "combine planned and happened blocks" request was withdrawn.
- Only productive things are suggested (Home's Suggested, Live Activity starts) and planned as habits.
- Recategorising: the taxonomy pass runs on one new title in Other / a broad node / a thin leaf, else daily; it sees
  every recent title and where it's filed; 12 ops; names or paths accepted for ids (12-01's run was refused for bad ids).
- Meals → Food (schema 11), the Eating button → Food with Eating / Cooking / Making food / Preparing food aliases.
