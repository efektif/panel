import AppKit
import Combine
import Foundation
import PanelCore

struct UsageDayData {
    var date: String
    var activeSeconds: Int = 0
    var apps: [String: Int] = [:]
    var games: [String: Int] = [:]
    var gameSessions: [[String: Any]] = []

    var json: [String: Any] {
        [
            "date": date,
            "activeSeconds": activeSeconds,
            "apps": apps,
            "games": games,
            "gameSessions": gameSessions,
        ]
    }
}

/// Tracks active hours, per-app time and game sessions on this Mac, saved as `usage_day`.
@MainActor
final class UsageService: ObservableObject {
    static let shared = UsageService()
    @Published var today = UsageDayData(date: UsageService.dateString(Date()))

    private var sync: SyncManager?
    private var timer: Timer?
    private var saveCounter = 0
    private var currentGameSession: (app: String, startedAt: Int64)?
    private var loaded = false

    private init() {}

    static func dateString(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: d)
    }

    func start(sync: SyncManager) {
        self.sync = sync
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func tick() {
        guard sync != nil else { return }
        let todayStr = UsageService.dateString(Date())
        if today.date != todayStr {
            today = UsageDayData(date: todayStr)
            loaded = false
        }
        if !loaded { loadToday(); loaded = true }

        // Active = keyboard/mouse input within the last 60 seconds.
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .null)
        guard idle < 60 else { return }

        today.activeSeconds += 1
        let app = NSWorkspace.shared.frontmostApplication
        let key = app?.bundleIdentifier ?? app?.localizedName ?? "unknown"
        today.apps[key, default: 0] += 1

        if isGame(app) {
            today.games[key, default: 0] += 1
            if currentGameSession?.app != key {
                closeGameSession()
                currentGameSession = (key, nowMs())
            }
        } else if currentGameSession?.app != key {
            closeGameSession()
        }

        saveCounter += 1
        if saveCounter >= 15 {
            saveCounter = 0
            persist()
        }
    }

    private func closeGameSession() {
        guard let session = currentGameSession else { return }
        let seconds = Int((Date().timeIntervalSince1970 * 1000 - Double(session.startedAt)) / 1000)
        if seconds >= 5 {
            today.gameSessions.append(["app": session.app, "startedAt": session.startedAt, "seconds": seconds])
            if today.gameSessions.count > 100 { today.gameSessions.removeFirst(today.gameSessions.count - 100) }
        }
        currentGameSession = nil
    }

    private func loadToday() {
        guard let sync else { return }
        let id = "usage-mac-\(today.date)-\(sync.deviceId)"
        if let rec = sync.store.records(kind: "usage_day").first(where: { $0.id == id }) {
            today.activeSeconds = (rec.data["activeSeconds"] as? Int) ?? 0
            today.apps = (rec.data["apps"] as? [String: Int]) ?? [:]
            today.games = (rec.data["games"] as? [String: Int]) ?? [:]
            today.gameSessions = (rec.data["gameSessions"] as? [[String: Any]]) ?? []
        }
    }

    private func persist() {
        guard let sync else { return }
        let id = "usage-mac-\(today.date)-\(sync.deviceId)"
        sync.save(kind: "usage_day", id: id, data: today.json)
    }

    /// Heuristic: Steam/Epic game installs, known game vendors, or an executable under a Games folder.
    private func isGame(_ app: NSRunningApplication?) -> Bool {
        guard let app else { return false }
        let bundle = app.bundleIdentifier ?? ""
        let path = app.bundleURL?.path ?? app.executableURL?.path ?? ""
        let vendors = [
            "com.valvesoftware.", "com.epicgames.", "com.riotgames.", "com.blizzard.", "com.roblox.",
            "com.mojang.", "com.ea.", "com.ubisoft.", "com.2k.", "com.bethesda.", "com.rockstargames.",
            "com.supergiantgames.", "com.innersloth.", "com.feralinteractive.", "com.aspyr.",
        ]
        if vendors.contains(where: { bundle.hasPrefix($0) }) { return true }
        if path.contains("/Steam/steamapps/") || path.contains("/Epic Games/") || path.contains("/Games/") { return true }
        if bundle.hasPrefix("unity.") || bundle.hasPrefix("com.unity.") { return true }
        return false
    }
}
