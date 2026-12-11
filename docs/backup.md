# Export, backup and restore



## 8. Export / backup (`Export.swift`, `ExportService.swift`)

v1.3 H / v1.6.1: twice a day (refresh, launch; `BackupFiles.interval` 12 h, the day's file is replaced)
`AppModel.backupIfDue` writes the export to a folder: with none picked, the app's
own Documents/Backups (Files → On My iPhone, `UIFileSharingEnabled`; kept out of the export's `files`; lost if the app
is deleted); or a folder you pick (iCloud Drive; `BackupService`, security-scoped bookmark in the Keychain so a
reinstall can find it), `Productium-YYYY-MM-DD.json`,
newest six kept (`BackupFiles`). Onboarding offers "Restore from Friday's backup" when the remembered folder has one,
else a file picker. Restores go through the migrations.
v1.6.1: each backup is also sent to the server (`ServerBackup`, App): zlib-compressed, sealed with AES-GCM under
SHA-256("productium-backup:" + the API key), `PUT /v1/backup` (the server keeps 6 per key and can't read them). The
API key lives in the Keychain, which survives an uninstall, so a fresh install's onboarding offers "Restore from
Friday's server backup" when there's no folder backup (`serverBackupToOffer`). A new key can't open older copies.
When it last worked or failed is in standard defaults (`backup.serverAt`, `backup.serverError`; Settings → Backup).
Local and server copies are due independently after 12 hours, checked on launch, foreground and background refresh.
iOS decides when to grant background execution; the next launch or foreground catches a missed check.

An operator can stage a separate encrypted replacement using
`python -m productium_server.backup_proposal <sha256-of-device-key> <sealed-pbk1>` on the server as its service user.
`GET /v1/backup/proposal?after=<timestamp>` only returns the calling device's pending proposal. Regular uploads don't
replace it. The phone shows when it was staged and requires an explicit accept or decline. Accept saves a local
`Before Server Restore.json` checkpoint before replacing state; decline leaves state unchanged.

One JSON file, `format: productium-export`, `version: 5` (v1.6; older formats and states are refused): full `AppState` (with your
feedback), `aboutMe`,
`callLog`, `appDefaults` (older backups' `sharedDefaults` are still restored), `files` (every file in the container/Documents not otherwise
represented, base64, includes `drafts/` and `last-ai-error.txt`), pending/delivered notifications, permission
statuses, device info, server snapshots. `ExportFiles.keep` decides which files go in and come back (relative paths
only; never Library, Backups/, an absolute path or a `state-*.json` copy). `RestoreDefaults.skipped` are defaults
about this install (`location.askedAlways`, the alarms ledger, a run in progress) that a restore never copies. Telemetry and the call log are trimmed to seven days in exports. The app keeps three recent days of telemetry
in memory and the remainder in `telemetry.json`. API key excluded. A test checks every
`AppState` property is exported (`ExportTests.populated()` must set any new field) and that round-trip is
identical except `exportedAt`. Restore previews, then replaces (saving `state-before-restore.json`, which exports
leave out).

A failed server upload waits an hour before the next try (`ServerBackup.lastTry`), so offline launches don't rebuild the
export each time.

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
