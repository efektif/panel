import Foundation

/// Wording for times and sizes, the same on both clients.
public enum Format {
    /// `24:59`, or `1:04:59` from an hour up.
    public static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let tail = String(format: "%02d:%02d", s % 3600 / 60, s % 60)
        return s >= 3600 ? "\(s / 3600):\(tail)" : tail
    }

    public static func duration(_ seconds: Int) -> String {
        let m = max(0, seconds) / 60
        return m < 60 ? "\(m)m" : "\(m / 60)h " + String(format: "%02dm", m % 60)
    }

    public static func uptime(_ seconds: Int) -> String {
        seconds < 86400 ? duration(seconds) : "\(seconds / 86400)d \(seconds % 86400 / 3600)h"
    }

    public static func until(_ ms: Int64) -> String { duration(Int((max(0, ms) + 59_999) / 60_000) * 60) }

    public static func bytes(_ value: Double) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var x = max(0, value)
        var i = 0
        while x >= 1024 && i < units.count - 1 { x /= 1024; i += 1 }
        return i == 0 ? "\(Int(x)) B" : String(format: "%.1f ", x) + units[i]
    }

    public static func ago(_ ms: Int64, now: Int64) -> String {
        let m = max(0, now - ms) / 60_000
        if m < 1 { return "just now" }
        if m < 60 { return "\(m)m ago" }
        return m < 1440 ? "\(m / 60)h ago" : "\(m / 1440)d ago"
    }

    public static func oneLine(_ text: String) -> String {
        text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// A bundle id's last part: `com.apple.Terminal` reads as `Terminal`.
    public static func appName(_ id: String) -> String {
        id.split(separator: ".").last.map(String.init) ?? id
    }
}
