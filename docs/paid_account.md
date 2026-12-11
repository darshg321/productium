# If there is a paid Apple Developer account

Not planned.

## 14. If there is a paid Apple Developer account (not planned; what it would add and simplify)

v1.1 builds for a free Apple ID only. The last paid-capable code is in git history: tag `paid-build-final` (local; push it to keep it on GitHub). If a paid account ($99/yr Apple Developer Program) is ever
available, this is what it unlocks, roughly in order of value.

**Screen Time measured instead of reported (Family Controls; development entitlement is automatic on a paid team.
TestFlight / App Store also need Apple's Family Controls Distribution approval for each target).**
- `DeviceActivityMonitor` threshold events give per-app minutes without screenshots, e.g. one event every 5 min per
  selected app, written to shared storage. Note: `DeviceActivityReport` views can show exact usage, but their data
  can't leave the report extension, so numbers for the planner come from threshold events, not the report.
- `ManagedSettings` shields: real blocking during focus blocks and wind-down. A shield action ("Go back anyway") can
  replace the Shortcuts "Pause Before Scrolling" automation.
- Unlock limits and the `ScreenTaper` daily limit can be enforced, not just suggested.
- **Simplifies (could delete or demote):**
  - the Shortcuts-driven `Friction` session inference: `ScrollLog`, `endSource` guessing, `estimated` sessions,
    per-app `calibrate` factors
  - most of `ShortcutsGuideView`
  - screenshot parsing for screen time (keep only as a fallback)
  - the `syncScreen` merge rules between screenshots, Shortcuts estimates and measured data, which become one
    source
- Needs back: the 4 extensions (Monitor, Report, Shield, ShieldAction), the App Group, `ScreenTimeService`,
  `Shared/ScreenShield.swift`.

**App Groups → widgets, Live Activities, Control Center controls.**
- Home / Lock Screen widgets (now / next block, today's progress) and interactive widget buttons (Start Focus,
  Done) through App Intents.
- Live Activity + Dynamic Island for the focus timer and "leave by" countdown (`Shared/BlockActivity.swift`).
  (Likely doable free (v1.2 M.0a): a Live Activity needs only the widget extension and its own App ID; untested here,
  see §13. The v1.2 build ships the passive running notification instead.)
- Control Center / Action button controls (iOS 18+) for "Tell Productium" and Start Focus.

**Time-sensitive notifications.** Block starts, leave-by and bedtime break through Focus without asking the student
to allow Productium in each Focus. That simplifies onboarding and the Focus recipe in `ShortcutsGuideView`.

**No 7-day signing.**
- **Delete:** `Signature` expiry tracking, the onboarding `keepAlive` page, expiry housekeeping notifications
  (`NotificationService.scheduleHousekeeping`), and the SideStore / Impactor refresh instructions.
- **Distribution:** TestFlight (90-day builds, install with a link) or the App Store replaces SideStore and
  `source.json`.
- **App limits:** no 3-app / 10-App-ID limit, so a UI test runner and extensions are easy to install.
- **CI:** one signed CI job using the App Store Connect API (`scripts/asc.py` in git history registers devices and
  certs from Linux). The free-spec rewrite isn't needed.

**Other capabilities a paid team gets.**
- **iCloud / CloudKit:** automatic backup and sync of `state.json` and about-me across devices. This replaces the
  manual export / import as the main backup.
- **Push notifications (APNs):** the claude-server can wake the app for reliable rescheduling of alarms and nudges
  (helps the v1.1 alarm issues) and deliver server-side nudges.
- **Associated domains:** universal links (shared deep links), and Sign in with Apple for the server instead of a key.
- **Critical alerts** need a further, separate Apple approval. Not expected.

**Unchanged either way:** HealthKit, EventKit, Location, Motion, AlarmKit, App Intents / Shortcuts, background
refresh and local notifications all work with a free Apple ID.
