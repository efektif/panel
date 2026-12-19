# Tailscale setup (Mac + Omarchy + Ubuntu server)

Panel only talks over your tailnet. Nothing binds to a public interface.

1. Install Tailscale on all three machines and sign in to the same tailnet:
   - Mac: App Store / `brew install --cask tailscale`
   - Omarchy: `sudo pacman -S tailscale && sudo systemctl enable --now tailscaled && sudo tailscale up`
   - Ubuntu server: `curl -fsSL https://tailscale.com/install.sh | sh && sudo tailscale up`
2. On the server get its tailnet IP:
   ```sh
   tailscale ip -4        # e.g. 100.64.0.12
   ```
3. Choose a token and its hash:
   ```sh
   TOKEN=$(openssl rand -hex 32)
   printf '%s' "$TOKEN" | sha256sum
   ```
4. Install the server bound to the tailnet IP (on the server):
   ```sh
   TOKEN=$TOKEN BIND=100.64.0.12:8787 sudo -E scripts/install-server.sh
   ```
   Confirm it listens only on the tailnet address:
   ```sh
   ss -ltnp | grep 8787        # should show 100.64.0.12:8787
   ```
5. Clients:
   ```sh
   # Mac
   PANEL_SERVER=http://100.64.0.12:8787 PANEL_TOKEN=$TOKEN scripts/install-mac.sh
   # Omarchy
   PANEL_SERVER=http://100.64.0.12:8787 PANEL_TOKEN=$TOKEN scripts/install-omarchy.sh
   ```
6. Check reachability from each client:
   ```sh
   curl -s http://100.64.0.12:8787/healthz
   ```
7. Optional TLS instead of plain HTTP over WireGuard:
   ```sh
   sudo tailscale serve --bg 8787
   tailscale serve status      # use https://<machine>.<tailnet>.ts.net as PANEL_SERVER
   ```

Tailscale ACLs: restrict port 8787 to your own devices if the tailnet is shared.
