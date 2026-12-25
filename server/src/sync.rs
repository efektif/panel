use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;

use crate::clipboard;
use crate::model::{PullResponse, PushRequest, PushResponse};
use crate::monitor::now_ms;
use crate::security::ApiError;
use crate::AppState;

#[derive(Deserialize)]
pub struct PullQuery {
    #[serde(default)]
    pub since: i64,
}

pub async fn push(
    State(state): State<Arc<AppState>>,
    Json(req): Json<PushRequest>,
) -> Result<Json<PushResponse>, ApiError> {
    if req.device_id.is_empty() || req.device_id.len() > 128 {
        return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_device_id"));
    }
    if req.records.len() > 5000 {
        return Err(ApiError(StatusCode::BAD_REQUEST, "too_many_records"));
    }
    for record in &req.records {
        record
            .validate()
            .map_err(|err| ApiError(StatusCode::BAD_REQUEST, err))?;
    }
    let _mutation = state.mutations.lock().unwrap();
    let (response, accepted) =
        state
            .db
            .push(req.records, now_ms(), state.billing.clipboard_limit())?;
    crate::monitor::push_record_notices(&state, &accepted);
    clipboard::publish(&state, accepted);
    Ok(Json(response))
}

pub async fn pull(
    State(state): State<Arc<AppState>>,
    Query(query): Query<PullQuery>,
) -> Result<Json<PullResponse>, ApiError> {
    if query.since < 0 {
        return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_cursor"));
    }
    let _mutation = state.mutations.lock().unwrap();
    let now = now_ms();
    clipboard::expire_locked(&state, now)?;
    let mut response = state.db.pull(query.since).map_err(ApiError::internal)?;
    for record in &mut response.records {
        if record.kind == "clip" {
            clipboard::sanitize(record, now);
        }
    }
    Ok(Json(response))
}

pub async fn healthz(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let cursor = state.db.cursor().map_err(ApiError::internal)?;
    Ok(Json(json!({
        "ok": true, "service": "panel-server", "version": env!("CARGO_PKG_VERSION"), "cursor": cursor
    })))
}
