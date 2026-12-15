#!/usr/bin/env bash
# Installs productium-desk for this user (X11 desktop): the script, a venv with the Anthropic SDK, the `productium-desk`
# command and the systemd user service. Then: productium-desk pair CODE (from the phone), and
# systemctl --user enable --now productium-desk. Logs: journalctl --user -u productium-desk.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
home=$HOME/.local/share/productium-desk
mkdir -p "$home" "$HOME/.local/bin" "$HOME/.config/systemd/user"
cp "$here/productium_desk.py" "$home/"
[ -x "$home/venv/bin/python" ] || python3 -m venv "$home/venv"
"$home/venv/bin/pip" install -q --upgrade anthropic
cat > "$HOME/.local/bin/productium-desk" <<SH
#!/bin/sh
exec "$home/venv/bin/python" "$home/productium_desk.py" "\$@"
SH
chmod +x "$HOME/.local/bin/productium-desk"
cp "$here/productium-desk.service" "$HOME/.config/systemd/user/"
systemctl --user daemon-reload
echo "Installed. Pair with: productium-desk pair CODE   then: systemctl --user enable --now productium-desk"
