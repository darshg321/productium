#!/usr/bin/env bash
# One-time (safe to re-run) Pi setup for the deploy workflow. On the Pi:
#   curl -fsSL https://raw.githubusercontent.com/darshg321/productium/dev/server/deploy/pi_setup.sh | sudo bash -s -- <RUNNER_TOKEN>
# RUNNER_TOKEN: repo Settings → Actions → Runners → New self-hosted runner (valid for an hour; not needed on a re-run
# once the runner is registered). Production (productium.darsh.app) isn't redeployed or changed.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
TOKEN="${1:-}"
REPO=https://github.com/darshg321/productium
RUNNER_USER=github-runner
RUNNER_DIR=/opt/actions-runner
done_list=()
note() { done_list+=("$1"); echo "• $1"; }

# 1. Packages the deploy needs.
need=()
for c in git rsync curl python3 npm; do command -v "$c" >/dev/null || need+=("$c"); done
python3 -c "import venv, ensurepip" 2>/dev/null || need+=(python3-venv)
if ((${#need[@]})); then
  pkgs=$(printf '%s\n' "${need[@]}" | sed 's/^npm$/nodejs npm/' | tr '\n' ' ')
  apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $pkgs >/dev/null
  note "Installed: $pkgs"
fi

# 2. The root-owned deploy command, from dev on GitHub.
SRC=/srv/productium-src/preview
if [[ ! -d "$SRC/.git" ]]; then install -d -m 755 /srv/productium-src; git clone -q "$REPO" "$SRC"; fi
git -C "$SRC" fetch -q origin dev
git -C "$SRC" checkout -q --force --detach origin/dev
install -m 755 -o root -g root "$SRC/server/deploy/productium_deploy" /usr/local/sbin/productium-deploy
note "Installed /usr/local/sbin/productium-deploy"

# 3. The runner's user, and the one command it may run as root.
id "$RUNNER_USER" &>/dev/null || { useradd --system --create-home --shell /bin/bash "$RUNNER_USER"; note "Created user $RUNNER_USER"; }
SUDOERS=/etc/sudoers.d/productium-deploy
echo "$RUNNER_USER ALL=(root) NOPASSWD: /usr/local/sbin/productium-deploy" > "$SUDOERS.new"
chmod 440 "$SUDOERS.new"
if visudo -cqf "$SUDOERS.new"; then mv "$SUDOERS.new" "$SUDOERS"; note "Sudoers: $RUNNER_USER may run productium-deploy"
else rm -f "$SUDOERS.new"; echo "sudoers line invalid; stopping" >&2; exit 1; fi

# 4. The GitHub self-hosted runner (label pi), as a service.
if [[ -f "$RUNNER_DIR/.runner" ]]; then
  note "Runner already registered"
else
  [[ -n "$TOKEN" ]] || { echo "pass the runner registration token: ... | sudo bash -s -- <RUNNER_TOKEN>" >&2; exit 1; }
  case "$(uname -m)" in aarch64|arm64) arch=arm64 ;; armv7l|armv6l) arch=arm ;; x86_64) arch=x64 ;; *) echo "unknown CPU $(uname -m)" >&2; exit 1 ;; esac
  ver=$(curl -fsSL https://api.github.com/repos/actions/runner/releases/latest | sed -n 's/.*"tag_name": *"v\([^"]*\)".*/\1/p')
  [[ -n "$ver" ]] || { echo "couldn't find the latest runner version" >&2; exit 1; }
  install -d -o "$RUNNER_USER" -g "$RUNNER_USER" "$RUNNER_DIR"
  curl -fsSL "https://github.com/actions/runner/releases/download/v$ver/actions-runner-linux-$arch-$ver.tar.gz" \
    | sudo -u "$RUNNER_USER" tar xz -C "$RUNNER_DIR"
  "$RUNNER_DIR/bin/installdependencies.sh" >/dev/null
  (cd "$RUNNER_DIR" && sudo -u "$RUNNER_USER" ./config.sh --unattended --replace --url "$REPO" --token "$TOKEN" \
    --name "$(hostname)" --labels pi --work _work >/dev/null)
  note "Registered runner $(hostname) (label pi, v$ver)"
fi
if ! (cd "$RUNNER_DIR" && ./svc.sh status 2>/dev/null | grep -q "active (running)"); then
  (cd "$RUNNER_DIR" && { ./svc.sh install "$RUNNER_USER" >/dev/null 2>&1 || true; ./svc.sh start >/dev/null; })
  note "Runner service started"
fi

# 5. The old deploy for productium (the workflow deploys main now).
if [[ -f /etc/pi-deploy/productium.conf ]]; then
  mv /etc/pi-deploy/productium.conf /etc/pi-deploy/productium.conf.disabled
  note "Turned off pi-deploy for productium (/etc/pi-deploy/productium.conf.disabled)"
fi

# 6. The first preview deploy (dev's newest commit).
/usr/local/sbin/productium-deploy preview "$(git -C "$SRC" rev-parse origin/dev)"
note "Deployed preview on 127.0.0.1:8791"

echo
echo "Done:"; printf '  - %s\n' "${done_list[@]}"
echo "Left for you:"
echo "  - DNS: CNAME preview.productium.darsh.app → the same target as productium.darsh.app (productium.duckdns.org)."
echo "    Caddy gets its certificate once that resolves; then https://preview.productium.darsh.app/whiteboard loads."
echo "  - If /etc/productium-server.env has settings beyond the example, copy them to /etc/productium-server-preview.env"
echo "    and run: sudo systemctl restart productium-server-preview"
