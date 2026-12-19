import AppKit
import SwiftUI
import Combine

@main
struct PanelMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: Store!
    private var sync: SyncManager!
    private var model: PanelModel!
    private var windowController: PanelWindowController!
    private var statusItem: NSStatusItem!
    private var cancellables: Set<AnyCancellable> = []
    private var tickTimer: Timer?
    private var servicesStarted = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            store = try Store()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        sync = SyncManager(store: store)
        model = PanelModel(store: store, sync: sync)
        sync.onChange = { [weak self] in
            self?.model.loadFocusState()
            self?.model.objectWillChange.send()
        }
        model.loadFocusState()
        windowController = PanelWindowController(model: model)
        setupStatusItem()

        sync.$connected.receive(on: RunLoop.main).sink { [weak self] connected in
            self?.updateStatusItem(connected: connected)
        }.store(in: &cancellables)

        sync.start()
        startTicks()
        startServices()
    }

    private func startTicks() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.model.tickFocus()
            }
        }
    }

    /// M4: now playing, usage, system stats, clipboard, shelf watcher.
    private func startServices() {
        guard !servicesStarted else { return }
        servicesStarted = true
        ServicesHub.shared.start(model: model, sync: sync)
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Panel")
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "Open Panel", action: #selector(openPanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Collapse", action: #selector(collapsePanel), keyEquivalent: ""))
        menu.addItem(.separator())
        let syncItem = NSMenuItem(title: "Offline", action: nil, keyEquivalent: "")
        syncItem.isEnabled = false
        syncItem.identifier = NSUserInterfaceItemIdentifier("syncState")
        menu.addItem(syncItem)
        let updates = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        menu.addItem(updates)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Panel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        for item in menu.items where item.action != nil {
            item.target = self
        }
        statusItem.menu = menu
        updateStatusItem(connected: false)
    }

    private func updateStatusItem(connected: Bool) {
        guard let menu = statusItem.menu else { return }
        if let item = menu.items.first(where: { $0.identifier?.rawValue == "syncState" }) {
            item.title = connected ? "Connected" : "Offline"
        }
        statusItem.button?.appearsDisabled = !connected
    }

    @objc private func openPanel() {
        model.pinned = true
        model.expand()
    }

    @objc private func collapsePanel() {
        model.collapse()
    }

    @objc private func checkForUpdates() {
        UpdateService.shared.checkForUpdates()
    }
}
