import SwiftUI

struct MonitorWindowAnchor: NSViewRepresentable {
    let inspector: MonitorInspector
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        inspector.anchor = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { inspector.anchor = view }
}

struct MonitorDetailPlacement {
    let frame: CGRect
    init(parent: CGRect, anchor: CGRect, visible: CGRect, height: CGFloat) {
        let area = visible.insetBy(dx: 8, dy: 8)
        let width = min(362, area.width)
        let left = parent.minX - area.minX - 8, right = area.maxX - parent.maxX - 8
        let h = min(height, area.height)
        let x: CGFloat
        if left >= width || right >= width {
            x = left >= right ? parent.minX - width - 8 : parent.maxX + 8
        } else {
            // A centered menu on a narrow display may have no full-width side.
            x = left >= right ? area.minX : area.maxX - width
        }
        let top = min(area.maxY, max(area.minY + h, anchor.maxY + 6))
        frame = CGRect(x: x, y: top - h, width: width, height: h)
    }
}

@MainActor final class MonitorInspector: ObservableObject {
    @Published private(set) var metric: MonitorMetric?
    weak var anchor: NSView?
    private var panel: NSPanel?
    private var observers: [NSObjectProtocol] = []
    private var keyMonitor: Any?
    var frame: CGRect? { panel?.frame }

    func click(_ next: MonitorMetric, controls: MonitorControls) {
        guard metric != next else { close(); return }
        guard let parent = anchor?.window, parent.isVisible, next != .thermal else { return }
        metric = next
        let window: NSPanel
        if let panel { window = panel } else {
            window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.hidesOnDeactivate = false
            window.isOpaque = false
            window.hasShadow = true
            window.acceptsMouseMovedEvents = true
            window.backgroundColor = .clear
            window.level = parent.level
            window.collectionBehavior = [.transient, .fullScreenAuxiliary]
            window.identifier = NSUserInterfaceItemIdentifier("QuintBarMonitorDetail")
            window.title = "系统监控详情"
            panel = window
            parent.addChildWindow(window, ordered: .above)
            watch(parent)
        }
        let host = NSHostingView(rootView: MonitorDetailView(metric: next, controls: controls, inspector: self))
        host.sizingOptions = []
        window.contentView = host
        reposition()
        window.orderFrontRegardless()
    }

    private func watch(_ parent: NSWindow) {
        let center = NotificationCenter.default
        for event in [NSWindow.didResizeNotification, NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification,
                      NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didChangeOcclusionStateNotification] {
            observers.append(center.addObserver(forName: event, object: parent, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if note.name == NSWindow.willCloseNotification || note.name == NSWindow.didMiniaturizeNotification ||
                       self?.anchor?.window?.isVisible != true { self?.close() }
                    else { self?.reposition() }
                }
            })
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak parent] event in
            guard let self, event.keyCode == 53, event.window === parent || event.window === self.panel else { return event }
            self.close()
            return nil
        }
    }

    private func reposition() {
        guard let panel, let anchor, let parent = anchor.window, let screen = parent.screen else { return }
        let target = parent.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let layout = MonitorDetailPlacement(parent: parent.frame, anchor: target, visible: screen.visibleFrame,
                                            height: metric == .disk ? 524 : 488)
        panel.setFrame(layout.frame, display: true)
    }

    @discardableResult func close() -> Bool {
        let shown = panel != nil
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let panel {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            panel.contentView = nil
            panel.close()
            self.panel = nil
        }
        if metric != nil { metric = nil }
        return shown
    }
}

/// SwiftUI's default tracking can stop when a nonactivating status panel is not
/// the active app. Track the visible portion without intercepting any clicks.
struct MonitorHoverZone: NSViewRepresentable {
    var change: (Bool) -> Void
    func makeNSView(context: Context) -> Region {
        let view = Region()
        view.change = change
        return view
    }
    func updateNSView(_ view: Region, context: Context) { view.change = change }

    final class Region: NSView {
        var change: ((Bool) -> Void)?
        private var area: NSTrackingArea?
        private var inside = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
            addTrackingArea(next)
            area = next
        }
        override func mouseEntered(with event: NSEvent) {
            guard !inside else { return }
            inside = true
            change?(true)
        }
        override func mouseExited(with event: NSEvent) {
            guard inside else { return }
            inside = false
            change?(false)
        }
    }
}
