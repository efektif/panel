import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum APIError: Error, Equatable {
    case http(Int)
    /// The focus timer moved on; carries the current one.
    case conflict(FocusSnapshot)
    case badReply

    public var status: Int {
        switch self {
        case .http(let code): return code
        case .conflict: return 409
        case .badReply: return 0
        }
    }
}

/// HTTP access to panel-server. The token only ever travels in the header.
public final class APIClient {
    public let baseURL: URL
    public let token: String

    public init?(server: String, token: String) {
        var text = server.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
        self.baseURL = url
        self.token = token
    }

    public func request(_ path: String, method: String = "GET", json: Any? = nil, timeout: TimeInterval = 8) -> URLRequest {
        var req = URLRequest(url: URL(string: baseURL.absoluteString + "/" + path) ?? baseURL)
        req.httpMethod = method
        req.timeoutInterval = timeout
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let json {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed])
        }
        return req
    }

    @discardableResult
    public func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 409, let state = try? JSONDecoder().decode(FocusSnapshot.self, from: data) { throw APIError.conflict(state) }
            throw APIError.http(code)
        }
        return data
    }

    private func object(_ req: URLRequest) async throws -> [String: Any] {
        guard let dict = try JSONSerialization.jsonObject(with: await send(req)) as? [String: Any] else { throw APIError.badReply }
        return dict
    }

    private func decode<T: Decodable>(_ type: T.Type, _ req: URLRequest) async throws -> T {
        try JSONDecoder().decode(type, from: await send(req))
    }

    /// For routes that answer JSON `null` when there is nothing.
    private func decodeOptional<T: Decodable>(_ type: T.Type, _ req: URLRequest) async throws -> T? {
        try APIClient.optional(type, from: await send(req))
    }

    public static func optional<T: Decodable>(_ type: T.Type, from data: Data) throws -> T? {
        if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    // MARK: records

    public func pull(since: Int64) async throws -> (cursor: Int64, records: [SyncRecord]) {
        let dict = try await object(request("api/sync/pull?since=\(since)"))
        let records = (dict["records"] as? [[String: Any]] ?? []).compactMap(SyncRecord.from)
        return ((dict["cursor"] as? NSNumber)?.int64Value ?? since, records)
    }

    /// Returns the ids the server already holds a newer version of.
    public func push(deviceId: String, records: [SyncRecord]) async throws -> Set<String> {
        let dict = try await object(request("api/sync/push", method: "POST", json: ["deviceId": deviceId, "records": records.map { $0.jsonObject() }]))
        return Set(dict["rejected"] as? [String] ?? [])
    }

    /// Asking again with the same ID returns the item instead of adding a second one.
    public func capture(_ record: SyncRecord) async throws -> SyncRecord {
        let dict = try await object(request("v1/capture", method: "POST", json: Capture.request(record)))
        guard let saved = (dict["record"] as? [String: Any]).flatMap(SyncRecord.from) else { throw APIError.badReply }
        return saved
    }

    // MARK: monitor and usage

    public func mute(_ rule: String, seconds: Int) async throws -> Snooze {
        try await decode(Snooze.self, request("v1/alerts/snooze", method: "POST", json: ["rule": rule, "durationSeconds": seconds]))
    }

    public func unmute(_ rule: String) async throws { try await send(unmuteRequest(rule)) }

    func unmuteRequest(_ rule: String) -> URLRequest {
        let safe = rule.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? rule
        return request("v1/alerts/snooze/\(safe)", method: "DELETE")
    }

    public func notices() async throws -> [Notice] {
        let dict = try await object(request("api/notices"))
        return (dict["notices"] as? [[String: Any]] ?? []).compactMap(Notice.from)
    }

    public func serverState() async throws -> [String: Any] { try await object(request("api/state")) }
    public func usageSummary(days: Int = 7) async throws -> [String: Any] { try await object(request("api/usage/summary?days=\(days)")) }

    // MARK: workspace

    public func focus() async throws -> FocusSnapshot { try await decode(FocusSnapshot.self, request("api/focus")) }
    public func focus(_ command: FocusCommand, revision: Int64) async throws -> FocusSnapshot {
        try await decode(FocusSnapshot.self, request("api/focus", method: "POST", json: command.json(revision: revision)))
    }

    public func prayer() async throws -> PrayerSchedule? { try await decodeOptional(PrayerSchedule.self, request("api/prayer")) }
    public func setPrayer(_ location: PrayerLocation?) async throws -> PrayerSchedule? {
        var req = request("api/prayer", method: "PUT")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try location.map { try JSONEncoder().encode($0) } ?? Data("null".utf8)
        return try await decodeOptional(PrayerSchedule.self, req)
    }

    public func media() async throws -> MediaState? { try await decodeOptional(MediaState.self, request("api/media")) }
    public func setMedia(_ state: MediaState) async throws {
        var req = request("api/media", method: "PUT")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(state)
        try await send(req)
    }

    public func shelf() async throws -> [ShelfFile] {
        struct Reply: Decodable { let files: [ShelfFile] }
        return try await decode(Reply.self, request("api/shelf")).files
    }

    public func upload(name: String, contents: Data) async throws -> ShelfFile {
        let boundary = "panel-\(UUID().uuidString)"
        var req = request("api/shelf", method: "POST", timeout: 180)
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = APIClient.multipart(boundary: boundary, name: name, contents: contents)
        return try await decode(ShelfFile.self, req)
    }

    /// The server works out the type from the bytes, so none is claimed here.
    static func multipart(boundary: String, name: String, contents: Data) -> Data {
        let safe = String(name.map { "\"\r\n\\".contains($0) ? "_" : $0 })
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safe)\"\r\nContent-Type: application/octet-stream\r\n\r\n".utf8)
        body.append(contents)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }

    public func download(_ id: String) async throws -> Data { try await send(request("api/shelf/\(id)", timeout: 180)) }
    public func deleteFile(_ id: String) async throws { try await send(request("api/shelf/\(id)", method: "DELETE")) }

    public func createDrop(uses: Int) async throws -> DropToken {
        try await decode(DropToken.self, request("api/phone-drop/tokens", method: "POST", json: ["maxUses": uses]))
    }

    public func license() async throws -> License { try await decode(License.self, request("api/license")) }
    public func checkout() async throws -> [CheckoutOption] {
        struct Reply: Decodable { let options: [CheckoutOption] }
        return try await decode(Reply.self, request("api/checkout")).options.filter { $0.url.hasPrefix("https://") }
    }

    public func webSocketRequest() -> URLRequest {
        var parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        parts?.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        parts?.path = baseURL.path + "/ws"
        var req = URLRequest(url: parts?.url ?? baseURL)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30
        return req
    }
}
