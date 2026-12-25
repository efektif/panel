use axum::extract::{Request, State};
use axum::http::{header, StatusCode};
use axum::middleware::Next;
use axum::response::{IntoResponse, Response};
use sha2::{Digest, Sha256};
use std::sync::Arc;
use subtle::{Choice, ConstantTimeEq};

use crate::security::{self, ApiError};
use crate::AppState;

fn token_ok(token: Option<&str>, hashes: &[[u8; 32]]) -> Choice {
    let Some(token) = token.filter(|token| !token.is_empty() && token.len() <= 4096) else {
        return Choice::from(0);
    };
    let provided: [u8; 32] = Sha256::digest(token).into();
    hashes.iter().fold(Choice::from(0), |found, expected| {
        found | expected.ct_eq(&provided)
    })
}

pub fn decode_hashes(hashes: &[String]) -> Vec<[u8; 32]> {
    hashes
        .iter()
        .filter_map(|hash| {
            let mut bytes = [0; 32];
            match hex::decode_to_slice(hash, &mut bytes) {
                Ok(()) => Some(bytes),
                Err(_) => {
                    tracing::warn!("ignoring a malformed token_hash entry");
                    None
                }
            }
        })
        .collect()
}

pub async fn require_token(
    State(state): State<Arc<AppState>>,
    req: Request,
    next: Next,
) -> Response {
    const LIMIT: u32 = 30;
    let peer = security::peer(&req);
    if state.auth_limit.limited(peer, LIMIT) {
        return ApiError(StatusCode::TOO_MANY_REQUESTS, "rate_limited").into_response();
    }
    let bearer = req
        .headers()
        .get(header::AUTHORIZATION)
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "));
    // Keep existing query-token clients working on the original routes.
    let path = req.uri().path();
    let legacy = matches!(
        path,
        "/ws"
            | "/api/state"
            | "/api/sync/pull"
            | "/api/sync/push"
            | "/api/usage/summary"
            | "/api/notices"
            | "/appcast.xml"
    ) || path.starts_with("/releases/");
    let query_token = req.uri().query().filter(|_| legacy).and_then(|query| {
        query
            .split('&')
            .filter_map(|pair| pair.split_once('='))
            .find_map(|(name, value)| (name == "token").then_some(value))
    });
    if bool::from(
        token_ok(bearer, &state.token_hashes) | token_ok(query_token, &state.token_hashes),
    ) {
        return next.run(req).await;
    }
    if !state.auth_limit.allow(peer, LIMIT) {
        return ApiError(StatusCode::TOO_MANY_REQUESTS, "rate_limited").into_response();
    }
    let mut response = ApiError(StatusCode::UNAUTHORIZED, "unauthorized").into_response();
    response
        .headers_mut()
        .insert(header::WWW_AUTHENTICATE, "Bearer".parse().unwrap());
    response
}
