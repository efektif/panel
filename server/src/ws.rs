use axum::extract::ws::{Message, WebSocket, WebSocketUpgrade};
use axum::extract::{Path, State};
use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::routing::get;
use axum::{Json, Router};
use futures_util::{SinkExt, StreamExt};
use serde_json::{json, Value};
use std::sync::Arc;
use std::time::Duration;

use crate::security::ApiError;
use crate::{AppState, Event};

const WS_TIMEOUT: Duration = Duration::from_secs(5);

pub async fn ws_handler(ws: WebSocketUpgrade, State(state): State<Arc<AppState>>) -> Response {
    ws.max_message_size(4096)
        .max_frame_size(4096)
        .on_upgrade(move |socket| handle_socket(socket, state))
}

fn initial(
    state: &AppState,
) -> Result<(Vec<Value>, tokio::sync::broadcast::Receiver<Event>), ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    let cursor = state.db.cursor().map_err(ApiError::internal)?;
    let snapshot = state.monitor.last.lock().unwrap().clone();
    let events = vec![
        json!({ "type": "hello", "cursor": cursor }),
        Event::ServerState(snapshot).to_json(),
        Event::Focus(crate::focus::snapshot_locked(state)?).to_json(),
        Event::Prayer(crate::prayer::snapshot_locked(state)?).to_json(),
        Event::Media(crate::media::snapshot_locked(state)?).to_json(),
        Event::ShelfChanged.to_json(),
    ];
    Ok((events, state.events.subscribe()))
}

async fn write(
    sender: &mut futures_util::stream::SplitSink<WebSocket, Message>,
    message: Message,
) -> bool {
    matches!(
        tokio::time::timeout(WS_TIMEOUT, sender.send(message)).await,
        Ok(Ok(()))
    )
}

fn should_send(state: &AppState, event: &Event) -> bool {
    match event {
        Event::RecordChanged(change) if change.record.kind == "clip" && !change.record.deleted => {
            state
                .db
                .live_clip_event(change, crate::monitor::now_ms())
                .unwrap_or(false)
        }
        _ => true,
    }
}

async fn handle_socket(socket: WebSocket, state: Arc<AppState>) {
    let (mut sender, mut receiver) = socket.split();
    let mut shutdown = state.shutdown.subscribe();
    if *shutdown.borrow() {
        return;
    }
    let Ok((events, mut rx)) = initial(&state) else {
        return;
    };
    for event in events {
        if !write(&mut sender, Message::Text(event.to_string().into())).await {
            return;
        }
    }
    loop {
        tokio::select! {
            _ = shutdown.changed() => break,
            event = rx.recv() => {
                let Ok(event) = event else { break };
                if should_send(&state, &event)
                    && !write(&mut sender, Message::Text(event.to_json().to_string().into())).await
                {
                    break;
                }
            }
            message = receiver.next() => {
                match message {
                    Some(Ok(Message::Ping(payload))) => {
                        if !write(&mut sender, Message::Pong(payload)).await { break; }
                    }
                    Some(Ok(Message::Close(_))) | Some(Err(_)) | None => break,
                    _ => {}
                }
            }
        }
    }
    let _ = write(&mut sender, Message::Close(None)).await;
}

pub mod releases {
    use super::*;
    use std::path::{Component, Path as FilePath, PathBuf};

    fn root(state: &Arc<AppState>) -> Option<PathBuf> {
        state.config.releases_dir.as_ref().map(PathBuf::from)
    }

    async fn release_path(root: &FilePath, name: &str) -> Option<PathBuf> {
        if FilePath::new(name)
            .components()
            .any(|part| !matches!(part, Component::Normal(_)))
            || name.contains('\\')
        {
            return None;
        }
        let root = tokio::fs::canonicalize(root).await.ok()?;
        let file = tokio::fs::canonicalize(root.join(name)).await.ok()?;
        file.starts_with(&root).then_some(file)
    }

    pub async fn manifest(State(state): State<Arc<AppState>>) -> Response {
        let Some(dir) = root(&state) else {
            return (
                StatusCode::OK,
                Json(json!({"version": null, "artifacts": []})),
            )
                .into_response();
        };
        let Some(file) = release_path(&dir, "manifest.json").await else {
            return Json(json!({"version": null, "artifacts": []})).into_response();
        };
        match tokio::fs::read_to_string(file).await {
            Ok(text) => ([(header::CONTENT_TYPE, "application/json")], text).into_response(),
            Err(_) => (
                StatusCode::OK,
                Json(json!({"version": null, "artifacts": []})),
            )
                .into_response(),
        }
    }

    pub async fn appcast(State(state): State<Arc<AppState>>) -> Response {
        let Some(dir) = root(&state) else {
            return (StatusCode::NOT_FOUND, "no appcast").into_response();
        };
        let Some(file) = release_path(&dir, "appcast.xml").await else {
            return StatusCode::NOT_FOUND.into_response();
        };
        match tokio::fs::read(file).await {
            Ok(bytes) => ([(header::CONTENT_TYPE, "application/xml")], bytes).into_response(),
            Err(_) => (StatusCode::NOT_FOUND, "no appcast").into_response(),
        }
    }

    pub async fn file(State(state): State<Arc<AppState>>, Path(path): Path<String>) -> Response {
        let Some(dir) = root(&state) else {
            return (StatusCode::NOT_FOUND, "no releases").into_response();
        };
        let Some(full) = release_path(&dir, &path).await else {
            return StatusCode::NOT_FOUND.into_response();
        };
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
