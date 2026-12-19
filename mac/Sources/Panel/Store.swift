import Foundation
import SQLite3

struct SyncRecord: Identifiable, Equatable {
    var id: String
    var kind: String
    var updatedAt: Int64
    var deleted: Bool
    var deviceId: String
    var data: [String: Any]

    static func == (a: SyncRecord, b: SyncRecord) -> Bool {
        a.id == b.id && a.updatedAt == b.updatedAt && a.deleted == b.deleted
            && (a.data as NSDictionary).isEqual(to: b.data)
    }

    func jsonObject() -> [String: Any] {
        [
            "id": id,
            "kind": kind,
            "updatedAt": updatedAt,
            "deleted": deleted,
            "deviceId": deviceId,
            "data": data,
        ]
    }

    static func from(_ obj: [String: Any]) -> SyncRecord? {
        guard let id = obj["id"] as? String,
              let kind = obj["kind"] as? String,
              let updatedAt = (obj["updatedAt"] as? NSNumber)?.int64Value,
              let deviceId = obj["deviceId"] as? String else { return nil }
        return SyncRecord(
            id: id,
            kind: kind,
            updatedAt: updatedAt,
            deleted: (obj["deleted"] as? Bool) ?? false,
            deviceId: deviceId,
            data: (obj["data"] as? [String: Any]) ?? [:]
        )
    }
}

struct Notice: Identifiable, Equatable {
    var id: String
    var level: String
    var title: String
    var body: String
    var rule: String?
    var createdAt: Int64

    static func from(_ obj: [String: Any]) -> Notice? {
        guard let id = obj["id"] as? String, let title = obj["title"] as? String else { return nil }
        return Notice(
            id: id,
            level: (obj["level"] as? String) ?? "info",
            title: title,
            body: (obj["body"] as? String) ?? "",
            rule: obj["rule"] as? String,
            createdAt: (obj["createdAt"] as? NSNumber)?.int64Value ?? 0
        )
    }
}

/// Local SQLite store: records + dirty queue + cursor + notices.
final class Store {
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "panel.store")

    init(path: String? = nil) throws {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Panel", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let dbPath = path ?? base.appendingPathComponent("panel.sqlite3").path
        if sqlite3_open(dbPath, &db) != SQLITE_OK {
            throw NSError(domain: "panel.store", code: 1, userInfo: [NSLocalizedDescriptionKey: "cannot open \(dbPath)"])
        }
        exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS records (
            id TEXT PRIMARY KEY, kind TEXT NOT NULL, updated_at INTEGER NOT NULL,
            deleted INTEGER NOT NULL, device_id TEXT NOT NULL, data TEXT NOT NULL, dirty INTEGER NOT NULL DEFAULT 1
        );
        CREATE INDEX IF NOT EXISTS records_kind ON records(kind);
        CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS notices (
            id TEXT PRIMARY KEY, level TEXT NOT NULL, title TEXT NOT NULL, body TEXT NOT NULL,
            rule TEXT, created_at INTEGER NOT NULL, seen INTEGER NOT NULL DEFAULT 0
        );
        """)
    }

    deinit {
        sqlite3_close(db)
    }

    private func exec(_ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func jsonString(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    // MARK: records

    func upsert(_ r: SyncRecord, dirty: Bool) {
        queue.sync {
            let sql = """
            INSERT INTO records(id, kind, updated_at, deleted, device_id, data, dirty)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, updated_at=excluded.updated_at,
                deleted=excluded.deleted, device_id=excluded.device_id, data=excluded.data, dirty=excluded.dirty
            """
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, r.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 2, r.kind, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_int64(stmt, 3, r.updatedAt)
            sqlite3_bind_int(stmt, 4, r.deleted ? 1 : 0)
            sqlite3_bind_text(stmt, 5, r.deviceId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 6, jsonString(r.data), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_int(stmt, 7, dirty ? 1 : 0)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    /// Merge a server-side record only if it is newer than what we hold (LWW).
    func mergeFromServer(_ r: SyncRecord) {
        queue.sync {
            let existing = recordLocked(id: r.id)
            if let old = existing, old.updatedAt > r.updatedAt || (old.updatedAt == r.updatedAt && old.deviceId >= r.deviceId) { return }
            if (existing?.dirty ?? 0) == 1 { return }
            storeLocked(r, dirty: false)
        }
    }

    private func storeLocked(_ r: SyncRecord, dirty: Bool) {
        let sql = """
        INSERT INTO records(id, kind, updated_at, deleted, device_id, data, dirty)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET kind=excluded.kind, updated_at=excluded.updated_at,
            deleted=excluded.deleted, device_id=excluded.device_id, data=excluded.data, dirty=excluded.dirty
        """
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, r.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_text(stmt, 2, r.kind, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int64(stmt, 3, r.updatedAt)
        sqlite3_bind_int(stmt, 4, r.deleted ? 1 : 0)
        sqlite3_bind_text(stmt, 5, r.deviceId, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_text(stmt, 6, jsonString(r.data), -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        sqlite3_bind_int(stmt, 7, dirty ? 1 : 0)
        sqlite3_step(stmt)
        sqlite3_finalize(stmt)
    }

    private func recordLocked(id: String) -> (updatedAt: Int64, deviceId: String, dirty: Int)? {
        var stmt: OpaquePointer?
        sqlite3_prepare_v2(db, "SELECT updated_at, device_id, dirty FROM records WHERE id=?", -1, &stmt, nil)
        sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return (sqlite3_column_int64(stmt, 0), String(cString: sqlite3_column_text(stmt, 1)), Int(sqlite3_column_int(stmt, 2)))
        }
        return nil
    }

    private func readRecords(_ query: String, bind: ((OpaquePointer?) -> Void)? = nil) -> [SyncRecord] {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, query, -1, &stmt, nil)
            bind?(stmt)
            var out: [SyncRecord] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let id = String(cString: sqlite3_column_text(stmt, 0))
                let kind = String(cString: sqlite3_column_text(stmt, 1))
                let updatedAt = sqlite3_column_int64(stmt, 2)
                let deleted = sqlite3_column_int(stmt, 3) != 0
                let deviceId = String(cString: sqlite3_column_text(stmt, 4))
                let dataText = String(cString: sqlite3_column_text(stmt, 5))
                let data = (try? JSONSerialization.jsonObject(with: Data(dataText.utf8))) as? [String: Any] ?? [:]
                out.append(SyncRecord(id: id, kind: kind, updatedAt: updatedAt, deleted: deleted, deviceId: deviceId, data: data))
            }
            sqlite3_finalize(stmt)
            return out
        }
    }

    func records(kind: String, includeDeleted: Bool = false) -> [SyncRecord] {
        readRecords("SELECT id, kind, updated_at, deleted, device_id, data FROM records WHERE kind=?\(includeDeleted ? "" : " AND deleted=0") ORDER BY updated_at DESC") { stmt in
            sqlite3_bind_text(stmt, 1, kind, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
    }

    func dirtyRecords(limit: Int = 500) -> [SyncRecord] {
        readRecords("SELECT id, kind, updated_at, deleted, device_id, data FROM records WHERE dirty=1 ORDER BY updated_at ASC LIMIT \(limit)")
    }

    func clearDirty(ids: [String]) {
        queue.sync {
            for id in ids {
                var stmt: OpaquePointer?
                sqlite3_prepare_v2(db, "UPDATE records SET dirty=0 WHERE id=?", -1, &stmt, nil)
                sqlite3_bind_text(stmt, 1, id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                sqlite3_step(stmt)
                sqlite3_finalize(stmt)
            }
        }
    }

    // MARK: meta

    func meta(_ key: String) -> String? {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT value FROM meta WHERE key=?", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            defer { sqlite3_finalize(stmt) }
            if sqlite3_step(stmt) == SQLITE_ROW {
                return String(cString: sqlite3_column_text(stmt, 0))
            }
            return nil
        }
    }

    func setMeta(_ key: String, _ value: String) {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO meta(key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value=excluded.value", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, key, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 2, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    func cursor() -> Int64 {
        Int64(meta("cursor") ?? "0") ?? 0
    }

    func setCursor(_ c: Int64) {
        setMeta("cursor", String(c))
    }

    func deviceId() -> String {
        if let id = meta("deviceId") { return id }
        let id = UUID().uuidString.lowercased()
        setMeta("deviceId", id)
        return id
    }

    // MARK: notices

    func addNotice(_ n: Notice) {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT OR IGNORE INTO notices(id, level, title, body, rule, created_at, seen) VALUES (?,?,?,?,?,?,0)", -1, &stmt, nil)
            sqlite3_bind_text(stmt, 1, n.id, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 2, n.level, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 3, n.title, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            sqlite3_bind_text(stmt, 4, n.body, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            if let rule = n.rule {
                sqlite3_bind_text(stmt, 5, rule, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            } else {
                sqlite3_bind_null(stmt, 5)
            }
            sqlite3_bind_int64(stmt, 6, n.createdAt)
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
        }
    }

    func notices(limit: Int = 50) -> [Notice] {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT id, level, title, body, rule, created_at FROM notices ORDER BY created_at DESC LIMIT \(limit)", -1, &stmt, nil)
            var out: [Notice] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                out.append(Notice(
                    id: String(cString: sqlite3_column_text(stmt, 0)),
                    level: String(cString: sqlite3_column_text(stmt, 1)),
                    title: String(cString: sqlite3_column_text(stmt, 2)),
                    body: String(cString: sqlite3_column_text(stmt, 3)),
                    rule: sqlite3_column_text(stmt, 4).map { String(cString: $0) },
                    createdAt: sqlite3_column_int64(stmt, 5)
                ))
            }
            sqlite3_finalize(stmt)
            return out
        }
    }

    func markAllNoticesSeen() {
        queue.sync {
            _ = sqlite3_exec(db, "UPDATE notices SET seen=1", nil, nil, nil)
        }
    }

    func unseenNoticeCount() -> Int {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM notices WHERE seen=0", -1, &stmt, nil)
            defer { sqlite3_finalize(stmt) }
            return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
        }
    }
}
