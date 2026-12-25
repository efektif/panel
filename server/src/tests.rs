use crate::config::{hash_token, Config};
use crate::model::{PushRequest, Record};
use crate::{build_router, AppState};
use axum::body::Body;
use axum::http::{Request, StatusCode};
use http_body_util::BodyExt;
use serde_json::{json, Value};
use std::sync::Arc;
use tower::ServiceExt;

fn test_state() -> Arc<AppState> {
    let mut config: Config =
        toml::from_str("bind = \"127.0.0.1:0\"\ndb_path = \":memory:\"").unwrap();
    config.token_hashes = vec![hash_token("secret")];
    config.phone_drop_origin = Some("http://panel.test:8787".into());
    Arc::new(AppState::new(config).unwrap())
}

async fn call(
    state: Arc<AppState>,
    method: &str,
    uri: &str,
    token: Option<&str>,
    body: Option<Value>,
) -> (StatusCode, Value) {
    let mut b = Request::builder().method(method).uri(uri);
    if let Some(t) = token {
        b = b.header("authorization", format!("Bearer {t}"));
    }
    let req = if let Some(json) = body {
        b.header("content-type", "application/json")
            .body(Body::from(json.to_string()))
            .unwrap()
    } else {
        b.body(Body::empty()).unwrap()
    };
    let resp = build_router(state).oneshot(req).await.unwrap();
    let status = resp.status();
    let bytes = resp.into_body().collect().await.unwrap().to_bytes();
    (
        status,
        serde_json::from_slice(&bytes).unwrap_or(Value::Null),
    )
}

fn rec(id: &str, kind: &str, updated: i64, device: &str, data: Value) -> Record {
    Record {
        id: id.into(),
        kind: kind.into(),
        updated_at: updated,
        deleted: false,
        device_id: device.into(),
        data,
    }
}

#[tokio::test]
async fn healthz_is_public_and_auth_required() {
    let st = test_state();
    let (s, v) = call(st.clone(), "GET", "/healthz", None, None).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["ok"], true);

    let (s, _) = call(st.clone(), "GET", "/api/sync/pull?since=0", None, None).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = call(
        st.clone(),
        "GET",
        "/api/sync/pull?since=0",
        Some("wrong"),
        None,
    )
    .await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = call(
        st.clone(),
        "GET",
        "/api/sync/pull?since=0",
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(s, StatusCode::OK);
}

#[tokio::test]
async fn rejects_unknown_kind_and_empty_device() {
    let st = test_state();
    let bad = PushRequest {
        device_id: "d1".into(),
        records: vec![rec("x", "bogus", 1, "d1", json!({}))],
    };
    let (s, _) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(serde_json::to_value(bad).unwrap()),
    )
    .await;
    assert_eq!(s, StatusCode::BAD_REQUEST);

    let (s, _) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(json!({"deviceId":"", "records":[]})),
    )
    .await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn push_then_pull_roundtrip_and_cursor() {
    let st = test_state();
    let body = serde_json::to_value(PushRequest {
        device_id: "mac".into(),
        records: vec![rec("t1", "task", 100, "mac", json!({"title": "a"}))],
    })
    .unwrap();
    let (s, v) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(body),
    )
    .await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["seqs"][0]["seq"], 1);

    let (s, v) = call(
        st.clone(),
        "GET",
        "/api/sync/pull?since=0",
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["cursor"], 1);
    assert_eq!(v["records"].as_array().unwrap().len(), 1);
    assert_eq!(v["records"][0]["data"]["title"], "a");

    // pulling from the latest cursor yields nothing
    let (_, v) = call(
        st.clone(),
        "GET",
        "/api/sync/pull?since=1",
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(v["records"].as_array().unwrap().len(), 0);
    assert_eq!(v["cursor"], 1);
}

#[tokio::test]
async fn last_write_wins_with_device_tiebreak_and_tombstones() {
    let st = test_state();
    let (_, _) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(json!({
            "deviceId": "mac", "records": [rec("t1", "task", 200, "mac", json!({"title": "new"}))]
        })),
    )
    .await;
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
    let (_, _) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(json!({
            "deviceId": "mac", "records": [dead]
        })),
    )
    .await;
    let (_, v) = call(
        st.clone(),
        "GET",
        "/api/sync/pull?since=0",
        Some("secret"),
        None,
    )
    .await;
    let last = v["records"].as_array().unwrap().last().unwrap().clone();
    assert_eq!(last["deleted"], true);
    assert_eq!(v["cursor"], 3);
}

#[test]
fn alerts_fire_once_per_debounce_window() {
    use crate::alerts::AlertEngine;
    use crate::config::AlertConfig;
    use crate::monitor::{Sample, TopProcess};
    use std::collections::HashMap;

    let cfg = AlertConfig::default();
    let mut engine = AlertEngine::new();
    let mut s = Sample {
        ts: 1_000_000,
        hostname: "srv".into(),
        uptime_seconds: 10,
        load1: 0.1,
        cpu_percent: 5.0,
        mem_percent: 10.0,
        disk_percent: 20.0,
        net_rx_bytes_per_sec: 0.0,
        net_tx_bytes_per_sec: 0.0,
        tcp_established: 1,
        tcp_syn_recv: 0,
        sockets: 1,
        conn_by_ip: HashMap::from([("203.0.113.9".to_string(), 12)]),
        ssh_failures_last_minute: 0,
        http_requests_per_sec: None,
        http_status_mix: HashMap::new(),
        tailscale_peers: vec![],
        top_processes: vec![TopProcess {
            name: "x".into(),
            cpu: 1.0,
            mem: 1.0,
        }],
        recent_notices: vec![],
        new_conn_per_sec: 0.0,
    };
    // calm sample: nothing fires
    assert!(engine.evaluate(&s, &cfg, &[], s.ts).is_empty());

    // connection burst fires once, then debounced
    s.ts += 2_000;
    s.new_conn_per_sec = 500.0;
    let fired = engine.evaluate(&s, &cfg, &[], s.ts);
    assert_eq!(fired.len(), 1);
    assert_eq!(fired[0].rule.as_deref(), Some("conn-burst"));
    assert!(fired[0].body.contains("203.0.113.9"));
    s.ts += 2_000;
    assert!(engine.evaluate(&s, &cfg, &[], s.ts).is_empty());

    // sustained CPU: needs 60s of window before firing
    let mut s2 = s.clone();
    s2.new_conn_per_sec = 0.0;
    s2.cpu_percent = 97.0;
    let mut fired_cpu = false;
    for _ in 0..35 {
        s2.ts += 2_000;
        if engine
            .evaluate(&s2, &cfg, &[], s2.ts)
            .iter()
            .any(|n| n.rule.as_deref() == Some("high-cpu"))
        {
            fired_cpu = true;
            break;
        }
    }
    assert!(fired_cpu, "sustained cpu alert should fire");
}

#[test]
fn usage_summary_aggregates_across_devices() {
    use crate::model::Record;
    use serde_json::json;
    fn usage(device: &str, date: &str, active: i64, game: i64) -> Record {
        Record {
            id: format!("u-{device}-{date}"),
            kind: "usage_day".into(),
            updated_at: 10,
            deleted: false,
            device_id: device.into(),
            data: json!({
                "date": date,
                "activeSeconds": active,
                "apps": {"kitty": 600},
                "games": {"cs2": game},
                "gameSessions": [{"app": "cs2", "startedAt": 1, "seconds": game}]
            }),
        }
    }
    let ai = Record {
        id: "ai-1".into(),
        kind: "ai_usage".into(),
        updated_at: 5,
        deleted: false,
        device_id: "mac".into(),
        data: json!({"provider": "codex", "tokensUsed": 10, "percentUsed": 50.0}),
    };
    let summary = crate::usage::compute_from(
        &[
            usage("mac", "2026-12-18", 3600, 1800),
            usage("linux", "2026-12-18", 1800, 0),
            usage("mac", "2026-12-19", 1800, 0),
        ],
        &[ai],
        7,
    );
    assert_eq!(summary["activeHours"]["2026-12-18"], 1.5);
    assert_eq!(summary["activeHours"]["2026-12-19"], 0.5);
    assert_eq!(summary["games"]["cs2"], 1800);
    assert_eq!(summary["gameSessionCount"], 3);
    assert_eq!(summary["ai"][0]["provider"], "codex");
    assert_eq!(summary["perDevice"]["linux"]["activeHours"], 0.5);
    // days filter keeps only the most recent date
    let one = crate::usage::compute_from(
        &[
            usage("mac", "2026-12-18", 3600, 0),
            usage("mac", "2026-12-19", 1800, 0),
        ],
        &[],
        1,
    );
    assert!(one["activeHours"].get("2026-12-18").is_none());
    assert_eq!(one["activeHours"]["2026-12-19"], 0.5);
}

#[tokio::test]
async fn notice_push_list_and_query_token_auth() {
    let st = test_state();
    // query token accepted (Sparkle / curl style)
    let (s, v) = call(st.clone(), "GET", "/api/state?token=secret", None, None).await;
    assert_eq!(s, StatusCode::OK);
    assert!(v["ts"].is_number());
    // bad query token rejected
    let (s, _) = call(st.clone(), "GET", "/api/state?token=nope", None, None).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);

    let (s, v) = call(
        st.clone(),
        "POST",
        "/api/notices",
        Some("secret"),
        Some(json!({
            "level": "warn", "title": "fail2ban", "body": "banned 203.0.113.9"
        })),
    )
    .await;
    assert_eq!(s, StatusCode::CREATED);
    assert!(v["id"].as_str().unwrap().starts_with("n-"));
    let (s, v) = call(st.clone(), "GET", "/api/notices", Some("secret"), None).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["notices"][0]["title"], "fail2ban");
    // invalid level
    let (s, _) = call(
        st.clone(),
        "POST",
        "/api/notices",
        Some("secret"),
        Some(json!({"level":"nope","title":"x","body":"y"})),
    )
    .await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn ai_usage_and_active_hours_pushes_raise_notices() {
    let st = test_state();
    let body = json!({"deviceId": "mac", "records": [
        {"id":"ai-1","kind":"ai_usage","updatedAt":10,"deleted":false,"deviceId":"mac",
         "data":{"provider":"claude-code","percentUsed":92.0}},
        {"id":"u-1","kind":"usage_day","updatedAt":11,"deleted":false,"deviceId":"mac",
         "data":{"date":"2026-12-19","activeSeconds":40000}}
    ]});
    let (s, _) = call(
        st.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        Some(body),
    )
    .await;
    assert_eq!(s, StatusCode::OK);
    let (_, v) = call(st.clone(), "GET", "/api/notices", Some("secret"), None).await;
    let rules: Vec<String> = v["notices"]
        .as_array()
        .unwrap()
        .iter()
        .filter_map(|n| n["rule"].as_str().map(String::from))
        .collect();
    assert!(rules.contains(&"ai-plan-near-limit".to_string()));
    assert!(rules.contains(&"active-hours-target".to_string()));
}

mod workspace;

mod operators;
