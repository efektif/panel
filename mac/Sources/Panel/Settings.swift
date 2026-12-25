import Foundation
import PanelCore
import Security

/// Where the panel connects and what it shares. The token lives in the Keychain.
enum Settings {
    private static let defaults = UserDefaults.standard

    static var server: String {
        get { ProcessInfo.processInfo.environment["PANEL_SERVER"] ?? defaults.string(forKey: "panel.serverURL") ?? "http://127.0.0.1:8787" }
        set { defaults.set(newValue, forKey: "panel.serverURL") }
    }

    static var token: String {
        if let t = ProcessInfo.processInfo.environment["PANEL_TOKEN"], !t.isEmpty { return t }
        // A token typed into the panel is newer than one left by a setup script.
        if let t = Keychain.read(), !t.isEmpty { return t }
        let file = NSHomeDirectory() + "/.config/panel/token"
        return ((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func on(_ key: String, default fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
}

enum Keychain {
    private static let item: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "panel",
        kSecAttrAccount as String: "token",
    ]

    static func read() -> String? {
        var query = item
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func save(_ value: String) -> Bool {
        let secret: [String: Any] = [kSecValueData as String: Data(value.utf8)]
        if SecItemUpdate(item as CFDictionary, secret as CFDictionary) == errSecSuccess { return true }
        return SecItemAdd(item.merging(secret) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
