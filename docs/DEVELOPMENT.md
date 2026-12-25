# Development

```
server/   Rust axum + SQLite (sync, monitor, alerts, WS, releases)
mac/      SwiftPM: SwiftUI + AppKit notch panel
linux/    Quickshell QML plugin for omarchy-shell
protocol/ JSON schema + fixtures (shared contract)
scripts/  dev, install, smoke, release
```

## Run the server locally

```sh
scripts/dev-server.sh          # builds, runs on 127.0.0.1:8787 with token "dev"
curl -s -H "Authorization: Bearer dev" http://127.0.0.1:8787/healthz
cargo fmt --manifest-path server/Cargo.toml --check
cargo clippy --manifest-path server/Cargo.toml --all-targets -- -D warnings
cargo test --manifest-path server/Cargo.toml
```

## Build clients

```sh
swift build --package-path mac    # macOS only
swift test --package-path mac     # PanelCore, also runs on Linux
node --test linux/tests/          # plugin helpers
omarchy plugin validate linux/omarchy-plugin
```

`mac/Sources/PanelCore` holds the protocol types, HTTP client, merge rule, focus timer, lyrics parser and city list without any Apple framework. `mac/Sources/Panel` is the app. The Omarchy plugin keeps the same helpers in `linux/omarchy-plugin/lib/`, one shared `Store.qml`, and one file per page. Change a rule in both.

## Quick capture shortcut

Press `C` in the open panel to type a task or note. On Omarchy, bind a key to the same field from anywhere:

```lua
o.bind("SUPER + ALT + N", "Add task or note", "omarchy-shell morizkay.panel capture")
```

On macOS, use Add Task or Note in the menu bar.

## Protocol changes

Use the [HTTP and WebSocket contract](PROTOCOL.md) and the JSON schemas under `protocol/`. Keep the HTTP, WebSocket and polling paths compatible with existing clients. Update fixtures when changing a wire shape.

## Focus, Phone Drop and checkout configuration

Use an IANA name for `focus_timezone` in the TOML config. The default is `UTC`. Set `phone_drop_origin` to an HTTP(S) origin reachable by the phone, such as a private HTTPS Tailscale name. Leave it unset to disable Phone Drop. Authenticated shelf uploads remain available. The server uses the configured origin for QR links and checks the originating browser on submissions.

For a local Phone Drop smoke test, start the development server with `PANEL_PHONE_DROP_ORIGIN=http://127.0.0.1:8787 scripts/dev-server.sh`. With `jq` available, the following uses a repository text file as the test payload.

```sh
url=$(curl --fail-with-body -sS http://127.0.0.1:8787/api/phone-drop/tokens \
  -H 'Authorization: Bearer dev' -H 'Content-Type: application/json' \
  -d '{}' | jq -r .uploadUrl)
curl --fail-with-body -sS -F 'file=@docs/FEATURES.md;type=text/plain' "$url"
curl --fail-with-body -sS -H 'Authorization: Bearer dev' http://127.0.0.1:8787/api/shelf
```

The default license tier is Free. The systemd service optionally reads `/etc/panel/billing.env`. Set the desired variables in that file, or export them when starting the server manually.

| Environment variable | Value |
| --- | --- |
| `PANEL_LICENSE_TIER` | `free` or `pro` |
| `PANEL_CHECKOUT_QRIS_URL` | Piti QRIS hosted checkout HTTPS URL |
| `PANEL_CHECKOUT_VA_URL` | Piti virtual account hosted checkout HTTPS URL |
| `PANEL_CHECKOUT_GLOBAL_URL` | Global hosted checkout HTTPS URL |
| `PANEL_CHECKOUT_TELEGRAM_URL` | HTTPS checkout or support link on `t.me` |

Skip variables for unavailable checkout options. The server exposes these links and reads the operator-set tier. The payment providers handle checkout.

The SQLite database stores shelf blobs, token digests, and workspace data with WAL enabled. The systemd service creates files with a private umask. Treat the database, its WAL and backups as sensitive. The server prunes expired entries at startup and at 30-second intervals, and checkpoints during graceful shutdown. Use a private bind address, keep bearer headers and drop URLs out of logs, and use the authenticated devices' trusted LAN or Tailscale network. Rate limiting keys off the direct connection address. Requests behind a reverse proxy share the proxy's address for rate limiting.

## Signing and auto-update

- Run once: `scripts/release.sh --init-keys`. Creates an Ed25519 update key in `~/.config/panel/keys/` and a local self-signed "Panel Local" code-signing identity (Keychain).
- **macOS**: app signed with `codesign --sign "Panel Local"` + hardened runtime. Apple *notarization* needs the paid Developer Program; without it Gatekeeper warns on first launch only (right-click → Open). Auto-update is a built-in Ed25519 updater (CryptoKit): the app downloads `<server>/releases/Panel-<ver>.zip`, verifies SHA-256 + signature against the public key embedded in `Info.plist` (`PanelUpdatePublicKey`), verifies the new bundle with `codesign --verify --deep --strict`, then swaps `~/Applications/Panel.app` and relaunches. No Sparkle dependency.
- **Omarchy**: release tarball is Ed25519-signed (`~/.config/panel/update-pubkey.pem`); `~/.local/bin/panel-update` verifies checksum + signature before replacing `~/.config/omarchy/plugins/morizkay.panel/` and restarting the shell. Daily systemd user timer + "Check updates" in the popout.
- Release: `PANEL_RELEASE_HOST=user@server scripts/release.sh 0.2.0` builds, signs, packages, writes `manifest.json` + `appcast.xml`, and rsyncs into `/var/lib/panel/releases`.
- Signing keys are never committed (see `.gitignore`).

## Deferred

Audio recording, stocks and health integrations, and a Windows build.
