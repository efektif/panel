use axum::extract::State;
use axum::response::IntoResponse;
use axum::Json;
use serde_json::json;
use std::sync::{Arc, Mutex};

use crate::AppState;

#[derive(Default)]
pub struct MonitorState {
    pub last: Mutex<serde_json::Value>,
}

impl MonitorState {
    pub fn new() -> Self {
        Self { last: Mutex::new(json!({ "ts": now_ms() })) }
    }
}

pub fn now_ms() -> i64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0)
}

pub fn spawn(_state: std::sync::Weak<AppState>) {}

pub async fn state_handler(State(state): State<Arc<AppState>>) -> impl IntoResponse {
    let v = state.monitor.last.lock().unwrap().clone();
    Json(v)
}
