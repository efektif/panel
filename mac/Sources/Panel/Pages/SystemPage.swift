import SwiftUI

struct SystemPage: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var stats = SystemStatsService.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PageHeader(title: "This Mac", subtitle: stats.snapshot.hostname)
                VStack(spacing: 9) {
                    MeterRow(label: "CPU", value: stats.snapshot.cpuPercent, detail: String(format: "%.0f%%", stats.snapshot.cpuPercent), color: .blue)
                    MeterRow(label: "Memory", value: stats.snapshot.memPercent, detail: String(format: "%.0f%%", stats.snapshot.memPercent), color: .purple)
                    MeterRow(label: "Disk", value: stats.snapshot.diskPercent, detail: String(format: "%.0f%%", stats.snapshot.diskPercent), color: .orange)
                    if let gpu = stats.snapshot.gpuPercent {
                        MeterRow(label: "GPU", value: gpu, detail: String(format: "%.0f%%", gpu), color: .green)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
                .padding(.horizontal, 14)

                HStack(spacing: 8) {
                    infoCard("Network ↓", formatBytes(stats.snapshot.netRxPerSec) + "/s", "arrow.down")
                    infoCard("Network ↑", formatBytes(stats.snapshot.netTxPerSec) + "/s", "arrow.up")
                    if let bat = stats.snapshot.batteryPercent {
                        infoCard("Battery", String(format: "%.0f%%", bat) + (stats.snapshot.batteryCharging ? " ⚡" : ""), "battery.75")
                    }
                }
                .padding(.horizontal, 14)

                Text("Live from macOS counters. Sampled every 2s.")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.35)).padding(.horizontal, 14)
            }
            .padding(.bottom, 10)
        }
    }

    private func infoCard(_ title: String, _ value: String, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            Text(value).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
            Text(title).font(.system(size: 9)).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.06)))
    }
}
