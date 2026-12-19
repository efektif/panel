import AppKit
import Foundation

@MainActor
final class ServicesHub {
    static let shared = ServicesHub()
    func start(model: PanelModel, sync: SyncManager) {
        _ = model
        _ = sync
    }
}

@MainActor
final class UpdateService {
    static let shared = UpdateService()
    func checkForUpdates() {
        print("update check not configured yet")
    }
}
