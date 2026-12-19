#!/usr/bin/env bash
# Runs panel-server locally against a throwaway database and token "dev".
set -euo pipefail
cd "$(dirname "$0")/../server"
cargo build
TOKEN="${PANEL_TOKEN:-dev}"
HASH=$(printf '%s' "$TOKEN" | shasum -a 256 | cut -d' ' -f1)
CFG=$(mktemp -t panel-dev)
DB=$(mktemp -t panel-dev).db
cat > "$CFG" <<TOML
bind = "${PANEL_BIND:-127.0.0.1:8787}"
db_path = "$DB"
token_hash = "$HASH"
TOML
echo "panel-server on ${PANEL_BIND:-127.0.0.1:8787} with token '$TOKEN'"
echo "config: $CFG"
exec ./target/debug/panel-server "$CFG"
