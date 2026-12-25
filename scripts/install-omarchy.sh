#!/usr/bin/env bash
# Installs the Panel plugin for Omarchy's Quickshell shell.
# Usage: PANEL_SERVER=http://100.x.y.z:8787 PANEL_TOKEN=<token> scripts/install-omarchy.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PLUGIN_ID="morizkay.panel"
PLUGIN_DIR="$HOME/.config/omarchy/plugins/$PLUGIN_ID"
CONF_DIR="$HOME/.config/panel"

# A running shell keeps the old Store in memory, so an upgrade restarts it.
UPGRADE=0; [ -f "$PLUGIN_DIR/manifest.json" ] && UPGRADE=1

mkdir -p "$PLUGIN_DIR" "$CONF_DIR" "$HOME/.local/share/panel" "$HOME/.local/bin"
rm -rf "$PLUGIN_DIR"/*
cp -r "$ROOT/linux/omarchy-plugin/." "$PLUGIN_DIR/"

if [ -n "${PANEL_TOKEN:-}" ]; then
  printf '%s' "$PANEL_TOKEN" > "$CONF_DIR/token"
  chmod 600 "$CONF_DIR/token"
fi
if [ -f "$ROOT/linux/updater/panel-update.pub" ]; then
  cp "$ROOT/linux/updater/panel-update.pub" "$CONF_DIR/update-pubkey.pem"
elif [ -n "${PANEL_SERVER:-}" ] && [ -n "${PANEL_TOKEN:-}" ]; then
  curl -fsS -H "Authorization: Bearer $PANEL_TOKEN" "$PANEL_SERVER/releases/panel-update.pub" -o "$CONF_DIR/update-pubkey.pem" 2>/dev/null || true
fi
if [ -n "${PANEL_SERVER:-}" ]; then
  python3 - "$CONF_DIR/config.json" "$PANEL_SERVER" <<'PY'
import json, sys
path, url = sys.argv[1], sys.argv[2]
try:
    with open(path) as f: cfg = json.load(f)
except Exception:
    cfg = {}
cfg["server"] = url
cfg.setdefault("deviceId", "omarchy-" + __import__("secrets").token_hex(4))
with open(path, "w") as f: json.dump(cfg, f, indent=2)
PY
fi

if [ -d "$ROOT/linux/updater" ]; then
  install -m 755 "$ROOT/linux/updater/panel-update" "$HOME/.local/bin/panel-update"
  mkdir -p "$HOME/.config/systemd/user"
  install -m 644 "$ROOT/linux/updater/panel-update.service" "$HOME/.config/systemd/user/"
  install -m 644 "$ROOT/linux/updater/panel-update.timer" "$HOME/.config/systemd/user/"
  systemctl --user daemon-reload 2>/dev/null || true
  systemctl --user enable --now panel-update.timer 2>/dev/null || true
fi

if command -v omarchy-shell >/dev/null; then
  omarchy-shell shell rescanPlugins 2>/dev/null || true
  omarchy plugin enable "$PLUGIN_ID" 2>/dev/null || true
  if [ "$UPGRADE" = 1 ] && command -v omarchy-restart-shell >/dev/null; then omarchy-restart-shell >/dev/null 2>&1 || true; fi
  echo "Rescanned plugins. Add '$PLUGIN_ID' to your bar with: omarchy bar put $PLUGIN_ID --section right"
else
  echo "omarchy-shell not found yet. After installation run: omarchy-shell shell rescanPlugins"
fi
echo "Plugin installed to $PLUGIN_DIR"
