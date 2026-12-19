use axum::middleware;
use axum::routing::{get, post};
use axum::Router;
use serde_json::Value;
use std::sync::Arc;

use crate::config::Config;
use crate::db::Db;
use crate::model::SeqRecord;

pub mod auth;
pub mod config;
pub mod db;
pub mod model;
pub mod monitor;
pub mod notices;
pub mod sync;
pub mod usage;
pub mod ws;
#[cfg(test)]
mod tests;

#[derive(Clone, Debug)]
pub enum Event {
    RecordChanged(SeqRecord),
    Notice(notices::Notice),
    ServerState(Value),
    UsageSummary(Value),
}

impl Event {
    pub fn to_json(&self) -> Value {
        match self {
            Event::RecordChanged(sr) => serde_json::json!({
                "type": "record.changed", "seq": sr.seq, "record": sr.record
            }),
            Event::Notice(n) => serde_json::json!({ "type": "notice", "notice": n }),
            Event::ServerState(s) => serde_json::json!({ "type": "server.state", "state": s }),
            Event::UsageSummary(s) => serde_json::json!({ "type": "usage.summary", "summary": s }),
        }
    }
}

pub struct AppState {
    pub db: Db,
    pub config: Config,
    pub token_hashes: Vec<String>,
    pub events: tokio::sync::broadcast::Sender<Event>,
    pub monitor: monitor::MonitorState,
}

pub fn build_router(state: Arc<AppState>) -> Router {
    let protected = Router::new()
        .route("/api/sync/push", post(sync::push))
        .route("/api/sync/pull", get(sync::pull))
        .route("/api/usage/summary", get(usage::summary))
        .route("/api/notices", get(notices::list).post(notices::create))
        .route("/api/state", get(monitor::state_handler))
        .route("/ws", get(ws::ws_handler))
        .route("/releases/manifest.json", get(ws::releases::manifest))
        .route("/releases/{*path}", get(ws::releases::file))
        .route("/appcast.xml", get(ws::releases::appcast))
        .route_layer(middleware::from_fn_with_state(state.clone(), auth::require_token));

    Router::new()
        .route("/healthz", get(sync::healthz))
        .merge(protected)
        .with_state(state)
}

pub async fn run(config: Config) -> Result<(), String> {
    let db = Db::open(&config.db_path)?;
    let (tx, _rx) = tokio::sync::broadcast::channel(256);
    let state = Arc::new(AppState {
        db,
        token_hashes: config.hashes(),
        config: config.clone(),
        events: tx,
        monitor: monitor::MonitorState::new(),
    });
    if state.token_hashes.is_empty() {
        tracing::warn!("no token_hash configured; every protected request will be rejected");
    }
    monitor::spawn(Arc::downgrade(&state));
    let app = build_router(state);
    let listener = tokio::net::TcpListener::bind(&config.bind)
        .await
        .map_err(|e| format!("bind {}: {e}", config.bind))?;
    tracing::info!("panel-server listening on {}", config.bind);
    axum::serve(listener, app).await.map_err(|e| e.to_string())
}
