# Server monitor

`panel-server` samples the Ubuntu host every 2 seconds and pushes `server.state` to connected panels (WS on macOS, polling on Omarchy).

What is read (all without root, from `/proc`, `/sys`, systemd journal, optional nginx access log):

- CPU load/percent, memory, root disk usage, uptime
- network rx/tx bytes per second
- TCP established/SYN-rec/accept-queue, socket count, top source IPs
- SSH login failures per minute (journalctl, fallback `/var/log/auth.log`)
- HTTP requests per second + status mix (tail fallback `nginx` access log, optional)
- top processes by CPU/mem
- Tailscale peers (`tailscale status --json`, optional)

## Alerts

Rules live in `[alerts]` of `/etc/panel/config.toml` (defaults match `protocol/fixtures/alerts.json`): connection bursts, request spikes, SSH failure bursts, sustained CPU, disk full, new source IP hitting many ports, AI plan near limit, daily active-hours target. Fired alerts are debounced, persisted, broadcast as `notice`, and listed in `state.recentNotices`.

## Push your own notices

```sh
curl -s -X POST http://<tailscale-ip>:8787/api/notices \
  -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' \
  -d '{"level":"alert","title":"fail2ban","body":"Banned 203.0.113.9"}'
```

Any server script, fail2ban action, or cron hook can notify both panels this way.
