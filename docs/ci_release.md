# Build, CI, release and install

Workflows, releases and installing on a phone with a free Apple ID.

## 10. Build, CI, release, install

`.github/workflows/ios.yml` builds without a Mac; its header comment is the summary. Pushes that change only docs or
scripts don't run it.
- `core-tests` runs `swift test` on Linux in the `swift:<version>` container, the one place the Swift version is named
  (local runs use the same toolchain, AGENTS.md). `.build` is cached.
- `code-changed` decides whether a device build is needed: on `dev`, when the push changed `App/`, `Shared/`,
  `Packages/` (not package tests), `Widgets/` or `project.yml`; on `main`, when those differ from the last `v*` tag.
  `ios-compile` (an unsigned simulator build, DerivedData cached) runs only when there's no device build to check the
  same code.
- `ios-free-ipa` runs after core tests pass. The quoted `settings.base.MARKETING_VERSION` in `project.yml` sets the
  major.minor; CI uses the highest patch tag in that series + 1, or `.0` for a new series. Change that setting only
  to start a new series. main: creates the `v<x.y.z>` release and updates `source.json`. dev: replaces the rolling
  `dev-build` pre-release (`Productium-dev.ipa`) without a version tag. CI passes the full version as
  `MARKETING_VERSION` and the run number as `CURRENT_PROJECT_VERSION`; unsigned device build, then
  `scripts/adhoc_sign.sh` signs the widget extension and the app (with the HealthKit entitlement) ad hoc. Every build
  carries both icons (`ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS`). `concurrency: release-<branch>`.
- The dev release also has `build-key.txt` (`scripts/build_key.sh`: a hash of the App, Shared, Packages, Widgets and
  project.yml trees, excluding package tests). On a push to main whose key matches it, nothing is compiled:
  `ios-free-ipa` downloads `Productium-dev.ipa` with its key, checks the key again, and makes it the release app
  (`scripts/release_from_dev.sh`: bundle ids, name, URL scheme, icon, version and build number in the Info.plists,
  signed again with `adhoc_sign.sh`); if that fails it builds from source.
- `.github/actions/app_setup` is the one setup every macOS job uses: the app's identity (`BUNDLE_PREFIX`, `APP_ID`,
  `APP_NAME`, `APP_SCHEME`, `APP_ICON`; the dev app is separate), `app.ent` from `project.yml`'s entitlements, and
  (unless `generate: false`) Xcode selection and xcodegen. `ui-test.yml` (the simulator test runner, docs/testing.md)
  uses it too.
- `deploy.yml` runs the server tests (Python from `server/.python-version`) and then deploys the server from the Pi's
  runner (docs/server.md).
- Variable `BUNDLE_PREFIX` (currently `com.darshg321`) forms bundle ids `<prefix>.productium[.extension]`.
- Install (free Apple ID, Linux): `scripts/install.sh` (latest release, or `--dev`, signed with Impactor), or SideStore
  with the source `https://github.com/darshg321/productium/releases/latest/download/source.json` (needs a public
  repo). Free signing lasts 7 days; SideStore refreshes it; the app reads its own expiry (`Signature`). Free
  account limits: 3 apps, 10 App IDs / 7 days, no Family Controls, no time-sensitive entitlement. App Groups: Impactor
  2.7 failed to register one on 2026-11-16 ("not available"); v2.1 adds `group.<app id>` to both targets again for
  the widgets (`app_setup` writes `app.ent` and `widget.ent`, `adhoc_sign.sh` signs each), to be confirmed with
  `install.sh --dev` before a merge. The signers rename it `group.<app id>.<team id>`; `WidgetSnapshot.groupId`
  reads the real name from the profile.
- `UpdateChecker` asks the public GitHub releases API once a day; Settings → Keeping It Installed shows
  version/build and "vX is available".
- Permissions: HealthKit (read sleep/steps/daylight/resting HR/workouts, write State of Mind), EventKit, Location (Always),
  Motion, Notifications, AlarmKit, background refresh.
