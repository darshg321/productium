# Scrolling, Screen Time, places and inferences

What the phone notices.

## 6. Scrolling and Screen Time

- Shortcuts drive `Friction` (App `scroll_friction.swift`, decisions in core `ScrollFriction`; App Intents: Pause Before Scrolling / Should I pause? / Closed a
  Distracting App / Probably Stopped Scrolling / plan queries). `ScrollLog` (`Scrolling.swift`, stored in
  standard defaults) keeps `ScrollSession{app, openedAt, endedAt, endSource, confirmedUntil, checkInAt}`. Opening a
  scrolling app ends another's session; other signals end it (`closed`, `otherApp`, `productium`, `lockProxy`:
  charger/alarm/Focus, `checkIn`, `checkInIgnored`, `estimated`). A session with no end is credited the median (`[Int].median`, the upper
  middle) of that app's observed sessions (prior 8 min, cap 30), marked estimated. `calibrate` stores per-app over-count
  factors from screenshots ("Shortcuts over-counts Instagram ~1.4×").
- Screen time by kind: Shortcut Input doesn't pass the app's name, so time is counted per `AppKind` (Scrolling, Messaging, Video, Games, Other Apps) from a pair of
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

- `LocationService`: visits and significant changes always (Always permission, `location` background mode), a
  `CLBackgroundActivitySession` while an entry runs, coarse points ≤1 per 5 min into `LocationTrace` (fixes failing `TracePoint.isUsable`, worse than 200 m, are dropped;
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
