# Scrolling, Screen Time, places and inferences

What the phone notices.

## v2.1: autopilot (plan_v2.1.md §2, §5, §11.1)

- The confidence ladder (`autopilot.swift`): what you said and fixed time are final; a sensed entry carries
  `Entry.confidence`; at `Autopilot.strong` or more it's logged, under it it's a draft (`Autopilot.isDraft`; app
  sessions are `Autopilot.appConfidence`), unless a rule you set covers its title. Inferences in the ask band that only
  add time are logged as drafts; the rest wait in `InferenceState.pending` for the deck. Nothing is asked by
  notification or on Today.
- The evening deck (`EveningDeck.cards`, App `deck_actions.swift`, `CloseDaySheet` in `evening_deck.swift`): weak
  sensed time, waiting inferences and gaps (with `GapPieces.candidates`: usual here, usual at this hour, often), oldest
  first. Correct (swipe right) confirms (and learns the title's category), Fix relabels (a rule when only the category changed), Not
  Sure leaves it unlabelled. Gaps under `Autopilot.betweenMinutes` between two things aren't cards. Confirm Today
  turns what's left into guesses and closes the day; after midnight yesterday's are guessed too (`guessGaps`,
  sensor entries noted "guessed").
- The reality check (`reality_check.swift`, App `check_actions.swift`): one random waking minute a day
  (`RealityChecks.time`), sent with autopilot's guess and two likely answers (`PromptKind.realityCheck`); the answer
  is compared with what the log had for that minute (`RealityChecks.autopilot`) and Review shows the accuracy per
  source. A different answer is logged from that minute.
- The laptop (`scripts/desk/productium_desk.py`, a systemd user service on pop-os, X11): a screenshot of the window in
  front every 2 minutes (`SLOT`), with the windows that were in front (sampled every 5 s with idle time from the X
  screensaver extension; no input while the app in front plays audio is watching, not away, so it counts as passive
  time) and the pages Firefox visited (copies of every profile's `places.sqlite` under `~/.config/mozilla/firefox`).
  Your rules (config `rules`) label a slot first, then Claude (`claude_key` in its config, three slots a call), which reads
  the screenshots and picks the open task they belong to, else names the project or topic, never the app. Screenshots go
  to Claude only and are kept 7 days in `~/.cache/productium-desk`. Slots wait up to `LABEL_WITHIN` when Claude can't
  be reached, then get the site's or app's name.
  Slots of the same task (or name) are one stretch that keeps growing (`follow`): a single slot of something else in
  between is a detour and counts to the task, a second one means you moved on, from when you did; a pause up to
  `SAME_STRETCH` continues it. A jump in the clock is the laptop suspended and is never counted.
  Each goes to the server as a card (desk server routes, server.md) and the
  phone applies them on every refresh, the background one included (`AppModel.pullDevices`, first, before the backup and the Claude passes; `DeskCards.apply`: `sensor` entries noted "laptop · <focus>",
  logged at `Autopilot.strong`, else drafts). Drifting or passive laptop time inside a work session earns no XP
  (`DeskCards.drift`). A desktop notification after 10 min of drift in a work session. The phone's planned sleep is
  believed only when nobody touched the laptop.
  It starts at login from `default.target` and waits for the desktop itself: Plasma here never reaches
  `graphical-session.target`, which had left it dead after every reboot. Setup is one line from the Board's menu
  (Track This Laptop → `/whiteboard/desk.sh`), again to update; from the repo, `scripts/desk/install.sh`. A laptop quiet
  for 3 to 7 days is a setup problem on Today (`SetupProblems.laptopQuietDays`).
  `productium-desk status | pause 30m|1h|tomorrow | resume | test` (labels 30 s, sends nothing). Tests: `python -m pytest scripts/desk`.
- Triggers (`phone_triggers.swift`, `PhoneTriggerIntent`): charger at night and Sleep Focus start Sleep, home or
  school Wi-Fi ends the trip. Each automation's last run is kept; one quiet for 3 days is a setup problem on Today.

- Refresh can't hang on a sensor (`callback_timeout.swift`, `awaitCallback`): CoreMotion activity (60 s), pedometer
  (15 s, one `CMPedometer` kept for the app's life: a freed one never calls back) and Reminders (15 s) give up instead
  of waiting forever. A refresh still running after `AppModel.refreshStuckAfter` is logged (`refresh_stuck` with its
  `refreshStep`) and left behind so the next one runs; `refresh_done` (debug) marks one that finished.

## v2.0: one commute, phone time as an overlay (plan_v2.0.md §5.1)

- The trip to and from school is one activity, "Commute" (`Commute` in `school_commute.swift`), whoever recorded it:
  the planned routine, an arrival at the geofence, the walk, or an estimate. `SchoolCommute.record` keeps one each way
  a day; a seen trip replaces an estimate. When nothing saw the trip, `SchoolCommute.estimate` logs the learned length
  from the real departure (marked estimated, and never learned from). Location status no longer gates either path.
- Sensed phone use inside another entry is an overlay (`TimeLog.overlays`); in a gap it is the activity.

## 6. Scrolling and Screen Time

- Shortcuts drive `Friction` (App `scroll_friction.swift`, decisions in core `ScrollFriction`; App Intents: Pause Before Scrolling / Should I pause? / Closed a
  Distracting App / Probably Stopped Scrolling / plan queries). `ScrollLog` (`Scrolling.swift`, stored in
  standard defaults) keeps `ScrollSession{app, openedAt, endedAt, endSource, confirmedUntil, checkInAt}`. Opening a
  scrolling app ends another's session; other signals end it (`closed`, `otherApp`, `productium`, `lockProxy`:
  charger/alarm/Focus, `checkIn`, `checkInIgnored`, `estimated`). A session with no end is credited the median (`[Int].median`, the upper
  middle) of that app's observed sessions (prior 8 min, cap 30), marked estimated. `calibrate` stores per-app over-count
  factors from screenshots ("Shortcuts over-counts Instagram ~1.4×").
- Every app by name (iOS 27.2 and later): the App automation gives the app's name when it opens and, since 27.2, when it
  closes, so one pair covers them all: **App Opened** and **App Closed** with App set to the automation's App variable
  and no Kind (`AppKinds.realName`, `AppKind.of`: your scrolling list, then messaging, else Other Apps). App Opened also
  brings the pause for scrolling apps (Settings → Screen Time, on by default). The guide shows this pair
  (`Recipe.everyApp`, `Recipe.namesApps`) with a live check (`HeardApps`, `ScrollLog.lastNamed`). iOS 27 has no
  Automation tab: a shortcut holds its automation, which travels with a shared shortcut, switched off
  (`Recipe.inShortcuts` words the steps). No API adds an automation for you. App Closed also pulls the Board's notes and
  the laptop's time while Productium is closed (`pullInPassing`).
- Screen time by kind (before iOS 27.2): Shortcut Input doesn't pass the app's name, so time is counted per `AppKind` (Scrolling, Messaging, Video, Games, Other Apps) from a pair of
  automations per kind: "App is opened" → **App Opened** (`AppOpenedIntent`, Kind, optional App) and "App is closed" →
  **App Closed** (`AppClosedIntent`). For scrolling apps the open side is Pause Before Scrolling (its Kind parameter,
  default Scrolling). `ScrollLog.opened(_:app:at:)` ends whatever was open and starts that kind's session (`ScrollSession.kind`;
  the same kind already open, or the pause's opening within 15 s, is the same stretch); `closed(_:app:at:)` ends it only
  when the open session is that kind. Unnamed sessions are called by the kind's title. `AppKinds.category(…, kind:)`:
  your own filing first, then Scrolling (a named scrolling app still gets Scrolling › the app), Scrolling › Video /
  Games, Messaging, or no entry for Other Apps. Older sessions without a kind count as scrolling when they were
  (`countsAs`). Settings → Screen Time lists the automations and, per kind, when it last opened and closed
  (`lastHeard`). The old "Opened an App" still logs a typed name; a run without one is remembered (`appLiteralSeen`)
  and Settings says to delete it. If legacy actions arrive without any category action in the last 24 h, Setup
  Problems links to the new guide. A pause with no kind still records Scrolling. Legacy Screen Time screenshots (no longer captured): OCR rows that are a stray time or symbol aren't apps
  (`ScreenOCR.isAppName`); a reading whose apps add up to over 24 h is refused. `EntryBuilder.apps` writes sessions as
  `sensor` entries (assumed until confirmed; anything told wins) on every open / close / stop intent and on
  foreground. `screenDays` gives each finished day its apps and kinds (a total once a non-scrolling kind is logged);
  sessions are kept 35 days (`prune`).
- `ScrollingApps` (`ScreenTime.swift`): `state.scrollingApps` decides what counts; defaults social/video/games on.
  `ScreenDay.recomputed`, `addsUp`, `mismatch`, `merged(with:)`; `ScreenReceipt` formats receipts.
- `ScreenTaper` runs only when you set a scrolling limit goal (`scrolling_goal.swift`): the first week measures (the
  baseline is the median day); then the limit drops ~10% a week toward a goal derived from it (Mondays, held after a
  tough week).
- There is no app blocking or Screen Time API use (needs a paid account, docs/paid_account.md): Shortcuts and screenshots only.

## 7. Places, signals, inferences

- GPS (`LocationNeed.decide`, `location_need.swift`; App `applyLocationNeed` after every replan, on a visit, a geofence
  exit, a saved point and when a window lapses). Continuous, first match: a running Travel entry; within 20 min of
  leaving a place (a visit's departure or a geofence exit) and not at one yet; then, unless asleep (planned Sleep or
  wind-down, before the planned wake, 23:00–6:00), a Travel entry or planned trip from 15 min before it to its end
  and a leave-by ±15 min (both not once at school), school's end −10 / +30 min (not at home), and a running entry at no
  known place (to find where it is). Everything else pauses to significant changes: asleep, at school before
  dismissal, at home with no trip or leave-by near, a running entry at a known place, nothing planned. A window runs
  continuous updates at most `LocationNeed.capMinutes` (`LocationSession`, from its first start) and never past its
  end; iOS pausing updates (you stopped) ends them too. Visits and geofences wake it up again.

- `LocationService`: visits, significant changes and the Home / School geofences always (Always permission, `location`
  background mode); continuous GPS (50 m apart, with a `CLBackgroundActivitySession`) only while `LocationNeed` says
  moving is plausible (below); coarse points ≤1 per 5 min into `LocationTrace` (fixes failing `TracePoint.isUsable`, worse than 200 m, are dropped;
  kept 180 days), reverse geocoding
  to name new places (a landmark iOS knows there, else the street address; never the nearest business). `PlaceBook.cluster`
  (150 m, centre = mean of its visits); names: yours > what you logged there (≥3, ≥60%) > the address. Settings → Places
  lists every place with where its name came from and ranks them by time over the calendar week or month; tap to
  rename. Open visits are bounded by the next arrival or
  a reliable trace point outside their radius. `EntryBuilder.places` uses the most overlap, but Home evidence
  wins for Sleep or overnight entries.
- `Signals.make`: visits, motion spans, pedometer counts per walk, pickups, the charger, alarm stops (the alarm's Stop
  runs `AlarmStoppedIntent`), workouts, Health nights. `InferenceEngine.run`: plan vs reality ("You're at home, but
  school's on until 3. What happened?" Sick · No school today · Skipped), left early, missing the usual, walks
  (cadence → band), drives, wake (first of alarm stop, Health, first pickup, unplug, first movement), arrival (a place
  where one activity dominates), workouts. Bands: ≥0.8 logs itself as `sensor` time, ≥0.5 asks (one at a time,
  contradictions first; a Today question card and a notification with one-tap answers + one text reply), else a hint.
  `InferenceLearner`: 5 yeses move a kind up a band, 3 noes down. Answers go through the box's applier (`InferenceEntries` builds the entries).
