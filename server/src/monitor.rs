use axum::extract::State;
use axum::http::header;
use axum::Json;
use serde_json::json;
use std::collections::HashMap;
use std::sync::Arc;

use crate::alerts;
use crate::model::SeqRecord;
use crate::notices::{self, Notice};
use crate::security::ApiError;
use crate::{AppState, Event};
use std::time::{Duration, Instant};

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct Sample {
    pub ts: i64,
    pub hostname: String,
    #[serde(rename = "uptimeSeconds")]
    pub uptime_seconds: u64,
    #[serde(rename = "load1")]
    pub load1: f64,
    #[serde(rename = "cpuPercent")]
    pub cpu_percent: f64,
    #[serde(rename = "memPercent")]
    pub mem_percent: f64,
    #[serde(rename = "diskPercent")]
    pub disk_percent: f64,
    #[serde(rename = "netRxBytesPerSec")]
    pub net_rx_bytes_per_sec: f64,
    #[serde(rename = "netTxBytesPerSec")]
    pub net_tx_bytes_per_sec: f64,
    #[serde(rename = "tcpEstablished")]
    pub tcp_established: u32,
    #[serde(rename = "tcpSynRecv")]
    pub tcp_syn_recv: u32,
    pub sockets: u32,
    #[serde(rename = "connByIp")]
    pub conn_by_ip: HashMap<String, u32>,
    #[serde(rename = "sshFailuresLastMinute")]
    pub ssh_failures_last_minute: u32,
    #[serde(rename = "httpRequestsPerSec")]
    pub http_requests_per_sec: Option<f64>,
    #[serde(rename = "httpStatusMix")]
    pub http_status_mix: HashMap<String, u32>,
    #[serde(rename = "tailscalePeers")]
    pub tailscale_peers: Vec<String>,
    #[serde(rename = "topProcesses")]
    pub top_processes: Vec<TopProcess>,
    #[serde(rename = "recentNotices")]
    pub recent_notices: Vec<crate::notices::Notice>,
    /// Internal: passive TCP opens per second over the last interval.
    #[serde(skip)]
    pub new_conn_per_sec: f64,
}

#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct TopProcess {
    pub name: String,
    pub cpu: f64,
    pub mem: f64,
}

#[derive(Default)]
pub struct MonitorState {
    pub last: std::sync::Mutex<serde_json::Value>,
}

impl MonitorState {
    pub fn new() -> Self {
        Self {
            last: std::sync::Mutex::new(json!({ "ts": now_ms(), "services": [] })),
        }
    }
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

/// Start the background sampler + alert loop. Uses a weak ref so tests/shutdown aren't held alive.
pub fn spawn(state: std::sync::Weak<AppState>) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut sampler = Sampler::new();
        let mut engine = alerts::AlertEngine::new();
        let mut services = Vec::new();
        let mut next_service_check = Instant::now();
        let mut tick = tokio::time::interval(Duration::from_secs(2));
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tick.tick().await;
            let Some(st) = state.upgrade() else { break };
            let cfg = &st.config;
            let mut sample = match sampler.sample(cfg).await {
                Ok(sample) => sample,
                Err(error) => {
                    tracing::warn!("monitor sample failed: {error}");
                    continue;
                }
            };
            let mut service_notices = Vec::new();
            if Instant::now() >= next_service_check && !cfg.monitor.systemd_units.is_empty() {
                let checked = futures_util::future::join_all(
                    cfg.monitor
                        .systemd_units
                        .iter()
                        .map(|unit| check_service(unit)),
                )
                .await;
                service_notices = service_transitions(&services, &checked);
                services = checked;
                next_service_check = Instant::now() + Duration::from_secs(15);
            }

            let _mutation = st.mutations.lock().unwrap();
            let now = now_ms();
            match alerts::active(&st, now) {
                Ok(snoozes) => {
                    for notice in engine
                        .evaluate(&sample, &cfg.alerts, &snoozes, now)
                        .into_iter()
                        .chain(service_notices.into_iter().filter(|notice| {
                            !alerts::is_snoozed(&snoozes, notice.rule.as_deref().unwrap_or(""), now)
                        }))
                    {
                        let _ = notices::store_and_broadcast(&st, notice);
                    }
                    sample.recent_notices = st.db.recent_notices(10).unwrap_or_default();
                    let mut value = json!(sample);
                    value["services"] = json!(services);
                    *st.monitor.last.lock().unwrap() = value.clone();
                    value["snoozes"] = json!(snoozes);
                    let _ = st.events.send(Event::ServerState(value));
                }
                Err(error) => tracing::warn!(error = error.1, "could not read active snoozes"),
            }
        }
    })
}

pub(crate) fn snapshot(state: &AppState) -> Result<serde_json::Value, ApiError> {
    let mut value = state.monitor.last.lock().unwrap().clone();
    value["snoozes"] = json!(alerts::active(state, now_ms())?);
    Ok(value)
}

pub async fn state_handler(
    State(state): State<Arc<AppState>>,
) -> Result<Json<serde_json::Value>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    Ok(Json(snapshot(&state)?))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "lowercase")]
enum ServiceState {
    Active,
    Inactive,
    Failed,
    Unknown,
}

#[derive(serde::Serialize)]
struct ServiceHealth {
    name: String,
    state: ServiceState,
    checked_at: i64,
}

fn parse_service_state(stdout: &[u8]) -> ServiceState {
    match String::from_utf8_lossy(stdout).trim() {
        "active" => ServiceState::Active,
        "inactive" => ServiceState::Inactive,
        "failed" => ServiceState::Failed,
        _ => ServiceState::Unknown,
    }
}

async fn check_service(unit: &str) -> ServiceHealth {
    let mut state = ServiceState::Unknown;
    if crate::config::valid_unit_name(unit) {
        let result = tokio::time::timeout(
            Duration::from_secs(1),
            tokio::process::Command::new("systemctl")
                .args(["is-active", "--", unit])
                .stdin(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .kill_on_drop(true)
                .output(),
        )
        .await;
        if let Ok(Ok(output)) = result {
            state = parse_service_state(&output.stdout);
        }
    }
    ServiceHealth {
        name: unit.into(),
        state,
        checked_at: now_ms(),
    }
}

fn service_transitions(previous: &[ServiceHealth], current: &[ServiceHealth]) -> Vec<Notice> {
    current
        .iter()
        .filter_map(|service| {
            let (level, status) = match service.state {
                ServiceState::Failed => ("alert", "failed"),
                ServiceState::Inactive => ("warn", "inactive"),
                _ => return None,
            };
            previous
                .iter()
                .any(|old| old.name == service.name && old.state != service.state)
                .then(|| {
                    Notice::new(
                        level,
                        format!("{} is {status}", service.name),
                        format!("Systemd reports that {} is {status}.", service.name),
                        Some(format!("systemd:{}", service.name)),
                    )
                })
        })
        .collect()
}

pub struct Sampler {
    last_ms: i64,
    last_rx: u64,
    last_tx: u64,
    last_passive_opens: u64,
    ssh: AuthLogTail,
    http: Option<AccessLogTail>,
    last_tailscale: std::time::Instant,
    tailscale_peers: Vec<String>,
    sys: sysinfo::System,
}

impl Default for Sampler {
    fn default() -> Self {
        Self::new()
    }
}

impl Sampler {
    pub fn new() -> Self {
        let now = now_ms();
        let (rx, tx) = read_net_bytes();
        let opens = read_passive_opens();
        Sampler {
            last_ms: now,
            last_rx: rx,
            last_tx: tx,
            last_passive_opens: opens,
            ssh: AuthLogTail::new(),
            http: None,
            last_tailscale: std::time::Instant::now() - std::time::Duration::from_secs(60),
            tailscale_peers: vec![],
            sys: sysinfo::System::new(),
        }
    }

    pub async fn sample(&mut self, cfg: &crate::config::Config) -> Result<Sample, String> {
        let now = now_ms();
        let dt = ((now - self.last_ms) as f64 / 1000.0).max(0.001);

        self.sys.refresh_cpu_usage();
        self.sys.refresh_memory();
        self.sys
            .refresh_processes(sysinfo::ProcessesToUpdate::All, true);
        let cpu = self.sys.global_cpu_usage() as f64;
        let mem = if self.sys.total_memory() > 0 {
            self.sys.used_memory() as f64 / self.sys.total_memory() as f64 * 100.0
        } else {
            0.0
        };

        let (rx, tx) = read_net_bytes();
        let rx_rate = rx.saturating_sub(self.last_rx) as f64 / dt;
        let tx_rate = tx.saturating_sub(self.last_tx) as f64 / dt;
        self.last_rx = rx;
        self.last_tx = tx;

        let opens = read_passive_opens();
        let new_conn_per_sec = opens.saturating_sub(self.last_passive_opens) as f64 / dt;
        self.last_passive_opens = opens;

        let tcp = read_proc_net_tcp();

        let ssh_failures = self.ssh.poll(cfg);
        let (http_rps, http_mix) = match &cfg.nginx_access_log {
            Some(path) => {
                let tail = self
                    .http
                    .get_or_insert_with(|| AccessLogTail::new(path.clone()));
                let (n, mix) = tail.poll();
                (Some(n as f64 / dt), mix)
            }
            None => (None, HashMap::new()),
        };

        if self.last_tailscale.elapsed().as_secs() >= 15 {
            self.last_tailscale = std::time::Instant::now();
            self.tailscale_peers = read_tailscale_peers();
        }

        let mut procs: Vec<TopProcess> = self
            .sys
            .processes()
            .values()
            .map(|p| TopProcess {
                name: p.name().to_string_lossy().to_string(),
                cpu: p.cpu_usage() as f64,
                mem: if self.sys.total_memory() > 0 {
                    p.memory() as f64 / self.sys.total_memory() as f64 * 100.0
                } else {
                    0.0
                },
            })
            .collect();
        procs.sort_by(|a, b| {
            b.cpu
                .partial_cmp(&a.cpu)
                .unwrap_or(std::cmp::Ordering::Equal)
        });
        procs.truncate(5);

        let hostname = sysinfo::System::host_name().unwrap_or_else(|| "server".into());
        let uptime = sysinfo::System::uptime();

        self.last_ms = now;
        Ok(Sample {
            ts: now,
            hostname,
            uptime_seconds: uptime,
            load1: read_load1(),
            cpu_percent: round1(cpu),
            mem_percent: round1(mem),
            disk_percent: round1(disk_percent("/")),
            net_rx_bytes_per_sec: rx_rate.round(),
            net_tx_bytes_per_sec: tx_rate.round(),
            tcp_established: tcp.established,
            tcp_syn_recv: tcp.syn_recv,
            sockets: tcp.total,
            conn_by_ip: tcp.by_ip,
            ssh_failures_last_minute: ssh_failures,
            http_requests_per_sec: http_rps.map(round1),
            http_status_mix: http_mix,
            tailscale_peers: self.tailscale_peers.clone(),
            top_processes: procs,
            recent_notices: vec![],
            new_conn_per_sec,
        })
    }
}

fn round1(v: f64) -> f64 {
    (v * 10.0).round() / 10.0
}

fn read_load1() -> f64 {
    std::fs::read_to_string("/proc/loadavg")
        .ok()
        .and_then(|s| s.split_whitespace().next().and_then(|v| v.parse().ok()))
        .unwrap_or(0.0)
}

/// Sum rx/tx bytes across non-loopback interfaces from /proc/net/dev.
fn read_net_bytes() -> (u64, u64) {
    let Ok(text) = std::fs::read_to_string("/proc/net/dev") else {
        return (0, 0);
    };
    let (mut rx, mut tx) = (0u64, 0u64);
    for line in text.lines().skip(2) {
        let Some((iface, rest)) = line.split_once(':') else {
            continue;
        };
        let iface = iface.trim();
        if iface == "lo" {
            continue;
        }
        let cols: Vec<&str> = rest.split_whitespace().collect();
        if cols.len() >= 9 {
            rx += cols[0].parse::<u64>().unwrap_or(0);
            tx += cols[8].parse::<u64>().unwrap_or(0);
        }
    }
    (rx, tx)
}

/// Passive TCP opens (SYN received transitioning to established) from /proc/net/snmp.
fn read_passive_opens() -> u64 {
    let Ok(text) = std::fs::read_to_string("/proc/net/snmp") else {
        return 0;
    };
    let mut lines = text.lines().filter(|l| l.starts_with("Tcp:"));
    let (Some(_hdr), Some(vals)) = (lines.next(), lines.next()) else {
        return 0;
    };
    let headers: Vec<&str> = _hdr.split_whitespace().collect();
    let vals: Vec<&str> = vals.split_whitespace().collect();
    headers
        .iter()
        .position(|h| *h == "PassiveOpens")
        .and_then(|i| vals.get(i))
        .and_then(|v| v.parse().ok())
        .unwrap_or(0)
}

struct TcpCounts {
    established: u32,
    syn_recv: u32,
    total: u32,
    by_ip: HashMap<String, u32>,
}

fn read_proc_net_tcp() -> TcpCounts {
    let mut out = TcpCounts {
        established: 0,
        syn_recv: 0,
        total: 0,
        by_ip: HashMap::new(),
    };
    let Ok(text) = std::fs::read_to_string("/proc/net/tcp") else {
        return out;
    };
    for line in text.lines().skip(1) {
        let cols: Vec<&str> = line.split_whitespace().collect();
        if cols.len() < 4 {
            continue;
        }
        out.total += 1;
        let state = cols[3];
        match state {
            "01" => out.established += 1,
            "03" => out.syn_recv += 1,
            _ => {}
        }
        if state == "01" || state == "03" {
            if let Some(ip) = decode_proc_ip(cols[2]) {
                if ip != "127.0.0.1" && ip != "0.0.0.0" {
                    *out.by_ip.entry(ip).or_insert(0) += 1;
                }
            }
        }
    }
    out
}

/// /proc/net/tcp remote address is `HEXIP:PORT` in host (little-endian) byte order.
fn decode_proc_ip(local_remote: &str) -> Option<String> {
    let (hexip, _port) = local_remote.split_once(':')?;
    if hexip.len() != 8 {
        return None;
    }
    let b: Vec<u32> = (0..8)
        .step_by(2)
        .map(|i| u32::from_str_radix(&hexip[i..i + 2], 16).unwrap_or(0))
        .collect();
    if b.len() != 4 {
        return None;
    }
    Some(format!("{}.{}.{}.{}", b[3], b[2], b[1], b[0]))
}

fn disk_percent(path: &str) -> f64 {
    use std::ffi::CString;
    let Ok(cpath) = CString::new(path) else {
        return 0.0;
    };
    let mut stat: libc::statvfs = unsafe { std::mem::zeroed() };
    let rc = unsafe { libc::statvfs(cpath.as_ptr(), &mut stat) };
    if rc != 0 || stat.f_blocks == 0 {
        return 0.0;
    }
    let total = stat.f_blocks as f64;
    let avail = stat.f_bavail as f64;
    ((total - avail) / total * 100.0).clamp(0.0, 100.0)
}

fn read_tailscale_peers() -> Vec<String> {
    let Ok(out) = std::process::Command::new("tailscale")
        .args(["status", "--json"])
        .output()
    else {
        return vec![];
    };
    if !out.status.success() {
        return vec![];
    }
    let Ok(v) = serde_json::from_slice::<serde_json::Value>(&out.stdout) else {
        return vec![];
    };
    let mut peers = Vec::new();
    if let Some(map) = v.get("Peer").and_then(|p| p.as_object()) {
        for p in map.values() {
            let online = p.get("Online").and_then(|o| o.as_bool()).unwrap_or(false);
            if online {
                if let Some(name) = p.get("HostName").and_then(|n| n.as_str()) {
                    peers.push(name.to_string());
                }
            }
        }
    }
    peers.sort();
    peers
}

/// Counts SSH auth failures in a rolling 60s window.
enum AuthSource {
    Journal { last_ts: i64 },
    File { path: String, offset: u64 },
    None,
}

struct AuthLogTail {
    source: Option<AuthSource>,
    events: std::collections::VecDeque<i64>,
}

impl AuthLogTail {
    fn new() -> Self {
        Self {
            source: None,
            events: Default::default(),
        }
    }

    fn poll(&mut self, cfg: &crate::config::Config) -> u32 {
        if self.source.is_none() {
            if let Some(path) = &cfg.auth_log {
                let offset = std::fs::metadata(path).map(|m| m.len()).unwrap_or(0);
                self.source = Some(AuthSource::File {
                    path: path.clone(),
                    offset,
                });
            } else if std::path::Path::new("/run/systemd/system").exists() {
                self.source = Some(AuthSource::Journal {
                    last_ts: now_ms() / 1000 - 60,
                });
            } else {
                self.source = Some(AuthSource::None);
            }
        }
        let now = now_ms();
        match self.source.take() {
            Some(AuthSource::File { path, mut offset }) => {
                if let Ok(content) = std::fs::read(&path) {
                    let len = content.len() as u64;
                    if len > offset {
                        let slice = &content[offset as usize..];
                        let text = String::from_utf8_lossy(slice);
                        for line in text.lines() {
                            if line.contains("Failed password")
                                || line.contains("Invalid user")
                                || line.contains("Failed publickey")
                            {
                                self.events.push_back(now);
                            }
                        }
                        offset = len;
                    }
                }
                self.source = Some(AuthSource::File { path, offset });
            }
            Some(AuthSource::Journal { last_ts }) => {
                let since = last_ts.max(now / 1000 - 120);
                if let Ok(out) = std::process::Command::new("journalctl")
                    .args([
                        "-u",
                        "ssh",
                        "-u",
                        "sshd",
                        "--since",
                        &format!("@{since}"),
                        "--no-pager",
                        "-o",
                        "cat",
                    ])
                    .output()
                {
                    let text = String::from_utf8_lossy(&out.stdout);
                    for line in text.lines() {
                        if line.contains("Failed password")
                            || line.contains("Invalid user")
                            || line.contains("Failed publickey")
                        {
                            self.events.push_back(now);
                        }
                    }
                }
                self.source = Some(AuthSource::Journal {
                    last_ts: now / 1000,
                });
            }
            other => self.source = other,
        }
        while let Some(&t) = self.events.front() {
            if now - t > 60_000 {
                self.events.pop_front();
            } else {
                break;
            }
        }
        self.events.len() as u32
    }
}

struct AccessLogTail {
    path: String,
    offset: u64,
    count: u64,
    mix: HashMap<String, u32>,
}

impl AccessLogTail {
    fn new(path: String) -> Self {
        let offset = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        Self {
            path,
            offset,
            count: 0,
            mix: HashMap::new(),
        }
    }

    fn poll(&mut self) -> (u64, HashMap<String, u32>) {
        let mut n = 0u64;
        let mut mix = HashMap::new();
        if let Ok(content) = std::fs::read(&self.path) {
            let len = content.len() as u64;
            if len >= self.offset {
                let slice = &content[self.offset as usize..];
                for line in String::from_utf8_lossy(slice).lines() {
                    n += 1;
                    // Common/combined: ... "GET /path HTTP/1.1" 200 bytes ...
                    if let Some(idx) = line.rfind("\" ") {
                        if let Some(code) = line[idx + 2..].split_whitespace().next() {
                            if code.len() == 3 && code.chars().all(|c| c.is_ascii_digit()) {
                                *mix.entry(code.chars().take(1).collect::<String>() + "xx")
                                    .or_insert(0) += 1;
                            }
                        }
                    }
                }
                self.offset = len;
            } else {
                self.offset = len;
            }
        }
        self.count = n;
        self.mix = mix.clone();
        (n, mix)
    }
}

pub fn format_bytes(v: f64) -> String {
    const UNITS: [&str; 4] = ["B", "KB", "MB", "GB"];
    let mut v = v;
    let mut i = 0;
    while v >= 1024.0 && i < UNITS.len() - 1 {
        v /= 1024.0;
        i += 1;
    }
    format!("{v:.1} {}", UNITS[i])
}

#[allow(dead_code)]
pub fn push_record_notices(state: &Arc<AppState>, accepted: &[SeqRecord]) {
    for sr in accepted {
        if sr.record.deleted {
            continue;
        }
        let cfg = &state.config.alerts;
        match sr.record.kind.as_str() {
            "ai_usage" => {
                let provider = sr
                    .record
                    .data
                    .get("provider")
                    .and_then(|v| v.as_str())
                    .unwrap_or("ai");
                let pct = sr
                    .record
                    .data
                    .get("percentUsed")
                    .and_then(|v| v.as_f64())
                    .unwrap_or(0.0);
                if pct >= cfg.ai_percent_used {
                    let n = crate::notices::Notice::new(
                        "warn",
                        format!("{provider} plan at {pct:.0}%"),
                        format!(
                            "Only {} left before the limit resets.",
                            100.0 - pct.min(100.0)
                        ),
                        Some("ai-plan-near-limit".into()),
                    );
                    publish_usage_notice(state, n);
                }
            }
            "usage_day" => {
                let hours = sr
                    .record
                    .data
                    .get("activeSeconds")
                    .and_then(|v| v.as_f64())
                    .unwrap_or(0.0)
                    / 3600.0;
                if hours >= cfg.active_hours_target {
                    let date = sr
                        .record
                        .data
                        .get("date")
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    let n = crate::notices::Notice::new(
                        "info",
                        format!("{hours:.1}h active today"),
                        format!(
                            "You passed your {:.0}h active-hours target on {date}.",
                            cfg.active_hours_target
                        ),
                        Some("active-hours-target".into()),
                    );
                    publish_usage_notice(state, n);
                }
            }
            _ => {}
        }
    }
}

// The caller holds the mutation lock shared with snooze changes.
fn publish_usage_notice(state: &Arc<AppState>, notice: Notice) {
    let now = now_ms();
    match alerts::active(state, now) {
        Ok(snoozes) if !alerts::is_snoozed(&snoozes, notice.rule.as_deref().unwrap_or(""), now) => {
            let _ = notices::store_and_broadcast(state, notice);
        }
        Ok(_) => {}
        Err(error) => tracing::warn!(error = error.1, "could not read active snoozes"),
    }
}

/// Test-only helper: simulate alert evaluation against a custom sample.
#[allow(dead_code)]
pub fn route_for_tests(_state: Arc<AppState>) -> axum::Router {
    crate::build_router(_state)
}

#[allow(dead_code)]
pub fn _unused_header() -> header::HeaderName {
    header::AUTHORIZATION
}

#[cfg(test)]
mod service_tests {
    use super::*;

    #[test]
    fn service_notices_follow_unhealthy_transitions() {
        let services = |state| {
            [ServiceHealth {
                name: "caddy.service".into(),
                state,
                checked_at: 123,
            }]
        };
        let active = services(parse_service_state(b"active\n"));
        let failed = services(parse_service_state(b"failed\n"));
        let inactive = services(parse_service_state(b"inactive\n"));
        assert_eq!(parse_service_state(b"activating\n"), ServiceState::Unknown);
        assert!(service_transitions(&[], &failed).is_empty());
        assert!(service_transitions(&failed, &failed).is_empty());
        assert!(service_transitions(&failed, &active).is_empty());
        let alerts = service_transitions(&active, &failed);
        assert_eq!(alerts[0].rule.as_deref(), Some("systemd:caddy.service"));
        assert_eq!(alerts[0].level, "alert");
        assert_eq!(service_transitions(&failed, &inactive)[0].level, "warn");
        assert_eq!(
            json!(active),
            json!([{"name": "caddy.service", "state": "active", "checked_at": 123}])
        );
    }
}
