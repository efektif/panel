import Foundation

/// Quick capture. The item is kept on this device first, under an ID that every
/// retry reuses, and handed to `POST /v1/capture` once the server answers.
public enum Capture {
    /// What one typed line becomes, or nil when there is nothing to save.
    public static func parse(kind: String, _ text: String) -> [String: Any]? {
        var title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        if kind == "note" { return ["title": title, "body": "", "pinned": false] }
        let high = title.count > 1 && title.hasSuffix("!")
        if high { title = String(title.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines) }
        return ["title": title, "done": false, "due": NSNull(), "priority": high ? "high" : "normal", "pinned": false]
    }

    public static func request(_ record: SyncRecord) -> [String: Any] {
        var body: [String: Any] = ["id": record.id, "kind": record.kind, "title": record.text("title"), "pinned": record.pinned]
        if !record.text("body").isEmpty { body["body"] = record.text("body") }
        return body
    }

    /// The server stamps a captured item with its own clock. Whatever was changed
    /// here since, and whatever the capture route does not carry, must still win
    /// over that stamp and go out with the next sync.
    public static func settle(local: SyncRecord?, capturedAt: Int64, reply: SyncRecord, deviceId: String) -> (record: SyncRecord, dirty: Bool) {
        guard let local else { return (reply, false) }
        if local.updatedAt != capturedAt {
            var kept = local
            kept.updatedAt = max(local.updatedAt, reply.updatedAt + 1)
            return (kept, true)
        }
        if !reply.deleted && local.text("priority") == "high" && reply.text("priority").isEmpty {
            var raised = reply
            raised.data["priority"] = "high"
            raised.updatedAt = reply.updatedAt + 1
            raised.deviceId = deviceId
            return (raised, true)
        }
        return (reply, false)
    }
}
