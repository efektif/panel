import AppKit
import SwiftUI
import Combine

struct PanelBackground: Shape {
    let hasNotch: Bool
    let expanded: Bool
    let isPill: Bool

    func path(in rect: CGRect) -> Path {
        let topRadius: CGFloat = hasNotch && expanded ? 0 : (expanded ? 22 : (isPill ? 14 : 16))
        let bottomRadius: CGFloat = expanded ? 22 : 16
        return UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        ).path(in: rect)
    }
}

struct RootView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let geo = model.geometry
        Group {
            if model.expanded {
                ExpandedView(model: model)
                    .padding(.top, geo.hasNotch ? geo.topInset : 0)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                RestingView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(
            PanelBackground(hasNotch: geo.hasNotch, expanded: model.expanded, isPill: geo.hasNotch)
                .fill(Color.black)
        )
        .clipShape(
            PanelBackground(hasNotch: geo.hasNotch, expanded: model.expanded, isPill: geo.hasNotch)
        )
        .overlay(
            PanelBackground(hasNotch: geo.hasNotch, expanded: model.expanded, isPill: geo.hasNotch)
                .stroke(Color.white.opacity(model.expanded ? 0.10 : 0.06), lineWidth: 0.5)
        )
        .contentShape(Rectangle())
        .onHover { model.hoverChanged($0) }
        .onTapGesture { model.togglePinned() }
    }
}

struct RestingView: View {
    @ObservedObject var model: PanelModel

    var body: some View {
        let geo = model.geometry
        if geo.hasNotch {
            let side = (geo.windowFrame(expanded: false).width - geo.notchWidth) / 2
            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    if model.nowPlayingPlaying {
                        Image(systemName: "waveform")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.85))
                            .symbolEffect(.variableColor.iterative, options: .repeating)
                    }
                    if model.hasServerAlert {
                        Circle().fill(Color.red).frame(width: 6, height: 6)
                    }
                }
                .frame(width: side, alignment: .center)

                Spacer(minLength: geo.notchWidth).frame(width: geo.notchWidth)

                HStack(spacing: 4) {
                    if model.focusRunning {
                        Text(focusClock)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.9))
                    } else if !model.latestAlertTitle.isEmpty {
                        Image(systemName: "bell.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(model.hasServerAlert ? Color.red : Color.orange)
                    }
                }
                .frame(width: side, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(spacing: 6) {
                if model.nowPlayingPlaying {
                    Image(systemName: "waveform")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                if model.focusRunning {
                    Text(focusClock)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                } else if !model.nowPlayingTitle.isEmpty {
                    Text(model.nowPlayingTitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Text("Panel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                }
                if model.hasServerAlert {
                    Circle().fill(Color.red).frame(width: 6, height: 6)
                } else if model.latestAlert != nil {
                    Circle().fill(Color.orange).frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var focusClock: String {
        let m = model.focusRemaining / 60
        let s = model.focusRemaining % 60
        return String(format: "%d:%02d", m, s)
    }
}

extension PanelModel {
    var latestAlertTitle: String { sync.notices.first?.title ?? "" }
}

struct ExpandedView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var sync: SyncManager

    init(model: PanelModel) {
        self.model = model
        self.sync = model.sync
    }

    var body: some View {
        VStack(spacing: 0) {
            tabBar
            Divider().overlay(Color.white.opacity(0.08))
            pageContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(PanelPage.allCases) { page in
                    Button {
                        model.page = page
                    } label: {
                        VStack(spacing: 3) {
                            Image(systemName: page.symbol)
                                .font(.system(size: 13, weight: .medium))
                            Text(page.rawValue)
                                .font(.system(size: 9, weight: .medium))
                        }
                        .frame(width: 44, height: 42)
                        .foregroundStyle(model.page == page ? Color.white : Color.white.opacity(0.55))
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(model.page == page ? Color.white.opacity(0.14) : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch model.page {
        case .nowPlaying: NowPlayingPage(model: model)
        case .today: TodayPage(model: model)
        case .tasks: TasksPage(model: model)
        case .notes: NotesPage(model: model)
        case .focus: FocusPage(model: model)
        case .usage: UsagePage(model: model)
        case .system: SystemPage(model: model)
        case .server: ServerPage(model: model)
        case .shelf: ShelfPage(model: model)
        case .settings: SettingsPage(model: model)
        }
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(sync.connected ? Color.green : (sync.lastError == nil ? Color.yellow : Color.red))
                .frame(width: 6, height: 6)
            Text(sync.connected ? "Synced" : (sync.lastError ?? "Connecting…"))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
            Spacer()
            if let ts = sync.lastSync {
                Text(ts.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Button {
                model.collapse()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
