use axum::extract::{Multipart, Path, Request, State};
use axum::http::{header, HeaderMap, StatusCode};
use axum::middleware::Next;
use axum::response::{Html, IntoResponse, Response};
use axum::Json;
use rusqlite::{params, OptionalExtension, Row};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use std::time::Duration;
use url::Url;

use crate::monitor::now_ms;
use crate::security::{self, ApiError};
use crate::{AppState, Event};

pub const MAX_FILE: usize = 10 * 1024 * 1024;
pub const MAX_UPLOAD_BODY: usize = MAX_FILE + 16 * 1024;
const MAX_STORAGE: i64 = 100 * 1024 * 1024;
const MAX_FILES: i64 = 100;
const FILE_TTL_MS: i64 = 24 * 60 * 60 * 1000;
const PHONE_PAGE: &str = r#"<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Panel Phone Drop</title><h1>Send a file to Panel</h1>
<form method="post" enctype="multipart/form-data">
<label>Choose one file up to 10 MiB <input type="file" name="file" required></label>
<button type="submit">Send file</button>
</form></html>"#;
const SUCCESS_PAGE: &str = r#"<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>File sent to Panel</title><h1>File sent to Panel</h1></html>"#;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct TokenRequest {
    ttl_seconds: u32,
    max_uses: u32,
}

impl Default for TokenRequest {
    fn default() -> Self {
        Self {
            ttl_seconds: 300,
            max_uses: 1,
        }
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DropToken {
    upload_url: String,
    expires_at: i64,
    max_uses: u32,
    max_file_bytes: usize,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ShelfFile {
    id: String,
    name: String,
    mime_type: String,
    size_bytes: i64,
    uploaded_at: i64,
    expires_at: i64,
}

fn token_missing() -> ApiError {
    ApiError(StatusCode::NOT_FOUND, "drop_unavailable")
}

fn file_missing() -> ApiError {
    ApiError(StatusCode::NOT_FOUND, "file_not_found")
}

pub fn origin(configured: Option<&str>) -> Result<Option<String>, String> {
    configured
        .map(|origin| {
            let url = Url::parse(origin).map_err(|_| "invalid phone_drop_origin")?;
            if !matches!(url.scheme(), "http" | "https")
                || !url.has_host()
                || !url.username().is_empty()
                || url.password().is_some()
                || url.path() != "/"
                || url.query().is_some()
                || url.fragment().is_some()
            {
                return Err("phone_drop_origin must be an HTTP(S) origin".into());
            }
            Ok(url.origin().ascii_serialization())
        })
        .transpose()
}

fn random_hex<const N: usize>() -> Result<String, ApiError> {
    let mut random = [0; N];
    getrandom::fill(&mut random).map_err(ApiError::internal)?;
    Ok(hex::encode(random))
}

fn valid_key(key: &str, length: usize) -> bool {
    key.len() == length
        && key
            .bytes()
            .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

fn token_digest(state: &AppState, token: &str) -> Result<[u8; 32], ApiError> {
    if state.phone_drop_origin.is_none() || !valid_key(token, 64) {
        return Err(token_missing());
    }
    Ok(Sha256::digest(token.as_bytes()).into())
}

fn live_token(state: &AppState, token: &str) -> Result<[u8; 32], ApiError> {
    let digest = token_digest(state, token)?;
    let is_live = state.db.read(|conn| {
        Ok(conn
            .query_row(
                "SELECT 1 FROM phone_drop_tokens WHERE digest = ?1 AND expires_at > ?2",
                params![digest.as_slice(), now_ms()],
                |_| Ok(()),
            )
            .optional()?
            .is_some())
    })?;
    is_live.then_some(digest).ok_or_else(token_missing)
}

pub async fn create_token(
    State(state): State<Arc<AppState>>,
    Json(request): Json<TokenRequest>,
) -> Result<(StatusCode, Json<DropToken>), ApiError> {
    let origin = state.phone_drop_origin.as_ref().ok_or(ApiError(
        StatusCode::SERVICE_UNAVAILABLE,
        "phone_drop_disabled",
    ))?;
    if !(15..=900).contains(&request.ttl_seconds) || !(1..=10).contains(&request.max_uses) {
        return Err(ApiError(StatusCode::BAD_REQUEST, "invalid_drop_options"));
    }
    let token = random_hex::<32>()?;
    let digest = Sha256::digest(token.as_bytes());
    let now = now_ms();
    let expires_at = now + i64::from(request.ttl_seconds) * 1000;
    state.db.transaction(|tx| {
        tx.execute(
            "DELETE FROM phone_drop_tokens WHERE expires_at <= ?1",
            [now],
        )?;
        let count: i64 = tx.query_row("SELECT count(*) FROM phone_drop_tokens", [], |row| {
            row.get(0)
        })?;
        if count >= 128 {
            return Err(ApiError(
                StatusCode::TOO_MANY_REQUESTS,
                "too_many_drop_tokens",
            ));
        }
        tx.execute(
            "INSERT INTO phone_drop_tokens(digest, expires_at, remaining) VALUES (?1, ?2, ?3)",
            params![&digest[..], expires_at, request.max_uses],
        )?;
        Ok(())
    })?;
    Ok((
        StatusCode::CREATED,
        Json(DropToken {
            upload_url: format!("{origin}/drop/{token}"),
            expires_at,
            max_uses: request.max_uses,
            max_file_bytes: MAX_FILE,
        }),
    ))
}

pub async fn page(
    State(state): State<Arc<AppState>>,
    Path(token): Path<String>,
) -> Result<Html<&'static str>, ApiError> {
    live_token(&state, &token)?;
    Ok(Html(PHONE_PAGE))
}

pub async fn limit_upload(
    State(state): State<Arc<AppState>>,
    req: Request,
    next: Next,
) -> Response {
    if !state.upload_limit.allow(security::peer(&req), 20) {
        return ApiError(StatusCode::TOO_MANY_REQUESTS, "rate_limited").into_response();
    }
    let Ok(_permit) = state.upload_slots.try_acquire() else {
        return ApiError(StatusCode::SERVICE_UNAVAILABLE, "uploads_busy").into_response();
    };
    match tokio::time::timeout(Duration::from_secs(30), next.run(req)).await {
        Ok(response) => response,
        Err(_) => ApiError(StatusCode::REQUEST_TIMEOUT, "upload_timeout").into_response(),
    }
}

fn clean_name(raw: &str) -> String {
    let basename = raw.rsplit(['/', '\\']).next().unwrap_or_default();
    let cleaned: String = basename
        .chars()
        .take(120)
        .map(|ch| {
            if ch.is_ascii_alphanumeric() || matches!(ch, '.' | '_' | '-' | ' ') {
                ch
            } else {
                '_'
            }
        })
        .collect();
    let cleaned = cleaned.trim_matches(['.', ' ']);
    if cleaned.is_empty() {
        "upload".into()
    } else {
        cleaned.into()
    }
}

fn detected_type(data: &[u8]) -> Option<&'static str> {
    if data.starts_with(b"\x89PNG\r\n\x1a\n") {
        Some("image/png")
    } else if data.starts_with(b"\xff\xd8\xff") {
        Some("image/jpeg")
    } else if data.starts_with(b"GIF87a") || data.starts_with(b"GIF89a") {
        Some("image/gif")
    } else if data.starts_with(b"RIFF") && data.get(8..12) == Some(b"WEBP") {
        Some("image/webp")
    } else if data.starts_with(b"%PDF-") {
        Some("application/pdf")
    } else if data.starts_with(b"PK\x03\x04") || data.starts_with(b"PK\x05\x06") {
        Some("application/zip")
    } else if data.get(4..8) == Some(b"ftyp") {
        match data.get(8..12)? {
            b"heic" | b"heix" | b"hevc" | b"hevx" => Some("image/heic"),
            b"avif" | b"avis" => Some("image/avif"),
            b"qt  " => Some("video/quicktime"),
            b"isom" | b"iso2" | b"mp41" | b"mp42" | b"avc1" => Some("video/mp4"),
            _ => None,
        }
    } else if std::str::from_utf8(data).is_ok_and(|text| {
        text.chars()
            .all(|ch| !ch.is_control() || matches!(ch, '\n' | '\r' | '\t'))
    }) {
        Some("text/plain")
    } else {
        None
    }
}

fn multipart_error(error: axum::extract::multipart::MultipartError) -> ApiError {
    if error.status() == StatusCode::PAYLOAD_TOO_LARGE {
        ApiError(StatusCode::PAYLOAD_TOO_LARGE, "file_too_large")
    } else {
        ApiError(StatusCode::BAD_REQUEST, "invalid_multipart")
    }
}

async fn read_file(mut upload: Multipart) -> Result<(String, &'static str, Vec<u8>), ApiError> {
    let invalid = || ApiError(StatusCode::BAD_REQUEST, "expected_one_file");
    let mut field = upload
        .next_field()
        .await
        .map_err(multipart_error)?
        .ok_or_else(invalid)?;
    if field.name() != Some("file") {
        return Err(invalid());
    }
    let name = clean_name(field.file_name().ok_or_else(invalid)?);
    let declared = field.content_type().map(str::to_owned);
    let mut data = Vec::new();
    while let Some(chunk) = field.chunk().await.map_err(multipart_error)? {
        if data.len() + chunk.len() > MAX_FILE {
            return Err(ApiError(StatusCode::PAYLOAD_TOO_LARGE, "file_too_large"));
        }
        data.extend_from_slice(&chunk);
    }
    drop(field);
    if data.is_empty()
        || upload
            .next_field()
            .await
            .map_err(multipart_error)?
            .is_some()
    {
        return Err(invalid());
    }
    let mime = detected_type(&data)
        .filter(|detected| {
            declared.as_deref().is_none_or(|value| {
                value.eq_ignore_ascii_case(detected)
                    || value.eq_ignore_ascii_case("application/octet-stream")
            })
        })
        .ok_or(ApiError(
            StatusCode::UNSUPPORTED_MEDIA_TYPE,
            "unsupported_file_type",
        ))?;
    Ok((name, mime, data))
}

async fn save(
    state: &AppState,
    upload: Multipart,
    drop_digest: Option<[u8; 32]>,
) -> Result<ShelfFile, ApiError> {
    let (name, mime, data) = read_file(upload).await?;
    let _mutation = state.mutations.lock().unwrap();
    let now = now_ms();
    let file = ShelfFile {
        id: random_hex::<16>()?,
        name,
        mime_type: mime.into(),
        size_bytes: data.len() as i64,
        uploaded_at: now,
        expires_at: now + FILE_TTL_MS,
    };
    state.db.transaction(|tx| {
        if let Some(digest) = drop_digest {
            let remaining: i64 = tx
                .query_row(
                    "SELECT remaining FROM phone_drop_tokens WHERE digest = ?1 AND expires_at > ?2",
                    params![digest.as_slice(), now],
                    |row| row.get(0),
                )
                .optional()?
                .ok_or_else(token_missing)?;
            if remaining == 1 {
                tx.execute(
                    "DELETE FROM phone_drop_tokens WHERE digest = ?1",
                    [digest.as_slice()],
                )?;
            } else {
                tx.execute(
                    "UPDATE phone_drop_tokens SET remaining = remaining - 1 WHERE digest = ?1",
                    [digest.as_slice()],
                )?;
            }
        }
        tx.execute("DELETE FROM shelf_files WHERE expires_at <= ?1", [now])?;
        let (count, size): (i64, i64) = tx.query_row(
            "SELECT count(*), coalesce(sum(size), 0) FROM shelf_files",
            [],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )?;
        if count >= MAX_FILES || size + file.size_bytes > MAX_STORAGE {
            return Err(ApiError(StatusCode::INSUFFICIENT_STORAGE, "shelf_full"));
        }
        tx.execute(
            "INSERT INTO shelf_files(id, name, mime_type, size, uploaded_at, expires_at, contents)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                file.id,
                file.name,
                file.mime_type,
                file.size_bytes,
                now,
                file.expires_at,
                data
            ],
        )?;
        Ok(())
    })?;
    let _ = state.events.send(Event::ShelfChanged);
    Ok(file)
}

pub async fn upload(
    State(state): State<Arc<AppState>>,
    multipart: Multipart,
) -> Result<(StatusCode, Json<ShelfFile>), ApiError> {
    Ok((
        StatusCode::CREATED,
        Json(save(&state, multipart, None).await?),
    ))
}

pub async fn phone_upload(
    State(state): State<Arc<AppState>>,
    Path(token): Path<String>,
    headers: HeaderMap,
    multipart: Multipart,
) -> Result<Response, ApiError> {
    let digest = live_token(&state, &token)?;
    if headers
        .get(header::ORIGIN)
        .is_some_and(|origin| origin.to_str().ok() != state.phone_drop_origin.as_deref())
    {
        return Err(ApiError(StatusCode::FORBIDDEN, "invalid_origin"));
    }
    let file = save(&state, multipart, Some(digest)).await?;
    let html = headers
        .get(header::ACCEPT)
        .and_then(|value| value.to_str().ok())
        .is_some_and(|value| {
            value
                .split(',')
                .any(|mime| mime.trim().starts_with("text/html"))
        });
    if html {
        Ok((StatusCode::CREATED, Html(SUCCESS_PAGE)).into_response())
    } else {
        Ok((StatusCode::CREATED, Json(file)).into_response())
    }
}

fn row_file(row: &Row<'_>) -> rusqlite::Result<ShelfFile> {
    Ok(ShelfFile {
        id: row.get(0)?,
        name: row.get(1)?,
        mime_type: row.get(2)?,
        size_bytes: row.get(3)?,
        uploaded_at: row.get(4)?,
        expires_at: row.get(5)?,
    })
}

pub async fn list(State(state): State<Arc<AppState>>) -> Result<Json<serde_json::Value>, ApiError> {
    let files = state.db.read(|conn| {
        let mut statement = conn.prepare(
            "SELECT id, name, mime_type, size, uploaded_at, expires_at FROM shelf_files
             WHERE expires_at > ?1 ORDER BY uploaded_at DESC, id",
        )?;
        let rows = statement.query_map([now_ms()], row_file)?;
        Ok(rows.collect::<Result<Vec<_>, _>>()?)
    })?;
    Ok(Json(serde_json::json!({"files": files})))
}

pub async fn download(
    State(state): State<Arc<AppState>>,
    Path(id): Path<String>,
) -> Result<Response, ApiError> {
    if !valid_key(&id, 32) {
        return Err(file_missing());
    }
    let (name, contents): (String, Vec<u8>) = state.db.read(|conn| {
        conn.query_row(
            "SELECT name, contents FROM shelf_files WHERE id = ?1 AND expires_at > ?2",
            params![id, now_ms()],
            |row| Ok((row.get(0)?, row.get(1)?)),
        )
        .optional()?
        .ok_or_else(file_missing)
    })?;
    Ok((
        [
            (header::CONTENT_TYPE, "application/octet-stream".to_owned()),
            (
                header::CONTENT_DISPOSITION,
                format!("attachment; filename=\"{name}\""),
            ),
        ],
        contents,
    )
        .into_response())
}

pub async fn delete_file(
    State(state): State<Arc<AppState>>,
    Path(id): Path<String>,
) -> Result<StatusCode, ApiError> {
    if !valid_key(&id, 32) {
        return Err(file_missing());
    }
    let _mutation = state.mutations.lock().unwrap();
    let deleted = state.db.transaction(|tx| {
        Ok(tx.execute(
            "DELETE FROM shelf_files WHERE id = ?1 AND expires_at > ?2",
            params![id, now_ms()],
        )?)
    })?;
    if deleted == 0 {
        return Err(file_missing());
    }
    let _ = state.events.send(Event::ShelfChanged);
    Ok(StatusCode::NO_CONTENT)
}

pub fn expire(state: &AppState, now: i64) -> Result<(), ApiError> {
    let _mutation = state.mutations.lock().unwrap();
    let deleted = state.db.transaction(|tx| {
        tx.execute(
            "DELETE FROM phone_drop_tokens WHERE expires_at <= ?1",
            [now],
        )?;
        Ok(tx.execute("DELETE FROM shelf_files WHERE expires_at <= ?1", [now])?)
    })?;
    if deleted != 0 {
        let _ = state.events.send(Event::ShelfChanged);
    }
    Ok(())
}
