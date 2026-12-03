# v1.7.7 plan

Source: the `darsh` server backup (exported 2026-12-02 23:48Z, app 1.7.6 build 87), 57 feedback notes and a week of
telemetry. Notes from 1.7.5 and earlier were planned in `plan_v1.7.6.md` and shipped in 1.7.6. That leaves 4 new
notes (A–C), the on-device box removal (D), issues found in telemetry and the log (D5, E–H) and what 1.7.6 left
undone (I). Times are Toronto time.

## A. No "Still tracking?" (3 notes, 1.7.6)

Feedback: "no more still tracking notifications", "still tracking in live activity removes the stop and pause buttons".
Decision (12-02): the question isn't needed anywhere.

Now: `EntryOverrun.estimate` (`overrun.swift:6`) asks at 1.5–2× the usual length. It goes out as a notification
(`AppModel.swift:506`) and replaces the running card on the Live Activity with Yes / Stopped at … / Stopped…
(`NowActivity.swift:150`), dropping Pause and Stop. One fired 22 s before the note: "currently walking since school
ended" at 15:01 started Commute back at 14:46, so the ask was already due.

Work:
1. Remove the `plan.overrun` notification and the Live Activity question (`decorate` in `NowActivity.card`); the
   running card always has Pause and Stop.
2. Remove the in-app overrun prompt and `currentOverrun` / `answerOverrun` / `overrunToEdit`. Keep the `overrun:`
   action as a no-op so buttons on an older activity don't break, and `EntryOverrun` only if something else reads it
   (else delete `overrun.swift`).
3. Tests in `NowActivityTests`: a long-running entry's card is still `running` with pause / stop.

## B. No timer on the Live Activity when paused (1.7.6)

Feedback: "no timer in live activity when paused": while paused, the card shouldn't show a timer.

Now: the paused card has `since: pausedAt` (`NowActivity.swift:170`), so the Lock Screen and Dynamic Island count up
from the pause (`ProductiumWidgets.swift:38, 56, 116`).

Work:
1. The paused card has no `since` / `ends`; the subtitle says "Paused at 19:37". The rings (or mood buttons) take the
   timer's place, and the compact Dynamic Island shows `pause.fill` instead of a timer.
2. Its own symbol (`pause.circle`) so it doesn't look like a running card.
3. Test: the paused card has no `since` or `ends`.

## C. Walk question for a walk already tracked (1.7.6)

Feedback: "live activity asks to confirm walk to school when i had a spare and commute was tracked already anyways".

Telemetry: on 12-02 at 9:33 (leaving home) the card asked about `walk|1796130571`, "walking 8:09–8:22". That's
**12-01's** walk to school, which you'd tracked as Commute 8:08–8:24. `Inference.walks` (`Inference.swift:280`)
looks back to yesterday and doesn't check what's already logged; the question has no day, so it read as today.

Work:
1. Drop a walk (and any inference that proposes an entry) when ≥50% of it is covered by your entries or a confirmed
   plan entry. Check the other kinds (`commutes`, `missingUsual`) use the same helper.
2. Only ask live about today; yesterday's go to Today's queue with "Yesterday" in the question.
3. Test: a walk under a tracked Commute isn't asked; one with nothing logged is.

## D. Every box message goes to Claude (12-02)

Decision: remove the on-device box; always route to the AI.

Why: on 12-02 the local parser (`QuickParse.parse`, `box.local` in telemetry) made 4 of the 4 undone turns: "start cs
club" made "Cs club" (undone twice) where Claude made "CS club", "start cs club activity" a new "Cs club activity",
and "past 20 minutes were meida" filed "Meida" under Other.

Work:
1. `submit` (`AppModel.swift:1493`) and `sendQueued` (`AppModel.swift:1586`) stop calling `QuickParse.parse` /
   `applyQuick`; every message goes through the outbox to `dump`. Remove `applyQuick`, `quickContext` and the
   `box.local` log if nothing else uses them.
2. `QuickParse` stays only for what isn't the box (`QuickParse.stamp`, `endsInTimeWord`, used by Inference,
   QuickStart, BoxSideOps); delete `parse` and its tests' cases that only cover the box path.
3. Offline: the message waits in the outbox (Not sent · Retry) like any failed send; no local fallback. Siri / Shortcut
   sends (`source != .app`) get "Saved, will send when online" instead of a local receipt.
4. Box prompt and evals for what the local path used to catch fast: bare names ("cs club" starts CS club, using the
   existing name and category), typos matched to known titles ("meida" → Media), "past N minutes were X".
5. **"done getting ready" moved your sleep.** It trimmed Sleep 2:04–8:40 (yours) to 7:30. "no don't trim sleep" then
   failed (the box tried to write a Preferences line), and you fixed it by hand in 4 edits. Work: `done X` starts X
   where your last entry ended and never moves one of your entries' edges; a correction right after a turn ("no",
   "don't", "undo that") revises that turn (undo + redo) instead of noting a preference. Eval cases for both.
6. Latency: every start now waits for Claude. The Inbox shows "Sending…" at once (1.7.6 A); check the time for a
   one-line start on the phone, and keep the start buttons for instant starts.

## E. Task steps planned out of order (log, 12-02)

"Uni essay"'s steps (`parentId`) are planned by due date and space only: on 12-02 Proofread & submit (due 12-15)
sat at 21:48 before the drafts; Revise (12-03) came before Send for feedback (12-04); Brainstorm was on 12-02 and
12-03 after Write full drafts. The first step (List the prompts, due 12-02 01:00) went past due and isn't planned.

Work:
1. In `Planner` (around `Planner.swift:378`) steps of one parent go in `createdAt`/due order: a step's sessions start
   after the previous open step's last session.
2. A past-due first step is still planned first (and shows on Past Due), not dropped so later steps jump ahead.
3. Test: three steps with spaced dues are planned in order, and stay in order when the first is overdue.

## F. Live Activity start fails right after opening (telemetry)

`live_activity_failed error=visibility foreground=true` at 8:32 on 12-02, 2 s after a foreground: `applicationState` was
`.active` before the scene was visible. It started at the next change, 16 min later. Work: on `scenePhase == .active`
(`ProductiumApp.swift:28` handles `.inactive`), sync once more after the first frame, and retry once on that error.

## G. Launches and memory (telemetry)

24 launches on 12-02 alone, a `memory_warning` (12-01 22:46) and an `unclean_exit` on 12-01. The export is still 9.8 MB
(`archive` 4.1 MB, `callLog` 4.6 MB, `telemetry` 700 KB, `motion` 143 KB).

1. Cap telemetry in memory (1.7.6 E2): a week is exported, keep 3 days on the phone, the rest in the file.
2. Prune `motion` older than 14 days; `callLog` in backups only for 7 days.
3. `perf` warnings of 18 s – 8 min (`rings-*`, `startButtons` 32 s at 15:33 with the app in the background) can't be main-thread
   time. `notePerf` uses `SuspendingClock`, which runs while the process is suspended. Measure thread CPU time
   (`CLOCK_THREAD_CPUTIME_ID`) and log `foreground` with it, so real slowness shows.

## H. Smaller

1. Questions with no day (C2) also apply to the Inbox questions.
2. Claude's 40k-token day limit was hit once (11-29, a long multi-task message). Raise `darsh` to 80k, or keep it?

## I. Left from 1.7.6

- One grid for Schedule and the Group tab (B4 / G1).
- Renaming the version-named files (G3), as they're touched (the files touched in A, B and D).
- Phone checks: Lock Screen card height with the starts row, the day slide, Group past days.

## Questions

1. H2: raise the token limit? Every message now goes to Claude (D), so the day's use goes up.

## Order and checks

A → B → C → E (core, tests) → D (app, then box evals on Sonnet) → F → G → H → I. `swift test` in
`Packages/ProductiumCore` after each core step, `scripts/test/sim.sh` once at the end. Then DESIGN.md §13 for 1.7.7
and the version.
