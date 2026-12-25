# Panel HTTP and WebSocket protocol

Protocol v1 gains additive endpoints and event types. The [sync schema](../protocol/schema.json), [workspace schema](../protocol/workspace.json), [event shapes](../protocol/events.json) and [fixtures](../protocol/fixtures/) are shared by the SwiftUI and Quickshell clients.

Use `Authorization: Bearer <token>` on every route except `/healthz` and `/drop/{token}`. Existing sync, state, usage, notice, release and WebSocket routes also accept the legacy `?token=` parameter. Send JSON with `Content-Type: application/json`. Unless otherwise marked, timestamps and countdown anchors are Unix milliseconds UTC. Date strings use the location's `YYYY-MM-DD`.

## HTTP routes

| Method and path | Request | Success |
| --- | --- | --- |
| `GET /api/sync/pull?since=0` | Nonnegative cursor | `200 {cursor, records}` |
| `POST /api/sync/push` | `{deviceId, records}` | `200 {seqs, rejected}` |
| `GET /v1/state` | | `200` server state, also available at `GET /api/state` |
| `POST /v1/alerts/snooze` | `{rule, durationSeconds}` | `200 {rule, until}` |
| `DELETE /v1/alerts/snooze/{rule}` | URL-encoded rule | `204` |
| `GET /v1/alerts/snoozes` | | `200 {snoozes}` |
| `POST /v1/capture` | `{id, kind, title, body?, pinned?}` | `200 {seq, record}` |
| `GET /api/focus` | | `200` focus state |
| `POST /api/focus` | Focus command with `expectedRevision` | `200` updated focus state |
| `GET /api/clipboard` | | `200 {records}`, pinned first, newest first within each group |
| `DELETE /api/clipboard?includePinned=false` | Optional `includePinned` boolean | `200 {cleared}` |
| `GET /api/shelf` | | `200 {files}`, newest first |
| `POST /api/shelf` | One multipart `file` field | `201` file metadata |
| `GET /api/shelf/{id}` | | `200` binary attachment |
| `DELETE /api/shelf/{id}` | | `204` |
| `POST /api/phone-drop/tokens` | `{ttlSeconds?, maxUses?}`, use `{}` for defaults | `201 {uploadUrl, expiresAt, maxUses, maxFileBytes}` |
| `GET /drop/{token}` | Phone Drop URL | `200` HTML form |
| `POST /drop/{token}` | One multipart `file` field | `201` file metadata or HTML confirmation for `Accept: text/html` |
| `GET /api/prayer` | | `200` schedule or JSON `null` |
| `PUT /api/prayer` | Location object, or JSON `null` to clear | `200` saved location's schedule or JSON `null` |
| `POST /api/prayer/preview` | Location object | `200` schedule without saving the location |
| `GET /api/media` | | `200` live now-playing state or JSON `null` |
| `PUT /api/media` | Now-playing update | `200` current state or JSON `null` |
| `GET /api/license` | | `200` tier and capability flags |
| `GET /api/checkout` | | `200 {options}` |

A rejected API request normally returns `{"error":"code"}`. Handle `401` credentials, `403` invalid upload origin, `404` unavailable drop or file, `413` size limits, `415` unsupported media type, `429` rate limits with `Retry-After`, `503` disabled Phone Drop or busy upload slots, and `507` shelf capacity. A stale focus command returns `409` with the current focus state as its body. JSON request bodies are limited to 1 MiB.

## WebSocket and reconnect

Connect to `/ws` with the bearer header. The server sends `hello`, `server.state`, `focus.state`, `prayer.state`, `media.state` and `shelf.changed` in that order. Subsequent updates can arrive in any event type.

| Event | Fields after `type` | Client behavior |
| --- | --- | --- |
| `hello` | `cursor` | Run a pull from the locally stored cursor. |
| `record.changed` | `seq`, `record` | Pull from the saved cursor to recover gaps and apply current records. |
| `focus.state` | `state` | Use the latest timer revision and anchor the countdown locally. |
| `prayer.state` | `state` | Replace the schedule. JSON `null` clears it. |
| `media.state` | `state` | Replace now playing. JSON `null` clears it. |
| `shelf.changed` | | Refresh `GET /api/shelf`. |
| `server.state` | `state` | Replace the server snapshot, including the active snoozes and latest service checks. |
| `notice`, `usage.summary` | Existing fields | Continue applying the existing notice and usage contract. |

Store the cursor returned by a successful pull. The server can skip obsolete clipboard events and disconnect slow WebSocket consumers. On reconnect, refetch from the persisted cursor and reload the shelf. Clients with HTTP polling use the same routes and server-clock anchors. Incoming WebSocket messages and frames are limited to 4 KiB. Commands use HTTP.

## Alert snoozes and service health

Send `{"rule":"all","durationSeconds":1800}` to mute every generated alert for 30 minutes. Durations are whole seconds from 300 through 86,400. The server persists one deadline per rule in SQLite and a second POST for the same rule replaces that deadline. Unknown rules and out-of-range durations return `400`. Deleting a rule is idempotent. Deleting `all` cancels the global snooze while individual snoozes continue to apply.

Rule IDs are `conn-burst`, `req-spike`, `ssh-fail-burst`, `high-cpu`, `disk-full`, `ai-plan-near-limit`, `active-hours-target` and `systemd:<configured-unit>`. For example, use `systemd:caddy.service` to mute Caddy health notices. During a snooze, matching generated notices are suppressed. Existing notices remain in history, and manually posted notices continue to arrive.

`GET /v1/alerts/snoozes` returns entries sorted by rule, for example `{"snoozes":[{"rule":"all","until":1798230600000}]}`. The same array appears in the `server.state` event's `state` and in both HTTP state routes. Each snooze is active while the server clock is strictly before `until` (UTC Unix milliseconds). For “Alerts muted until HH:MM,” convert the global deadline to local time. For an individual rule covered by both snoozes, use the later deadline. Use the deadline itself to clear the indicator, even between snapshots. A snooze change broadcasts an updated snapshot immediately, and subsequent monitor samples omit elapsed entries.

Enable service health checks with `[monitor]` and `systemd_units = ["caddy.service", "postgresql.service"]`. The default list is empty. The server accepts up to 20 unique unit names, each 1–128 ASCII characters from `[A-Za-z0-9@._:-]`, excluding `.` and names containing `..`. Invalid configuration fails to load. Every check directly invokes `systemctl is-active -- <unit>` with a one-second timeout. Checks run about every 15 seconds.

HTTP and WebSocket snapshots include `services`, for example `[{"name":"caddy.service","state":"active","checked_at":1798228800000}]`. Before the first check, the array is empty. States are `active`, `inactive`, `failed` and `unknown`. A timeout, unavailable command or unrecognized status yields `unknown`. The first check establishes a baseline. A later transition to `failed` sends an `alert` and a transition to `inactive` sends a `warn`, subject to the applicable snoozes.

## Focus timer

The snapshot contains `revision`, `mode`, `durationSeconds`, `remainingMs`, nullable `endsAt`, `sessionCount`, `sessionsToday`, `dailyGoal`, `goalDate`, `timezone` and `serverNow`. A non-idle mode with a null `endsAt` is paused. When running, decrement the initial `remainingMs` using local elapsed time and refresh from the next server snapshot. The server completes the timer at its deadline.

| Action | Additional fields and behavior |
| --- | --- |
| `start` | From idle, send `mode` as `focus`, `short_break` or `long_break`. Optional `durationSeconds` is 1–14,400 and defaults to 1,500, 300 or 900 respectively. Omit both fields to resume from pause. |
| `pause` | Preserves the remaining time. |
| `reset` | Returns to idle and keeps session counters. |
| `complete` | Finishes the active session immediately and returns to idle. Only focus increments counters. |
| `set_goal` | Send `dailyGoal` from 1 to 100. Default is 4. |

Use the snapshot revision for every command. Apply a `409` snapshot before deciding whether to retry an action. The `focus_timezone` server setting controls daily goal rollover and the date assigned to completions after a restart. Existing `focus_session` records remain available for legacy session history.

## Tasks, notes and clipboard

Create and update by pushing a full record. Read with pull and locally filter by `kind` and `deleted`. Delete by pushing the same ID and kind with a newer `updatedAt`, `deleted: true`, and `data: {}`. To preserve edits when clocks or sessions overlap, the winning version is the greater `(updatedAt, deviceId)`. After a rejected push, pull and reapply deliberate edits against the winning version. Use globally unique IDs and keep the kind stable for each ID.

Tasks support `title`, `body`, `done`, `due` (timestamp or null), `priority` (`low`, `normal`, `high`), and `pinned`. Notes support `title`, `body` and `pinned`. Older payloads can omit these fields.

Use records of kind `clip` for clipboard creation, pinning and deletion. Active entries accept `text` of 1–8,000 Unicode characters, optional `source`, optional boolean `pinned`, and optional nullable `expiresAt`. Skip concealed clipboard types before sending. If a previously synced entry becomes sensitive, push its ID with `sensitive: true` or `redacted: true` and omit the text. The server replaces the entry with a text-free tombstone, including when a redaction carries an out-of-date client timestamp. Treat server clipboard tombstones as final and create a new ID for a new copy.

The clipboard cap is 500 active entries on Free and 2,000 on Pro. Eviction removes the oldest unpinned entries first, then the oldest pinned entries if all slots are pinned. A pin survives default clearing and still obeys expiry. Keep the cursor and process tombstones to remove content from local caches.

### Quick capture

Send `{"id":"capture-1","kind":"task","title":"Check uptime","body":"Open the panel","pinned":true}`. Both kinds accept optional `body` and `pinned` fields. Use a nonblank title and an ID of 1–128 UTF-8 bytes. Generate the ID once on the client and reuse it for retries.

A new capture creates a normal sync record with server-assigned `updatedAt` and `deviceId: "panel-server"`. Tasks start with `done: false`. The response contains the sync sequence and full record, for example:

```json
{"seq":42,"record":{"id":"capture-1","kind":"task","updatedAt":1798228800000,"deleted":false,"deviceId":"panel-server","data":{"title":"Check uptime","body":"Open the panel","pinned":true,"done":false}}}
```

Creation broadcasts `record.changed`. Reusing an existing ID with the same kind returns its current record and sequence, including any later edits or tombstone, without a new event. Reusing the ID with a different kind returns `409 {"error":"capture_kind_conflict"}`. Use normal sync push to edit a captured item.

## File Shelf and Phone Drop

A file response contains `id`, `name`, `mimeType`, `sizeBytes`, `uploadedAt`, and `expiresAt`. The server assigns an opaque hex ID and sanitizes the filename for display and download. Download from the authenticated shelf path derived from the file ID. Existing `shelf_item` records carry legacy local metadata and remain syncable.

Use the returned `uploadUrl` as the QR payload. The same URL serves an HTML form to a phone and accepts its upload. Token TTL is 15–900 seconds, default 300. The 1–10 uses count successful uploads, default one. An expired or spent link returns `404`. The link grants upload access by possession. Keep it out of application, analytics, and proxy logs. For browser submissions with an `Origin` header, the origin must match the configured public-to-the-phone origin.

The per-file limit is 10 MiB. The multipart body can include up to an extra 16 KiB of framing. Allowed content includes PNG, JPEG, GIF, WebP, HEIC, AVIF, PDF, ZIP, QuickTime, MP4, and UTF-8 text. The bytes must match the supported signature or text rules. A declared type must match the detected type or use `application/octet-stream`. All downloads use `application/octet-stream` and attachment disposition.

Shelf files expire after 24 hours. An installation can hold up to 100 live files and 100 MiB total. Expired files are hidden immediately and cleaned up on the next maintenance pass. A shelf event invalidates the list after successful upload, deletion, or cleanup.

## Prayer times

A location requires `latitude`, `longitude`, and an IANA `timezone`. Optional fields are `city` for display, `method` (`kemenag` by default), `hanafiAsr`, `ramadan`, and `elevationMeters`. Supply coordinates from the device or a local city list.

| Method | Fajr | Isha |
| --- | --- | --- |
| `kemenag` | 20° | 18° |
| `mwl` | 18° | 17° |
| `isna` | 15° | 15° |
| `umm_al_qura` | 18.5° | 90 minutes after Maghrib, or 120 when `ramadan` is true |

Kemenag uses the published precautionary rounding approach and includes Imsak 10 minutes before Fajr. The engine uses offline solar coordinates, time-zone rules, and approximate high-latitude fallbacks marked `estimated`. Published city timetables may have additional local adjustments. [Kemenag's worked example](https://simbi.kemenag.go.id/eliterasi/storage/perpustakaan/slims/repository/03f85417caf65e123a2d5f552fdd0102.pdf#page=92) · [Kemenag Fajr criteria](https://kemenag.go.id/nasional/kriteria-waktu-subuh-20-derajat-benar-secara-fikih-dan-sains-qq3pfh) · [Calculation methods](https://github.com/batoulapps/adhan-swift/blob/main/METHODS.md) · [ISNA angles](https://ibadarrahman.org/wp-content/uploads/2020/11/PrayerCalculationsNotes.pdf#page=1) · [USNO solar coordinates](https://aa.usno.navy.mil/faq/sun_approx).

A schedule contains `location`, `date`, `times`, `nextPrayer`, `countdownSeconds` and `serverNow`. Each time contains `name`, `at` and `estimated`. The next prayer includes the next day's Fajr when appropriate and excludes Imsak and sunrise. Anchor the UI to `nextPrayer.at` and `serverNow`. A socket event refreshes the snapshot at schedule and prayer boundaries. Previewing a location leaves the shared location and WebSocket state unchanged.

## Media and checkout

Send `deviceId`, `playback` (`playing`, `paused`, or `stopped`), and a `title` when playing or paused. Optional fields are `trackId`, `artist`, `album`, `durationMs`, `positionMs`, and `lyrics: {lrclibId, instrumental, hasSyncedLyrics}`. The returned position is anchored to `updatedAt`. Refresh before `expiresAt` (90 seconds), for example every 30 seconds while sharing. The last playing or paused update is active. Only its owner can clear it by sending `stopped`. The payload carries metadata and a cache identifier. The clients manage authorized lyrics material locally.

Both tiers retain multi-device sync and existing personal workflows. Pro increases clipboard capacity. The license response lists the planned Pro capabilities separately from currently available features. Checkout returns configured HTTPS links with provider and method identifiers. License provisioning is controlled by the server operator.
