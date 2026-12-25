import AppKit
import Carbon.HIToolbox
import Combine
import QuartzCore
import SwiftUI

struct DesktopGeometry: Equatable {
    var screen: NSRect = .zero
    var topInset: CGFloat = 0
    var notchWidth: CGFloat = 0

    static let gap: CGFloat = 6
    static let expandedSize = NSSize(width: 460, height: 520)

    @MainActor
    static func current() -> DesktopGeometry {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return DesktopGeometry() }
        var notch: CGFloat = 0
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            notch = max(0, screen.frame.width - left.width - right.width)
        }
        return DesktopGeometry(screen: screen.frame, topInset: screen.safeAreaInsets.top, notchWidth: notch > 40 ? notch : 0)
    }

    /// Joined to the notch, unless there is none or the Pill style floats free of it.
    func attached(_ style: PanelStyle) -> Bool { notchWidth > 0 && style != .pill }

    /// One fixed width for each kind of content, so a ticking value never moves the edges.
    static func side(_ live: Live) -> CGFloat {
        switch live {
        case .none: return 0
        case .music: return 34
        case .focus, .alert: return 62
        case .prayer: return 92
        }
    }

    private static func floatingWidth(_ live: Live, _ style: PanelStyle) -> CGFloat {
        switch live {
        case .none: return 44
        case .music: return style == .minimal ? 44 : 220
        case .focus, .alert: return 104
        case .prayer: return 140
        }
    }

    func frame(expanded: Bool, live: Live, style: PanelStyle) -> NSRect {
        let joined = attached(style)
        var size = Self.expandedSize
        if expanded { if joined { size.height += topInset } }
        else if joined {
            // Classic and Glass always leave an edge to find; Minimal hides in the notch.
            let side = max(Self.side(live), style == .minimal ? 0 : 12)
            size = NSSize(width: notchWidth + side * 2, height: max(topInset, 24))
        } else { size = NSSize(width: Self.floatingWidth(live, style), height: 28) }
        let drop = joined ? 0 : topInset + Self.gap
        return NSRect(x: (screen.midX - size.width / 2).rounded(), y: screen.maxY - drop - size.height, width: size.width, height: size.height)
    }
}

final class PanelWindow: NSPanel {
    /// Only an open panel takes the keyboard.
    var acceptsKeys = false
    override var canBecomeKey: Bool { acceptsKeys }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 40), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    var isTyping: Bool { firstResponder is NSText }
}

@MainActor
final class PanelWindowController {
    let panel = PanelWindow()
    private let model: PanelModel
    private var watching: Set<AnyCancellable> = []
    private var monitors: [Any?] = []
    private var hotKey: HotKey?

    init(model: PanelModel) {
        self.model = model
        model.geometry = .current()
        model.isKey = { [weak panel] in panel?.isKeyWindow ?? false }
        panel.contentView = NSHostingView(rootView: RootView(model: model))
        panel.setAccessibilityLabel("Panel")
        place(animated: false)

        model.$expanded.dropFirst().removeDuplicates().receive(on: RunLoop.main).sink { [weak self] in self?.expandedChanged($0) }.store(in: &watching)
        model.$live.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.place(animated: true) }.store(in: &watching)
        model.$style.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.place(animated: true) }.store(in: &watching)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification).receive(on: RunLoop.main).sink { [weak self] _ in
            self?.model.geometry = .current()
            self?.place(animated: false)
        }.store(in: &watching)

        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.model.collapse() }
        })
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.panel, self.model.expanded else { return event }
                let typing = self.panel.isTyping
                if self.model.handleKey(event, typing: typing) { return nil }
                // Escape leaves the field; the next one closes the panel.
                if typing && event.keyCode == 53 { self.panel.makeFirstResponder(nil); return nil }
                return event
            }
        })
        hotKey = HotKey { [weak self] in
            guard let self else { return }
            self.model.toggle()
            if self.model.expanded { self.takeKeyboard() }
        }
        panel.orderFrontRegardless()
    }

    private func expandedChanged(_ expanded: Bool) {
        panel.acceptsKeys = expanded
        if !expanded && panel.isKeyWindow {
            // Hands the keyboard back to the app that had it.
            panel.makeFirstResponder(nil)
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        place(animated: true)
    }

    func takeKeyboard() {
        panel.acceptsKeys = true
        panel.makeKeyAndOrderFront(nil)
    }

    private func place(animated: Bool) {
        let target = model.geometry.frame(expanded: model.expanded, live: model.live, style: model.style)
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { panel.setFrame(target, display: true); return }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = model.expanded ? 0.2 : 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(target, display: true)
        }
    }
}

/// Control-Option-P from anywhere. Needs no accessibility permission.
@MainActor
final class HotKey {
    private static var action: () -> Void = {}
    private var key: EventHotKeyRef?

    init(_ action: @escaping () -> Void) {
        Self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            Task { @MainActor in HotKey.action() }
            return noErr
        }, 1, &pressed, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x504E_4C31), id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_P), UInt32(controlKey | optionKey), id, GetApplicationEventTarget(), 0, &key)
    }
}
