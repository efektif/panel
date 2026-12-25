use axum::extract::{Query, State};
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::sync::Arc;

use crate::{AppState, Event};

#[derive(Deserialize)]
pub struct SummaryQuery {
    #[serde(default = "d_days")]
    pub days: u32,
}
fn d_days() -> u32 {
    7
}

/// Aggregate synced `usage_day` / `ai_usage` records across devices.
pub fn compute_summary(state: &Arc<AppState>, days: u32) -> Value {
    compute_from(
        &state.db.records_of_kind("usage_day").unwrap_or_default(),
        &state.db.records_of_kind("ai_usage").unwrap_or_default(),
        days,
    )
}

pub fn compute_from(
    usage_days: &[crate::model::Record],
    ai_records: &[crate::model::Record],
    days: u32,
) -> Value {
    let mut active_hours: BTreeMap<String, f64> = BTreeMap::new();
    let mut apps: HashMap<String, i64> = HashMap::new();
    let mut games: HashMap<String, i64> = HashMap::new();
    let mut game_sessions = 0i64;
    let mut per_device: BTreeMap<String, (f64, i64)> = BTreeMap::new();

    // Keep only the most recent `days` dates present in the records.
    let dates: BTreeSet<String> = usage_days
        .iter()
        .filter_map(|r| {
            r.data
                .get("date")
                .and_then(|v| v.as_str())
                .map(String::from)
        })
        .collect();
    let keep: Vec<String> = dates
        .iter()
        .rev()
        .take(days.max(1) as usize)
        .cloned()
        .collect();
    let keep: BTreeSet<String> = keep.into_iter().collect();

    for r in usage_days {
        let date = r.data.get("date").and_then(|v| v.as_str()).unwrap_or("");
        if !keep.contains(date) {
            continue;
        }
        let secs = r
            .data
            .get("activeSeconds")
            .and_then(|v| v.as_f64())
            .unwrap_or(0.0);
        *active_hours.entry(date.to_string()).or_insert(0.0) += secs / 3600.0;
        let d = per_device.entry(r.device_id.clone()).or_insert((0.0, 0));
        d.0 += secs / 3600.0;
        if let Some(map) = r.data.get("apps").and_then(|v| v.as_object()) {
            for (app, s) in map {
                let total = apps.entry(app.clone()).or_insert(0);
                *total = total.saturating_add(s.as_i64().unwrap_or(0));
            }
        }
        if let Some(map) = r.data.get("games").and_then(|v| v.as_object()) {
            for (game, s) in map {
                let v = s.as_i64().unwrap_or(0);
                let total = games.entry(game.clone()).or_insert(0);
                *total = total.saturating_add(v);
                d.1 = d.1.saturating_add(v / 60);
            }
        }
        if let Some(list) = r.data.get("gameSessions").and_then(|v| v.as_array()) {
            game_sessions += list.len() as i64;
        }
    }

    // Latest ai_usage record per (provider, device).
    let mut latest_ai: HashMap<(String, String), &crate::model::Record> = HashMap::new();
    for r in ai_records {
        let provider = r
            .data
            .get("provider")
            .and_then(|v| v.as_str())
            .unwrap_or("ai")
            .to_string();
        let key = (provider, r.device_id.clone());
        match latest_ai.get(&key) {
            Some(prev) if prev.updated_at >= r.updated_at => {}
            _ => {
                latest_ai.insert(key, r);
            }
        }
    }
    let mut ai: Vec<(&crate::model::Record, String)> =
        latest_ai.into_iter().map(|((p, _), r)| (r, p)).collect();
    ai.sort_by(|a, b| a.1.cmp(&b.1));
    let ai_list: Vec<Value> = ai
        .into_iter()
        .map(|(r, provider)| {
            let mut v = r.data.clone();
            if let Some(obj) = v.as_object_mut() {
                obj.insert("provider".into(), json!(provider));
            }
            v
        })
        .collect();

    let active_hours: BTreeMap<String, f64> = active_hours
        .into_iter()
        .map(|(k, v)| (k, (v * 10.0).round() / 10.0))
        .collect();
    let per_device_json: BTreeMap<String, Value> = per_device
        .into_iter()
        .map(|(k, (h, mins))| {
            (
                k,
                json!({ "activeHours": (h * 10.0).round() / 10.0, "gameMinutes": mins }),
            )
        })
        .collect();

    json!({
        "since": active_hours.keys().next().cloned().unwrap_or_default(),
        "days": days,
        "activeHours": active_hours,
        "apps": apps,
        "games": games,
        "gameSessionCount": game_sessions,
        "ai": ai_list,
        "perDevice": per_device_json
    })
}

pub async fn summary(
    State(state): State<Arc<AppState>>,
    Query(q): Query<SummaryQuery>,
) -> impl IntoResponse {
    let days = q.days.clamp(1, 90);
    let v = compute_summary(&state, days);
    let _ = state.events.send(Event::UsageSummary(v.clone()));
    Json(v)
}
