import XCTest
@testable import PanelCore

final class PanelCoreTests: XCTestCase {
    private func fixture() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../protocol/fixtures/workspace.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url.standardizedFileURL)) as? [String: Any])
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: XCTUnwrap(value)))
    }

    func testEveryWorkspaceFixtureDecodes() throws {
        let all = try fixture()
        XCTAssertEqual(try decode(FocusSnapshot.self, all["focus"]).sessionsToday, 1)
        XCTAssertEqual(try decode(MediaState.self, all["media"]).lyrics?.lrclibId, 123)
        XCTAssertEqual(try decode(License.self, all["license"]).isPro, false)
        XCTAssertEqual(try decode(DropToken.self, all["dropToken"]).maxUses, 1)
        let files = (all["shelf"] as? [String: Any])?["files"] as? [Any]
        XCTAssertEqual(try decode(ShelfFile.self, files?.first).name, "photo.jpg")
        let options = (all["checkout"] as? [String: Any])?["options"] as? [Any]
        XCTAssertEqual(try decode(CheckoutOption.self, options?.first).label, "Pay with QRIS")
        XCTAssertNil(try APIClient.optional(PrayerSchedule.self, from: Data("null\n".utf8)))
    }

    func testPrayerScheduleFindsTheNextOfFiveInItsOwnZone() throws {
        let s = try decode(PrayerSchedule.self, fixture()["prayer"])
        XCTAssertEqual(s.five.map(\.name), PrayerTime.daily)
        XCTAssertEqual(s.next(after: 1_798_160_405_000)?.label, "Dhuhr")
        // Sunrise is not a prayer, and a schedule that has run out names none.
        XCTAssertEqual(s.next(after: 1_798_150_000_000)?.name, "dhuhr")
        XCTAssertNil(s.next(after: 1_798_300_000_000))
        XCTAssertEqual(s.clock(s.five[4]), "19:20")
    }

    func testFocusCountsDownAndReportsTheEnd() {
        var t = FocusTimer()
        XCTAssertNil(t.apply(FocusSnapshot(revision: 1, mode: .focus, durationSeconds: 1500, remainingMs: 1_500_000, endsAt: 9), now: 1000))
        XCTAssertEqual(t.leftSeconds(now: 11_000), 1490)
        XCTAssertEqual(t.apply(FocusSnapshot(revision: 2), now: 1_501_000), .finished(.focus, seconds: 1500, local: false))
        // Reset on another device is not a finish.
        _ = t.apply(FocusSnapshot(revision: 3, mode: .focus, durationSeconds: 1500, remainingMs: 1_500_000, endsAt: 9), now: 0)
        XCTAssertNil(t.apply(FocusSnapshot(revision: 4), now: 60_000))
    }

    func testOfflineTimerSurvivesAnIdleServerAndYieldsToABusyOne() {
        var t = FocusTimer()
        XCTAssertTrue(t.applyLocally(.start(.focus, seconds: 60), now: 0).handled)
        XCTAssertNil(t.apply(FocusSnapshot(revision: 5), now: 10_000))
        XCTAssertTrue(t.isLocal)
        _ = t.applyLocally(.pause, now: 20_000)
        XCTAssertEqual(t.leftSeconds(now: 99_000), 40)
        _ = t.applyLocally(.resume, now: 100_000)
        XCTAssertEqual(t.leftSeconds(now: 110_000), 30)
        XCTAssertEqual(t.applyLocally(.complete, now: 110_000).event, .finished(.focus, seconds: 30, local: true))
        XCTAssertEqual(t.state.sessionsToday, 1)
        _ = t.applyLocally(.start(.focus, seconds: 60), now: 0)
        _ = t.apply(FocusSnapshot(revision: 6, mode: .longBreak, durationSeconds: 900, remainingMs: 900_000, endsAt: 1), now: 10)
        XCTAssertFalse(t.isLocal)
        XCTAssertFalse(t.applyLocally(.setGoal(5), now: 0).handled)
    }

    func testMergeKeepsUnsentEditsButNeverRevivesARedactedClip() {
        func rec(_ kind: String, _ at: Int64, _ device: String = "b", deleted: Bool = false) -> SyncRecord {
            SyncRecord(id: "x", kind: kind, updatedAt: at, deleted: deleted, deviceId: device, data: [:])
        }
        XCTAssertTrue(SyncRecord.serverWins(rec("note", 1), over: nil))
        XCTAssertTrue(SyncRecord.serverWins(rec("note", 5), over: (4, "z", false)))
        XCTAssertTrue(SyncRecord.serverWins(rec("note", 5), over: (5, "a", false)))
        XCTAssertFalse(SyncRecord.serverWins(rec("note", 5), over: (5, "b", false)))
        XCTAssertFalse(SyncRecord.serverWins(rec("note", 5), over: (4, "a", true)))
        XCTAssertTrue(SyncRecord.serverWins(rec("clip", 1, deleted: true), over: (9, "z", true)))
    }

    func testFormat() {
        XCTAssertEqual(Format.clock(1499), "24:59")
        XCTAssertEqual(Format.clock(3899), "1:04:59")
        XCTAssertEqual(Format.until(61_000), "2m")
        XCTAssertEqual(Format.until(3_900_000), "1h 05m")
        XCTAssertEqual(Format.uptime(1182), "19m")
        XCTAssertEqual(Format.uptime(921_600), "10d 16h")
        XCTAssertEqual(Format.bytes(1536), "1.5 KB")
        XCTAssertEqual(Format.oneLine(" a\n\n b\t"), "a b")
        XCTAssertEqual(Format.appName("com.apple.Terminal"), "Terminal")
    }

    func testLyrics() {
        let lines = Lyrics.parse("[ar:x]\n[00:12.50][01:02.5] Again\r\n[00:01] First\nuntimed")
        XCTAssertEqual(lines, [.init(at: 1000, text: "First"), .init(at: 12_500, text: "Again"), .init(at: 62_500, text: "Again")])
        XCTAssertNil(Lyrics.index(in: lines, at: 999))
        XCTAssertEqual(Lyrics.index(in: lines, at: 12_500), 1)
        XCTAssertEqual(Lyrics.index(in: lines, at: 99_999), 2)
    }

    func testCities() {
        XCTAssertEqual(Cities.search("ban").first?.city, "Bandung")
        XCTAssertEqual(Cities.search("-7.5, 110", zone: "Asia/Jakarta").first?.timezone, "Asia/Jakarta")
        XCTAssertTrue(Cities.search("95, 10").isEmpty)
        XCTAssertTrue(Cities.search("nowhere").isEmpty)
    }

    func testClientBuildsRequests() throws {
        XCTAssertNil(APIClient(server: "100.64.0.1:8787", token: ""))
        XCTAssertNil(APIClient(server: "file:///etc", token: ""))
        let api = try XCTUnwrap(APIClient(server: " http://100.64.0.1:8787/ ", token: "t"))
        XCTAssertEqual(api.request("api/sync/pull?since=3").url?.absoluteString, "http://100.64.0.1:8787/api/sync/pull?since=3")
        XCTAssertEqual(api.webSocketRequest().url?.absoluteString, "ws://100.64.0.1:8787/ws")
        XCTAssertEqual(api.webSocketRequest().value(forHTTPHeaderField: "Authorization"), "Bearer t")
        let body = String(decoding: APIClient.multipart(boundary: "b", name: "a\"\r\nX: y", contents: Data("hi".utf8)), as: UTF8.self)
        XCTAssertTrue(body.contains("filename=\"a___X: y\"") || body.contains("filename=\"a__X: y\""))
    }

    func testCapturedLineBecomesATaskOrANote() throws {
        XCTAssertNil(Capture.parse(kind: "task", "  "))
        let task = try XCTUnwrap(Capture.parse(kind: "task", " Pay rent! "))
        XCTAssertEqual(task["title"] as? String, "Pay rent")
        XCTAssertEqual(task["priority"] as? String, "high")
        XCTAssertEqual(Capture.parse(kind: "task", "!")?["title"] as? String, "!")
        XCTAssertEqual(Capture.parse(kind: "note", "Look!")?["title"] as? String, "Look!")
        let body = Capture.request(SyncRecord(id: "a", kind: "task", updatedAt: 1, deleted: false, deviceId: "me", data: task))
        // The server refuses fields it does not know.
        XCTAssertEqual(Set(body.keys), ["id", "kind", "title", "pinned"])
    }

    func testCaptureReplyNeverLosesWhatWasChangedHereMeanwhile() {
        func rec(_ at: Int64, _ device: String, _ data: [String: Any], deleted: Bool = false) -> SyncRecord {
            SyncRecord(id: "t", kind: "task", updatedAt: at, deleted: deleted, deviceId: device, data: data)
        }
        let reply = rec(900, "panel-server", ["title": "Call", "done": false])
        func settle(_ local: SyncRecord?, _ reply: SyncRecord) -> (record: SyncRecord, dirty: Bool) {
            Capture.settle(local: local, capturedAt: 100, reply: reply, deviceId: "me")
        }
        let plain = settle(rec(100, "me", ["title": "Call", "priority": "normal"]), reply)
        XCTAssertEqual(plain.record, reply)
        XCTAssertFalse(plain.dirty)
        // Completed while the request was on its way, on a clock behind the server's.
        let done = settle(rec(150, "me", ["title": "Call", "done": true]), reply)
        XCTAssertTrue(done.dirty && done.record.flag("done"))
        XCTAssertEqual(done.record.updatedAt, 901)
        let gone = settle(rec(150, "me", [:], deleted: true), reply)
        XCTAssertTrue(gone.dirty && gone.record.deleted)
        // The capture route has no priority, so that follows on top of what the server holds.
        let high = settle(rec(100, "me", ["title": "Call", "priority": "high"]), rec(900, "panel-server", ["title": "Call Ana"]))
        XCTAssertTrue(high.dirty)
        XCTAssertEqual(high.record.text("title"), "Call Ana")
        XCTAssertEqual(high.record.text("priority"), "high")
        XCTAssertFalse(settle(rec(100, "me", ["priority": "high"]), rec(900, "panel-server", [:], deleted: true)).dirty)
    }

    func testMutesCoverGeneratedAlertsUntilTheirDeadline() {
        let all = Snooze.list([["rule": "all", "until": 2000]]), ssh = [Snooze(rule: "ssh-fail-burst", until: 2000)]
        XCTAssertTrue(all.mutes("high-cpu", at: 1999))
        XCTAssertFalse(all.mutes("high-cpu", at: 2000))
        XCTAssertFalse(ssh.mutes("high-cpu", at: 0))
        XCTAssertTrue(all.mutes("systemd:caddy.service", at: 0))
        // Posted by hand or by a script: these keep arriving.
        XCTAssertFalse(all.mutes(nil, at: 0))
        XCTAssertFalse(all.mutes("fail2ban", at: 0))
        XCTAssertEqual((ssh + [Snooze(rule: "disk-full", until: 5)] + all).active(at: 10).map(\.rule), ["all", "ssh-fail-burst"])
        XCTAssertEqual(Snooze.label("systemd:caddy.service"), "caddy alerts")
        func notice(_ id: String, _ rule: String?) -> Notice { Notice(id: id, level: "warn", title: "", body: "", rule: rule, createdAt: 0) }
        XCTAssertEqual(ssh.offers(for: [notice("3", "high-cpu"), notice("2", "high-cpu"), notice("1", "ssh-fail-burst"), notice("0", nil)], at: 0), ["3"])
    }

    func testServicesThatAreDownComeFirst() {
        let rows = ServiceHealth.list([
            ["name": "caddy.service", "state": "active", "checked_at": 1], ["name": "db.service", "state": "failed"],
            ["name": "x.timer", "state": "unknown"], ["name": "w.service", "state": "inactive"],
        ])
        XCTAssertEqual(rows.map(\.name), ["db", "w", "caddy", "x.timer"])
        XCTAssertEqual(rows.map(\.word), ["Service down", "Service down", "Running", "Could not check"])
        XCTAssertEqual(ServiceHealth.downLabel(rows), "2 services down")
        XCTAssertEqual(ServiceHealth.downLabel(Array(rows.dropFirst())), "Service down: w")
        XCTAssertTrue(ServiceHealth.list(nil).isEmpty)
    }

    func testUnmuteEncodesTheRule() throws {
        let api = try XCTUnwrap(APIClient(server: "http://100.64.0.1:8787", token: "t"))
        let req = api.unmuteRequest("systemd:a@b.service")
        XCTAssertEqual(req.httpMethod, "DELETE")
        XCTAssertEqual(req.url?.absoluteString, "http://100.64.0.1:8787/v1/alerts/snooze/systemd%3Aa%40b%2Eservice")
    }
}
