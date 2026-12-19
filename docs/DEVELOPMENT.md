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
cargo test --manifest-path server/Cargo.toml
```

## Build clients

```sh
swift build --package-path mac
```

## Protocol changes

Update `protocol/schema.json` + fixtures first, then the server, then clients.

## Signing and auto-update

- **macOS**: signed with a local self-signed `Code Signing` certificate (`codesign --sign "Panel Local"`), hardened runtime. Apple *notarization* needs the paid Developer Program; without it Gatekeeper warns on first launch only (right-click → Open). Auto-update uses Sparkle 2 with an EdDSA key pinned in the app; artifacts come from the panel server over Tailscale (`/appcast.xml`, `/releases/*`).
- **Omarchy**: release tarballs are GPG-signed; the updater verifies checksum + signature before replacing `~/.config/omarchy/plugins/panel/` and restarting the shell. Daily systemd user timer + "Check for updates" in the popout.
- Signing keys are never committed (see `.gitignore`). Generate with `scripts/release.sh --init-keys`.

## Deferred (not in v1)

Phone drop with QR pairing (scan to send files from a phone on the same Wi-Fi onto the shelf — Tailscale folder/AirDrop share covers it), audio recording, prayer/stocks/health-style integrations, Windows build.
