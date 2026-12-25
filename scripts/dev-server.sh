#!/usr/bin/env bash
# Runs panel-server locally against a throwaway database and token "dev".
set -euo pipefail
cd "$(dirname "$0")/../server"
cargo build
TOKEN="${PANEL_TOKEN:-dev}"
PHONE_DROP_ORIGIN="${PANEL_PHONE_DROP_ORIGIN:-}"
case "$PHONE_DROP_ORIGIN" in
  *$'\n'*|*$'\r'*|*'"'*|*'\'*) echo 'invalid PANEL_PHONE_DROP_ORIGIN' >&2; exit 1 ;;
esac
HASH=$(printf '%s' "$TOKEN" | shasum -a 256 | cut -d' ' -f1)
umask 077
DATA=$(mktemp -d "${TMPDIR:-/tmp}/panel-dev.XXXXXX")
CFG="$DATA/config.toml"
DB="$DATA/panel.db"
cat > "$CFG" <<TOML
bind = "${PANEL_BIND:-127.0.0.1:8787}"
db_path = "$DB"
token_hash = "$HASH"
TOML
if [ -n "$PHONE_DROP_ORIGIN" ]; then
  printf 'phone_drop_origin = "%s"\n' "$PHONE_DROP_ORIGIN" >> "$CFG"
fi
echo "panel-server on ${PANEL_BIND:-127.0.0.1:8787}"
echo "config: $CFG"
exec ./target/debug/panel-server "$CFG"
