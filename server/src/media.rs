use axum::extract::State;
use axum::http::StatusCode;
use axum::Json;
use serde::{Deserialize, Serialize};
use std::sync::Arc;

use crate::db::Db;
use crate::monitor::now_ms;
use crate::security::ApiError;
use crate::{AppState, Event};

const KEY: &str = "media";
const LEASE_MS: i64 = 90_000;

#[derive(Clone, Copy, Debug, Deserialize, Serialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Playback {
    Playing,
    Paused,
    Stopped,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct LyricsMetadata {
    lrclib_id: Option<u64>,
    instrumental: Option<bool>,
    has_synced_lyrics: Option<bool>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaUpdate {
    device_id: String,
    playback: Playback,
    track_id: Option<String>,
    title: Option<String>,
    artist: Option<String>,
    album: Option<String>,
    duration_ms: Option<u64>,
    position_ms: Option<u64>,
    lyrics: Option<LyricsMetadata>,
}

impl MediaUpdate {
    fn valid(&self) -> bool {
        !self.device_id.is_empty()
            && self.device_id.len() <= 128
            && [&self.track_id, &self.title, &self.artist, &self.album]
                .into_iter()
                .flatten()
                .all(|s| s.len() <= 512)
            && (self.playback == Playback::Stopped
                || self.title.as_ref().is_some_and(|s| !s.trim().is_empty()))
            && self.duration_ms.is_none_or(|ms| ms <= 86_400_000)
            && self
                .position_ms
                .is_none_or(|ms| ms <= self.duration_ms.unwrap_or(86_400_000))
    }
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaState {
    #[serde(flatten)]
    update: MediaUpdate,
    updated_at: i64,
    expires_at: i64,
}

pub fn snapshot(state: &AppState) -> Result<Option<MediaState>, ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    snapshot_locked(state)
}

pub fn snapshot_locked(state: &AppState) -> Result<Option<MediaState>, ApiError> {
    let now = now_ms();
    let current = state.db.read(|conn| Db::state::<MediaState>(conn, KEY))?;
    if current
        .as_ref()
        .is_some_and(|media| media.expires_at <= now)
    {
        state.db.transaction(|tx| {
            tx.execute("DELETE FROM workspace_state WHERE key = ?1", [KEY])?;
            Ok(())
        })?;
        let _ = state.events.send(Event::Media(None));
        return Ok(None);
    }
    Ok(current)
}

pub async fn get(State(state): State<Arc<AppState>>) -> Result<Json<Option<MediaState>>, ApiError> {
    Ok(Json(snapshot(&state)?))
}

pub async fn put(
    State(state): State<Arc<AppState>>,
    Json(update): Json<MediaUpdate>,
) -> Result<Json<Option<MediaState>>, ApiError> {
    if !update.valid() {
        return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_media_state"));
    }
    let _mutation = state.mutations.lock().unwrap();
    let now = now_ms();
    let (current, changed) = state.db.transaction(|tx| {
        let current = Db::state::<MediaState>(tx, KEY)?.filter(|media| media.expires_at > now);
        if update.playback == Playback::Stopped {
            if current
                .as_ref()
                .is_some_and(|media| media.update.device_id != update.device_id)
            {
                return Ok((current, false));
            }
            let deleted = tx.execute("DELETE FROM workspace_state WHERE key = ?1", [KEY])?;
            return Ok((None, deleted != 0));
        }
        let current = MediaState {
            update,
            updated_at: now,
            expires_at: now + LEASE_MS,
        };
        Db::save_state(tx, KEY, &current)?;
        Ok((Some(current), true))
    })?;
    if changed {
        let _ = state.events.send(Event::Media(current.clone()));
    }
    Ok(Json(current))
}
