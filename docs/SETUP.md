# Setup

Three machines, one panel:

- **Ubuntu server** — runs `panel-server` (sync API + monitor agent). Reachable only over Tailscale.
- **macOS** — black Dynamic Island panel around the notch.
- **Omarchy (Hyprland)** — top-bar Quickshell plugin that follows the Omarchy theme.

## 1. Ubuntu server

```sh
sudo useradd --system --home /var/lib/panel --shell /usr/sbin/nologin panel
sudo mkdir -p /etc/panel /var/lib/panel /var/lib/panel/releases
# copy the panel-server binary to /usr/local/bin/panel-server
sudo cp server/deploy/panel-server.service /etc/systemd/system/
sudo cp server/config.example.toml /etc/panel/config.toml
# edit /etc/panel/config.toml: bind = "<tailscale-ip>:8787", token_hash = ...
sudo systemctl enable --now panel-server
```

Generate a token and its hash:

```sh
TOKEN=$(openssl rand -hex 32)
printf '%s' "$TOKEN" | sha256sum   # put this in token_hash
```

Binding to the Tailscale IP (or `100.x` interface) means nothing is exposed to the public internet. Confirm with `ss -ltnp | grep 8787`.

## 2. macOS

```sh
scripts/install-mac.sh            # builds, installs to ~/Applications, stores token in Keychain
```

First launch: right-click the app → **Open** (local self-signed signing; see `docs/DEVELOPMENT.md`). No Dock icon; it lives in the menu bar and around the notch.

## 3. Omarchy

```sh
scripts/install-omarchy.sh        # copies plugin to ~/.config/omarchy/plugins/panel, rescanPlugins
```

Add the widget to the bar: `omarchy-shell shell rescanPlugins`, then place `panel` in `~/.config/omarchy/shell.json` (or via the bar's drag/reorder). Token lives in `~/.config/panel/token`.

## Tailscale

All devices join the same tailnet. The server advertises its Tailscale IP; clients use `http://<tailscale-ip>:8787`. See `scripts/tailscale.md`.
