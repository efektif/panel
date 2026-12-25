import PanelCore
import SwiftUI

struct ServerPage: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Segments(model.serverSection) { model.serverSection = $0 }
                Spacer()
                if model.serverSection == .server, let at = model.sync.serverStateAt {
                    Text(model.sync.link == .online ? (model.sync.serverState["hostname"] as? String ?? "") : "As of \(at.formatted(date: .omitted, time: .shortened))")
                        .font(.body13).foregroundStyle(Ink.dim).lineLimit(1)
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch model.serverSection {
                    case .server: ServerView(sync: model.sync, now: model.now)
                    case .mac: ThisMacView()
                    case .usage: UsageView(sync: model.sync)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .task(id: model.serverSection) { if model.serverSection == .usage { await model.sync.refreshUsage() } }
    }
}

private struct ServerView: View {
    @ObservedObject var sync: SyncManager
    let now: Int64

    private func n(_ key: String) -> Double { (sync.serverState[key] as? NSNumber)?.doubleValue ?? 0 }

    var body: some View {
        if sync.serverStateAt == nil {
            EmptyNote(sync.link == .online ? "Reading the server…" : "Server readings appear once it is reachable.")
        } else {
            readings.opacity(sync.link == .online ? 1 : 0.75)
        }

        SectionTitle("Alerts").padding(.top, 4)
        if sync.notices.isEmpty { Text("No alerts.").font(.body13).foregroundStyle(Ink.dim) }
        ForEach(sync.notices.prefix(5)) { notice in
            let raised = notice.level != "info"
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    if raised { Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.level(notice.level)) }
                    Text(notice.title).font(raised ? .strong13 : .body13).foregroundStyle(Ink.text)
                    Spacer()
                    Text(Format.ago(notice.createdAt, now: now)).font(.small11).foregroundStyle(Ink.dim)
                }
                if !notice.body.isEmpty { Text(notice.body).font(.body13).foregroundStyle(Ink.dim).lineLimit(3) }
            }
            .accessibilityElement(children: .combine)
        }

        let processes = (sync.serverState["topProcesses"] as? [[String: Any]] ?? []).prefix(5)
        if !processes.isEmpty {
            SectionTitle("Busiest processes").padding(.top, 4)
            ForEach(Array(processes.enumerated()), id: \.offset) { _, process in
                Figure(label: process["name"] as? String ?? "", value: String(format: "CPU %.1f%%   Mem %.1f%%", (process["cpu"] as? NSNumber)?.doubleValue ?? 0, (process["mem"] as? NSNumber)?.doubleValue ?? 0))
            }
        }
        let sources = ranked(sync.serverState["connByIp"], 5)
        if !sources.isEmpty {
            SectionTitle("Connections by address").padding(.top, 4)
            ForEach(sources, id: \.name) { Figure(label: $0.name, value: "\($0.value)") }
        }
    }

    private var readings: some View {
        VStack(spacing: 10) {
            Meter(label: "CPU", value: n("cpuPercent"), detail: String(format: "load %.2f", n("load1")))
            Meter(label: "Memory", value: n("memPercent"))
            Meter(label: "Disk", value: n("diskPercent"))
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], spacing: 5) {
                Figure(label: "Received", value: Format.bytes(n("netRxBytesPerSec")) + "/s")
                Figure(label: "Sent", value: Format.bytes(n("netTxBytesPerSec")) + "/s")
                Figure(label: "Connections", value: "\(Int(n("tcpEstablished")))")
                Figure(label: "Half-open", value: "\(Int(n("tcpSynRecv")))", raised: n("tcpSynRecv") >= 100)
                Figure(label: "SSH failures/min", value: "\(Int(n("sshFailuresLastMinute")))", raised: n("sshFailuresLastMinute") >= 20)
                Figure(label: "Up", value: Format.uptime(Int(n("uptimeSeconds"))))
                if sync.serverState["httpRequestsPerSec"] is NSNumber { Figure(label: "Requests", value: String(format: "%.1f/s", n("httpRequestsPerSec"))) }
            }
        }
    }
}

private func ranked(_ map: Any?, _ count: Int) -> [(name: String, value: Int)] {
    (map as? [String: Any] ?? [:]).map { (name: $0.key, value: ($0.value as? NSNumber)?.intValue ?? 0) }
        .sorted { ($0.value, $1.name) > ($1.value, $0.name) }.prefix(count).map { $0 }
}

private struct ThisMacView: View {
    @ObservedObject private var stats = SystemStatsService.shared
    @ObservedObject private var usage = UsageService.shared

    var body: some View {
        let s = stats.snapshot
        Meter(label: "CPU", value: s.cpuPercent)
        if let gpu = s.gpuPercent { Meter(label: "GPU", value: gpu) }
        Meter(label: "Memory", value: s.memPercent)
        Meter(label: "Disk", value: s.diskPercent)
        Figure(label: "Received", value: Format.bytes(s.netRxPerSec) + "/s")
        Figure(label: "Sent", value: Format.bytes(s.netTxPerSec) + "/s")
        if let battery = s.batteryPercent {
            Figure(label: "Battery", value: "\(Int(battery.rounded()))%" + (s.batteryCharging ? ", charging" : ""), raised: battery < 15 && !s.batteryCharging)
        }
        Figure(label: "Active today", value: Format.duration(usage.today.activeSeconds))
    }
}

private struct UsageView: View {
    @ObservedObject var sync: SyncManager

    private struct Day: Identifiable {
        let id: String
        let name: String
        let hours: Double
    }

    private var days: [Day] {
        let hours = sync.usageSummary["activeHours"] as? [String: Any] ?? [:]
        return (0..<7).reversed().compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: Date()) else { return nil }
            let key = UsageService.dateString(date)
            return Day(id: key, name: date.formatted(.dateTime.weekday(.abbreviated)), hours: (hours[key] as? NSNumber)?.doubleValue ?? 0)
        }
    }

    var body: some View {
        SectionTitle("Active hours, all devices")
        let most = max(1, days.map(\.hours).max() ?? 1)
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(days) { day in
                VStack(spacing: 3) {
                    Text(String(format: "%.1f", day.hours)).foregroundStyle(Ink.text)
                    Rectangle().fill(Ink.dim).frame(height: max(1, 64 * day.hours / most))
                    Text(day.name).foregroundStyle(Ink.dim)
                }
                .font(.small11)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(height: 100, alignment: .bottom)

        let plans = sync.usageSummary["ai"] as? [[String: Any]] ?? []
        if !plans.isEmpty {
            SectionTitle("AI plans").padding(.top, 4)
            ForEach(Array(plans.enumerated()), id: \.offset) { _, plan in aiPlan(plan) }
        }
        let apps = ranked(sync.usageSummary["apps"], 5)
        if !apps.isEmpty {
            SectionTitle("Top apps, 7 days").padding(.top, 4)
            ForEach(apps, id: \.name) { Figure(label: Format.appName($0.name), value: Format.duration($0.value)) }
        }
        let games = ranked(sync.usageSummary["games"], 4)
        if !games.isEmpty {
            SectionTitle("Games, 7 days").padding(.top, 4)
            ForEach(games, id: \.name) { Figure(label: Format.appName($0.name), value: Format.duration($0.value)) }
        }
    }

    @ViewBuilder private func aiPlan(_ plan: [String: Any]) -> some View {
        let name = [plan["provider"] as? String ?? "AI", plan["plan"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        if let used = (plan["percentUsed"] as? NSNumber)?.doubleValue {
            let reset = (plan["resetsAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            Meter(label: name, value: used, detail: reset.map { "resets \($0.formatted(.dateTime.weekday(.abbreviated).hour().minute()))" } ?? "")
        } else if let balance = (plan["balance"] as? NSNumber)?.doubleValue {
            Figure(label: name, value: String(format: "$%.2f left", balance))
        }
    }
}
