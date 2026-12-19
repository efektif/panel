use crate::config::{hash_token, Config};
use crate::db::Db;
use crate::model::{PushRequest, Record};
use crate::{build_router, AppState};
use axum::body::Body;
use axum::http::{Request, StatusCode};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use std::sync::Arc;
use tower::ServiceExt;

fn test_state() -> Arc<AppState> {
    let config: Config = toml::from_str("bind = \"127.0.0.1:0\"\ndb_path = \":memory:\"\ntoken_hash = \"\"").unwrap();
    let (tx, _) = tokio::sync::broadcast::channel(16);
    Arc::new(AppState {
        db: Db::open(":memory:").unwrap(),
        token_hashes: vec![hash_token("secret")],
        config,
        events: tx,
        monitor: crate::monitor::MonitorState::new(),
    })
}

async fn call(state: Arc<AppState>, method: &str, uri: &str, token: Option<&str>, body: Option<Value>) -> (StatusCode, Value) {
    let mut b = Request::builder().method(method).uri(uri);
    if let Some(t) = token {
        b = b.header("authorization", format!("Bearer {t}"));
    }
    let req = if let Some(json) = body {
        b.header("content-type", "application/json").body(Body::from(json.to_string())).unwrap()
    } else {
        b.body(Body::empty()).unwrap()
    };
    let resp = build_router(state).oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    (status, serde_json::from_slice(&bytes).unwrap_or(Value::Null))
}

fn rec(id: &str, kind: &str, updated: i64, device: &str, data: Value) -> Record {
    Record { id: id.into(), kind: kind.into(), updated_at: updated, deleted: false, device_id: device.into(), data }
}

#[tokio::test]
async fn healthz_is_public_and_auth_required() {
    let st = test_state();
    let (s, v) = call(st.clone(), "GET", "/healthz", None, None).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["ok"], true);

    let (s, _) = call(st.clone(), "GET", "/api/sync/pull?since=0", None, None).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = call(st.clone(), "GET", "/api/sync/pull?since=0", Some("wrong"), None).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = call(st.clone(), "GET", "/api/sync/pull?since=0", Some("secret"), None).await;
    assert_eq!(s, StatusCode::OK);
}

#[tokio::test]
async fn rejects_unknown_kind_and_empty_device() {
    let st = test_state();
    let bad = PushRequest { device_id: "d1".into(), records: vec![rec("x", "bogus", 1, "d1", json!({}))] };
    let (s, _) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(serde_json::to_value(bad).unwrap())).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);

    let (s, _) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(json!({"deviceId":"", "records":[]}))).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn push_then_pull_roundtrip_and_cursor() {
    let st = test_state();
    let body = serde_json::to_value(PushRequest {
        device_id: "mac".into(),
        records: vec![rec("t1", "task", 100, "mac", json!({"title": "a"}))],
    }).unwrap();
    let (s, v) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(body)).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["seqs"][0]["seq"], 1);

    let (s, v) = call(st.clone(), "GET", "/api/sync/pull?since=0", Some("secret"), None).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["cursor"], 1);
    assert_eq!(v["records"].as_array().unwrap().len(), 1);
    assert_eq!(v["records"][0]["data"]["title"], "a");

    // pulling from the latest cursor yields nothing
    let (_, v) = call(st.clone(), "GET", "/api/sync/pull?since=1", Some("secret"), None).await;
    assert_eq!(v["records"].as_array().unwrap().len(), 0);
    assert_eq!(v["cursor"], 1);
}

#[tokio::test]
async fn last_write_wins_with_device_tiebreak_and_tombstones() {
    let st = test_state();
    let (_, _) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(json!({
        "deviceId": "mac", "records": [rec("t1", "task", 200, "mac", json!({"title": "new"}))]
    }))).await;
    // older write from another device is rejected
    let (_, v) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(json!({
        "deviceId": "linux", "records": [rec("t1", "task", 150, "linux", json!({"title": "old"}))]
    }))).await;
    assert_eq!(v["rejected"][0], "t1");
    // equal timestamp: higher deviceId wins
    let (_, v) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(json!({
        "deviceId": "zebra", "records": [rec("t1", "task", 200, "zebra", json!({"title": "tie"}))]
    }))).await;
    assert_eq!(v["seqs"][0]["seq"], 2);
    // tombstone wins when newer
    let mut dead = rec("t1", "task", 300, "mac", json!({}));
    dead.deleted = true;
    let (_, _) = call(st.clone(), "POST", "/api/sync/push", Some("secret"), Some(json!({
        "deviceId": "mac", "records": [dead]
    }))).await;
    let (_, v) = call(st.clone(), "GET", "/api/sync/pull?since=0", Some("secret"), None).await;
    let last = v["records"].as_array().unwrap().last().unwrap().clone();
    assert_eq!(last["deleted"], true);
    assert_eq!(v["cursor"], 3);
}
