use std::collections::{HashMap, VecDeque};

use crate::config::AlertConfig;
use crate::monitor::{now_ms, Sample};
use crate::notices::Notice;

/// Sliding-window alert evaluator with per-rule debounce.
#[derive(Default)]
pub struct AlertEngine {
    last_fired: HashMap<String, i64>,
    cpu_history: VecDeque<(i64, f64)>,
    disk_history: VecDeque<(i64, f64)>,
}

impl AlertEngine {
    pub fn new() -> Self {
        Self::default()
    }

    fn debounced(&mut self, rule: &str, cfg: &AlertConfig, now: i64) -> bool {
        if let Some(&t) = self.last_fired.get(rule) {
            if now - t < (cfg.debounce_secs as i64) * 1000 {
                return false;
            }
        }
        self.last_fired.insert(rule.into(), now);
        true
    }

    fn push_window(hist: &mut VecDeque<(i64, f64)>, now: i64, value: f64) -> &VecDeque<(i64, f64)> {
        hist.push_back((now, value));
        while let Some(&(t, _)) = hist.front() {
            if now - t > 60_000 {
                hist.pop_front();
            } else {
                break;
            }
        }
        hist
    }

    /// Requires the average over the last 60s to be above threshold, with at least 10 samples
    /// (so a single spike doesn't fire and a fresh process doesn't alert immediately).
    fn sustained(hist: &VecDeque<(i64, f64)>, threshold: f64) -> Option<f64> {
        if hist.len() < 10 {
            return None;
        }
        let avg = hist.iter().map(|(_, v)| v).sum::<f64>() / hist.len() as f64;
        (avg > threshold).then_some(avg)
    }

    pub fn evaluate(&mut self, sample: &Sample, cfg: &AlertConfig) -> Vec<Notice> {
        let now = sample.ts;
        let mut out = Vec::new();

        // Connection burst (DDoS-ish): new inbound connections per second.
        if sample.new_conn_per_sec > cfg.new_conn_burst && self.debounced("conn-burst", cfg, now) {
            let mut ips: Vec<(String, u32)> = sample.conn_by_ip.clone().into_iter().collect();
            ips.sort_by_key(|entry| std::cmp::Reverse(entry.1));
            let top: Vec<String> = ips
                .into_iter()
                .take(3)
                .map(|(ip, n)| format!("{ip} ({n})"))
                .collect();
            out.push(Notice::new(
                "alert",
                "Connection burst on server",
                format!(
                    "{:.0} new connections/s; top sources: {}.",
                    sample.new_conn_per_sec,
                    if top.is_empty() {
                        "none".into()
                    } else {
                        top.join(", ")
                    }
                ),
                Some("conn-burst".into()),
            ));
        }

        if let Some(rps) = sample.http_requests_per_sec {
            if rps > cfg.req_spike && self.debounced("req-spike", cfg, now) {
                out.push(Notice::new(
                    "warn",
                    "Request spike on server",
                    format!("HTTP requests hit {rps:.0}/s."),
                    Some("req-spike".into()),
                ));
            }
        }

        if sample.ssh_failures_last_minute >= cfg.ssh_fail_burst
            && self.debounced("ssh-fail-burst", cfg, now)
        {
            out.push(Notice::new(
                "warn",
                "SSH login failures",
                format!(
                    "{} failed SSH logins in the last minute.",
                    sample.ssh_failures_last_minute
                ),
                Some("ssh-fail-burst".into()),
            ));
        }

        let cpu_hist = Self::push_window(&mut self.cpu_history, now, sample.cpu_percent);
        if let Some(avg) = Self::sustained(cpu_hist, cfg.cpu_percent) {
            if self.debounced("high-cpu", cfg, now) {
                out.push(Notice::new(
                    "warn",
                    "Server CPU high",
                    format!("CPU at {avg:.0}% for over a minute."),
                    Some("high-cpu".into()),
                ));
            }
        }

        let disk_hist = Self::push_window(&mut self.disk_history, now, sample.disk_percent);
        if let Some(avg) = Self::sustained(disk_hist, cfg.disk_percent) {
            if self.debounced("disk-full", cfg, now) {
                out.push(Notice::new(
                    "alert",
                    "Server disk nearly full",
                    format!("Root filesystem at {avg:.0}%."),
                    Some("disk-full".into()),
                ));
            }
        }

        let _ = now_ms();
        out
    }
}
