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

#[derive(Deserialize)]
#[serde(rename_all = "lowercase")]
enum CaptureKind {
    Task,
    Note,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct CaptureRequest {
    id: String,
    kind: CaptureKind,
    title: String,
    body: Option<String>,
    pinned: Option<bool>,
}

pub async fn capture(
    State(state): State<Arc<AppState>>,
    Json(req): Json<CaptureRequest>,
) -> Result<Json<Value>, ApiError> {
    if req.title.trim().is_empty() {
        return Err(ApiError(StatusCode::BAD_REQUEST, "empty_capture_title"));
    }
    let (kind, mut data) = match req.kind {
        CaptureKind::Task => ("task", json!({"title": req.title, "done": false})),
        CaptureKind::Note => ("note", json!({"title": req.title})),
    };
    if let Some(body) = req.body {
        data["body"] = json!(body);
    }
    if let Some(pinned) = req.pinned {
        data["pinned"] = json!(pinned);
    }
    let _mutation = state.mutations.lock().unwrap();
    let record = crate::model::Record {
        id: req.id,
        kind: kind.into(),
        updated_at: now_ms(),
        deleted: false,
        device_id: "panel-server".into(),
        data,
    };
    record
        .validate()
        .map_err(|err| ApiError(StatusCode::BAD_REQUEST, err))?;
    let (saved, created) = state.db.capture(record)?;
    let response = json!({"seq": saved.seq, "record": saved.record});
    if created {
        clipboard::publish(&state, vec![saved]);
    }
    Ok(Json(response))
}
