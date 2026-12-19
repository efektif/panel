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

- Run once: `scripts/release.sh --init-keys`. Creates an Ed25519 update key in `~/.config/panel/keys/` and a local self-signed "Panel Local" code-signing identity (Keychain).
- **macOS**: app signed with `codesign --sign "Panel Local"` + hardened runtime. Apple *notarization* needs the paid Developer Program; without it Gatekeeper warns on first launch only (right-click → Open). Auto-update is a built-in Ed25519 updater (CryptoKit): the app downloads `<server>/releases/Panel-<ver>.zip`, verifies SHA-256 + signature against the public key embedded in `Info.plist` (`PanelUpdatePublicKey`), verifies the new bundle with `codesign --verify --deep --strict`, then swaps `~/Applications/Panel.app` and relaunches. No Sparkle dependency.
- **Omarchy**: release tarball is Ed25519-signed (`~/.config/panel/update-pubkey.pem`); `~/.local/bin/panel-update` verifies checksum + signature before replacing `~/.config/omarchy/plugins/panel/` and restarting the shell. Daily systemd user timer + "Check updates" in the popout.
- Release: `PANEL_RELEASE_HOST=user@server scripts/release.sh 0.2.0` builds, signs, packages, writes `manifest.json` + `appcast.xml`, and rsyncs into `/var/lib/panel/releases`.
- Signing keys are never committed (see `.gitignore`).

## Deferred (not in v1)

Phone drop with QR pairing (scan to send files from a phone on the same Wi-Fi onto the shelf — Tailscale folder/AirDrop share covers it), audio recording, prayer/stocks/health-style integrations, Windows build.
