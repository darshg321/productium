# The Productium server

`server/` (Python, FastAPI) behind Caddy on the Pi. Its route list is the docstring at the top of
`server/productium_server/app.py`; its port and body limits are `server/productium_server/defaults.py` (the one place).

## 9a. The Productium server

One public address, `https://productium.darsh.app` (Porkbun CNAME to `productium.duckdns.org`, which old builds still
use), on the Pi: the router forwards 443 to the Pi's 8920 (UPnP, `pi-web-upnp.timer`), DuckDNS keeps the name on the
home IP (`duckdns-productium.timer`, token in `/etc/duckdns/productium.env`), and Caddy gets the certificate and
routes. The Caddy site is one template, `server/deploy/site.caddy`, that `install.sh` fills per target (hosts in
install.sh; port, claude-server's address and body limits from `defaults.py` and the target's env file) and installs
as `/etc/caddy/<site>.caddy`, imported from `/etc/caddy/Caddyfile`:

- `/v1/g/*`, `/v1/backup*` → productium-server (`127.0.0.1:` `defaults.PORT`, `productium_server/`: `board.py`
  group rows in SQLite, `backups.py` sealed blobs per key, `app.py`). Backups are filed under the SHA-256 of the
  device's claude-server key, checked with claude-server's `/v1/usage` (cached 10 min); at most
  `defaults.MAX_BACKUP_BYTES` each, the newest `PRODUCTIUM_SERVER_BACKUPS_KEPT` kept.
- every other `/v1/*`, `/health`, `/llms.txt` → claude-server (`defaults.UPSTREAM`, streaming flushed), so any
  claude-server client can use the address. claude-server itself is general: it binds to localhost, is on the tailnet
  only (`tailscale serve`, Funnel off) and knows nothing about Productium. Keys still authenticate everything and their
  limits apply: requests per minute / day and tokens per day / 7 days (`keys add|set … --tokens N --tokens-week N`;
  0 = none). `CLAUDE_SERVER_DEFAULT_TOKENS_5H` and per-key `--tokens-5h` add a rolling five-hour output-token cap.
  It is a local proxy for subscription usage, not a reservation of Anthropic capacity.
- `/`, `/whiteboard`, `/whiteboard/*`, `/v1/wb/*` → productium-server: the Whiteboard (`whiteboard.py`: one synced
  Excalidraw canvas per device key; the page is built from `server/web` by `install.sh`). Browsers pair with a one-use
  code from the phone and get a revocable session token, never the API key. Edits merge per element (higher version
  wins; a losing concurrent edit is kept in `conflicts`); pasted images are stored by id with their SHA-256 (PNG /
  JPEG / GIF / WebP / SVG up to `defaults.WB_FILE_BYTES`; a pushed scene up to `defaults.WB_PUSH_BYTES`; Caddy's cap is
  the larger of the two; the page drops a file the server refuses); task approvals are queued ops the phone answers.
  Push receipts, answered ops and conflicts are pruned after a while; a session's last-seen is written at most every 5
  minutes. SQLite and file writes run in worker threads.
- anything else → the install page (`/var/www/productium`, re-signed by `/opt/productium-ota`) on production, a 404
  on preview.
- preview: `preview.productium.darsh.app` → its own copy on `defaults.PORT` + 1 (`install.sh preview`), deployed from
  `dev`.

Every route reads its body through one `read_body(request, limit)` (413 past the limit, checked while it streams;
`Refused` errors become JSON) and authenticates through one dependency per kind of caller: `member_key` (a group
member's `Authorization: Bearer` key), `phone` (the device's `x-api-key`), `wb_user` (the phone or a Whiteboard
session).

`server/deploy/install.sh` (root, idempotent) installs the code to `/opt/productium-server` with its own venv and the
`productium-server` systemd unit (data in `/var/lib/productium-server`, settings in `/etc/productium-server.env`, from
`deploy/productium-server.env.example`), puts the Caddy site in place, validates and reloads Caddy (keeping the old
site if the new one is invalid; on a first install, removing it) and checks `/health` and the Whiteboard page on the
Pi. The page is rebuilt only when `server/web` changed (a hash beside the built page); a failed build stops the deploy
before anything is copied. Deploys run from the Pi's GitHub runner through `/usr/local/sbin/productium-deploy`
(`deploy/productium_deploy`): a push to `dev` deploys preview, to `main` production, after the server tests pass
(`deploy.yml`, Python from `server/.python-version`, the Pi's). Tests: `cd server && .venv/bin/python -m pytest tests`
(shared fixtures in `tests/conftest.py`).
