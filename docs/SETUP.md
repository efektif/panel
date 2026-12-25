# Setup

Three machines, one panel:

- **Ubuntu server** — runs `panel-server` (sync API + monitor agent). Reachable only over Tailscale.
- **macOS** — black Dynamic Island panel around the notch.
- **Omarchy (Hyprland)** — top-bar Quickshell plugin that follows the Omarchy theme.

## 1. Ubuntu server

```sh
TOKEN=$(openssl rand -hex 32)
TOKEN=$TOKEN BIND=<tailscale-ip>:8787 sudo -E scripts/install-server.sh
```

`install-server.sh` creates the `panel` user, installs `/usr/local/bin/panel-server`, writes `/etc/panel/config.toml` (bind on the Tailscale IP + token hash), installs and starts `panel-server.service`.

Generate a token and its hash:

Binding to the Tailscale IP (or `100.x` interface) means nothing is exposed to the public internet. Confirm with `ss -ltnp | grep 8787`.

## 2. macOS

```sh
scripts/install-mac.sh            # builds, installs to ~/Applications, stores token in Keychain
```

First launch: right-click the app → **Open** (local self-signed signing; see `docs/DEVELOPMENT.md`). No Dock icon; it lives in the menu bar and around the notch. Control-Option-P opens it from any app, and the server address and token can be changed under Settings.

## 3. Omarchy

```sh
scripts/install-omarchy.sh        # copies plugin to ~/.config/omarchy/plugins/morizkay.panel, rescanPlugins
```

Add the widget to the bar: `omarchy-shell shell rescanPlugins`, then place `morizkay.panel` in `~/.config/omarchy/shell.json` (or via the bar's drag/reorder). Token lives in `~/.config/panel/token`, and Settings in the panel can replace it.

To open it from a key, bind `omarchy-shell morizkay.panel toggle`. `show <page>`, `focus`, `sync` and `hide` work the same way.

## Keys, on both

| Key | Does |
| --- | --- |
| `1` to `7`, `h` `l` | Change page |
| `j` `k` or arrows, Return | Move through a list, use the row |
| `n`, `p`, `x`, `u` | New, pin, delete or redact, undo a delete |
| `s` | Start or pause focus, on Today and Focus |
| `t` | Switch the view inside a page |
| Escape | Leave the field, then the note, then the panel |

## Tailscale

All devices join the same tailnet. The server advertises its Tailscale IP; clients use `http://<tailscale-ip>:8787`. See `scripts/tailscale.md`.
