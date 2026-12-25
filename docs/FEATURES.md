# Panel server features

| Feature | Ready for desktop integration |
| --- | --- |
| Shared focus timer | Start, pause, resume, reset or finish from either device. SQLite preserves the active session, completed-session counters and daily goal. |
| Clipboard history | Synced text, pins, clear, expiry and redaction. Free keeps up to 500 live clips and Pro keeps up to 2,000. |
| File Shelf and Phone Drop | Direct uploads from authenticated clients and limited-use QR links for phones. The shelf syncs metadata and makes file contents available for authenticated download. |
| Tasks and notes | Offline-capable record sync, task priorities and due dates, and pins on both kinds. |
| Quick capture | One line becomes a task or a note. The clients save it on the device first and send it once the server answers, without duplicates. |
| Alert mutes | Mute one alert or all of them for 30 minutes or 2 hours. Every connected client shows the same deadline. |
| Service health | Watched systemd services, with the ones that are down first. |
| Prayer times | Offline calculation for Kemenag RI, MWL, ISNA and Umm al-Qura. One shared location and an independent preview endpoint. |
| Now playing | Optional metadata relay with a position anchor and lyrics-cache identifier. |
| License status and checkout | Free and Pro status plus configurable Piti QRIS and virtual account links, global checkout and Telegram. Custom alert webhooks and team monitoring are planned Pro features. |

The [HTTP and WebSocket contract](PROTOCOL.md) defines the requests, events, limits and reconnect behavior. The [development guide](DEVELOPMENT.md) covers local setup and operator configuration.
