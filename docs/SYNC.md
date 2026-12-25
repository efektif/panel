# Sync

Offline-first, last-write-wins, no accounts.

- Every synced object is a **record**: `{ id, kind, updatedAt, deleted, deviceId, data }` (`protocol/schema.json`).
- Clients keep a local store with a dirty flag and a server `cursor`.
- **Pull**: `GET /api/sync/pull?since=<cursor>` → `{ cursor, records }`.
- **Push**: `POST /api/sync/push` with `{ deviceId, records }`. Server keeps the newest `updatedAt`; ties broken by `deviceId`. Deletes are tombstones (`deleted: true`).
- Each accepted change gets a monotonically increasing server `seq`. Pull returns the latest version of each record changed since the supplied cursor. Use WebSocket `record.changed` events to trigger pulls and recover from reconnects.

Record kinds: `task`, `note`, `clip`, `focus_session`, `usage_day`, `ai_usage`, `setting`, `shelf_item`, `device`, `notice_ack`.

## Scope

Record sync covers tasks, notes, clipboard text (up to 8,000 characters), legacy shelf metadata, focus history, usage days, AI usage snapshots, settings, notice acknowledgements, and device presence. Shared focus state and file contents use dedicated endpoints in the [workspace contract](PROTOCOL.md). Calendar events stay local to macOS, and clients skip concealed clipboard entries.

## Usage aggregation

`GET /api/usage/summary?days=7` is derived from synced `usage_day` / `ai_usage` records and emitted as `usage.summary`. The client cache keeps the last summary so both panels agree offline.

## Auth

`Authorization: Bearer <token>`. The server stores only `sha256(token)` in config. Nothing listens off-Tailscale.
