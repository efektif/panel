#!/usr/bin/env bash
# End-to-end smoke test against a local throwaway panel-server.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/server"
cargo build -q
PORT="${PANEL_SMOKE_PORT:-18999}"
TOKEN="smoke-token"
HASH=$(printf '%s' "$TOKEN" | shasum -a 256 | cut -d' ' -f1)
CFG=$(mktemp -t panel-smoke.XXXXXX)
DB=$(mktemp -t panel-smoke.XXXXXX).db
RELDIR=$(mktemp -d -t panel-releases.XXXXXX)
echo '{"version":"9.9.9","artifacts":[]}' > "$RELDIR/manifest.json"
cat > "$CFG" <<TOML
bind = "127.0.0.1:$PORT"
db_path = "$DB"
token_hash = "$HASH"
releases_dir = "$RELDIR"
TOML
./target/debug/panel-server "$CFG" >/tmp/panel-smoke.log 2>&1 &
SRV=$!
trap 'kill $SRV 2>/dev/null || true; rm -f "$CFG" "$DB" "$DB-wal" "$DB-shm"' EXIT
for _ in $(seq 1 40); do
  curl -sf "http://127.0.0.1:$PORT/healthz" >/dev/null && break
  sleep 0.25
done
BASE="http://127.0.0.1:$PORT"
AUTH=(-H "Authorization: Bearer $TOKEN")

fail() { echo "FAIL: $1"; exit 1; }

curl -sf "$BASE/healthz" | grep -q '"ok":true' || fail "healthz"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/api/sync/pull?since=0")" = "401" ] || fail "unauth should be 401"
[ "$(curl -s -o /dev/null -w '%{http_code}' -H "Authorization: Bearer wrong" "$BASE/api/sync/pull?since=0")" = "401" ] || fail "wrong token should be 401"

PUSH=$(curl -sf "${AUTH[@]}" -H 'Content-Type: application/json' --data @"$ROOT/protocol/fixtures/sync-push.json" "$BASE/api/sync/push")
echo "$PUSH" | grep -q '"seqs"' || fail "push"
PULL=$(curl -sf "${AUTH[@]}" "$BASE/api/sync/pull?since=0")
echo "$PULL" | grep -q 'task-1' || fail "pull record"
# The first monitor sample takes a couple of seconds.
for _ in $(seq 1 40); do
  curl -sf "${AUTH[@]}" "$BASE/api/state" | grep -q '"hostname"' && break
  sleep 0.25
done
curl -sf "${AUTH[@]}" "$BASE/api/state" | grep -q '"hostname"' || fail "state"
curl -sf "${AUTH[@]}" "$BASE/api/usage/summary?days=7" | grep -q '"activeHours"' || fail "usage summary"
curl -sf "${AUTH[@]}" -H 'Content-Type: application/json' -d '{"level":"warn","title":"smoke","body":"blast"}' "$BASE/api/notices" | grep -q '"title":"smoke"' || fail "notice push"
curl -sf "${AUTH[@]}" "$BASE/api/notices" | grep -q '"fail2ban"\|"smoke"' || fail "notice list"
curl -sf "$BASE/releases/manifest.json?token=$TOKEN" | grep -q '9.9.9' || fail "releases manifest (query token)"
[ "$(curl -s -o /dev/null -w '%{http_code}' "$BASE/releases/../config.toml?token=$TOKEN")" != "200" ] || fail "path traversal blocked"

echo "smoke: all checks passed"
