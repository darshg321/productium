# v1.7.5 plan

Sources: the newest server backups, both on app 1.7.4 (build 82):
- `darsh`: exported 2026-12-01 04:49Z, 50 notes (3 new from 1.7.4), telemetry since the 1.7.4 install (~11-30 19:54Z).
- `fei` (`fizz` on the board): exported 2026-12-01 02:33Z, **no feedback notes**. Issues come from telemetry, box
  messages (`box.turn`) and state. Fei is a university student (Waterloo) who logs almost everything after the fact
  through the box, uses no tasks, and has every Health type denied.

## A. Day score that reflects the day (darsh 1.7.4, fei "0 minutes on work")

Feedback: "make day score better reflect productivity, amount of tracking, and amount of scrolling"; fei in the box:
"why do i have 0 minutes on work when i should have hours".

Evidence (the board both phones share):
- fizz: score **100** on 11-27, 11-28 and 11-30 with **work 0**, met 0, missed 0. With no tasks, Work (40) and
  Deadlines (30) come out full, so only tracked % matters.
- darsh 11-30: score 39, work **0**, although "Film Icey reel" (1h 52m) and "Day one of review & development"
  were logged under Work. Work only counts minutes on tasks.

Work:
1. Work minutes = time in productive categories (Work, School self-study, etc.), with task time as part of it, not the only source.
   Focused/Unfocused weighting stays.
2. Work part: against a daily target (the plan's asked minutes if there are tasks, else the learned usual or a
   setting), never full by default when nothing was asked.
3. Deadlines part: when nothing was due, give a neutral share (or spread its weight over the other parts) instead of full marks.
4. Scrolling: a penalty that grows with minutes (per the Limit ring) and counts logged Social media / Scrolling
   entries as well as sensor sessions.
5. Same numbers in `DayScore`, the rings, Review and the leaderboard row. Tests: no tasks + no work ≠ 100; work in a
   Work category with no task counts.

## B. Places: sleep filed at the mall (darsh 1.7.4)

Feedback: "location tracking is not precise enough it categorizes my sleep time in the mall instead of home."

Evidence: the 11-28 and 11-30 Sleep entries have `placeId` = Erin Mills Town Centre (a map place made 11-30 16:32).
`visits` has departure-less visits from 11-23 13:15Z / 13:21Z (and 11-30 14:38Z) at ~43.559,-79.714, near the mall.
`EntryBuilder.places` (`Places.swift:250`) treats a visit with no departure as lasting until `now`, so a week-old
open visit "covers" every later entry. On nights at Home both visits cover the whole sleep, and the tie goes to the
older (mall) one because only a strictly bigger overlap replaces `best`.

Work:
1. An open visit ends at the next visit's arrival (or at the most recent trace point that's outside its radius); only the newest visit can stay open.
2. Overnight / Sleep entries prefer Home when any Home visit or trace point overlaps them.
3. Re-run placing for entries whose place came from a stale open visit (a one-off migration that clears those `placeId`s).
4. Tests: a stale open visit doesn't take later entries; the night at Home stays Home.

## C. Question card shows two "Something else" (darsh 1.7.4)

Feedback: "up at … has button yes something else and an extra something else".
`QuestionCard` (`HomeView.swift:444`) draws every `answers` button (Inference already adds "Something else") and then
its own "Something Else". Tapping the first one resolves with nothing typed (telemetry 11-30 22:04Z
`inference_applied answer=Something else`, and nothing was sent to the box).
Work: drop "Something else" from the button row and keep the one that opens the text field (or the other way round).
Same check for the Live Activity / notification actions.

## D. Schedule duplicates on today (darsh, box "fix the dupes in schedule today", no ops)

11-30: planned Sleep 05:46–12:30 is still there next to the confirmed Sleep 05:46–14:24, a planned Get ready
12:30 sits inside the real sleep, logged Media 21:40–22:04 overlaps sensor Scrolling 21:34–21:55, and "To school"
14:17 starts before the confirmed sleep ends (14:24).
Work:
1. When a real Sleep exists for a night, drop that night's planned Sleep and the routines (wind down, get ready) inside it.
2. Something you log (`source == .you`) trims sensor scrolling it overlaps (and the reverse never happens).
3. A confirmed sleep end can't run past the next thing you logged.
4. The box needs an op for this: "fix the dupes" should be able to remove plan/sensor duplicates (now it answers
   with nothing).

## E. Screen Time automations not migrated (darsh 1.7.4)

After 1.7.4, the phone still sends `OpenedAppIntent app=""` (41 since install), `ClosedDistractingAppIntent` and
`PauseBeforeScrollingIntent` with no category; no new App Opened / App Closed calls at all. So 1.7.4's per-category
time hasn't started yet.
Work: a Setup Problems card ("Your Screen Time automations are the old kind", Fix → the new Shortcuts guide) when
old intents arrive and no category intent has fired in 24 h; the old pause defaults to Scrolling so it still counts.

## F. Fei: categories, quick starts and tasks (from fei's box messages)

- 11-26: "add club activities … washroom … planning/organizing … as tasks you can start from the start dropbox",
  "they don't show up", "i don't see them". The box made categories, then tasks; the start list never showed them.
  Fei then tapped start → done on each to try them, which **closed all three tasks as done** in 2–3 s with 0 minutes
  (`taskHistory` outcome done, actual 0). Fei has no open tasks since.
  Work: the box can add a start button (`quick_start.add`) for a category or title; starting and ending a task
  in under a minute doesn't mark it done (ask, or keep it open).
- "chores studying and rehearsal should all be under work" → worked; "psych should also be under work since it's
  under studying" → no ops; "resumes should be under work" → no ops; a duplicate "free" and "free › Chatting"
  category was made (11-27 05:17Z). Work: a `category.move` op the box can use for "X should be under Y", applied to past
  entries with the same title; don't make a category by its id (`free`) when it exists.
- "log social media from 9 to 9:30" was handled by the local parser as **"Log social media" under Other**. Work:
  strip the verb ("log", "start", "track") from local titles and match the start buttons and categories first
  (Social media → Unproductive › Scrolling).
- "change 12 to 12:30 to commute and 12:30 to current to getting starbucks" kept English class running and made
  Starbucks 12:30–12:38 (local `relabel`). Work: "to current"/"to now" ends at now and the running entry becomes that
  activity (send to Claude if the local parser isn't sure).
- "stop assuming my wind down and sleep i'll tell you" failed (`op_failed`: only the weekly insight pass may write
  Preferences; the rule op was unreadable). Work: allow the box to turn off assumed Sleep / Wind down
  (`prefs.assumeRoutines` and a "don't plan sleep" setting) with an approval, and add the switch in Settings.
- "why do i only have 1 day with 15 min untracked": the box couldn't explain the streak. Work: put the streak days
  and each day's untracked minutes in the box context (and on the streak card).

## G. Claude is down for everyone at once (fei)

11-30 20:43Z–23:10Z every box message failed with "You've hit your 5-hour limit · resets 6pm" (the claude-server
subscription limit, shared by every key), retried 4 times over 2.5 h, then went through. Earlier, TLS failures on
11-28 ended in `outbox_discarded` (the "ok now i'm cuddling" message was lost).
Work:
1. Show the limit in the box ("Claude is busy until 6 pm; your message is saved and will be sent then") and retry
   at the reset time, not on a timer.
2. While Claude is unavailable, run simple messages through the local parser (start X, X from A to B, now Y) so
   logging still works.
3. Never discard an outbox message silently: keep it in the box with a Retry / Delete.
4. Server: per-key share of the subscription so one user can't use up the 5-hour window (claude-server).

## H. Possible lost data after an update (fei, verify)

11-29 20:17Z: "restore today's tasks from what i have been telling you today" and "what happened to the tasks i told
you to add today after the update", then fei re-typed the whole night (0:00–11:30). Entries went from 127 (11-29
06:48Z launch) to 113 (11-30 21:05Z launch). There was an `unclean_exit` at 11-29 05:17Z.
Work: compare fei's six server backups (`/v1/backup/list`) to find which entries went missing and why (the <3 min
cleanup, a replan removing `.you` entries, or a lost draft/outbox at update time). Fix whatever it is and add a test.

## I. Live Activity can't start in the background (fei)

23 `live_activity_failed error=visibility foreground=false` (11-26 to 11-29), only 25 starts. Starting from the
background isn't allowed. Work: when it fails, retry on the next foreground (and on `scenePhase` active), and
update an existing activity instead of starting a new one from background tasks.

## J. Smaller items

- Box: "each is 2 hours" after a task with subtasks did nothing; the second phrasing worked. Add subtasks to tasks
  (darsh: "uni essay … subtasks: waterloo, uoft, …", stored only as a note) so each can be scheduled and ticked off.
- Fei's leaderboard post still went to `productium.duckdns.org` (11-29, cancelled). Check old builds follow the
  move to productium.darsh.app (`ProductiumServer` moved addresses).
- University setup: fei has school days Mon–Fri, wake 6:45 and a "School" category made by the box for a university
  class. Onboarding should ask school vs university and skip high-school defaults (timetable, walk to school, wake).
- Both phones launch cold often (darsh: 13 launches in 7 h on 11-30). Check memory with an 8–9 MB state (jetsam) and
  trim what's kept in memory.

## Order

A → B → C → D (core, with tests) → G → F → E → I → H (investigation) → J. `swift test` in `Packages/ProductiumCore`
after each core step, `scripts/test/sim.sh` once at the end, then DESIGN.md (§3.4 score, places, box ops, status)
and version 1.7.5.

## Already shipped in 1.7.4 (no action)

Corrected sleep wins, pull-to-refresh, per-category Screen Time (needs E), no Transition beside scrolling, no
question during class, Schedule's two columns, tap the timer to move the start, All Feedback, spread-out task work,
Past Due card.
