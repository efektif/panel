use axum::extract::DefaultBodyLimit;
use axum::middleware;
use axum::routing::{delete, get, post, put};
use axum::Router;
use serde_json::{json, Value};
use std::net::SocketAddr;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::sync::{broadcast, watch, Semaphore};

use crate::config::Config;
use crate::db::Db;
use crate::model::SeqRecord;
use crate::security::RateLimit;

pub mod alerts;
pub mod auth;
mod billing;
mod clipboard;
pub mod config;
pub mod db;
mod focus;
mod media;
pub mod model;
pub mod monitor;
pub mod notices;
mod prayer;
mod security;
mod shelf;
pub mod sync;
#[cfg(test)]
mod tests;
pub mod usage;
pub mod ws;

#[derive(Clone, Debug)]
pub enum Event {
    RecordChanged(SeqRecord),
    Notice(notices::Notice),
    ServerState(Value),
    UsageSummary(Value),
    Focus(focus::Snapshot),
    Prayer(Option<prayer::Schedule>),
    Media(Option<media::MediaState>),
    ShelfChanged,
}

impl Event {
    pub fn to_json(&self) -> Value {
        match self {
            Self::RecordChanged(sr) => json!({
                "type": "record.changed", "seq": sr.seq, "record": sr.record
            }),
            Self::Notice(n) => json!({ "type": "notice", "notice": n }),
            Self::ServerState(s) => json!({ "type": "server.state", "state": s }),
            Self::UsageSummary(s) => json!({ "type": "usage.summary", "summary": s }),
            Self::Focus(s) => json!({ "type": "focus.state", "state": s }),
            Self::Prayer(s) => json!({ "type": "prayer.state", "state": s }),
            Self::Media(s) => json!({ "type": "media.state", "state": s }),
            Self::ShelfChanged => json!({ "type": "shelf.changed" }),
        }
    }
}

pub struct AppState {
    pub db: Db,
    pub config: Config,
    token_hashes: Vec<[u8; 32]>,
    pub events: broadcast::Sender<Event>,
    pub monitor: monitor::MonitorState,
    billing: billing::Billing,
    phone_drop_origin: Option<String>,
    auth_limit: RateLimit,
    upload_limit: RateLimit,
    upload_slots: Semaphore,
    mutations: Mutex<()>,
    prayer_clock: Mutex<prayer::Clock>,
    shutdown: watch::Sender<bool>,
}

impl AppState {
    fn new(config: Config) -> Result<Self, String> {
        let phone_drop_origin = shelf::origin(config.phone_drop_origin.as_deref())?;
        let state = Self {
            db: Db::open(&config.db_path)?,
            token_hashes: auth::decode_hashes(&config.hashes()),
            config,
            events: broadcast::channel(256).0,
            monitor: monitor::MonitorState::new(),
            billing: billing::Billing::from_env(),
            phone_drop_origin,
            auth_limit: RateLimit::default(),
            upload_limit: RateLimit::default(),
            upload_slots: Semaphore::new(4),
            mutations: Mutex::new(()),
            prayer_clock: Mutex::new(None),
            shutdown: watch::channel(false).0,
        };
        clipboard::expire(&state, monitor::now_ms()).map_err(|err| err.1.to_owned())?;
        shelf::expire(&state, monitor::now_ms()).map_err(|err| err.1.to_owned())?;
        Ok(state)
    }
}

pub fn build_router(state: Arc<AppState>) -> Router {
    let upload_guard = middleware::from_fn_with_state(state.clone(), shelf::limit_upload);
    let protected = Router::new()
        .route("/api/sync/push", post(sync::push))
        .route("/api/sync/pull", get(sync::pull))
        .route("/api/usage/summary", get(usage::summary))
        .route("/api/notices", get(notices::list).post(notices::create))
        .route("/api/state", get(monitor::state_handler))
        .route("/v1/state", get(monitor::state_handler))
        .route("/v1/alerts/snooze", post(alerts::snooze))
        .route("/v1/alerts/snooze/{rule}", delete(alerts::cancel))
        .route("/v1/alerts/snoozes", get(alerts::list))
        .route("/v1/capture", post(sync::capture))
        .route("/api/focus", get(focus::get).post(focus::command))
        .route(
            "/api/clipboard",
            get(clipboard::list).delete(clipboard::clear),
        )
        .route(
            "/api/shelf",
            get(shelf::list).merge(
                post(shelf::upload)
                    .layer(DefaultBodyLimit::max(shelf::MAX_UPLOAD_BODY))
                    .layer(upload_guard.clone()),
            ),
        )
        .route(
            "/api/shelf/{id}",
            get(shelf::download).delete(shelf::delete_file),
        )
        .route(
            "/api/phone-drop/tokens",
            post(shelf::create_token).layer(upload_guard.clone()),
        )
        .route("/api/prayer", get(prayer::get).put(prayer::put))
        .route("/api/prayer/preview", post(prayer::preview))
        .route("/api/media", get(media::get).merge(put(media::put)))
        .route("/api/license", get(billing::license))
        .route("/api/checkout", get(billing::checkout))
        .route("/ws", get(ws::ws_handler))
        .merge(ws::release_router())
        .route_layer(middleware::from_fn_with_state(
            state.clone(),
            auth::require_token,
        ));

    Router::new()
        .route("/healthz", get(sync::healthz))
        .route(
            "/drop/{token}",
            get(shelf::page)
                .post(shelf::phone_upload)
                .layer(DefaultBodyLimit::max(shelf::MAX_UPLOAD_BODY))
                .layer(upload_guard),
        )
        .merge(protected)
        .layer(DefaultBodyLimit::max(security::JSON_LIMIT))
        .layer(middleware::from_fn(security::response_headers))
        .with_state(state)
}

async fn maintain(state: Arc<AppState>) {
    let mut interval = tokio::time::interval(Duration::from_secs(1));
    interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    let mut shutdown = state.shutdown.subscribe();
    if *shutdown.borrow() {
        return;
    }
    let mut next_cleanup = 0;
    loop {
        tokio::select! {
            _ = shutdown.changed() => break,
            _ = interval.tick() => {
                let now = monitor::now_ms();
                let _ = focus::snapshot(&state);
                let _ = prayer::snapshot(&state);
                let _ = media::snapshot(&state);
                if now >= next_cleanup {
                    let _ = clipboard::expire(&state, now);
                    let _ = shelf::expire(&state, now);
                    next_cleanup = now + 30_000;
                }
            }
        }
    }
}

async fn shutdown_signal() {
    let interrupt = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    {
        use tokio::signal::unix::{signal, SignalKind};
        match signal(SignalKind::terminate()) {
            Ok(mut terminate) => {
                tokio::select! { _ = interrupt => {}, _ = terminate.recv() => {} }
            }
            Err(error) => {
                tracing::warn!(%error, "failed to set up SIGTERM listener");
                interrupt.await;
            }
        }
    }
    #[cfg(not(unix))]
    interrupt.await;
}

pub async fn run(config: Config) -> Result<(), String> {
    let listener = tokio::net::TcpListener::bind(&config.bind)
        .await
        .map_err(|e| format!("bind {}: {e}", config.bind))?;
    let state = Arc::new(AppState::new(config)?);
    if state.token_hashes.is_empty() {
        tracing::warn!("no token_hash configured; every protected request will be rejected");
    }
    let monitor = monitor::spawn(Arc::downgrade(&state));
    let maintenance = tokio::spawn(maintain(state.clone()));
    let app = build_router(state.clone());
    let shutdown = state.shutdown.clone();
    tracing::info!("panel-server listening on {}", state.config.bind);
    let result = axum::serve(
        listener,
        app.into_make_service_with_connect_info::<SocketAddr>(),
    )
    .with_graceful_shutdown(async move {
        shutdown_signal().await;
        shutdown.send_replace(true);
    })
    .await;
    state.shutdown.send_replace(true);
    let _ = maintenance.await;
    monitor.abort();
    let _ = monitor.await;
    state.db.checkpoint().map_err(|err| err.1.to_owned())?;
    result.map_err(|e| e.to_string())
}
