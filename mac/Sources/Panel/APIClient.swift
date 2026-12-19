import Foundation

/// REST + token access for panel-server. Token comes from env `PANEL_TOKEN`,
/// `~/.config/panel/token`, or Keychain (service "panel", account "token").
final class APIClient {
    let baseURL: URL
    let token: String

    init?() {
        let env = ProcessInfo.processInfo.environment
        let base = env["PANEL_SERVER"]
            ?? UserDefaults.standard.string(forKey: "panel.serverURL")
            ?? "http://127.0.0.1:8787"
        guard let url = URL(string: base) else { return nil }
        self.baseURL = url
        self.token = APIClient.loadToken() ?? ""
    }

    static func loadToken() -> String? {
        if let t = ProcessInfo.processInfo.environment["PANEL_TOKEN"], !t.isEmpty { return t }
        let file = (NSHomeDirectory() as NSString).appendingPathComponent(".config/panel/token")
        if let t = try? String(contentsOfFile: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
            return t
        }
        return Keychain.read(service: "panel", account: "token")
    }

    private func request(_ path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest {
        let base = baseURL.absoluteString.hasSuffix("/") ? String(baseURL.absoluteString.dropLast()) : baseURL.absoluteString
        var req = URLRequest(url: URL(string: base + "/" + path) ?? baseURL)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 8
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Any {
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            throw NSError(domain: "panel.api", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code)"])
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    func pull(since: Int64) async throws -> (cursor: Int64, records: [SyncRecord]) {
        let obj = try await send(request("api/sync/pull?since=\(since)"))
        guard let dict = obj as? [String: Any] else { return (since, []) }
        let cursor = (dict["cursor"] as? NSNumber)?.int64Value ?? since
        let records = (dict["records"] as? [[String: Any]] ?? []).compactMap(SyncRecord.from)
        return (cursor, records)
    }

    func push(deviceId: String, records: [SyncRecord]) async throws -> [String: Any] {
        let body: [String: Any] = ["deviceId": deviceId, "records": records.map { $0.jsonObject() }]
        let obj = try await send(request("api/sync/push", method: "POST", body: body))
        return (obj as? [String: Any]) ?? [:]
    }

    func notices() async throws -> [Notice] {
        let obj = try await send(request("api/notices"))
        let list = (obj as? [String: Any])?["notices"] as? [[String: Any]] ?? []
        return list.compactMap(Notice.from)
    }

    func serverState() async throws -> [String: Any] {
        (try await send(request("api/state"))) as? [String: Any] ?? [:]
    }

    func usageSummary(days: Int = 7) async throws -> [String: Any] {
        (try await send(request("api/usage/summary?days=\(days)"))) as? [String: Any] ?? [:]
    }

    func postNotice(level: String, title: String, body: String) async throws {
        _ = try await send(request("api/notices", method: "POST", body: ["level": level, "title": title, "body": body]))
    }

    func webSocketRequest() -> URLRequest? {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)
        comps?.scheme = baseURL.scheme == "https" ? "wss" : "ws"
        comps?.path = "/ws"
        guard let url = comps?.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.timeoutInterval = 30
        return req
    }
}

import Security

enum Keychain {
    static func read(service: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func set(service: String, account: String, value: String) -> Bool {
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [kSecValueData as String: data]
        if SecItemUpdate(query as CFDictionary, attrs as CFDictionary) == errSecSuccess { return true }
        var add = query
        add[kSecValueData as String] = data
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }
}
