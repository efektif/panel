use axum::extract::State;
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::{Deserialize, Serialize};
use serde_json::json;
use std::sync::Arc;

use crate::security::ApiError;
use crate::{AppState, Event};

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

impl Notice {
    pub fn new(
        level: &str,
        title: impl Into<String>,
        body: impl Into<String>,
        rule: Option<String>,
    ) -> Notice {
        Notice {
            id: String::new(),
            level: level.into(),
            title: title.into(),
            body: body.into(),
            rule,
            created_at: crate::monitor::now_ms(),
        }
    }
}

#[derive(Deserialize)]
pub struct CreateNotice {
    #[serde(default = "d_level")]
    pub level: String,
    pub title: String,
    pub body: String,
    #[serde(default)]
    pub rule: Option<String>,
}
fn d_level() -> String {
    "info".into()
}

pub async fn list(State(state): State<Arc<AppState>>) -> Response {
    match state.db.recent_notices(50) {
        Ok(notices) => Json(json!({ "notices": notices })).into_response(),
        Err(e) => ApiError::internal(e).into_response(),
    }
}

pub async fn create(
    State(state): State<Arc<AppState>>,
    Json(body): Json<CreateNotice>,
) -> Response {
    if body.title.trim().is_empty() || body.title.len() > 200 || body.body.len() > 2000 {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({"error": "invalid title/body"})),
        )
            .into_response();
    }
    if !["info", "warn", "alert"].contains(&body.level.as_str()) {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({"error": "level must be info|warn|alert"})),
        )
            .into_response();
    }
    let notice = Notice::new(&body.level, body.title, body.body, body.rule);
    match state.db.insert_notice(&notice) {
        Ok(saved) => {
            let _ = state.events.send(Event::Notice(saved.clone()));
            (StatusCode::CREATED, Json(json!(saved))).into_response()
        }
        Err(e) => ApiError::internal(e).into_response(),
    }
}

pub fn store_and_broadcast(state: &Arc<AppState>, notice: Notice) -> Result<Notice, String> {
    let saved = state.db.insert_notice(&notice)?;
    let _ = state.events.send(Event::Notice(saved.clone()));
    Ok(saved)
}
