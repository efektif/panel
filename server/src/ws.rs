use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{Path, State};
use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::{Json, Router};
use futures_util::{SinkExt, StreamExt};
use serde::Deserialize;
use serde_json::json;
use std::sync::Arc;

use crate::config::hash_token;
use crate::Event;
use crate::AppState;

#[derive(Deserialize)]
pub struct TokenQuery {
    #[serde(default)]
    pub token: Option<String>,
}

/// WebSocket endpoint: `GET /ws` with bearer header or `?token=`.
pub async fn ws_handler(ws: WebSocketUpgrade, State(state): State<Arc<AppState>>) -> Response {
    ws.on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(socket: WebSocket, state: Arc<AppState>) {
    let (mut sender, mut receiver) = socket.split();
    let cursor = state.db.cursor().unwrap_or(0);
    let hello = json!({ "type": "hello", "cursor": cursor });
    if sender.send(Message::Text(hello.to_string().into())).await.is_err() {
        return;
    }
    // Prime with the latest server state + recent notices.
    let snapshot = state.monitor.last.lock().unwrap().clone();
    let _ = sender
        .send(Message::Text(json!({ "type": "server.state", "state": snapshot }).to_string().into()))
        .await;

    let mut rx = state.events.subscribe();
    loop {
        tokio::select! {
            ev = rx.recv() => {
                match ev {
                    Ok(ev) => {
                        let text = ev.to_json().to_string();
                        if sender.send(Message::Text(text.into())).await.is_err() {
                            break;
                        }
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                    Err(_) => break,
                }
            }
            msg = receiver.next() => {
                match msg {
                    Some(Ok(Message::Ping(p))) => {
                        if sender.send(Message::Pong(p)).await.is_err() { break; }
                    }
                    Some(Ok(Message::Close(_))) | None => break,
                    Some(Err(_)) => break,
                    _ => {}
                }
            }
        }
    }
}

/// Token check that accepts either the Authorization header or `?token=` (for Sparkle/curl/Qt).
pub async fn require_token_any(
    State(state): State<Arc<AppState>>,
    req: axum::http::Request<axum::body::Body>,
    next: axum::middleware::Next,
) -> Response {
    let header_tok = req
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "));
    let query_tok = req.uri().query().and_then(|q| {
        q.split('&')
            .filter_map(|kv| kv.split_once('='))
            .find(|(k, _)| *k == "token")
            .map(|(_, v)| v.to_string())
    });
    let ok = [header_tok.map(String::from), query_tok]
        .into_iter()
        .flatten()
        .any(|t| state.token_hashes.iter().any(|want| *want == hash_token(&t)));
    if !ok {
        return (StatusCode::UNAUTHORIZED, Json(json!({"error": "unauthorized"}))).into_response();
    }
    next.run(req).await
}

#[allow(dead_code)]
pub fn _same(_: Event) {}

pub mod releases {
    use super::*;
    use std::path::PathBuf;

    fn root(state: &Arc<AppState>) -> Option<PathBuf> {
        state.config.releases_dir.as_ref().map(PathBuf::from)
    }

    pub async fn manifest(State(state): State<Arc<AppState>>) -> Response {
        let Some(dir) = root(&state) else {
            return (StatusCode::OK, Json(json!({"version": null, "artifacts": []}))).into_response();
        };
        match tokio::fs::read_to_string(dir.join("manifest.json")).await {
            Ok(text) => (
                [(header::CONTENT_TYPE, "application/json")],
                text,
            )
                .into_response(),
            Err(_) => (StatusCode::OK, Json(json!({"version": null, "artifacts": []}))).into_response(),
        }
    }

    pub async fn appcast(State(state): State<Arc<AppState>>) -> Response {
        let Some(dir) = root(&state) else { return (StatusCode::NOT_FOUND, "no appcast").into_response() };
        match tokio::fs::read(dir.join("appcast.xml")).await {
            Ok(bytes) => (
                [(header::CONTENT_TYPE, "application/xml")],
                bytes,
            )
                .into_response(),
            Err(_) => (StatusCode::NOT_FOUND, "no appcast").into_response(),
        }
    }

    pub async fn file(State(state): State<Arc<AppState>>, Path(path): Path<String>) -> Response {
        let Some(dir) = root(&state) else { return (StatusCode::NOT_FOUND, "no releases").into_response() };
        if path.contains("..") || path.starts_with('/') {
            return (StatusCode::BAD_REQUEST, "bad path").into_response();
        }
        let full = dir.join(&path);
        match tokio::fs::read(&full).await {
            Ok(bytes) => {
                let ctype = if path.ends_with(".md") {
                    "text/markdown; charset=utf-8"
                } else if path.ends_with(".json") {
                    "application/json"
                } else if path.ends_with(".xml") {
                    "application/xml"
                } else {
                    "application/octet-stream"
                };
                ([(header::CONTENT_TYPE, ctype)], bytes).into_response()
            }
            Err(_) => (StatusCode::NOT_FOUND, "not found").into_response(),
        }
    }
}

pub fn release_router() -> Router<Arc<AppState>> {
    Router::new()
        .route("/releases/manifest.json", get(releases::manifest))
        .route("/releases/{*path}", get(releases::file))
        .route("/appcast.xml", get(releases::appcast))
}
