Keep your changes as low impact as possible. You do not need to give me a summary of changes. Try to reference other parts of the codebase to ensure your changes are consistent with the existing code style and practices. Keep your responses concise and focused.

Read all context and instructions carefully before making changes. Code may be manually modified between messages. Do not suggest code that has been deleted or is no longer relevant.

Do not add comments unless they are absolutely necessary for clarity. Your code should describe what it does, not comments. If you do add comments, ensure they are clear, concise, and relevant to the code they accompany (with a goal of under 100 characters for all comments). Do not add huge blocks of comments.

If asked to change the requirements or behavior of a feature, make sure previous implementations that you suggested are also updated to reflect the new requirements. Always ask questions when needed.

File names should follow the following guidelines:
- All lowercase
- `_` as space separator for file names
- `-` as a space separator for dates in file names

Do not touch README.md.

Only call visual inspection or tests when absolutely necessary.

Refer to DESIGN.md for a guide on the codebase.

Do not excessively build and push when not necessary to.

## Getting a user's latest server backup (feedback + telemetry)

Keys are in `~/.config/productium/keys.txt` (`<name> <cs_key>` per line, e.g. `darsh`, `fei`). Never print them.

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

`save.json` is the export (`App/Services/ServerBackup.swift`, DESIGN.md §8): `version`/`device.appVersion`,
`diagnostics`, `permissions`, and `state` with `feedback` (`at`, `appVersion`, `text`) and `telemetry.events`
(`at`, `area`, `name`, `level`, `detail`). Box messages are in `box.turn` events; `conversation.turns` is usually empty.
