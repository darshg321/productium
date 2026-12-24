#!/usr/bin/env bash
# Sets up productium-desk on this laptop (X11 desktop) in one go: installs it, pairs it, starts it now and at every
# login. The Board's menu → Track This Laptop gives the whole line with the code filled in:
#   curl -fsSL https://productium.darsh.app/whiteboard/desk.sh | bash -s CODE
# Run it again (no code needed) to update. Logs: journalctl --user -u productium-desk.
set -euo pipefail
server=@SERVER@
case $server in @*) server=https://productium.darsh.app ;; esac
here=$(cd "$(dirname "${BASH_SOURCE[0]:-/nowhere}")" 2>/dev/null && pwd || true)
home=$HOME/.local/share/productium-desk
bin=$HOME/.local/bin/productium-desk
units=$HOME/.config/systemd/user
missing=$(for c in python3 xprop systemctl; do command -v $c >/dev/null || echo "$c"; done)
[ -z "$missing" ] || { echo "Install these first:" $missing; exit 1; }
mkdir -p "$home" "$HOME/.local/bin" "$units"
for f in productium_desk.py productium-desk.service; do
  if [ -f "$here/$f" ]; then cp "$here/$f" "$home/$f"; else curl -fsSL "$server/whiteboard/$f" -o "$home/$f.new" && mv "$home/$f.new" "$home/$f"; fi
done
# The Anthropic SDK is only for a claude_key in the config; without it the agent runs on plain Python.
python=python3
if [ -x "$home/venv/bin/python" ] || python3 -m venv "$home/venv" 2>/dev/null; then
  "$home/venv/bin/pip" install -q --upgrade anthropic 2>/dev/null || echo "(no Claude names: the Anthropic SDK didn't install)"
  python=$home/venv/bin/python
fi
printf '#!/bin/sh\nexec "%s" "%s/productium_desk.py" "$@"\n' "$python" "$home" > "$bin"
chmod +x "$bin"
cp "$home/productium-desk.service" "$units/"
[ $# -eq 0 ] || "$bin" pair "$1" --server "$server"
systemctl --user daemon-reload
# reenable moves an older install off graphical-session.target.
systemctl --user reenable -q productium-desk
systemctl --user restart productium-desk
"$bin" status
