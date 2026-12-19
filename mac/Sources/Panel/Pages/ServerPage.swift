import SwiftUI

struct ServerPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var sync: SyncManager

    init(model: PanelModel) {
        self.model = model
        self.sync = model.sync
    }

    private var s: [String: Any] { sync.serverState }
    private func num(_ key: String) -> Double { (s[key] as? NSNumber)?.doubleValue ?? 0 }
    private func int(_ key: String) -> Int { (s[key] as? NSNumber)?.intValue ?? 0 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: "Server", subtitle: (s["hostname"] as? String) ?? "ubuntu-server", action: {
                    Task { await sync.refreshServerState() }
                })

                VStack(spacing: 9) {
                    MeterRow(label: "CPU", value: num("cpuPercent"), detail: String(format: "%.0f%% · load %.2f", num("cpuPercent"), num("load1")), color: .blue)
                    MeterRow(label: "Memory", value: num("memPercent"), detail: String(format: "%.0f%%", num("memPercent")), color: .purple)
                    MeterRow(label: "Disk", value: num("diskPercent"), detail: String(format: "%.0f%%", num("diskPercent")), color: .orange)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    infoCard("Inbound", formatBytes(num("netRxBytesPerSec")) + "/s", "arrow.down.circle")
                    infoCard("Outbound", formatBytes(num("netTxBytesPerSec")) + "/s", "arrow.up.circle")
                    infoCard("SSH fails / min", "\(int("sshFailuresLastMinute"))", "exclamationmark.triangle", warn: int("sshFailuresLastMinute") > 5)
                }
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    infoCard("TCP est.", "\(int("tcpEstablished"))", "network")
                    infoCard("SYN recv", "\(int("tcpSynRecv"))", "bolt.horizontal")
                    infoCard("Sockets", "\(int("sockets"))", "circle.hexagongrid")
                }
                .padding(.horizontal, 14)

                if let rps = (s["httpRequestsPerSec"] as? NSNumber)?.doubleValue {
                    HStack(spacing: 8) {
                        infoCard("HTTP req/s", String(format: "%.1f", rps), "globe")
                        infoCard("Status mix", statusMix, "list.number")
                    }
                    .padding(.horizontal, 14)
                }

                connByIp
                tailscale
                topProcesses
                recentNotices
            }
            .padding(.bottom, 10)
        }
        .onAppear {
            Task { await sync.refreshServerState() }
        }
    }

    private var statusMix: String {
        let mix = (s["httpStatusMix"] as? [String: Any]) ?? [:]
        return mix.sorted { $0.key < $1.key }.map { "\($0.key): \(($0.value as? NSNumber)?.intValue ?? 0)" }.joined(separator: " ")
    }

    private var connByIp: some View {
        let conns = ((s["connByIp"] as? [String: Any]) ?? [:])
            .compactMap { k, v in (v as? NSNumber).map { (k, $0.intValue) } }
            .sorted { $0.1 > $1.1 }
            .prefix(6)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Connections by source IP").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if conns.isEmpty {
                Text("No remote connections right now.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(Array(conns), id: \.0) { ip, count in
                    HStack {
                        Text(ip).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Text("\(count)").font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private var tailscale: some View {
        let peers = (s["tailscalePeers"] as? [String]) ?? []
        return VStack(alignment: .leading, spacing: 4) {
            Text("Tailscale peers").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            Text(peers.isEmpty ? "none reported" : peers.joined(separator: ", "))
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private var topProcesses: some View {
        let procs = (s["topProcesses"] as? [[String: Any]]) ?? []
        return VStack(alignment: .leading, spacing: 6) {
            Text("Top processes").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            ForEach(Array(procs.enumerated()), id: \.offset) { _, p in
                HStack {
                    Text((p["name"] as? String) ?? "?").font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    Spacer()
                    Text(String(format: "%.1f%% cpu · %.1f%% mem", (p["cpu"] as? NSNumber)?.doubleValue ?? 0, (p["mem"] as? NSNumber)?.doubleValue ?? 0))
                        .font(.system(size: 10, design: .rounded)).foregroundStyle(.white.opacity(0.5))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private var recentNotices: some View {
        let notices = sync.notices.prefix(5)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Recent notices").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
            if notices.isEmpty {
                Text("Quiet.").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            } else {
                ForEach(Array(notices)) { n in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Circle().fill(color(n.level)).frame(width: 6, height: 6)
                            Text(n.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                        }
                        Text(n.body).font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14)
    }

    private func color(_ level: String) -> Color {
        switch level {
        case "alert": return .red
        case "warn": return .orange
        default: return .blue
        }
    }

    private func infoCard(_ title: String, _ value: String, _ symbol: String, warn: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(warn ? Color.red : Color.white.opacity(0.5))
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
    }
}
