# Panel server features

| Feature | Ready for desktop integration |
| --- | --- |
| Shared focus timer | Start, pause, resume, reset or finish from either device. SQLite preserves the active session, completed-session counters and daily goal. |
| Clipboard history | Synced text, pins, clear, expiry and redaction. Free keeps up to 500 live clips and Pro keeps up to 2,000. |
| File Shelf and Phone Drop | Direct uploads from authenticated clients and limited-use QR links for phones. The shelf syncs metadata and makes file contents available for authenticated download. |
| Tasks and notes | Offline-capable record sync, task priorities and due dates, and pins on both kinds. |
| Prayer times | Offline calculation for Kemenag RI, MWL, ISNA and Umm al-Qura. One shared location and an independent preview endpoint. |
| Now playing | Optional metadata relay with a position anchor and lyrics-cache identifier. |
| License status and checkout | Free and Pro status plus configurable Piti QRIS and virtual account links, global checkout and Telegram. Custom alert webhooks and team monitoring are planned Pro features. |

The [HTTP and WebSocket contract](PROTOCOL.md) defines the requests, events, limits and reconnect behavior. The [development guide](DEVELOPMENT.md) covers local setup and operator configuration.
