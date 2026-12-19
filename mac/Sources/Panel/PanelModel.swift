import AppKit
import SwiftUI

enum PanelPage: String, CaseIterable, Identifiable {
    case nowPlaying = "Now Playing"
    case today = "Today"
    case tasks = "Tasks"
    case notes = "Notes"
    case focus = "Focus"
    case usage = "Usage"
    case system = "System"
    case server = "Server"
    case shelf = "Shelf"
    case settings = "Settings"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .nowPlaying: return "play.circle.fill"
        case .today: return "calendar"
        case .tasks: return "checklist"
        case .notes: return "note.text"
        case .focus: return "timer"
        case .usage: return "chart.bar.fill"
        case .system: return "cpu"
        case .server: return "server.rack"
        case .shelf: return "tray.and.arrow.down"
        case .settings: return "gearshape"
        }
    }
}

@MainActor
final class PanelModel: ObservableObject {
    @Published var expanded = false
    @Published var pinned = false
    @Published var page: PanelPage = .nowPlaying
    @Published var geometry = DesktopGeometry()
    @Published var focusRemaining: Int = 0
    @Published var focusRunning = false
    @Published var focusLabel = "Focus"
    @Published var nowPlayingTitle = ""
    @Published var nowPlayingArtist = ""
    @Published var nowPlayingPlaying = false
    @Published var nowPlayingSource = ""
    @Published var nowPlayingArtwork: NSImage?
    @Published var nowPlayingPosition: Double = 0
    @Published var nowPlayingDuration: Double = 0

    let store: Store
    let sync: SyncManager

    private var hoverTask: Task<Void, Never>?
    private var hovered = false

    init(store: Store, sync: SyncManager) {
        self.store = store
        self.sync = sync
    }

    var unseenNotices: Int { store.unseenNoticeCount() }
    var latestAlert: Notice? { sync.notices.first { $0.level == "alert" || $0.level == "warn" } }
    var hasServerAlert: Bool { sync.notices.prefix(3).contains { $0.level == "alert" } }

    // MARK: expand / collapse

    func hoverChanged(_ hovering: Bool) {
        hovered = hovering
        hoverTask?.cancel()
        if hovering {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run { self?.expand() }
            }
        } else if !pinned {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if self?.hovered == false && self?.pinned == false { self?.collapse() }
                }
            }
        }
    }

    func togglePinned() {
        if expanded && pinned {
            pinned = false
            collapse()
        } else {
            pinned = true
            expand()
        }
    }

    func expand() {
        expanded = true
    }

    func collapse() {
        expanded = false
        pinned = false
    }

    func collapseIfNotPinned() {
        if !pinned { collapse() }
    }

    // MARK: focus timer persistence (state synced as `setting`)

    func loadFocusState() {
        let records = store.records(kind: "setting")
        guard let rec = records.first(where: { $0.id == "focus-state" }),
              let remaining = rec.data["remaining"] as? Int,
              let endsAt = (rec.data["endsAt"] as? NSNumber)?.doubleValue else { return }
        focusLabel = (rec.data["label"] as? String) ?? "Focus"
        focusRunning = (rec.data["running"] as? Bool) ?? false
        if focusRunning {
            let left = Int(endsAt - Date().timeIntervalSince1970)
            focusRemaining = max(0, left)
            if focusRemaining == 0 {
                finishFocus()
            }
        } else {
            focusRemaining = remaining
        }
    }

    func startFocus(minutes: Int, label: String = "Focus") {
        focusLabel = label
        focusRunning = true
        let duration = max(1, minutes) * 60
        focusRemaining = duration
        persistFocus()
    }

    func pauseFocus() {
        focusRunning = false
        persistFocus()
    }

    func resumeFocus() {
        guard focusRemaining > 0 else { return }
        focusRunning = true
        persistFocus()
    }

    func resetFocus() {
        focusRunning = false
        focusRemaining = 0
        persistFocus()
    }

    func finishFocus() {
        focusRunning = false
        focusRemaining = 0
        sync.save(kind: "focus_session", data: [
            "startedAt": (sync.nowMs() - 1) as NSNumber,
            "duration": 0,
            "label": focusLabel,
            "completed": true,
        ])
        persistFocus()
        sendLocalNotification(title: "Focus complete", body: "\(focusLabel) done. Take a break.")
    }

    func persistFocus() {
        let endsAt = Date().timeIntervalSince1970 + Double(focusRemaining)
        let data: [String: Any] = [
            "remaining": focusRemaining,
            "endsAt": endsAt,
            "running": focusRunning,
            "label": focusLabel,
        ]
        // local-only update without forcing server roundtrip every tick
        let rec = SyncRecord(id: "focus-state", kind: "setting", updatedAt: sync.nowMs(), deleted: false, deviceId: sync.deviceId, data: data)
        store.upsert(rec, dirty: true)
    }

    func tickFocus() {
        guard focusRunning, focusRemaining > 0 else { return }
        focusRemaining -= 1
        if focusRemaining == 0 { finishFocus() }
    }

    func sendLocalNotification(title: String, body: String) {
        let n = UNUserNotificationCenter.current()
        n.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            n.add(req)
        }
    }
}

import UserNotifications
