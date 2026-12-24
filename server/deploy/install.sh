#!/usr/bin/env bash
# Installs or updates productium-server on the Pi and its Caddy site.
#   sudo server/deploy/install.sh [prod|preview]   (default prod: productium.darsh.app)
# preview (preview.productium.darsh.app) has its own user, copy, data, env, service, port and Caddy site, so it never
# touches production. The deploy workflow runs this through /usr/local/sbin/productium-deploy.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
TARGET="${1:-prod}"
SRC="$(cd "$(dirname "$0")/.." && pwd)"
# Hosts live here; the port and body limits come from productium_server/defaults.py.
PORT=$(cd "$SRC" && python3 -m productium_server.defaults)
case "$TARGET" in
  prod)    NAME=productium-server;         SITE=productium;         LOG=productium;
           HOST=productium.darsh.app; ALIASES=", productium.duckdns.org" ;;
  preview) NAME=productium-server-preview; SITE=productium_preview; LOG=productium-preview; PORT=$((PORT + 1))
           HOST=preview.productium.darsh.app; ALIASES="" ;;
  *) echo "usage: install.sh [prod|preview]"; exit 2 ;;
esac
APP=/opt/$NAME
STATE=/var/lib/$NAME
ENV=/etc/$NAME.env

id "$NAME" &>/dev/null || useradd --system --home-dir "$STATE" --shell /usr/sbin/nologin "$NAME"
install -d -o "$NAME" -g "$NAME" -m 700 "$STATE"

# Whiteboard page (served at / and /whiteboard), built from web/ only when its sources changed. A failed build stops
# the deploy before anything is copied, so the live page stays.
BUILT="$SRC/productium_server/web"
WEB_HASH=$(cd "$SRC/web" && { cat package-lock.json build.mjs; find src public ../../scripts/desk -type f -not -path '*/__pycache__/*' | sort | xargs cat; } | sha256sum | cut -d' ' -f1)
if [[ -f "$APP/productium_server/web/index.html" && "$(cat "$APP/productium_server/web/.build-hash" 2>/dev/null)" == "$WEB_HASH" ]]; then
  rm -rf "$BUILT" && cp -a "$APP/productium_server/web" "$BUILT"
else
  command -v npm >/dev/null || { echo "npm not found: can't build the Whiteboard page" >&2; exit 1; }
  (cd "$SRC/web" && npm ci --no-audit --no-fund --silent && node build.mjs) || { echo "Whiteboard page build failed" >&2; exit 1; }
  echo "$WEB_HASH" > "$BUILT/.build-hash"
fi

install -d "$APP"
rsync -a --delete --exclude .venv --exclude __pycache__ --exclude tests --exclude web/node_modules "$SRC/" "$APP/"
[[ -x "$APP/.venv/bin/python" ]] || python3 -m venv "$APP/.venv"
if ! cmp -s "$APP/requirements.txt" "$APP/.venv/.requirements.txt"; then
  "$APP/.venv/bin/pip" install -q --upgrade pip
  "$APP/.venv/bin/pip" install -q -r "$APP/requirements.txt"
  cp "$APP/requirements.txt" "$APP/.venv/.requirements.txt"
fi
if [[ ! -f "$ENV" ]]; then
  sed -e "s|^# /etc/productium-server.env|# $ENV|" -e "s|^PRODUCTIUM_SERVER_PORT=.*|PRODUCTIUM_SERVER_PORT=$PORT|" \
    -e "s|^PRODUCTIUM_SERVER_DATA=.*|PRODUCTIUM_SERVER_DATA=$STATE|" "$APP/deploy/productium-server.env.example" > "$ENV"
  chmod 644 "$ENV"
fi
PORT=$(sed -n 's/^PRODUCTIUM_SERVER_PORT=//p' "$ENV" | tail -1)

sed -e "s|productium-server|$NAME|g" -e "s|@HOST@|$HOST|" "$APP/deploy/productium-server.service" \
  > "/etc/systemd/system/$NAME.service"
chmod 644 "/etc/systemd/system/$NAME.service"
systemctl daemon-reload
systemctl enable "$NAME" >/dev/null
systemctl restart "$NAME"

# Caddy: each site lives in its own file, filled from deploy/site.caddy; the Caddyfile only imports them.
CONF=/etc/caddy/$SITE.caddy
VALUES=$(cd "$APP" && .venv/bin/python -m productium_server.defaults "$ENV")
read -r UPSTREAM MAX_BACKUP MAX_WB <<< "$VALUES"
OTHER=$([[ $TARGET == prod ]] && echo preview || echo prod)
sed -e "s|@HOSTS@|$HOST$ALIASES|" -e "s|@LOG@|$LOG|" -e "s|@PORT@|$PORT|" -e "s|@UPSTREAM@|$UPSTREAM|" \
  -e "s|@MAX_BACKUP@|$MAX_BACKUP|" -e "s|@MAX_WB@|$MAX_WB|" -e "/^@$OTHER\b/d" -e "s|^@$TARGET||" \
  "$APP/deploy/site.caddy" > "$CONF.new"
chmod 644 "$CONF.new"
grep -q "^import $CONF\$" /etc/caddy/Caddyfile || echo "import $CONF" >> /etc/caddy/Caddyfile
cp -a "$CONF" "$CONF.old" 2>/dev/null || true
mv "$CONF.new" "$CONF"
if caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
  systemctl reload caddy
else
  echo "Caddy config invalid; keeping the old site" >&2
  if [[ -f "$CONF.old" ]]; then
    mv "$CONF.old" "$CONF"
  else
    rm -f "$CONF"
    sed -i "\|^import $CONF\$|d" /etc/caddy/Caddyfile
  fi
  exit 1
fi

for _ in $(seq 1 15); do
  if curl -fs --max-time 3 "http://127.0.0.1:$PORT/health" >/dev/null; then
    curl -fs --max-time 3 "http://127.0.0.1:$PORT/whiteboard" >/dev/null || { echo "$NAME is up but the Whiteboard page isn't" >&2; exit 1; }
    echo "$NAME is up"; exit 0
  fi
  sleep 1
done
echo "$NAME didn't answer" >&2
exit 1
