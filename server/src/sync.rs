use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde::Deserialize;
use serde_json::json;
use std::sync::Arc;

use crate::model::{PullResponse, PushRequest};
use crate::AppState;

#[derive(Deserialize)]
pub struct PullQuery {
    #[serde(default)]
    pub since: i64,
}

pub async fn push(State(state): State<Arc<AppState>>, Json(req): Json<PushRequest>) -> impl IntoResponse {
    if req.device_id.is_empty() {
        return (StatusCode::BAD_REQUEST, Json(json!({"error": "deviceId required"}))).into_response();
    }
    if req.records.len() > 5000 {
        return (StatusCode::BAD_REQUEST, Json(json!({"error": "too many records"}))).into_response();
    }
    for r in &req.records {
        if let Err(e) = r.validate() {
            return (StatusCode::BAD_REQUEST, Json(json!({"error": e}))).into_response();
        }
    }
    match state.db.push(req.records) {
        Ok((resp, accepted)) => {
            crate::monitor::push_record_notices(&state, &accepted);
            for sr in accepted {
                let _ = state.events.send(crate::Event::RecordChanged(sr));
            }
            Json(resp).into_response()
        }
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({"error": e}))).into_response(),
    }
}

pub async fn pull(State(state): State<Arc<AppState>>, Query(q): Query<PullQuery>) -> impl IntoResponse {
    match state.db.pull(q.since) {
        Ok(resp) => Json(resp).into_response(),
        Err(e) => (StatusCode::INTERNAL_SERVER_ERROR, Json(json!({"error": e}))).into_response(),
    }
}

pub async fn healthz(State(state): State<Arc<AppState>>) -> impl IntoResponse {
    match state.db.cursor() {
        Ok(cursor) => Json(json!({"ok": true, "service": "panel-server", "version": env!("CARGO_PKG_VERSION"), "cursor": cursor})),
        Err(e) => Json(json!({"ok": false, "error": e})),
    }
}

#[allow(dead_code)]
pub fn empty_pull() -> PullResponse {
    PullResponse { cursor: 0, records: vec![] }
}
