import AppKit
import SwiftUI

struct DesktopGeometry: Equatable {
    var screenFrame: NSRect = .zero
    var topInset: CGFloat = 0
    var notchWidth: CGFloat = 0
    var hasNotch: Bool = false

    static func current() -> DesktopGeometry {
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return DesktopGeometry() }
        let frame = screen.frame
        let inset = screen.safeAreaInsets.top
        var notch: CGFloat = 0
        var has = false
        if inset > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = max(0, frame.width - left.width - right.width)
            has = notch > 40
        }
        return DesktopGeometry(screenFrame: frame, topInset: inset, notchWidth: notch, hasNotch: has)
    }

    /// Frame of the panel window for a given expanded state.
    func windowFrame(expanded: Bool) -> NSRect {
        let maxY = screenFrame.maxY
        if expanded {
            let h: CGFloat = hasNotch ? topInset + 520 : 520
            let w: CGFloat = 460
            let y = hasNotch ? maxY - h : maxY - 8 - h
            return NSRect(x: screenFrame.midX - w / 2, y: y, width: w, height: h)
        }
        if hasNotch {
            let w = max(notchWidth + 110, 190)
            let h = max(topInset, 24)
            return NSRect(x: screenFrame.midX - w / 2, y: maxY - h, width: w, height: h)
        }
        let w: CGFloat = 190
        let h: CGFloat = 32
        return NSRect(x: screenFrame.midX - w / 2, y: maxY - 8 - h, width: w, height: h)
    }
}

final class PanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 40),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        animationBehavior = .none
    }

    override func cancelOperation(_ sender: Any?) {
        NotificationCenter.default.post(name: .panelEscape, object: nil)
    }
}

extension Notification.Name {
    static let panelEscape = Notification.Name("panel.escape")
}

@MainActor
final class PanelWindowController {
    let panel: PanelWindow
    let model: PanelModel
    private var expandObserver: AnyCancellable?
    private var pageObserver: AnyCancellable?
    private var outsideMonitor: Any?
    private var escMonitor: Any?
    private var screenObserver: Any?

    init(model: PanelModel) {
        self.model = model
        self.panel = PanelWindow()
        let hosting = NSHostingView(rootView: RootView(model: model))
        hosting.wantsLayer = true
        panel.contentView = hosting
        model.geometry = DesktopGeometry.current()
        applyFrame(animated: false)

        expandObserver = model.$expanded.sink { [weak self] _ in
            Task { @MainActor in self?.applyFrame(animated: true) }
        }
        pageObserver = model.$page.sink { [weak self] _ in
            Task { @MainActor in self?.applyFrame(animated: true) }
        }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.model.expanded && !self.panel.frame.contains(NSEvent.mouseLocation) {
                    self.model.collapse()
                }
            }
        }
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, self?.model.expanded == true {
                self?.model.collapse()
                return nil
            }
            return event
        }
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.model.geometry = DesktopGeometry.current()
                self.applyFrame(animated: false)
            }
        }
        NotificationCenter.default.addObserver(forName: .panelEscape, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.model.collapse() }
        }
        panel.orderFrontRegardless()
    }

    func applyFrame(animated: Bool) {
        let geo = DesktopGeometry.current()
        if model.geometry != geo { model.geometry = geo }
        let target = geo.windowFrame(expanded: model.expanded)
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.22
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                panel.animator().setFrame(target, display: true)
            }
        } else {
            panel.setFrame(target, display: true)
        }
    }
}

import Combine
import QuartzCore
