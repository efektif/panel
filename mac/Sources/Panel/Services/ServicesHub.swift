import AppKit
import Foundation

@MainActor
final class ServicesHub {
    static let shared = ServicesHub()
    private var started = false

    func start(model: PanelModel, sync: SyncManager) {
        guard !started else { return }
        started = true
        MediaService.shared.model = model
        _ = MediaService.shared // load framework + register notifications
        SystemStatsService.shared.start()
        UsageService.shared.start(sync: sync)
        AIUsageService.shared.start(sync: sync)
        ClipboardService.shared.start(sync: sync)
        ShelfService.shared.start(sync: sync)

        // periodic server state / usage refresh (also driven by WS events)
        Task { [weak model] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                await sync.refreshServerState()
                await sync.refreshUsage()
                ShelfService.shared.reload()
                _ = model
            }
        }
        Task {
            await sync.refreshUsage()
            await sync.refreshServerState()
        }
    }
}

@MainActor
final class UpdateService {
    static let shared = UpdateService()
    private let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0"

    /// Checks `<server>/releases/manifest.json` for a newer Mac build.
    /// Sparkle wiring lives in scripts/release.sh + appcast (M7).
    func checkForUpdates() {
        guard let api = APIClient() else { return }
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(from: api.baseURL.appendingPathComponent("releases/manifest.json"))
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                let latest = (obj?["version"] as? String) ?? ""
                if !latest.isEmpty && latest != currentVersion {
                    let alert = NSAlert()
                    alert.messageText = "Update available: \(latest)"
                    alert.informativeText = "You have \(currentVersion). Run scripts/release.sh --install-mac or update via the release zip."
                    alert.runModal()
                } else {
                    let alert = NSAlert()
                    alert.messageText = "Panel is up to date"
                    alert.informativeText = "Version \(currentVersion)."
                    alert.runModal()
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Update check failed"
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }
}
