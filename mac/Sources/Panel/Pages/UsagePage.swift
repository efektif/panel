import SwiftUI

struct UsagePage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var sync: SyncManager
    @ObservedObject var usage = UsageService.shared

    init(model: PanelModel) {
        self.model = model
        self.sync = model.sync
    }

    private var summary: [String: Any] { sync.usageSummary }
    private var activeHours: [(String, Double)] {
        let dict = (summary["activeHours"] as? [String: Any]) ?? [:]
        return dict.compactMap { k, v in (v as? NSNumber).map { (k, $0.doubleValue) } }.sorted { $0.0 < $1.0 }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: "Usage", subtitle: "last 7 days · all devices", action: {
                    Task { await sync.refreshUsage() }
                })

                HStack(spacing: 8) {
                    stat("Today active", formatDuration(usage.today.activeSeconds))
                    stat("7-day hours", String(format: "%.1f h", activeHours.reduce(0) { $0 + $1.1 }))
                    stat("Games", formatDuration(totalGameSeconds))
                }
                .padding(.horizontal, 14)

                if activeHours.isEmpty {
                    Text("No synced usage yet. This Mac contributes daily.")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.45)).padding(.horizontal, 14)
                } else {
                    barChart
                }

                aiSection
                gamesSection
                appsSection
            }
            .padding(.bottom, 10)
        }
        .onAppear {
            Task { await sync.refreshUsage() }
        }
    }

    private var totalGameSeconds: Int {
        let dict = (summary["games"] as? [String: Any]) ?? [:]
        return dict.values.reduce(0) { $0 + ((($1 as? NSNumber)?.intValue) ?? 0) }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(.white)
            Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
    }

    private var barChart: some View {
        let maxVal = max(activeHours.map(\.1).max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Active hours").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(activeHours, id: \.0) { day, hours in
                    VStack(spacing: 4) {
                        Text(String(format: "%.1f", hours))
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(height: max(4, CGFloat(hours / maxVal) * 70))
                        Text(String(day.suffix(5)))
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        }
        .padding(.horizontal, 14)
    }

    private var aiPlans: [[String: Any]] {
        if let ai = summary["ai"] as? [[String: Any]], !ai.isEmpty { return ai }
        return sync.store.records(kind: "ai_usage").map { rec in
            var d = rec.data
            if d["provider"] == nil { d["provider"] = "ai" }
            return d
        }
    }

    private var aiSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("AI plans").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if aiPlans.isEmpty {
                Text("No AI usage files found (~/.codex, ~/.claude, ~/.local/share/opencode).")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(Array(aiPlans.enumerated()), id: \.offset) { _, plan in
                    aiCard(plan)
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func aiCard(_ plan: [String: Any]) -> some View {
        let provider = (plan["provider"] as? String) ?? "ai"
        let pct = (plan["percentUsed"] as? NSNumber)?.doubleValue
        let used = (plan["tokensUsed"] as? NSNumber)?.intValue
        let limit = (plan["tokenLimit"] as? NSNumber)?.intValue
        let reset = (plan["resetsAt"] as? NSNumber)?.doubleValue
        let balance = (plan["balance"] as? NSNumber)?.doubleValue
        let color: Color = (pct ?? 0) >= 90 ? .red : ((pct ?? 0) >= 75 ? .orange : .green)
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(provider).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                if let p = plan["plan"] as? String {
                    Text(p).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.white.opacity(0.1)))
                }
                Spacer()
                if let pct {
                    Text(String(format: "%.0f%%", pct)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(color)
                } else if let bal = balance {
                    Text(String(format: "$%.2f", bal)).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                }
            }
            if let pct {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.1))
                        Capsule().fill(color).frame(width: max(2, geo.size.width * CGFloat(min(max(pct, 0), 100) / 100)))
                    }
                }
                .frame(height: 5)
            }
            HStack {
                if let used, let limit {
                    Text("\(used.formatted()) / \(limit.formatted()) tokens").font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                if let reset {
                    Text("resets \(Date(timeIntervalSince1970: reset / 1000).formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
    }

    private var gamesSection: some View {
        let dict = (summary["games"] as? [String: Any]) ?? [:]
        let sessions = (summary["gameSessionCount"] as? NSNumber)?.intValue ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            Text("Games").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if dict.isEmpty {
                Text("No game sessions tracked yet.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(dict.sorted { ($0.value as? Int ?? 0) > ($1.value as? Int ?? 0) }, id: \.key) { key, value in
                    HStack {
                        Text(shortAppName(key)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text(formatDuration((value as? Int) ?? 0)).font(.system(size: 10, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Text("\(sessions) session\(sessions == 1 ? "" : "s")").font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private var appsSection: some View {
        let dict = (summary["apps"] as? [String: Any]) ?? [:]
        let top = dict.sorted { ((($0.value as? NSNumber)?.intValue) ?? 0) > ((($1.value as? NSNumber)?.intValue) ?? 0) }.prefix(6)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Top apps").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if top.isEmpty {
                Text("App time appears after a day of use.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(Array(top), id: \.key) { key, value in
                    HStack {
                        Text(shortAppName(key)).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                        Spacer()
                        Text(formatDuration((value as? NSNumber)?.intValue ?? 0)).font(.system(size: 10, design: .rounded)).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private func shortAppName(_ id: String) -> String {
        if let dot = id.lastIndex(of: ".") { return String(id[id.index(after: dot)...]) }
        return id
    }
}
