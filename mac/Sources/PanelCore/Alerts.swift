import Foundation

/// One muted alert rule, or `all` of them, until a moment in time.
public struct Snooze: Codable, Equatable, Identifiable {
    public var rule: String
    public var until: Int64
    public var id: String { rule }

    public init(rule: String, until: Int64) {
        self.rule = rule
        self.until = until
    }

    public static func list(_ value: Any?) -> [Snooze] {
        (value as? [[String: Any]] ?? []).compactMap { entry in
            guard let rule = entry["rule"] as? String, let until = (entry["until"] as? NSNumber)?.int64Value else { return nil }
            return Snooze(rule: rule, until: until)
        }
    }

    private static let labels = [
        "all": "Alerts", "conn-burst": "Connection alerts", "req-spike": "Request alerts", "ssh-fail-burst": "SSH login alerts",
        "high-cpu": "CPU alerts", "disk-full": "Disk alerts", "ai-plan-near-limit": "AI plan alerts",
        "active-hours-target": "Active hours alerts",
    ]

    public static func label(_ rule: String) -> String {
        labels[rule] ?? ServiceHealth.shortName(rule.hasPrefix("systemd:") ? String(rule.dropFirst(8)) : rule) + " alerts"
    }

    /// Only alerts the server raises itself can be muted. Notices posted by hand
    /// or by a script keep arriving, whatever rule name they carry.
    public static func canMute(_ rule: String?) -> Bool {
        guard let rule, rule != "all" else { return false }
        return labels[rule] != nil || rule.hasPrefix("systemd:")
    }
}

extension Array where Element == Snooze {
    /// Those still running, the one for everything first.
    public func active(at now: Int64) -> [Snooze] {
        filter { $0.until > now }.sorted { ($0.rule == "all" ? 0 : 1, $0.rule) < ($1.rule == "all" ? 0 : 1, $1.rule) }
    }

    public func mutes(_ rule: String?, at now: Int64) -> Bool {
        Snooze.canMute(rule) && contains { $0.until > now && ($0.rule == "all" || $0.rule == rule) }
    }

    /// One Mute button per rule, on its newest notice: the notices that carry it.
    public func offers(for notices: [Notice], at now: Int64) -> Set<String> {
        var rules: Set<String> = [], ids: Set<String> = []
        for notice in notices where notice.level != "info" && Snooze.canMute(notice.rule) && !mutes(notice.rule, at: now) {
            if let rule = notice.rule, rules.insert(rule).inserted { ids.insert(notice.id) }
        }
        return ids
    }
}

/// A service the server keeps an eye on, in the words the panel uses.
public struct ServiceHealth: Equatable, Identifiable {
    public var unit: String
    public var state: String
    public var id: String { unit }

    public var name: String { ServiceHealth.shortName(unit) }
    public var rule: String { "systemd:" + unit }
    public var down: Bool { state == "failed" || state == "inactive" }
    public var word: String { down ? "Service down" : state == "active" ? "Running" : "Could not check" }
    public var detail: String { state == "failed" ? "failed" : state == "inactive" ? "stopped" : "" }

    static func shortName(_ unit: String) -> String {
        unit.hasSuffix(".service") ? String(unit.dropLast(8)) : unit
    }

    /// Services that are down first, then in the server's own order.
    public static func list(_ value: Any?) -> [ServiceHealth] {
        let all = (value as? [[String: Any]] ?? []).compactMap { entry in
            (entry["name"] as? String).map { ServiceHealth(unit: $0, state: entry["state"] as? String ?? "unknown") }
        }
        return all.filter(\.down) + all.filter { !$0.down }
    }

    public static func downLabel(_ services: [ServiceHealth]) -> String {
        let down = services.filter(\.down)
        guard let first = down.first else { return "" }
        return down.count == 1 ? "Service down: \(first.name)" : "\(down.count) services down"
    }
}
