use axum::Json;
use axum::extract::{Query, State};
use axum::response::IntoResponse;
use serde::Deserialize;
use serde_json::json;
use std::sync::Arc;
use crate::AppState;

#[derive(Deserialize)]
pub struct SummaryQuery {
    #[serde(default = "d_days")]
    pub days: u32,
}
fn d_days() -> u32 { 7 }

pub async fn summary(State(_state): State<Arc<AppState>>, Query(_q): Query<SummaryQuery>) -> impl IntoResponse {
    Json(json!({"since": "", "days": 7, "activeHours": {}, "apps": {}, "games": {}, "gameSessionCount": 0, "ai": [], "perDevice": {}}))
}
