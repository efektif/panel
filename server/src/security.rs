use axum::extract::{ConnectInfo, Request};
use axum::http::{header, HeaderValue, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde_json::json;
use std::collections::HashMap;
use std::net::{IpAddr, SocketAddr};
use std::sync::Mutex;
use std::time::{Duration, Instant};

pub const JSON_LIMIT: usize = 1024 * 1024;
const WINDOW: Duration = Duration::from_secs(60);
const MAX_PEERS: usize = 4096;

#[derive(Default)]
pub struct RateLimit(Mutex<HashMap<Option<IpAddr>, (Instant, u32)>>);

impl RateLimit {
    pub fn limited(&self, peer: Option<IpAddr>, limit: u32) -> bool {
        self.0
            .lock()
            .unwrap()
            .get(&peer)
            .is_some_and(|(start, count)| start.elapsed() < WINDOW && *count >= limit)
    }

    pub fn allow(&self, peer: Option<IpAddr>, limit: u32) -> bool {
        let now = Instant::now();
        let mut peers = self.0.lock().unwrap();
        if peers.len() >= MAX_PEERS {
            peers.retain(|_, (start, _)| now.duration_since(*start) < WINDOW);
            if peers.len() >= MAX_PEERS && !peers.contains_key(&peer) {
                return false;
            }
        }
        let (start, count) = peers.entry(peer).or_insert((now, 0));
        if now.duration_since(*start) >= WINDOW {
            (*start, *count) = (now, 0);
        }
        if *count >= limit {
            return false;
        }
        *count += 1;
        true
    }
}

pub fn peer(req: &Request) -> Option<IpAddr> {
    req.extensions()
        .get::<ConnectInfo<SocketAddr>>()
        .map(|ConnectInfo(addr)| addr.ip())
}

#[derive(Debug)]
pub struct ApiError(pub StatusCode, pub &'static str);

impl ApiError {
    pub fn internal(error: impl std::fmt::Display) -> Self {
        tracing::error!(%error, "panel operation failed");
        Self(StatusCode::INTERNAL_SERVER_ERROR, "internal_error")
    }
}

impl From<rusqlite::Error> for ApiError {
    fn from(error: rusqlite::Error) -> Self {
        Self::internal(error)
    }
}

impl From<serde_json::Error> for ApiError {
    fn from(error: serde_json::Error) -> Self {
        Self::internal(error)
    }
}

impl IntoResponse for ApiError {
    fn into_response(self) -> Response {
        let mut response = (self.0, Json(json!({"error": self.1}))).into_response();
        if self.0 == StatusCode::TOO_MANY_REQUESTS {
            response
                .headers_mut()
                .insert(header::RETRY_AFTER, HeaderValue::from_static("60"));
        }
        response
    }
}

pub async fn response_headers(req: Request, next: Next) -> Response {
    let mut response = match tokio::time::timeout(Duration::from_secs(35), next.run(req)).await {
        Ok(response) => response,
        Err(_) => ApiError(StatusCode::REQUEST_TIMEOUT, "request_timeout").into_response(),
    };
    if response.status().is_client_error()
        && response
            .headers()
            .get(header::CONTENT_TYPE)
            .is_some_and(|value| value.as_bytes().starts_with(b"text/plain"))
    {
        let status = response.status();
        let code = match status {
            StatusCode::PAYLOAD_TOO_LARGE => "body_too_large",
            StatusCode::UNPROCESSABLE_ENTITY => "invalid_body",
            StatusCode::UNSUPPORTED_MEDIA_TYPE => "unsupported_media_type",
            StatusCode::NOT_FOUND => "not_found",
            _ => "invalid_request",
        };
        response = ApiError(status, code).into_response();
    }
    let headers = response.headers_mut();
    headers.insert(
        "x-content-type-options",
        HeaderValue::from_static("nosniff"),
    );
    headers.insert("x-frame-options", HeaderValue::from_static("DENY"));
    headers.insert("referrer-policy", HeaderValue::from_static("no-referrer"));
    headers.insert(header::CACHE_CONTROL, HeaderValue::from_static("no-store"));
    headers.insert(
        "content-security-policy",
        HeaderValue::from_static(
            "default-src 'none'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
        ),
    );
    response
}
