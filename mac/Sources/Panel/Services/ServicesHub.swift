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
        UpdateService.shared.startBackgroundChecks()
    }
}
