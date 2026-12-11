# Build, CI, release and install



## 10. Build, CI, release, install

- `core-tests` runs on Linux. On a release or dev-build run its unsigned device build is the iOS compile check;
  CI skips the redundant simulator compile. `ios-compile` still checks runs that aren't compiling or reusing an IPA.
  The `ui-test` workflow builds while the simulator boots.
- `ios-free-ipa` runs after core tests pass. The next `1.7` patch after `v1.7.6` is `v1.7.7`. On **main**, it releases only when `App/`, `Shared/`, `Packages/`,
  `Widgets/`, or `project.yml` differ from the last release tag. The quoted `settings.base.MARKETING_VERSION` in
  `project.yml` sets the major.minor (e.g. `"1.7"`). CI uses the highest patch tag in that series + 1, or starts
  at `.0` for a new series. Change that setting only to start a new major/minor series.
  main: creates the `v<x.y.z>` release and updates `source.json`. dev: replaces the rolling `dev-build` pre-release
  (`Productium-dev.ipa`) without creating a version tag. CI passes the full version as `MARKETING_VERSION` and the
  run number as `CURRENT_PROJECT_VERSION`;
  unsigned device build; the widget extension, then the app (with the HealthKit entitlement), ad-hoc signed.
  Every build carries both icons (`ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS`). The dev release also has
  `build-key.txt` (`scripts/build_key.sh`: a hash of the App, Shared, Packages, Widgets and project.yml trees,
  excluding package tests). On a
  push to main whose key matches it, `ios-compile` is skipped and `ios-free-ipa` downloads `Productium-dev.ipa` and
  makes it the release app (`scripts/release_from_dev.sh`: bundle ids, name, URL scheme, icon, version and build
  number in the Info.plists, ad-hoc signed again) instead of building; if that fails it builds from source.
  `concurrency: release-<branch>`. Local toolchain: `export PATH=$HOME/.local/swift/swift-6.2.1-RELEASE-ubuntu24.04/usr/bin:$PATH`.
- Variable `BUNDLE_PREFIX` (currently `com.darshg321`) forms bundle ids `<prefix>.productium[.extension]`.
- Install (free Apple ID, Linux): `scripts/install.sh` (latest release, or `--dev`, signed with Impactor), or SideStore
  with the source `https://github.com/darshg321/productium/releases/latest/download/source.json` (needs a public
  repo). Free signing lasts 7 days; SideStore refreshes it; the app reads its own expiry (`Signature`). Free
  account limits: 3 apps, 10 App IDs / 7 days, no Family Controls, no time-sensitive entitlement, App Groups fail in
  Impactor (so none are used: the widget extension takes a second App ID and gets its data from the Live Activity).
- `AppUpdate`: `UpdateChecker` asks the public GitHub releases API once a day; Settings → Keeping It Installed shows
  version/build and "vX is available".
- Permissions: HealthKit (read sleep/steps/daylight/resting HR/workouts, write State of Mind), EventKit, Location (Always),
  Motion, Notifications, AlarmKit, background refresh.
