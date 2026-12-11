# The Productium server

`server/` (Python, FastAPI) behind Caddy on the Pi.

## 9a. The Productium server (v1.6.1, `server/`)

One public address, `https://productium.darsh.app` (Porkbun CNAME to `productium.duckdns.org`, which old builds still use), on the Pi: the router forwards 443 to the Pi's 8920 (UPnP,
`pi-web-upnp.timer`), DuckDNS keeps the name on the home IP (`duckdns-productium.timer`, token in
`/etc/duckdns/productium.env`), and Caddy (`server/deploy/productium.caddy`, imported from `/etc/caddy/Caddyfile`)
gets the certificate and routes:

- `/v1/g/*`, `/v1/backup*` → productium-server (`127.0.0.1:8790`, `productium_server/`: `board.py` leaderboard rows in
  SQLite, `backups.py` sealed blobs per key, `app.py`). Backups are filed under the SHA-256 of the device's
  claude-server key, checked with claude-server's `/v1/usage` (cached 10 min); 40 MB at most, newest 6 kept.
- every other `/v1/*`, `/health`, `/llms.txt` → claude-server (`127.0.0.1:8787`, streaming flushed), so any
  claude-server client can use the address. claude-server itself is general: it binds to localhost, is on the tailnet
  only (`tailscale serve`, Funnel off) and knows nothing about Productium. Keys still authenticate everything and their
  limits apply: requests per minute / day and tokens per day / 7 days (`keys add|set … --tokens N --tokens-week N`;
  0 = none). `CLAUDE_SERVER_DEFAULT_TOKENS_5H` and per-key `--tokens-5h` add a rolling five-hour output-token cap.
  It is a local proxy for subscription usage, not a reservation of Anthropic capacity.
- `/`, `/whiteboard`, `/whiteboard/*`, `/v1/wb/*` → productium-server: the Whiteboard (`whiteboard.py`: one synced
  Excalidraw canvas per device key; the page is built from `server/web` by `install.sh`). Browsers pair with a one-use
  code from the phone and get a revocable session token, never the API key. Edits merge per element (higher version
  wins; a losing concurrent edit is kept in `conflicts`); pasted images are stored by id with their SHA-256 (12 MiB,
  PNG / JPEG / GIF / WebP / SVG; the page drops one the server refuses); task approvals are queued ops the phone
  answers. Push receipts, answered ops and conflicts are pruned after a while; a session's last-seen is written at most
  every 5 minutes. SQLite and file writes run in worker threads.
- anything else → the install page (`/var/www/productium`, re-signed by `/opt/productium-ota`).
- preview: `preview.productium.darsh.app` → its own copy on 8791 (`install.sh preview`), deployed from `dev`.

`server/deploy/install.sh` (root, idempotent) installs the code to `/opt/productium-server` with its own venv and the
`productium-server` systemd unit (data in `/var/lib/productium-server`, settings in `/etc/productium-server.env`), puts
the Caddy site in place, validates and reloads Caddy (keeping the old site if the new one is invalid; on a first install,
removing it) and checks `/health` and the Whiteboard page on the Pi. The page is rebuilt only when `server/web` changed
(a hash beside the built page); a failed build stops the deploy before anything is copied. Deploys run from the Pi's
GitHub runner through `/usr/local/sbin/productium-deploy` (`deploy/productium_deploy`): a push to `dev` deploys
preview, to `main` production. Tests: `cd server && .venv/bin/python -m pytest tests` (shared fixtures in
`tests/conftest.py`).
