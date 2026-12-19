#!/usr/bin/env bash
# Builds the macOS panel, wraps it in ~/Applications/Panel.app, signs it (local cert if
# available, otherwise ad-hoc), stores the token in Keychain and launches it.
# Usage: PANEL_SERVER=http://100.x.y.z:8787 PANEL_TOKEN=<token> scripts/install-mac.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HOME/Applications/Panel.app"

if [ -d /Applications/Xcode.app ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
echo "Building…"
swift build --package-path "$ROOT/mac" -c release

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/mac/.build/release/Panel" "$APP/Contents/MacOS/Panel"
cp "$ROOT/mac/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Panel Local"'; then
  codesign --force --deep --options runtime --sign "Panel Local" "$APP"
  echo "Signed with local identity 'Panel Local'"
else
  codesign --force --deep --sign - "$APP"
  echo "Signed ad-hoc (no 'Panel Local' identity found). Right-click › Open on first launch."
fi

if [ -n "${PANEL_SERVER:-}" ]; then
  defaults write local.panel.app "panel.serverURL" -string "$PANEL_SERVER"
fi
if [ -n "${PANEL_TOKEN:-}" ]; then
  security add-generic-password -U -a token -s panel -w "$PANEL_TOKEN" >/dev/null
  echo "Token stored in Keychain (service panel, account token)"
fi

open "$APP"
echo "Installed to $APP"
