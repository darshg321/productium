# Export, backup and restore

Backups in the app are one place: `App/Services/backup_coordinator.swift` (when, where, reading one back), with
`BackupService` (the folder), `ServerBackup` (the server copy) and `ExportService` (what goes in).

## 8. Export / backup (`Export.swift`, `Backup.swift`, `ExportService.swift`)

`AppModel.backupIfDue` runs from the slow half of every refresh (launch, foreground, background refresh, after
pull-to-refresh) and from Back Up Now. A copy is due `BackupFiles.interval` after the last good one (twice a day);
the local and server copies are due independently, and a failed server upload waits an hour before the next try
(`ServerBackup.lastTry`), so offline refreshes don't rebuild the export each time. The export is built once per run
by `ExportService.data`, which gathers what only the main actor can read and encodes off the main thread. iOS decides
when to grant background execution; the next launch or foreground catches a missed check.

- **Folder:** with none picked, the app's own Documents/Backups (Files → On My iPhone, `UIFileSharingEnabled`; kept
  out of the export's `files`; lost if the app is deleted); or a folder you pick (iCloud Drive; `BackupService`,
  security-scoped bookmark in the Keychain so a reinstall can find it). Files are named by `BackupFiles.name`
  (`Productium-<yyyy-MM-dd>-<epoch>.json`; `ProductiumDev-…` from a dev build, so the two never prune or offer each
  other's), the newest `BackupFiles.keep` kept. A failed write is retried after `BackupFiles.retryAfter`, lands in the
  app's own Backups folder meanwhile, and a failing folder no longer counts as a copy (`Recovery.problem`). Onboarding offers "Restore from
  Friday's backup" when the remembered folder has one, else a file picker. Restores go through the migrations (a
  bad element of an array is dropped, the rest restored; a newer backup is refused).
- **Server:** each backup is also sent to the server (`ServerBackup`): zlib-compressed, sealed with AES-GCM under
  SHA-256("productium-backup:" + the API key), `PUT /v1/backup` (the server keeps the newest few per key and can't
  read them). The API key lives in the Keychain, which survives an uninstall, so a fresh install's onboarding offers
  "Restore from Friday's server backup" when there's no folder backup (`serverBackupToOffer`). A new key can't open
  older copies. When it last worked or failed is in standard defaults (`backup.serverAt`, `backup.serverError`;
  Settings → Backup & Restore).

An operator can stage a separate encrypted replacement using
`python -m productium_server.backup_proposal <sha256-of-device-key> <sealed-pbk1>` on the server as its service user.
`GET /v1/backup/proposal?after=<timestamp>` only returns the calling device's pending proposal. Regular uploads don't
replace it. The phone shows when it was staged and requires an explicit accept or decline. Accept saves a local
`Before Server Restore.json` checkpoint before replacing state; decline leaves state unchanged.

One JSON file, `format: productium-export`, `version: ExportBundle.currentVersion` (older formats and states are refused): full
`AppState` (with your feedback), `aboutMe`, `callLog`, `appDefaults` (older backups' `sharedDefaults` are still restored), `files` (every file in the container/Documents not otherwise
represented, base64, includes `drafts/` and `last-ai-error.txt`), pending/delivered notifications, permission
statuses, device info, server snapshots. `ExportFiles.keep` decides which files go in and come back (relative paths
only; never Library, Backups/, an absolute path or a `state-*.json` copy). `RestoreDefaults.skipped` are defaults
about this install (`location.askedAlways`, the alarms ledger, a run in progress) that a restore never copies. Telemetry and the call log are trimmed to `Telemetry.exportCutoff` in exports. The app keeps telemetry since
`Telemetry.memoryCutoff` in memory and the rest in `telemetry.json`. API key excluded. A test checks every
`AppState` property is exported (`ExportTests.populated()` must set any new field) and that round-trip is
identical except `exportedAt`. Restore previews, then replaces (saving `state-before-restore.json`, which exports
leave out).

## Reading a user's latest server backup (feedback and telemetry)

Keys are in `~/.config/productium/keys.txt` on pop-os (`<name> <cs_key>` per line). Never print them.

```bash
mkdir -p /tmp/pbk && cd /tmp/pbk
while read name key; do
  mkdir -p $name
  curl -sS -o $name/b.bin -H "x-api-key: $key" https://productium.darsh.app/v1/backup   # newest; /v1/backup/list lists all
  python3 -I - "$name/b.bin" "$key" "$name/save.json" <<'PY'
import sys, hashlib, zlib
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
src, key, out = sys.argv[1:]
d = open(src, 'rb').read()[4:]  # strip "PBK1"
k = hashlib.sha256(f"productium-backup:{key}".encode()).digest()
open(out, 'wb').write(zlib.decompress(AESGCM(k).decrypt(d[:12], d[12:], None), -15))
PY
done < ~/.config/productium/keys.txt
```

`save.json` is the export: `version` / `device.appVersion`, `diagnostics`, `permissions`, and `state` with `feedback`
(`at`, `appVersion`, `text`) and `telemetry.events` (`at`, `area`, `name`, `level`, `detail`). Box messages are in
`box.turn` events; `conversation.turns` is usually empty. `READ_EXPORT=<save.json> swift test --filter MigrationTests`
checks it migrates and round-trips. Delete `/tmp/pbk` when done.
