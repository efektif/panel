use axum::response::IntoResponse;
use axum::Json;
use serde_json::json;

pub async fn ws_handler() -> impl IntoResponse {
    Json(json!({"error": "not implemented"}))
}

pub mod releases {
    use axum::extract::Path;
    use axum::http::StatusCode;
    use axum::response::IntoResponse;
    use axum::Json;
    use serde_json::json;

    pub async fn manifest() -> impl IntoResponse {
        Json(json!({"version": null, "artifacts": []}))
    }
    pub async fn appcast() -> impl IntoResponse {
        (StatusCode::NOT_FOUND, "no appcast yet")
    }
    pub async fn file(Path(_p): Path<String>) -> impl IntoResponse {
        StatusCode::NOT_FOUND
    }
}
