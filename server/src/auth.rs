use axum::extract::State;
use axum::http::{header, Request, StatusCode};
use axum::middleware::Next;
use axum::response::Response;
use axum::Json;
use serde_json::json;
use std::sync::Arc;

use crate::config::hash_token;
use crate::AppState;

/// Bearer token middleware. Rejects with 401 JSON when missing/invalid.
pub async fn require_token(State(state): State<Arc<AppState>>, req: Request<axum::body::Body>, next: Next) -> Response {
    let provided = req
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .map(hash_token);
    let ok = match provided {
        Some(h) => state.token_hashes.iter().any(|want| *want == h),
        None => false,
    };
    if !ok {
        return (
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "unauthorized" })),
        )
            .into_response();
    }
    next.run(req).await
}

use axum::response::IntoResponse;

/// Helper used by tests and the WS handshake.
pub fn token_ok(provided: Option<&str>, hashes: &[String]) -> bool {
    provided
        .map(hash_token)
        .map(|h| hashes.iter().any(|w| *w == h))
        .unwrap_or(false)
}
