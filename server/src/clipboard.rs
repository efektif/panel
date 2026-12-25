use axum::extract::{Query, State};
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use std::sync::Arc;

use crate::model::Record;
use crate::monitor::now_ms;
use crate::security::ApiError;
use crate::{AppState, Event};

pub const MAX_TEXT_CHARS: usize = 8000;

pub fn private(data: &Value) -> bool {
    data["sensitive"] == true || data["redacted"] == true
}

pub fn sanitize(record: &mut Record, now: i64) {
    if record.deleted
        || private(&record.data)
        || record.data["expiresAt"]
            .as_i64()
            .is_some_and(|expires| expires <= now)
    {
        record.deleted = true;
        record.data = json!({});
        return;
    }
    record
        .data
        .as_object_mut()
        .unwrap()
        .retain(|key, _| matches!(key.as_str(), "text" | "source" | "pinned" | "expiresAt"));
}

pub fn validate(record: &Record) -> Result<(), &'static str> {
    let data = &record.data;
    for key in ["pinned", "sensitive", "redacted"] {
        if data.get(key).is_some_and(|value| !value.is_boolean()) {
            return Err("invalid_clip_flag");
        }
    }
    if data
        .get("expiresAt")
        .is_some_and(|value| !value.is_null() && !value.as_i64().is_some_and(|time| time >= 0))
    {
        return Err("invalid_clip_expiry");
    }
    if record.deleted || private(data) {
        return Ok(());
    }
    if !data["text"]
        .as_str()
        .is_some_and(|text| !text.is_empty() && text.chars().count() <= MAX_TEXT_CHARS)
        || data
            .get("source")
            .is_some_and(|value| !value.as_str().is_some_and(|source| source.len() <= 200))
    {
        return Err("invalid_clip_text_or_source");
    }
    Ok(())
}

#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ClearQuery {
    #[serde(default)]
    include_pinned: bool,
}

pub(crate) fn publish(state: &AppState, changes: Vec<crate::model::SeqRecord>) {
    for change in changes {
        let _ = state.events.send(Event::RecordChanged(change));
    }
}

pub fn expire(state: &AppState, now: i64) -> Result<(), ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    expire_locked(state, now)
}

pub fn expire_locked(state: &AppState, now: i64) -> Result<(), ApiError> {
    publish(
        state,
        state
            .db
            .prune_clips(now, state.billing.clipboard_limit(), None)?,
    );
    Ok(())
}

pub async fn list(State(state): State<Arc<AppState>>) -> Result<Json<Value>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    expire_locked(&state, now_ms())?;
    let mut records = state
        .db
        .records_of_kind("clip")
        .map_err(ApiError::internal)?;
    records.sort_by(|a, b| {
        let sort_key = |record: &Record| (record.data["pinned"] == true, record.updated_at);
        sort_key(b).cmp(&sort_key(a)).then_with(|| a.id.cmp(&b.id))
    });
    for record in &mut records {
        sanitize(record, now_ms());
    }
    records.retain(|r| !r.deleted);
    Ok(Json(json!({"records": records})))
}

pub async fn clear(
    State(state): State<Arc<AppState>>,
    Query(query): Query<ClearQuery>,
) -> Result<Json<Value>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    let now = now_ms();
    expire_locked(&state, now)?;
    let changes = state.db.prune_clips(
        now,
        state.billing.clipboard_limit(),
        Some(query.include_pinned),
    )?;
    let cleared = changes.len();
    publish(&state, changes);
    Ok(Json(json!({"cleared": cleared})))
}
