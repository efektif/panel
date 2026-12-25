import PanelCore
import SwiftUI

struct FocusPage: View {
    @ObservedObject var model: PanelModel

    private var workspace: Workspace { model.workspace }

    private var lengths: [Int] {
        switch model.focusMode {
        case .shortBreak: return [3, 5, 10]
        case .longBreak: return [15, 20, 30]
        default: return [15, 25, 50]
        }
    }

    var body: some View {
        let state = workspace.timer.state
        let shown = state.active ? workspace.focusSeconds : model.focusLength
        VStack(spacing: 14) {
            Segments(options: FocusMode.choices.map { (value: $0, label: $0.label) }, chosen: state.active ? state.mode : model.focusMode) { model.focusMode = $0 }
                .disabled(state.active)
            Spacer()
            Text(Format.clock(shown))
                .font(.system(size: 72, weight: .semibold)).monospacedDigit().foregroundStyle(Ink.text)
                .accessibilityLabel("Time left")
                .accessibilityValue(Format.clock(shown))
            ProgressLine(value: state.active && state.durationSeconds > 0 ? 1 - Double(shown) / Double(state.durationSeconds) : 0).frame(width: 240)

            // One slot for lengths or state, so starting does not move the buttons.
            ZStack {
                if !state.active {
                    Segments(options: lengths.map { (value: $0 * 60, label: "\($0) min") }, chosen: model.focusLength) { model.focusLength = $0 }
                } else {
                    Text([state.running ? "" : "Paused", workspace.timer.isLocal ? "Offline: this timer runs on this Mac only" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.body13).foregroundStyle(Ink.dim)
                }
            }
            .frame(height: 28)

            HStack(spacing: 8) {
                PanelButton(state.running ? "Pause" : state.active ? "Resume" : model.focusMode == .focus ? "Start focus" : "Start break", primary: true) { model.startOrPause() }
                if state.active {
                    PanelButton("Finish now") { workspace.perform(.complete) }
                    PanelButton("Reset timer") { workspace.perform(.reset) }
                }
            }
            Spacer()
            Rule()
            HStack(spacing: 4) {
                Text(state.sessionsToday == 1 ? "1 session today" : "\(state.sessionsToday) sessions today").foregroundStyle(Ink.text)
                Spacer()
                Text("Daily goal").foregroundStyle(Ink.dim)
                IconButton("minus", "Lower the goal") { workspace.perform(.setGoal(state.dailyGoal - 1)) }.disabled(!workspace.online || state.dailyGoal <= 1)
                Text("\(state.dailyGoal)").foregroundStyle(Ink.text).frame(width: 26)
                IconButton("plus", "Raise the goal") { workspace.perform(.setGoal(state.dailyGoal + 1)) }.disabled(!workspace.online || state.dailyGoal >= 100)
            }
            .font(.body13)
            .monospacedDigit()
        }
    }
}

struct ProgressLine: View {
    let value: Double
    var body: some View {
        GeometryReader { box in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.track)
                Capsule().fill(Ink.text).frame(width: box.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}
