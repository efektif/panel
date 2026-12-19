# Sync

Offline-first, last-write-wins, no accounts.

- Every synced object is a **record**: `{ id, kind, updatedAt, deleted, deviceId, data }` (`protocol/schema.json`).
- Clients keep a local store with a dirty flag and a server `cursor`.
- **Pull**: `GET /api/sync/pull?since=<cursor>` → `{ cursor, records }`.
- **Push**: `POST /api/sync/push` with `{ deviceId, records }`. Server keeps the newest `updatedAt`; ties broken by `deviceId`. Deletes are tombstones (`deleted: true`).
- Every accepted change gets a monotonically increasing server `seq`; the op-log is what pull returns and what `/ws` broadcasts as `record.changed`.

Record kinds: `task`, `note`, `clip`, `focus_session`, `usage_day`, `ai_usage`, `setting`, `shelf_item`, `device`, `notice_ack`.

## Scope

Synced: tasks, notes, clipboard text (≤ 8000 chars), shelf metadata, focus state, usage days (active hours, app/game minutes), AI usage snapshots, settings, notices/acks, device presence.
Not synced: calendar events (macOS local only), file contents, passwords/concealed clipboard entries.

## Usage aggregation

`GET /api/usage/summary?days=7` is derived from synced `usage_day` / `ai_usage` records and emitted as `usage.summary`. The client cache keeps the last summary so both panels agree offline.

## Auth

`Authorization: Bearer <token>`. The server stores only `sha256(token)` in config. Nothing listens off-Tailscale.
