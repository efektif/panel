import Foundation

public struct SyncRecord: Identifiable, Equatable {
    public var id: String
    public var kind: String
    public var updatedAt: Int64
    public var deleted: Bool
    public var deviceId: String
    public var data: [String: Any]

    public init(id: String, kind: String, updatedAt: Int64, deleted: Bool, deviceId: String, data: [String: Any]) {
        self.id = id
        self.kind = kind
        self.updatedAt = updatedAt
        self.deleted = deleted
        self.deviceId = deviceId
        self.data = data
    }

    public static func == (a: SyncRecord, b: SyncRecord) -> Bool {
        a.id == b.id && a.updatedAt == b.updatedAt && a.deleted == b.deleted && a.deviceId == b.deviceId
    }

    public func jsonObject() -> [String: Any] {
        ["id": id, "kind": kind, "updatedAt": updatedAt, "deleted": deleted, "deviceId": deviceId, "data": data]
    }

    public static func from(_ obj: [String: Any]) -> SyncRecord? {
        guard let id = obj["id"] as? String,
              let kind = obj["kind"] as? String,
              let updatedAt = (obj["updatedAt"] as? NSNumber)?.int64Value,
              let deviceId = obj["deviceId"] as? String else { return nil }
        return SyncRecord(
            id: id, kind: kind, updatedAt: updatedAt,
            deleted: (obj["deleted"] as? Bool) ?? false,
            deviceId: deviceId,
            data: (obj["data"] as? [String: Any]) ?? [:]
        )
    }

    // Typed reads. Older payloads can leave any of these out.
    public func text(_ key: String) -> String { (data[key] as? String) ?? "" }
    public func flag(_ key: String) -> Bool { (data[key] as? Bool) ?? false }
    public func number(_ key: String) -> Int64? { (data[key] as? NSNumber)?.int64Value }
    public var pinned: Bool { flag("pinned") }

    /// Whether a server version replaces what is held locally. The greater
    /// `(updatedAt, deviceId)` wins, an unsent edit is never overwritten, and a
    /// clipboard tombstone is final whatever the clocks say.
    public static func serverWins(_ server: SyncRecord, over local: (updatedAt: Int64, deviceId: String, dirty: Bool)?) -> Bool {
        guard let local else { return true }
        if server.kind == "clip" && server.deleted { return true }
        if local.dirty { return false }
        return (server.updatedAt, server.deviceId) > (local.updatedAt, local.deviceId)
    }

    /// Pinned first, then newest.
    public static func byPin(_ a: SyncRecord, _ b: SyncRecord) -> Bool {
        a.pinned != b.pinned ? a.pinned : a.updatedAt > b.updatedAt
    }

    /// Open before done, pinned first, then priority, then newest.
    public static func byTaskOrder(_ a: SyncRecord, _ b: SyncRecord) -> Bool {
        func rank(_ r: SyncRecord) -> Int { r.text("priority") == "high" ? 2 : r.text("priority") == "low" ? 0 : 1 }
        if a.flag("done") != b.flag("done") { return !a.flag("done") }
        if a.pinned != b.pinned { return a.pinned }
        if rank(a) != rank(b) { return rank(a) > rank(b) }
        return a.updatedAt > b.updatedAt
    }
}

public struct Notice: Identifiable, Equatable {
    public var id: String
    public var level: String
    public var title: String
    public var body: String
    public var rule: String?
    public var createdAt: Int64

    public init(id: String, level: String, title: String, body: String, rule: String?, createdAt: Int64) {
        self.id = id
        self.level = level
        self.title = title
        self.body = body
        self.rule = rule
        self.createdAt = createdAt
    }

    public static func from(_ obj: [String: Any]) -> Notice? {
        guard let id = obj["id"] as? String, let title = obj["title"] as? String else { return nil }
        return Notice(
            id: id, level: (obj["level"] as? String) ?? "info", title: title,
            body: (obj["body"] as? String) ?? "", rule: obj["rule"] as? String,
            createdAt: (obj["createdAt"] as? NSNumber)?.int64Value ?? 0
        )
    }
}
