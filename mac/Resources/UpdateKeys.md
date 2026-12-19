# Update signing keys

Panel uses an in-app Ed25519 updater (no Sparkle dependency): the Mac app embeds its
public key in `Info.plist` as `PanelUpdatePublicKey` (base64 raw key), downloads the
artifact from `<server>/releases/...`, verifies SHA-256 + Ed25519 signature with CryptoKit,
checks the new bundle's code signature, then swaps `~/Applications/Panel.app`.

- Generate keys once: `scripts/release.sh --init-keys`
  - `~/.config/panel/keys/update_ed25519.pem` — private key, never commit
  - `linux/updater/panel-update.pub` — public PEM used by the Omarchy updater
  - Mac public raw key — embedded in `Info.plist` when `scripts/release.sh` builds the app
- Code signing on macOS: a local self-signed "Panel Local" code-signing identity
  (`scripts/release.sh --init-keys`). Apple notarization needs the paid Developer Program;
  without it Gatekeeper warns on first launch only.
