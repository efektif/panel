#!/usr/bin/env bash
# Builds, signs and packages Panel for macOS + Omarchy, writes manifest.json + appcast.xml,
# and optionally uploads everything to the panel server's releases dir.
#
#   scripts/release.sh --init-keys     # once: Ed25519 update key + local Mac code-signing cert
#   scripts/release.sh 0.2.0           # build + sign + package into dist/
#   PANEL_RELEASE_HOST=me@server scripts/release.sh 0.2.0   # also rsync dist/ to server
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
KEYS="${PANEL_KEYS:-$HOME/.config/panel/keys}"
PRIV="$KEYS/update_ed25519.pem"

init_keys() {
  mkdir -p "$KEYS"
  chmod 700 "$KEYS"
  if [ ! -f "$PRIV" ]; then
    openssl genpkey -algorithm ED25519 -out "$PRIV"
    chmod 600 "$PRIV"
    echo "generated update key: $PRIV"
  fi
  openssl pkey -in "$PRIV" -pubout -out "$ROOT/linux/updater/panel-update.pub"
  PUB_RAW=$(openssl pkey -in "$PRIV" -pubout -outform DER | tail -c 32 | base64)
  echo "Mac update public key (raw, base64): $PUB_RAW"
  echo "$PUB_RAW" > "$KEYS/update_pubkey_raw.b64"

  if [ "$(uname -s)" = "Darwin" ] && ! security find-identity -v -p codesigning 2>/dev/null | grep -q '"Panel Local"'; then
    echo "creating local self-signed code-signing identity 'Panel Local'…"
    cat > "$KEYS/codesign.cnf" <<'CNF'
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = Panel Local
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:FALSE
CNF
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$KEYS/panel-local.key" \
      -out "$KEYS/panel-local.pem" -days 3650 -config "$KEYS/codesign.cnf" 2>/dev/null
    openssl pkcs12 -export -legacy -out "$KEYS/panel-local.p12" \
      -inkey "$KEYS/panel-local.key" -in "$KEYS/panel-local.pem" -passout pass:panel 2>/dev/null \
      || openssl pkcs12 -export -out "$KEYS/panel-local.p12" \
      -inkey "$KEYS/panel-local.key" -in "$KEYS/panel-local.pem" -passout pass:panel
    security import "$KEYS/panel-local.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P panel \
      -T /usr/bin/codesign -T /usr/bin/security >/dev/null
    security add-trusted-cert -r trustRoot -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$KEYS/panel-local.pem" 2>/dev/null \
      || echo "note: trust 'Panel Local' manually in Keychain Access if codesign rejects it (set to Always Trust)."
    echo "local code-signing identity created."
  fi
  echo "init-keys done."
}

if [ "${1:-}" = "--init-keys" ]; then init_keys; exit 0; fi
VERSION="${1:?usage: release.sh <version> | --init-keys}"
[ -f "$PRIV" ] || { echo "missing $PRIV — run scripts/release.sh --init-keys first"; exit 1; }
PUB_RAW=$(cat "$KEYS/update_pubkey_raw.b64" 2>/dev/null || openssl pkey -in "$PRIV" -pubout -outform DER | tail -c 32 | base64)

DIST="$ROOT/dist"
rm -rf "$DIST"
mkdir -p "$DIST"

sign_file() { # input -> base64 Ed25519 signature on stdout
  local f="$1"
  openssl pkeyutl -sign -inkey "$PRIV" -rawin -in "$f" -out "$f.sig"
  base64 < "$f.sig" | tr -d '\n'
}

# ---- macOS ----
echo "building macOS app…"
if [ -d /Applications/Xcode.app ]; then export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer; fi
swift build --package-path "$ROOT/mac" -c release

APP="$DIST/Panel.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$ROOT/mac/.build/release/Panel" "$APP/Contents/MacOS/Panel"
cp "$ROOT/mac/Resources/Info.plist" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :PanelUpdatePublicKey $PUB_RAW" "$APP/Contents/Info.plist"

if security find-identity -v -p codesigning 2>/dev/null | grep -q '"Panel Local"'; then
  codesign --force --deep --options runtime --sign "Panel Local" "$APP"
  echo "signed with 'Panel Local'"
else
  codesign --force --deep --sign - "$APP"
  echo "WARNING: 'Panel Local' identity missing; signed ad-hoc"
fi
codesign --verify --deep --strict "$APP"

MAC_ZIP="$DIST/Panel-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$MAC_ZIP"
MAC_SHA=$(shasum -a 256 "$MAC_ZIP" | cut -d' ' -f1)
MAC_SIG=$(sign_file "$MAC_ZIP")
MAC_SIZE=$(stat -f%z "$MAC_ZIP")

# ---- Omarchy plugin ----
echo "packaging Omarchy plugin…"
LINUX_STAGE="$DIST/stage/omarchy-plugin"
mkdir -p "$LINUX_STAGE"
cp -r "$ROOT/linux/omarchy-plugin/." "$LINUX_STAGE/"
python3 - "$LINUX_STAGE/manifest.json" "$VERSION" <<'PY'
import json, sys
p, v = sys.argv[1], sys.argv[2]
m = json.load(open(p)); m["version"] = v
json.dump(m, open(p, "w"), indent=2)
PY
cp "$ROOT/linux/updater/panel-update.pub" "$DIST/panel-update.pub"
LINUX_TAR="$DIST/panel-omarchy-$VERSION.tar.gz"
tar -czf "$LINUX_TAR" -C "$DIST/stage" omarchy-plugin
rm -rf "$DIST/stage"
LINUX_SHA=$(shasum -a 256 "$LINUX_TAR" | cut -d' ' -f1)
LINUX_SIG=$(sign_file "$LINUX_TAR")
LINUX_SIZE=$(stat -f%z "$LINUX_TAR")

# ---- manifest + appcast ----
cat > "$DIST/manifest.json" <<JSON
{
  "version": "$VERSION",
  "artifacts": [
    {
      "platform": "macos",
      "url": "/releases/Panel-$VERSION.zip",
      "sha256": "$MAC_SHA",
      "signature": "$MAC_SIG",
      "size": $MAC_SIZE
    },
    {
      "platform": "omarchy",
      "url": "/releases/panel-omarchy-$VERSION.tar.gz",
      "sha256": "$LINUX_SHA",
      "signature": "$LINUX_SIG",
      "size": $LINUX_SIZE
    }
  ]
}
JSON

SERVER_PUBLIC="${PANEL_SERVER_PUBLIC:-http://panel-server:8787}"
sed -e "s|{{SERVER}}|$SERVER_PUBLIC|g" -e "s|{{VERSION}}|$VERSION|g" \
    -e "s|{{ARTIFACT_URL}}|/releases/Panel-$VERSION.zip|g" -e "s|{{SIZE}}|$MAC_SIZE|g" \
    -e "s|{{SIGNATURE}}|$MAC_SIG|g" "$ROOT/protocol/appcast-template.xml" > "$DIST/appcast.xml"

echo "built:"
ls -lh "$DIST"

if [ -n "${PANEL_RELEASE_HOST:-}" ]; then
  REMOTE_DIR="${PANEL_RELEASES_DIR:-/var/lib/panel/releases}"
  echo "uploading to $PANEL_RELEASE_HOST:$REMOTE_DIR …"
  ssh "$PANEL_RELEASE_HOST" "mkdir -p '$REMOTE_DIR'"
  rsync -az --exclude 'Panel.app' "$DIST/" "$PANEL_RELEASE_HOST:$REMOTE_DIR/"
  echo "uploaded. Clients will see version $VERSION."
else
  echo "Not uploaded. Copy dist/ contents into the server's releases dir, e.g.:"
  echo "  rsync -az --exclude 'Panel.app' '$DIST/' user@ubuntu-server:/var/lib/panel/releases/"
fi
