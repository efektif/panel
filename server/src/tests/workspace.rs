use super::*;

#[tokio::test]
async fn stale_focus_actions_cannot_double_complete_and_breaks_do_not_count() {
    let state = test_state();
    let (status, idle) = call(state.clone(), "GET", "/api/focus", Some("secret"), None).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(idle["revision"], 0);
    let (_, playing) = call(
        state.clone(),
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision": 0, "action": "start", "mode": "focus", "durationSeconds": 60
        })),
    )
    .await;
    assert_eq!(playing["durationSeconds"], 60);
    assert!(playing["endsAt"].is_i64());
    let (_, paused) = call(
        state.clone(),
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision": 1, "action": "pause"
        })),
    )
    .await;
    assert!(paused["endsAt"].is_null());
    assert!(paused["remainingMs"].as_u64().unwrap() > 0);
    let (_, resumed) = call(
        state.clone(),
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision": 2, "action": "start"
        })),
    )
    .await;
    assert!(resumed["endsAt"].is_i64());
    let completion = json!({"expectedRevision": 3, "action": "complete"});
    let (a, b) = tokio::join!(
        call(
            state.clone(),
            "POST",
            "/api/focus",
            Some("secret"),
            Some(completion.clone())
        ),
        call(
            state.clone(),
            "POST",
            "/api/focus",
            Some("secret"),
            Some(completion)
        ),
    );
    assert!(matches!(
        (a.0, b.0),
        (StatusCode::OK, StatusCode::CONFLICT) | (StatusCode::CONFLICT, StatusCode::OK)
    ));
    assert_eq!(a.1["sessionsToday"], 1);
    assert_eq!(b.1["sessionCount"], 1);
    let (_, break_state) = call(
        state.clone(),
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision": 4, "action": "start", "mode": "short_break",
        })),
    )
    .await;
    assert_eq!(break_state["durationSeconds"], 300);
    let (_, finished) = call(
        state,
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision": 5, "action": "complete"
        })),
    )
    .await;
    assert_eq!(finished["sessionCount"], 1);
    assert_eq!(finished["mode"], "idle");
}

#[tokio::test]
async fn clipboard_privacy_expiry_and_clear_propagate_as_tombstones() {
    let state = test_state();
    let now = crate::monitor::now_ms();
    let payload = |records: Vec<Record>| Some(json!({"deviceId": "mac", "records": records}));
    let (status, pushed) = call(
        state.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        payload(vec![
            rec(
                "pinned",
                "clip",
                now,
                "mac",
                json!({"text":"permanent", "pinned": true}),
            ),
            rec("removed", "clip", now, "mac", json!({"text":"before"})),
            rec(
                "ephemeral",
                "clip",
                now,
                "mac",
                json!({"text":"temp", "expiresAt": now + 100_000}),
            ),
            rec(
                "clear-me",
                "clip",
                now,
                "mac",
                json!({"text":"other", "extra": "private metadata"}),
            ),
        ]),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let cursor = pushed["seqs"][3]["seq"].as_i64().unwrap();
    let (status, _) = call(
        state.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        payload(vec![rec(
            "removed",
            "clip",
            now - 1,
            "mac",
            json!({"text":"do not save", "sensitive":true}),
        )]),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    let (_, list) = call(state.clone(), "GET", "/api/clipboard", Some("secret"), None).await;
    assert_eq!(list["records"][0]["id"], "pinned");
    assert_eq!(list["records"].as_array().unwrap().len(), 3);
    assert!(!list.to_string().contains("private metadata"));
    let (_, cleared) = call(
        state.clone(),
        "DELETE",
        "/api/clipboard",
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(cleared["cleared"], 2);
    let (_, since) = call(
        state.clone(),
        "GET",
        &format!("/api/sync/pull?since={cursor}"),
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(since["records"].as_array().unwrap().len(), 3);
    for tombstone in since["records"].as_array().unwrap() {
        assert_eq!(tombstone["deleted"], true);
        assert_eq!(tombstone["data"], json!({}));
    }
    let (_, replay) = call(
        state.clone(),
        "POST",
        "/api/sync/push",
        Some("secret"),
        payload(vec![
            rec(
                "removed",
                "clip",
                now + 100,
                "mac",
                json!({"text":"do not restore"}),
            ),
            rec(
                "expired",
                "clip",
                now + 100,
                "mac",
                json!({"text":"expired secret", "expiresAt":now-1}),
            ),
        ]),
    )
    .await;
    assert_eq!(replay["rejected"], json!(["removed"]));
    let (_, all) = call(
        state.clone(),
        "GET",
        "/api/sync/pull?since=0",
        Some("secret"),
        None,
    )
    .await;
    assert!(!all.to_string().contains("expired secret"));
    let (_, pinned) = call(
        state,
        "DELETE",
        "/api/clipboard?includePinned=true",
        Some("secret"),
        None,
    )
    .await;
    assert_eq!(pinned["cleared"], 1);
}

#[test]
fn clipboard_limit_preserves_pinned_entries_and_expiry_wins_over_pin() {
    let state = test_state();
    let (_, _) = state
        .db
        .push(
            vec![
                rec(
                    "old-pinned",
                    "clip",
                    1,
                    "mac",
                    json!({"text":"test", "pinned":true, "expiresAt":100}),
                ),
                rec("old", "clip", 2, "mac", json!({"text":"test"})),
                rec("new", "clip", 3, "mac", json!({"text":"test"})),
            ],
            50,
            2,
        )
        .unwrap();
    let before = state.db.records_of_kind("clip").unwrap();
    assert_eq!(
        before.into_iter().map(|r| r.id).collect::<Vec<_>>(),
        ["new", "old-pinned"]
    );
    let changes = state.db.prune_clips(100, 2, None).unwrap();
    assert_eq!(changes[0].record.id, "old-pinned");
    assert!(changes[0].record.deleted);
}

async fn upload(
    state: Arc<AppState>,
    path: &str,
    bearer: bool,
    mime: &str,
    data: &[u8],
) -> (StatusCode, Value) {
    let mut body = format!(
        "--boundary\r\nContent-Disposition: form-data; name=\"file\"; filename=\"../../phone.txt\"\r\nContent-Type: {mime}\r\n\r\n"
    ).into_bytes();
    body.extend_from_slice(data);
    body.extend_from_slice(b"\r\n--boundary--\r\n");
    let mut request = Request::builder()
        .method("POST")
        .uri(path)
        .header("content-type", "multipart/form-data; boundary=boundary");
    if bearer {
        request = request.header("authorization", "Bearer secret");
    }
    let response = build_router(state)
        .oneshot(request.body(Body::from(body)).unwrap())
        .await
        .unwrap();
    let status = response.status();
    let bytes = response.into_body().collect().await.unwrap().to_bytes();
    (
        status,
        serde_json::from_slice(&bytes).unwrap_or(Value::Null),
    )
}

async fn drop_path(state: Arc<AppState>, uses: u32) -> String {
    let (status, token) = call(
        state,
        "POST",
        "/api/phone-drop/tokens",
        Some("secret"),
        Some(json!({"ttlSeconds":60, "maxUses":uses})),
    )
    .await;
    assert_eq!(status, StatusCode::CREATED);
    assert_eq!(token["maxUses"], uses);
    token["uploadUrl"]
        .as_str()
        .unwrap()
        .strip_prefix("http://panel.test:8787")
        .unwrap()
        .to_owned()
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn phone_drop_is_one_use_across_concurrent_uploads_and_authenticates_downloads() {
    let state = test_state();
    let path = drop_path(state.clone(), 1).await;
    let page = build_router(state.clone())
        .oneshot(Request::get(&path).body(Body::empty()).unwrap())
        .await
        .unwrap();
    assert_eq!(page.status(), StatusCode::OK);
    assert_eq!(page.headers()["referrer-policy"], "no-referrer");
    assert_eq!(
        upload(state.clone(), &path, false, "image/jpeg", b"not a JPEG")
            .await
            .0,
        StatusCode::UNSUPPORTED_MEDIA_TYPE
    );
    let handles = [(), ()].map(|()| {
        let state = state.clone();
        let path = path.clone();
        tokio::spawn(async move { upload(state, &path, false, "text/plain", b"phone file").await })
    });
    let [a, b] = handles;
    let (a, b) = (a.await.unwrap(), b.await.unwrap());
    let (created, rejected) = if a.0 == StatusCode::CREATED {
        (a, b)
    } else {
        (b, a)
    };
    assert_eq!(created.0, StatusCode::CREATED);
    assert_eq!(rejected.0, StatusCode::NOT_FOUND);
    assert_eq!(created.1["name"], "phone.txt");
    let id = created.1["id"].as_str().unwrap();
    let file_path = format!("/api/shelf/{id}");
    assert_eq!(
        call(state.clone(), "GET", &file_path, None, None).await.0,
        StatusCode::UNAUTHORIZED
    );
    let download = build_router(state.clone())
        .oneshot(
            Request::get(&file_path)
                .header("authorization", "Bearer secret")
                .body(Body::empty())
                .unwrap(),
        )
        .await
        .unwrap();
    assert_eq!(download.status(), StatusCode::OK);
    assert_eq!(
        download.headers()["content-disposition"],
        "attachment; filename=\"phone.txt\""
    );
    assert_eq!(
        download.into_body().collect().await.unwrap().to_bytes(),
        "phone file"
    );
    assert_eq!(
        call(state.clone(), "DELETE", &file_path, Some("secret"), None)
            .await
            .0,
        StatusCode::NO_CONTENT
    );
    assert_eq!(
        call(state, "GET", &file_path, Some("secret"), None).await.0,
        StatusCode::NOT_FOUND
    );
}

#[tokio::test]
async fn uploads_enforce_size_and_expiry_and_multidrop_consumes_only_successes() {
    let state = test_state();
    let path = drop_path(state.clone(), 2).await;
    let large = vec![b'a'; crate::shelf::MAX_FILE + 1];
    assert_eq!(
        upload(state.clone(), &path, false, "text/plain", &large)
            .await
            .0,
        StatusCode::PAYLOAD_TOO_LARGE
    );
    let first = upload(state.clone(), &path, false, "text/plain", b"first").await;
    assert_eq!(first.0, StatusCode::CREATED);
    let over_json_limit = vec![b'b'; crate::security::JSON_LIMIT + 1];
    assert_eq!(
        upload(
            state.clone(),
            "/api/shelf",
            true,
            "text/plain",
            &over_json_limit
        )
        .await
        .0,
        StatusCode::CREATED
    );
    assert_eq!(
        upload(state.clone(), &path, false, "text/plain", b"second")
            .await
            .0,
        StatusCode::CREATED
    );
    assert_eq!(
        upload(state.clone(), &path, false, "text/plain", b"third")
            .await
            .0,
        StatusCode::NOT_FOUND
    );
    let expired_token = drop_path(state.clone(), 1).await;
    state
        .db
        .transaction(|tx| {
            tx.execute("UPDATE phone_drop_tokens SET expires_at = 0", [])?;
            tx.execute("UPDATE shelf_files SET expires_at = 0", [])?;
            Ok(())
        })
        .unwrap();
    assert_eq!(
        upload(state.clone(), &expired_token, false, "text/plain", b"late")
            .await
            .0,
        StatusCode::NOT_FOUND
    );
    let (_, files) = call(state.clone(), "GET", "/api/shelf", Some("secret"), None).await;
    assert_eq!(files["files"], json!([]));
    crate::shelf::expire(&state, crate::monitor::now_ms()).unwrap();
    let row_count: i64 = state
        .db
        .read(|conn| Ok(conn.query_row("SELECT count(*) FROM shelf_files", [], |r| r.get(0))?))
        .unwrap();
    assert_eq!(row_count, 0);
}

#[tokio::test]
async fn oversized_json_and_excessive_auth_failures_get_safe_responses() {
    let state = test_state();
    let large = json!({"anything": "z".repeat(crate::security::JSON_LIMIT)});
    assert_eq!(
        call(
            state.clone(),
            "POST",
            "/api/focus",
            Some("secret"),
            Some(large)
        )
        .await
        .0,
        StatusCode::PAYLOAD_TOO_LARGE
    );
    for _ in 0..30 {
        let (status, response) =
            call(state.clone(), "GET", "/api/focus?token=secret", None, None).await;
        assert_eq!(status, StatusCode::UNAUTHORIZED);
        assert_eq!(response["error"], "unauthorized");
    }
    let (status, response) = call(state, "GET", "/api/focus", Some("secret"), None).await;
    assert_eq!(status, StatusCode::TOO_MANY_REQUESTS);
    assert_eq!(response["error"], "rate_limited");
}

#[tokio::test]
async fn websocket_primes_workspace_and_streams_authoritative_updates() {
    use futures_util::StreamExt;
    use tokio_tungstenite::tungstenite::client::IntoClientRequest;
    let state = test_state();
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("ws://{}/ws", listener.local_addr().unwrap());
    let router = build_router(state.clone());
    let server = tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    let mut request = url.into_client_request().unwrap();
    request
        .headers_mut()
        .insert("authorization", "Bearer secret".parse().unwrap());
    let (mut socket, _) = tokio_tungstenite::connect_async(request).await.unwrap();
    let mut seen = Vec::new();
    for _ in 0..6 {
        let text = tokio::time::timeout(std::time::Duration::from_secs(2), socket.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap()
            .into_text()
            .unwrap();
        seen.push(serde_json::from_str::<Value>(&text).unwrap());
    }
    assert_eq!(seen[0]["type"], "hello");
    assert_eq!(seen[2]["type"], "focus.state");
    assert_eq!(seen[3], json!({"type":"prayer.state", "state":null}));
    assert_eq!(seen[4], json!({"type":"media.state", "state":null}));
    assert_eq!(seen[5], json!({"type":"shelf.changed"}));
    let status = call(
        state.clone(),
        "POST",
        "/api/focus",
        Some("secret"),
        Some(json!({
            "expectedRevision":0, "action":"set_goal", "dailyGoal":7
        })),
    )
    .await
    .0;
    assert_eq!(status, StatusCode::OK);
    let update = tokio::time::timeout(std::time::Duration::from_secs(2), socket.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap()
        .into_text()
        .unwrap();
    let update: Value = serde_json::from_str(&update).unwrap();
    assert_eq!(update["type"], "focus.state");
    assert_eq!(update["state"]["dailyGoal"], 7);

    let (_, snooze) = call(
        state.clone(),
        "POST",
        "/v1/alerts/snooze",
        Some("secret"),
        Some(json!({"rule": "all", "durationSeconds": 1800})),
    )
    .await;
    let update = tokio::time::timeout(std::time::Duration::from_secs(2), socket.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap()
        .into_text()
        .unwrap();
    let update: Value = serde_json::from_str(&update).unwrap();
    assert_eq!(update["type"], "server.state");
    assert_eq!(update["state"]["snoozes"], json!([snooze]));
    assert_eq!(update["state"]["services"], json!([]));

    let (_, captured) = call(
        state.clone(),
        "POST",
        "/v1/capture",
        Some("secret"),
        Some(json!({"id":"quick-note", "kind":"note", "title":"Check backup", "body":"Tomorrow"})),
    )
    .await;
    let update = tokio::time::timeout(std::time::Duration::from_secs(2), socket.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap()
        .into_text()
        .unwrap();
    let update: Value = serde_json::from_str(&update).unwrap();
    assert_eq!(update["type"], "record.changed");
    assert_eq!(update["seq"], captured["seq"]);
    assert_eq!(update["record"], captured["record"]);
    state.shutdown.send_replace(true);
    let closed = tokio::time::timeout(std::time::Duration::from_secs(2), socket.next())
        .await
        .unwrap()
        .unwrap()
        .unwrap();
    assert!(closed.is_close());
    server.abort();
}

#[tokio::test]
async fn media_and_prayer_roundtrip_and_license_preserves_sync() {
    let state = test_state();
    let media = json!({"deviceId":"mac", "playback":"playing", "title":"Example track", "positionMs":120,
        "durationMs":200000, "lyrics":{"lrclibId":123, "hasSyncedLyrics":true, "syncedLyrics":"private cache"}});
    let (status, value) = call(
        state.clone(),
        "PUT",
        "/api/media",
        Some("secret"),
        Some(media),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(value["lyrics"]["lrclibId"], 123);
    assert!(value["lyrics"].get("syncedLyrics").is_none());
    let (_, unchanged) = call(
        state.clone(),
        "PUT",
        "/api/media",
        Some("secret"),
        Some(json!({"deviceId":"linux", "playback":"stopped"})),
    )
    .await;
    assert_eq!(unchanged["deviceId"], "mac");
    let (_, cleared) = call(
        state.clone(),
        "PUT",
        "/api/media",
        Some("secret"),
        Some(json!({"deviceId":"mac", "playback":"stopped"})),
    )
    .await;
    assert!(cleared.is_null());

    let location = json!({"latitude":-6.1667, "longitude":106.85, "timezone":"Asia/Jakarta", "city":"Jakarta"});
    let (status, result) = call(
        state.clone(),
        "POST",
        "/api/prayer/preview",
        Some("secret"),
        Some(location.clone()),
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(result["times"].as_array().unwrap().len(), 7);
    assert!(
        call(state.clone(), "GET", "/api/prayer", Some("secret"), None)
            .await
            .1
            .is_null()
    );
    assert_eq!(
        call(
            state.clone(),
            "PUT",
            "/api/prayer",
            Some("secret"),
            Some(location)
        )
        .await
        .0,
        StatusCode::OK
    );
    let (_, saved) = call(state.clone(), "GET", "/api/prayer", Some("secret"), None).await;
    assert_eq!(saved["location"]["method"], "kemenag");
    assert!(saved["countdownSeconds"].as_u64().unwrap() > 0);
    assert!(call(
        state.clone(),
        "PUT",
        "/api/prayer",
        Some("secret"),
        Some(Value::Null)
    )
    .await
    .1
    .is_null());
    let (_, license) = call(state, "GET", "/api/license", Some("secret"), None).await;
    assert_eq!(license["multiDeviceSync"], true);
}
