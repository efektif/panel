import SwiftUI

struct FocusPage: View {
    @ObservedObject var model: PanelModel
    @State private var label = "Focus"
    @State private var customMinutes = 25

    var body: some View {
        VStack(spacing: 14) {
            PageHeader(title: "Focus", subtitle: model.focusLabel)
            Spacer(minLength: 4)
            Text(formatClock(model.focusRemaining))
                .font(.system(size: 52, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
            Text(model.focusRunning ? "Running — stays in the pill when collapsed" : (model.focusRemaining > 0 ? "Paused" : "Pick a length and start"))
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.5))

            HStack(spacing: 8) {
                ForEach([15, 25, 50], id: \.self) { m in
                    Button("\(m) min") {
                        model.startFocus(minutes: m, label: label)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                    .foregroundStyle(.white)
                }
            }

            HStack(spacing: 8) {
                TextField("Label", text: $label)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .padding(7)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
                if model.focusRunning {
                    Button("Pause") { model.pauseFocus() }.buttonStyle(.bordered).controlSize(.small)
                } else if model.focusRemaining > 0 {
                    Button("Resume") { model.resumeFocus() }.buttonStyle(.borderedProminent).controlSize(.small)
                }
                if model.focusRemaining > 0 || model.focusRunning {
                    Button("Reset") { model.resetFocus() }.buttonStyle(.bordered).controlSize(.small)
                }
            }
            .padding(.horizontal, 36)

            HStack(spacing: 4) {
                Text("Today:").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                Text("\(completedToday) session\(completedToday == 1 ? "" : "s")").font(.system(size: 10)).foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var completedToday: Int {
        let start = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 * 1000
        return model.store.records(kind: "focus_session").filter {
            let s = ($0.data["startedAt"] as? NSNumber)?.doubleValue ?? 0
            return s >= start && (($0.data["completed"] as? Bool) ?? false)
        }.count
    }
}
