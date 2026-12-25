use std::collections::{HashMap, VecDeque};
use std::sync::Arc;

use axum::extract::{Path, State};
use axum::http::StatusCode;
use axum::Json;
use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::security::ApiError;
use crate::{AppState, Event};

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

    fn should_fire(&mut self, rule: &str, cfg: &AlertConfig, snoozes: &[Snooze], now: i64) -> bool {
        !is_snoozed(snoozes, rule, now) && self.debounced(rule, cfg, now)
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

    pub(crate) fn evaluate(
        &mut self,
        sample: &Sample,
        cfg: &AlertConfig,
        snoozes: &[Snooze],
        now: i64,
    ) -> Vec<Notice> {
        let mut out = Vec::new();

        // Connection burst (DDoS-ish): new inbound connections per second.
        if sample.new_conn_per_sec > cfg.new_conn_burst
            && self.should_fire("conn-burst", cfg, snoozes, now)
        {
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
            if rps > cfg.req_spike && self.should_fire("req-spike", cfg, snoozes, now) {
                out.push(Notice::new(
                    "warn",
                    "Request spike on server",
                    format!("HTTP requests hit {rps:.0}/s."),
                    Some("req-spike".into()),
                ));
            }
        }

        if sample.ssh_failures_last_minute >= cfg.ssh_fail_burst
            && self.should_fire("ssh-fail-burst", cfg, snoozes, now)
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

        let cpu_hist = Self::push_window(&mut self.cpu_history, sample.ts, sample.cpu_percent);
        if let Some(avg) = Self::sustained(cpu_hist, cfg.cpu_percent) {
            if self.should_fire("high-cpu", cfg, snoozes, now) {
                out.push(Notice::new(
                    "warn",
                    "Server CPU high",
                    format!("CPU at {avg:.0}% for over a minute."),
                    Some("high-cpu".into()),
                ));
            }
        }

        let disk_hist = Self::push_window(&mut self.disk_history, sample.ts, sample.disk_percent);
        if let Some(avg) = Self::sustained(disk_hist, cfg.disk_percent) {
            if self.should_fire("disk-full", cfg, snoozes, now) {
                out.push(Notice::new(
                    "alert",
                    "Server disk nearly full",
                    format!("Root filesystem at {avg:.0}%."),
                    Some("disk-full".into()),
                ));
            }
        }

        out
    }
}

#[derive(Debug, Serialize)]
pub(crate) struct Snooze {
    rule: String,
    until: i64,
}

#[derive(Serialize)]
pub(crate) struct Snoozes {
    snoozes: Vec<Snooze>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub(crate) struct SnoozeRequest {
    rule: String,
    duration_seconds: i64,
}

fn validate_rule(state: &AppState, rule: &str) -> Result<(), ApiError> {
    let builtin = matches!(
        rule,
        "all"
            | "conn-burst"
            | "req-spike"
            | "ssh-fail-burst"
            | "high-cpu"
            | "disk-full"
            | "ai-plan-near-limit"
            | "active-hours-target"
    );
    let service = rule.strip_prefix("systemd:").is_some_and(|unit| {
        state
            .config
            .monitor
            .systemd_units
            .iter()
            .any(|name| name == unit)
    });
    if builtin || service {
        Ok(())
    } else {
        Err(ApiError(StatusCode::BAD_REQUEST, "unknown_alert_rule"))
    }
}

pub(crate) fn active(state: &AppState, now: i64) -> Result<Vec<Snooze>, ApiError> {
    state.db.read(|conn| {
        let mut stmt =
            conn.prepare("SELECT rule, until_ms FROM snoozes WHERE until_ms > ?1 ORDER BY rule")?;
        let rows = stmt.query_map([now], |row| {
            Ok(Snooze {
                rule: row.get(0)?,
                until: row.get(1)?,
            })
        })?;
        Ok(rows.collect::<Result<_, _>>()?)
    })
}

pub(crate) fn is_snoozed(snoozes: &[Snooze], rule: &str, now: i64) -> bool {
    snoozes
        .iter()
        .any(|s| s.until > now && (s.rule == "all" || s.rule == rule))
}

pub(crate) async fn list(State(state): State<Arc<AppState>>) -> Result<Json<Snoozes>, ApiError> {
    Ok(Json(Snoozes {
        snoozes: active(&state, now_ms())?,
    }))
}

pub(crate) async fn snooze(
    State(state): State<Arc<AppState>>,
    Json(req): Json<SnoozeRequest>,
) -> Result<Json<Snooze>, ApiError> {
    validate_rule(&state, &req.rule)?;
    if !(300..=86_400).contains(&req.duration_seconds) {
        return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_snooze_duration"));
    }
    let _mutation = state.mutations.lock().unwrap();
    let now = now_ms();
    let until = now + req.duration_seconds * 1000;
    state.db.transaction(|tx| {
        tx.execute("DELETE FROM snoozes WHERE until_ms <= ?1", [now])?;
        tx.execute(
            "INSERT INTO snoozes(rule, until_ms) VALUES (?1, ?2)
             ON CONFLICT(rule) DO UPDATE SET until_ms = excluded.until_ms",
            params![req.rule, until],
        )?;
        Ok(())
    })?;
    let _ = state
        .events
        .send(Event::ServerState(crate::monitor::snapshot(&state)?));
    Ok(Json(Snooze {
        rule: req.rule,
        until,
    }))
}

pub(crate) async fn cancel(
    State(state): State<Arc<AppState>>,
    Path(rule): Path<String>,
) -> Result<StatusCode, ApiError> {
    // Also allow deleting an entry for a unit removed from the configuration.
    if !rule
        .strip_prefix("systemd:")
        .is_some_and(crate::config::valid_unit_name)
    {
        validate_rule(&state, &rule)?;
    }
    let _mutation = state.mutations.lock().unwrap();
    state.db.transaction(|tx| {
        tx.execute("DELETE FROM snoozes WHERE rule = ?1", [&rule])?;
        Ok(())
    })?;
    let _ = state
        .events
        .send(Event::ServerState(crate::monitor::snapshot(&state)?));
    Ok(StatusCode::NO_CONTENT)
}
