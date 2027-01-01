# The Productium server

`server/` (Python, FastAPI) behind Caddy on the Pi. Its route list is the docstring at the top of
`server/productium_server/app.py`; its port and body limits are `server/productium_server/defaults.py` (the one place).

## v2.1: the laptop (plan_v2.1.md §3)

`desk.py`: `POST /v1/desk/cards` (a Whiteboard session, so the laptop pairs with the same one-use code and never holds
the API key) stores the laptop's tracked stretches, cleaned to id, times, activity, category, focus, confidence and a
task id (`clean_card`: anything else, a screenshot, a title or a URL, is dropped); a stretch sent again replaces its
card. `GET /v1/desk/cards?after=` (the phone) returns them with a cursor; cards are kept 14 days. `PUT /v1/desk/day`
(the phone only) posts today's context (`DeskDay`), `GET` (the laptop, the Board) reads it. Caddy routes `/v1/desk/*` here.
`POST /v1/desk/details` (the Board's Details panel, `clean_details`) queues task details; the phone pulls them
(`GET ?after=`) and applies them (`TaskDetailEstimates.apply`). A signed-in browser can make a pairing code too
("Add Another Device"). The Board is an installable web app: `server/web/public` (manifest, icons, `sw.js`: the page
network first, assets cache first, the API never) is served at `/whiteboard/<name>`; the page has a Today panel
(queue, streak, details), and in a browser the same numbers sit beside the notes (`DayCards`, `src/day.js`: XP, budget, tracked time). Every asset name carries a content hash
(`build.mjs` writes the bundle's names into `index.html` and `sw.js`), because `/whiteboard/assets/*` is served immutable
for a year and the app's web view has no service worker to refresh it. The page tells the app `ready` once loaded,
`error:<message>` for an error and `crash:<message>` when one took it down (it then shows the message and Reload).

v2.1 §6.4: the live day's `progress` may also carry `working`, `weekMinutes`, `sleepStreak` (only when shared),
`seasonXP`, `lastSeasonXP` and up to five `commitments` (`clean_progress`; a v2.0 phone's day still lands).

The Board as a braindump: text and pictures left alone for `Whiteboard.NOTE_SETTLES` seconds become `note` operations by
themselves (`collect`, run when a client asks for ops with `notes=1`); `POST /v1/wb/notes/:element` queues a finished one
at once. The table `noted` keeps what each element said when it was sent, so moving a note sends nothing, an edit
carries `was`, and a note deleted or edited before the phone read it is dropped or replaced. Handwriting is sent by the
tablet's page as a picture (`inkGroups`, after `INK_SETTLES_MS`, or when the page is put away); `inked=1` lists what's
been sent. Without `notes=1` the notes are left out, because apps from before them can't read the kind. What was on a board before the table
existed stays put. The laptop agent is served at `/whiteboard/desk.sh`, `/productium_desk.py` and
`/productium-desk.service` (copied from `scripts/desk` by `build.mjs`; `desk.sh` gets the server it came from).

## v2.0: the group (plan_v2.0.md §5.10)

`POST /v1/g/:group/m/:member/nudge` (`{to, text}`, a line of up to 140 characters, `NUDGES_PER_DAY` per sender) and
`GET …/nudges?after=` (the lines sent to you); the phone turns new ones into notifications with the sender's name. The
live day carries `planned` and `progress` (budget share and done, level, minutes, streak, closed days); a member's
row is only their name. Apps from before 2.0 aren't supported: their posts are refused.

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
  code from the phone and get a revocable session token, never the API key (labelled by device: iPhone / iPad / Mac /
  Windows / Linux, browser or web app; iOS keeps a Home Screen web app's storage apart from Safari's, so it pairs on its own); a session unseen for
  `defaults.WB_SESSION_IDLE_DAYS` stops working (and is cleared), "Disconnect This Browser" revokes it on the server
  (`DELETE /v1/wb/sessions/:id`), and the app gets itself a new one once when its own lapses. Edits merge per element
  (higher version wins; a losing concurrent edit is kept in `conflicts`). A push holds at most
  `defaults.WB_ELEMENTS_PER_PUSH` elements and `defaults.WB_PUSH_BYTES` (400 / 413 past them); an element over
  `defaults.WB_ELEMENT_BYTES` or malformed comes back in `refused` (`{id, reason}`) while the rest land. The scene pull
  carries these `limits`; the page splits its queue into pushes under them, halves a push the server still turns away,
  and keeps refused elements on that device only (IndexedDB `refused`, a notice in the status pill) until they change.
  Pasted images are stored by id with their SHA-256 (PNG / JPEG / GIF / WebP / SVG up to `defaults.WB_FILE_BYTES`;
  Caddy's cap is the larger of that and the push cap; the page drops a file the server refuses) and served with that
  hash as ETag, `private, max-age=31536000, immutable` (an id never changes bytes), `nosniff`, and `sandbox` CSP for
  SVG; `If-None-Match` gets a 304. Task approvals are queued ops the phone answers. Push receipts, answered ops and
  conflicts are pruned after a while; a session's last-seen is written at most every 5 minutes. SQLite and file writes
  run in worker threads. The page syncs every 5 s while visible (none while hidden, at once on return or when back
  online), doubling the wait up to 2 min while the server can't be reached; a failed first load is retried the same way.
- The page opens on the braindump (`Notes` in `main.jsx`, logic in `src/notes.js`, `npm test`): a box to type in (Return
  adds), pasted or picked pictures, and every note newest first with what it became under it; tap to edit, × to delete
  (Undo). It's a list over the same elements as the canvas, one button away (a tablet opens on the canvas; each device
  keeps the last one used). A note typed before the page has loaded waits in `localStorage`.
- Whiteboard on phones (touch screen under 600 px on its short side, the app's web view included): the canvas opens on
  the hand tool; a + button opens a note sheet whose text lands in view below what's
  already there (never on top of another element); the menu keeps only Search, Theme and (in a browser) Disconnect; touch targets are
  44 px and the page honours the safe area and doesn't zoom on focus. Search (find text and jump to it) is Excalidraw's
  own, in the menu. Desktop is unchanged.
- Whiteboard on tablets (any touch screen that isn't a phone; iPadOS doesn't report the Pencil as a fine pointer): the
  desktop Board (Excalidraw's toolbar and menu, the Today panel, Refine / Create Task / Attach, status) plus a notebook
  like GoodNotes. Pen mode is on (the Pencil writes, fingers scroll and zoom), the page opens on the pen on paper
  (`PAPER`, this device only), and an ink bar on the right (left of the Today panel when it's open) picks Pen, Marker,
  Eraser or Lasso, the colour and the pen's width (kept in `localStorage`). Pen gestures (`src/ink.js`): a scribble over
  ink erases what it covers; holding the pen still at the end of a stroke (`HOLD_MS`) turns it into a straight line,
  rectangle, ellipse, triangle or a few straight segments; the lasso selects what a loop mostly encloses, and the pen on
  a selection still moves it. One Undo puts the ink back. A long Pencil press doesn't select text or open a callout. Handwriting and
  drawings in a selection sent to Tasks go as one PNG of them: the page uploads it as a file first and names it in the
  op's `inkFileIds`, which the server adds to the op's `fileIds` once the file is there.
- anything else → the install page (`/var/www/productium`, re-signed by `/opt/productium-ota`) on production, a 404
  on preview.
- preview: `preview.productium.darsh.app` → its own copy on `defaults.PORT` + 1 (`install.sh preview`), deployed from
  `dev`. Productium Dev talks to it (`ProductiumServer.server(forBundle:)`), so a dev build and its server come from
  the same branch; its groups and backups stay on preview, and the keys are the same claude-server ones.

Every route reads its body through one `read_body(request, limit)` (413 past the limit, checked while it streams;
`Refused` errors become JSON) and authenticates through one dependency per kind of caller: `member_key` (a group
member's `Authorization: Bearer` key), `phone` (the device's `x-api-key`), `wb_user` (the phone or a Whiteboard
session).

Caddy's access log (`/var/log/caddy/<site>.log`) drops `X-Api-Key`, `Authorization` and `Cookie` request headers and
`key` / `api_key` / `token` query values (`format filter` in `site.caddy`); the device key is what backups are filed
under, so it must never be logged.

`server/deploy/install.sh` (root, idempotent) installs the code to `/opt/productium-server` with its own venv and the
`productium-server` systemd unit (data in `/var/lib/productium-server`, settings in `/etc/productium-server.env`, from
`deploy/productium-server.env.example`), puts the Caddy site in place, validates and reloads Caddy (keeping the old
site if the new one is invalid; on a first install, removing it) and checks `/health` and the Whiteboard page on the
Pi. The page is rebuilt only when `server/web` changed (a hash beside the built page); a failed build stops the deploy
before anything is copied. Deploys run from the Pi's GitHub runner through `/usr/local/sbin/productium-deploy`
(`deploy/productium_deploy`): a push to `dev` deploys preview, to `main` production, after the server tests pass
(`deploy.yml`, Python from `server/.python-version`, the Pi's). Tests: `cd server && .venv/bin/python -m pytest tests`
(shared fixtures in `tests/conftest.py`).
