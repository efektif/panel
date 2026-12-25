use super::*;

#[tokio::test]
async fn snoozes_apply_to_generated_notices_and_expire_at_the_deadline() {
    let state = test_state();
    let token = Some("secret");
    let post = |rule, duration| {
        call(
            state.clone(),
            "POST",
            "/v1/alerts/snooze",
            token,
            Some(json!({"rule": rule, "durationSeconds": duration})),
        )
    };
    assert_eq!(post("all", 299).await.0, StatusCode::BAD_REQUEST);
    assert_eq!(post("all", 86_401).await.0, StatusCode::BAD_REQUEST);
    assert_eq!(post("missing", 300).await.0, StatusCode::BAD_REQUEST);

    let mut events = state.events.subscribe();
    let before = crate::monitor::now_ms();
    let (status, snooze) = post("ai-plan-near-limit", 300).await;
    assert_eq!(status, StatusCode::OK);
    let until = snooze["until"].as_i64().unwrap();
    assert!((before + 300_000..=crate::monitor::now_ms() + 300_000).contains(&until));
    let event = events.try_recv().unwrap().to_json();
    assert_eq!(event["state"]["snoozes"], json!([snooze]));
    for route in ["/v1/state", "/api/state", "/v1/alerts/snoozes"] {
        let (status, body) = call(state.clone(), "GET", route, token, None).await;
        assert_eq!(status, StatusCode::OK);
        assert_eq!(body["snoozes"], json!([snooze]));
    }

    let push = |n, kind, data| {
        call(
            state.clone(),
            "POST",
            "/api/sync/push",
            token,
            Some(json!({
                "deviceId": "mac",
                "records": [rec(&format!("record-{n}"), kind, n, "mac", data)],
            })),
        )
    };
    let ai = || json!({"provider": "example", "percentUsed": 100});
    let usage = || json!({"date": "2026-12-26", "activeSeconds": 43_200});
    assert_eq!(push(1, "ai_usage", ai()).await.0, StatusCode::OK);
    assert_eq!(push(2, "usage_day", usage()).await.0, StatusCode::OK);
    let notices = state.db.recent_notices(10).unwrap();
    assert_eq!(notices.len(), 1);
    assert_eq!(notices[0].rule.as_deref(), Some("active-hours-target"));

    let active = crate::alerts::active(&state, until - 1).unwrap();
    assert!(crate::alerts::is_snoozed(
        &active,
        "ai-plan-near-limit",
        until - 1
    ));
    assert!(!crate::alerts::is_snoozed(
        &active,
        "ai-plan-near-limit",
        until
    ));
    assert!(crate::alerts::active(&state, until).unwrap().is_empty());

    assert_eq!(post("all", 86_400).await.0, StatusCode::OK);
    assert_eq!(push(3, "usage_day", usage()).await.0, StatusCode::OK);
    assert_eq!(state.db.recent_notices(10).unwrap().len(), 1);
    assert_eq!(
        call(
            state.clone(),
            "DELETE",
            "/v1/alerts/snooze/all",
            token,
            None
        )
        .await
        .0,
        StatusCode::NO_CONTENT,
    );
    let (_, state_after_cancel) = call(state.clone(), "GET", "/v1/state", token, None).await;
    assert_eq!(state_after_cancel["snoozes"], json!([snooze]));
    state
        .db
        .transaction(|tx| {
            tx.execute(
                "UPDATE snoozes SET until_ms = ?1",
                [crate::monitor::now_ms()],
            )?;
            Ok(())
        })
        .unwrap();
    let (_, state_after_expiry) = call(state.clone(), "GET", "/v1/state", token, None).await;
    assert_eq!(state_after_expiry["snoozes"], json!([]));
    assert_eq!(push(4, "ai_usage", ai()).await.0, StatusCode::OK);
    assert_eq!(state.db.recent_notices(10).unwrap().len(), 2);
}

#[tokio::test]
async fn quick_capture_concurrent_retries_preserve_sync_edits_and_tombstones() {
    let state = test_state();
    let token = Some("secret");
    let mut events = state.events.subscribe();
    let capture = |kind| {
        call(
            state.clone(),
            "POST",
            "/v1/capture",
            token,
            Some(
                json!({"id": "capture-1", "kind": kind, "title": "Check uptime", "body": "Open the panel", "pinned": true}),
            ),
        )
    };
    let (a, b) = tokio::join!(capture("task"), capture("task"));
    assert_eq!(a.0, StatusCode::OK);
    assert_eq!(a, b);
    assert_eq!(
        a.1["record"]["data"],
        json!({
            "title": "Check uptime", "body": "Open the panel", "pinned": true, "done": false
        })
    );
    let event = events.try_recv().unwrap().to_json();
    assert_eq!(event["record"], a.1["record"]);
    assert_eq!(event["seq"], a.1["seq"]);
    assert!(events.try_recv().is_err());
    assert_eq!(capture("note").await.0, StatusCode::CONFLICT);

    let mut record: Record = serde_json::from_value(a.1["record"].clone()).unwrap();
    for deleted in [false, true] {
        record.updated_at += 1;
        record.device_id = "linux".into();
        record.deleted = deleted;
        record.data = if deleted {
            json!({})
        } else {
            json!({"title": "Edited"})
        };
        let (status, response) = call(
            state.clone(),
            "POST",
            "/api/sync/push",
            token,
            Some(json!({"deviceId": "linux", "records": [record]})),
        )
        .await;
        assert_eq!(status, StatusCode::OK);
        let cursor = response["seqs"][0]["seq"].clone();
        let (_, retried) = capture("task").await;
        assert_eq!(retried["record"], json!(record));
        assert_eq!(retried["seq"], cursor);
        let (_, pulled) = call(state.clone(), "GET", "/api/sync/pull", token, None).await;
        assert_eq!(pulled["records"], json!([record]));
        assert_eq!(pulled["cursor"], cursor);
    }
}
