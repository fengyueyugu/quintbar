import AppKit
import SwiftUI

@MainActor
final class KeyLauncherFloatingNSPanel: NSPanel {
    var onKeyDownEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.type == .keyDown, onKeyDownEvent?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyDownEvent?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class KeyLauncherPanelWindowController: NSObject, NSWindowDelegate {
    private unowned let controller: KeyLauncherController
    private(set) var window: KeyLauncherFloatingNSPanel?

    init(controller: KeyLauncherController) {
        self.controller = controller
        super.init()
    }

    func presentCentered() {
        let panel = ensurePanel()
        let mouse = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let visible = targetScreen?.visibleFrame {
            let size = panel.frame.size
            let origin = NSPoint(
                x: round(visible.midX - size.width / 2),
                y: round(visible.midY - size.height / 2 + 16)
            )
            panel.setFrameOrigin(origin)
        }
        QuintBarAppKitCompat.activateApp()
        panel.makeKeyAndOrderFront(nil)
    }

    func dismiss() {
        window?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        controller.hidePanel(restorePreviousApp: false)
    }

    private func ensurePanel() -> KeyLauncherFloatingNSPanel {
        if let existing = window { return existing }
        let frame = NSRect(x: 0, y: 0, width: 888, height: 452)
        let panel = KeyLauncherFloatingNSPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.title = "QuintBar 键位直达"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self

        let hosting = NSHostingView(rootView: KeyLauncherFloatingHUDView(
            controller: controller,
            onOpenWorkbenchEditor: { [weak self] in
                guard let self else { return }
                self.controller.hidePanel(restorePreviousApp: false)
                self.controller.onOpenWorkbenchSettings?()
            }
        ))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        panel.onKeyDownEvent = { [weak self] event in
            guard let self else { return false }
            return self.controller.handlePanelKeyDown(
                keyCode: event.keyCode,
                modifiers: event.modifierFlags,
                charactersIgnoringModifiers: event.charactersIgnoringModifiers,
                isRepeat: event.isARepeat
            )
        }

        window = panel
        return panel
    }
}
