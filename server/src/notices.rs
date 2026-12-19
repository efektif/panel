use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct Notice {
    pub id: String,
    pub level: String,
    pub title: String,
    pub body: String,
    #[serde(default)]
    pub rule: Option<String>,
    #[serde(rename = "createdAt")]
    pub created_at: i64,
}

use axum::extract::State;
use axum::http::StatusCode;
use axum::response::IntoResponse;
use axum::Json;
use serde_json::json;
use std::sync::Arc;
use crate::AppState;

pub async fn list(State(_state): State<Arc<AppState>>) -> impl IntoResponse {
    Json(json!({ "notices": [] }))
}

pub async fn create(State(_state): State<Arc<AppState>>, Json(_body): Json<serde_json::Value>) -> impl IntoResponse {
    (StatusCode::NOT_IMPLEMENTED, Json(json!({"error": "not implemented"}))).into_response()
}
