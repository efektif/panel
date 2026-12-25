import AppKit
import PanelCore
import SwiftUI

struct RootView: View {
    @ObservedObject var model: PanelModel
    @Environment(\.accessibilityReduceTransparency) private var solid
    @State private var dropping = false

    private var joined: Bool { model.geometry.attached(model.style) }

    private var outline: UnevenRoundedRectangle {
        let bottom: CGFloat = model.expanded ? 20 : 12
        let top: CGFloat = joined ? 0 : model.expanded ? 20 : 14
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: joined ? bottom : top, bottomTrailingRadius: joined ? bottom : top, topTrailingRadius: top, style: .continuous)
    }

    var body: some View {
        Group {
            if model.expanded {
                ExpandedView(model: model).padding(.top, joined ? model.geometry.topInset : 0)
            } else {
                Button { model.open() } label: { RestingView(model: model).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Panel")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { surface }
        .clipShape(outline)
        .overlay {
            if dropping { outline.stroke(Ink.text, lineWidth: 2) }
            else if model.style != .minimal || model.expanded { outline.stroke(Ink.line, lineWidth: 1) }
        }
        .environment(\.colorScheme, .dark)
        .onHover { model.hoverChanged($0) }
        // Files can be dropped on the panel in any state.
        .dropDestination(for: URL.self) { urls, _ in
            let files = urls.filter(\.isFileURL)
            if !files.isEmpty { model.workspace.upload(files) }
            return !files.isEmpty
        } isTargeted: { over in
            dropping = over
            if over { model.dragEntered() }
        }
    }

    @ViewBuilder private var surface: some View {
        if model.style == .glass && !solid {
            // Dark enough that text keeps its contrast over a white window.
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.62)
            }
        } else { Color.black }
    }
}

/// The closed panel: one glyph and, at most, a few words.
struct RestingView: View {
    @ObservedObject var model: PanelModel

    private var glyph: String {
        switch model.live {
        case .none: return ""
        case .music: return "music.note"
        case .prayer: return "moon.stars"
        case .alert: return "exclamationmark.circle"
        case .focus: return model.workspace.timer.state.running ? (model.workspace.timer.state.mode == .focus ? "timer" : "cup.and.saucer") : "pause.fill"
        }
    }

    private var words: String {
        switch model.live {
        case .none: return ""
        case .music: return model.style == .minimal ? "" : Format.oneLine(model.media.track.title)
        case .prayer: return model.nextPrayer.map { "\($0.label) \(Format.until($0.at - model.now))" } ?? ""
        case .alert: return model.geometry.attached(model.style) ? "\(model.alerts.count)" : model.alerts.count == 1 ? "1 alert" : "\(model.alerts.count) alerts"
        case .focus: return Format.clock(model.workspace.focusSeconds)
        }
    }

    private var ink: Color { model.live == .alert ? Ink.level(model.alerts.contains { $0.level == "alert" } ? "alert" : "warn") : Ink.text }

    var body: some View {
        Group {
            if model.geometry.attached(model.style) {
                let side = DesktopGeometry.side(model.live)
                HStack(spacing: model.geometry.notchWidth) {
                    Image(systemName: glyph).frame(width: side)
                    // A title has no room beside the notch.
                    Text(model.live == .music ? "" : words).frame(width: side)
                }
                .opacity(side > 0 ? 1 : 0)
            } else if model.live == .none {
                Capsule().fill(Ink.dim).frame(width: 18, height: 4)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: glyph)
                    if !words.isEmpty { Text(words) }
                }
                .padding(.horizontal, 12)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .monospacedDigit()
        .lineLimit(1)
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityValue(words)
    }
}

struct ExpandedView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(PanelPage.allCases) { page in TabButton(page: page, chosen: page == model.page) { model.page = page } }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)

            Group {
                switch model.page {
                case .today: TodayPage(model: model)
                case .focus: FocusPage(model: model)
                case .music: MusicPage(model: model)
                case .tasks: TasksPage(model: model)
                case .clips: ClipsPage(model: model)
                case .server: ServerPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 18)
            .padding(.top, 12)

            FooterView(model: model)
        }
    }
}

private struct TabButton: View {
    let page: PanelPage
    let chosen: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(page.rawValue)
                .font(.system(size: 13, weight: chosen ? .semibold : .regular))
                .foregroundStyle(chosen || hovering ? Ink.text : Ink.dim)
                .frame(maxWidth: .infinity, minHeight: 30)
                .overlay(alignment: .bottom) { Rectangle().fill(chosen ? Ink.text : .clear).frame(height: 2).padding(.horizontal, 8) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Sync state, or what just happened.
private struct FooterView: View {
    @ObservedObject var model: PanelModel

    private var status: String {
        if !model.workspace.flash.isEmpty { return model.workspace.flash }
        switch model.sync.link {
        case .online: return model.sync.lastSync.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Syncing…"
        case .connecting: return "Connecting…"
        case .offline: return "Offline. Changes are kept here."
        case .unauthorized: return "Token refused"
        case .setup: return "Not connected to a server"
        }
    }

    var body: some View {
        let link = model.sync.link
        let quiet = model.workspace.flash.isEmpty
        HStack(spacing: 8) {
            Text(status).foregroundStyle(quiet && (link == .online || link == .connecting) ? Ink.dim : Ink.text).lineLimit(1)
            Spacer(minLength: 8)
            if model.workspace.undo != nil { PanelButton("Undo") { model.workspace.undoRemove() } }
            else if quiet && link == .offline { PanelButton("Retry now") { model.sync.retryNow() } }
            else if quiet && (link == .setup || link == .unauthorized) && model.page != .settings { PanelButton("Connect") { model.page = .settings } }
            else if quiet { Text(model.hint).foregroundStyle(Ink.dim).lineLimit(1) }
        }
        .font(.small11)
        .frame(height: 28)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }
}
