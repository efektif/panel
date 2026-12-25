import Combine
import Foundation
import PanelCore

/// Best-effort AI plan usage read from local tool files (Codex, Claude Code, OpenCode),
/// saved as `ai_usage` records. Formats vary per tool, so parsing is alias-based:
/// percentUsed/percent_used/used_percent/utilization, tokensUsed/tokens_used/used,
/// tokenLimit/token_limit/limit/max, resetsAt/resets_at/reset_at, balance/credits/remaining.
@MainActor
final class AIUsageService: ObservableObject {
    static let shared = AIUsageService()
    @Published var lastScan = Date()

    private var sync: SyncManager?
    private var timer: Timer?

    private struct Candidate {
        let provider: String
        let paths: [String]
    }

    private func candidates() -> [Candidate] {
        let home = NSHomeDirectory()
        return [
            Candidate(provider: "codex", paths: [
                "\(home)/.codex/usage.json", "\(home)/.codex/limits.json", "\(home)/.codex/rate-limits.json",
            ]),
            Candidate(provider: "claude-code", paths: [
                "\(home)/.claude/usage.json", "\(home)/.claude/limits.json", "\(home)/.claude/stats.json",
            ]),
            Candidate(provider: "opencode-go", paths: [
                "\(home)/.local/share/opencode/usage.json", "\(home)/.local/share/opencode-go/usage.json",
            ]),
        ]
    }

    func start(sync: SyncManager) {
        self.sync = sync
        scan()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scan() }
        }
    }

    func scan() {
        guard let sync else { return }
        lastScan = Date()
        for c in candidates() {
            for path in c.paths {
                guard let data = FileManager.default.contents(atPath: path),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                if let parsed = parse(obj, provider: c.provider) {
                    let id = "ai-\(c.provider)-\(sync.deviceId)"
                    // Only push when something changed meaningfully.
                    if let existing = sync.store.records(kind: "ai_usage").first(where: { $0.id == id }),
                       existing.data["percentUsed"] as? Double == parsed["percentUsed"] as? Double,
                       existing.data["tokensUsed"] as? Int == parsed["tokensUsed"] as? Int {
                        continue
                    }
                    sync.save(kind: "ai_usage", id: id, data: parsed)
                    break
                }
            }
        }
    }

    private func number(_ obj: [String: Any], _ keys: [String]) -> Double? {
        for k in keys {
            if let v = obj[k] as? NSNumber { return v.doubleValue }
            if let s = obj[k] as? String, let v = Double(s) { return v }
        }
        return nil
    }

    private func parse(_ obj: [String: Any], provider: String) -> [String: Any]? {
        let percent = number(obj, ["percentUsed", "percent_used", "used_percent", "utilization", "pct"])
        let used = number(obj, ["tokensUsed", "tokens_used", "used_tokens", "total_tokens"])
        let limit = number(obj, ["tokenLimit", "token_limit", "limit", "max_tokens", "max"])
        guard percent != nil || used != nil else { return nil }
        var out: [String: Any] = ["provider": provider]
        if let p = obj["plan"] as? String ?? obj["tier"] as? String ?? obj["subscription"] as? String { out["plan"] = p }
        if let u = used { out["tokensUsed"] = Int(u) }
        if let l = limit { out["tokenLimit"] = Int(l) }
        if let p = percent {
            out["percentUsed"] = p
        } else if let u = used, let l = limit, l > 0 {
            out["percentUsed"] = (u / l * 100).rounded()
        }
        if var reset = number(obj, ["resetsAt", "resets_at", "reset_at", "reset"]) {
            if reset < 100_000_000_000 { reset *= 1000 }
            out["resetsAt"] = Int64(reset)
        }
        if let bal = number(obj, ["balance", "credits", "remaining", "credit_balance"]) {
            out["balance"] = bal
            out["currency"] = (obj["currency"] as? String) ?? "USD"
        }
        return out
    }
}
