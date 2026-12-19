#!/usr/bin/env bash
# Installs panel-server locally (run on the Ubuntu server, or copy this repo there first).
# Usage: TOKEN=<shared token> BIND=100.x.y.z:8787 sudo -E scripts/install-server.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(id -u)" = "0" ] || { echo "run with sudo"; exit 1; }
TOKEN="${TOKEN:?set TOKEN to the shared bearer token}"
BIND="${BIND:?set BIND to the Tailscale IP, e.g. 100.64.0.1:8787}"

id -u panel >/dev/null 2>&1 || useradd --system --home /var/lib/panel --shell /usr/sbin/nologin panel
install -d -o panel -g panel /var/lib/panel /var/lib/panel/releases
install -d /etc/panel

if [ -x "$ROOT/server/target/release/panel-server" ]; then
  install -m 755 "$ROOT/server/target/release/panel-server" /usr/local/bin/panel-server
elif command -v cargo >/dev/null; then
  (cd "$ROOT/server" && cargo build --release)
  install -m 755 "$ROOT/server/target/release/panel-server" /usr/local/bin/panel-server
else
  echo "no panel-server binary; build with cargo on your machine and copy it to /usr/local/bin" >&2
  exit 1
fi

HASH=$(printf '%s' "$TOKEN" | sha256sum | cut -d' ' -f1)
if [ ! -f /etc/panel/config.toml ]; then
  sed -e "s|^bind = .*|bind = \"$BIND\"|" -e "s|^token_hash = .*|token_hash = \"$HASH\"|" \
    "$ROOT/server/config.example.toml" > /etc/panel/config.toml
  chmod 640 /etc/panel/config.toml
  chown root:panel /etc/panel/config.toml
  echo "wrote /etc/panel/config.toml (edit nginx_access_log etc. if needed)"
else
  echo "/etc/panel/config.toml exists; leaving it untouched (update token_hash manually if needed)"
fi

install -m 644 "$ROOT/server/deploy/panel-server.service" /etc/systemd/system/panel-server.service
systemctl daemon-reload
systemctl enable --now panel-server
sleep 1
systemctl --no-pager --lines=5 status panel-server || true
echo "Check: curl -s http://$BIND/healthz"
