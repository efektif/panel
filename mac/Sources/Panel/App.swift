import AppKit
import Combine
import PanelCore
import SwiftUI

@main
struct PanelMain {
    @MainActor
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
    private var model: PanelModel!
    private var window: PanelWindowController!
    private var clipboard: ClipboardService!
    private var statusItem: NSStatusItem!
    private var syncState: NSMenuItem!
    private var watching: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let store: Store
        do {
            store = try Store()
        } catch {
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
            return
        }
        let sync = SyncManager(store: store)
        let media = MediaService()
        media.sync = sync
        model = PanelModel(sync: sync, workspace: Workspace(sync: sync, media: media), media: media)
        window = PanelWindowController(model: model)
        clipboard = ClipboardService(sync: sync)
        setUpMenus()
        sync.$link.receive(on: RunLoop.main).sink { [weak self] in self?.show($0) }.store(in: &watching)
        sync.start()
        SystemStatsService.shared.start()
        UsageService.shared.start(sync: sync)
        AIUsageService.shared.start(sync: sync)
        UpdateService.shared.startBackgroundChecks()
    }

    private func setUpMenus() {
        // Never seen in a menu bar, but it is what makes Copy, Paste and Undo
        // work in the panel's text fields.
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        let main = NSMenu()
        main.addItem(NSMenuItem())
        main.addItem(editItem)
        NSApp.mainMenu = main

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "capsule.fill", accessibilityDescription: "Panel")
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = self
        }
        add("Open Panel", #selector(openPanel), "p", [.control, .option])
        add("Add Task or Note…", #selector(capture))
        add("Start or Pause Focus", #selector(toggleFocus))
        menu.addItem(.separator())
        syncState = menu.addItem(withTitle: "Connecting…", action: nil, keyEquivalent: "")
        add("Sync Now", #selector(syncNow))
        add("Settings…", #selector(openSettings), ",")
        add("Check for Updates…", #selector(checkForUpdates))
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Panel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    private func show(_ link: SyncManager.Link) {
        switch link {
        case .online: syncState.title = "Connected"
        case .connecting: syncState.title = "Connecting…"
        case .offline: syncState.title = "Offline. Changes are kept here."
        case .unauthorized: syncState.title = "The server refused the token"
        case .setup: syncState.title = "Not connected to a server"
        }
        statusItem.button?.appearsDisabled = link == .offline || link == .unauthorized || link == .setup
    }

    @objc private func openPanel() { model.open(); window.takeKeyboard() }
    @objc private func openSettings() { model.open(.settings); window.takeKeyboard() }
    @objc private func capture() { model.open(); model.startCapture(); window.takeKeyboard() }
    @objc private func toggleFocus() { model.workspace.toggleFocus() }
    @objc private func syncNow() { model.sync.retryNow() }
    @objc private func checkForUpdates() { UpdateService.shared.checkForUpdates() }
}
