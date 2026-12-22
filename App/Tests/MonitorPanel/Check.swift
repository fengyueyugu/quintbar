import SwiftUI

@main struct MonitorPanelCheck {
    @MainActor static func checkTrace() {
        let trace = MonitorTrace(series: [], colors: [], ceiling: 10)
        let size = CGSize(width: 107, height: 56)
        precondition(trace.points(for: [], in: size).isEmpty)
        precondition(trace.points(for: [5], in: size) == [CGPoint(x: 103, y: 28)])
        precondition(trace.points(for: [-1, 5, 12], in: size) == [
            CGPoint(x: 3, y: 53), CGPoint(x: 53, y: 28), CGPoint(x: 103, y: 3)
        ])
        let flat = MonitorTrace(series: [], colors: [], ceiling: 0)
        precondition(flat.points(for: [0, 0], in: size) == [CGPoint(x: 3, y: 53), CGPoint(x: 103, y: 53)])
        let mixed = MonitorTimeline(times: [10, 40, 43])
        let variable = MonitorTrace(series: [], colors: [], timeline: mixed)
        let positions = variable.points(for: [0, 0.5, 1], in: size)
        precondition(abs(positions[1].x - (3 + 100 * CGFloat(30.0 / 33))) < 0.001)
        precondition(mixed.nearest(to: 0.4) == 0 && mixed.nearest(to: 0.9) == 1 && mixed.nearest(to: 1) == 2)
        precondition(mixed.span == 33 && MonitorTimeline().nearest(to: 0.5) == nil)
        print("Trend coordinates verified for empty, single, clipped and flat series")
    }

    @MainActor static func checkRings() {
        let memory = [3.52, 11.58, 4.65]
        for (values, total) in [(memory, 24.0), ([0.02, 23.9, 0.08], 24.0)] {
            let segments = values.map { MonitorSegment(label: "测试", value: $0, color: .blue) }
            for scale: CGFloat in [1, 2] {
                let renderer = ImageRenderer(content: MonitorRing(segments: segments, total: total, free: "4.25 GB"))
                renderer.scale = scale
                let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
                precondition(bitmap.pixelsWide == 134 * Int(scale) && bitmap.pixelsWide == bitmap.pixelsHigh)
                // The old Canvas clipped strokes at the horizontal and vertical extrema.
                // Check the outer edge of every occupied sector, away from the gaps.
                var angle = -90.0
                for value in values {
                    let end = angle + 360 * value / total
                    for degree in stride(from: angle + 3, to: end - 3, by: 2.0) {
                        let theta = degree * .pi / 180
                        let x = Int((67 + cos(theta) * 62) * scale)
                        let y = Int((67 + sin(theta) * 62) * scale)
                        precondition(bitmap.colorAt(x: x, y: y)!.alphaComponent > 0.9, "Clipped at \(degree)°")
                    }
                    angle = end
                }
                for x in 0..<bitmap.pixelsWide {
                    precondition(bitmap.colorAt(x: x, y: 0)!.alphaComponent < 0.01)
                    precondition(bitmap.colorAt(x: 0, y: x)!.alphaComponent < 0.01)
                }
            }
        }
        let backdrop = ImageRenderer(content: MenuBarBackdrop().frame(width: 128, height: 128))
        let background = NSBitmapImageRep(cgImage: backdrop.cgImage!)
        precondition(background.colorAt(x: 64, y: 64)!.alphaComponent == 1)
        print("Memory 1x/2x circle boundaries and opaque detail background passed")
    }

    @MainActor static func checkSections(controls: MonitorControls) async {
        let inspector = MonitorInspector()
        let state = MenuBarPanelState()
        state.displayName = "测试显示器"
        state.columns = 6
        let item = MenuBarItem(element: AXUIElementCreateApplication(getpid()), owner: getpid(),
                               identifier: "test.user.app", title: "示例应用", frame: nil, action: kAXPressAction)
        let entries = (0..<6).map { MenuBarPanelEntry(id: $0, item: item, hidden: true, app: nil, ordinal: $0) }
        var opens = 0
        let root = MenuBarExpansionView(state: state, select: { _ in }, secondarySelect: { _ in },
                                        changeScope: { state.scope = $0 }, requestAccess: {}, workbench: { opens += 1 })
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let window = NSPanel(contentRect: CGRect(x: 40, y: 60, width: 548, height: 624),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        func countTiles(_ view: NSView) -> Int {
            let tile = view is MenuBarTileClickNSView
            return (tile ? 1 : 0) + view.subviews.map(countTiles).reduce(0, +)
        }
        for first in [false, true] {
            for count in [0, 1, 3, 6] {
                state.phase = .items(Array(entries.prefix(count)))
                state.monitor = MenuBarMonitorSection(first: first, collapsed: false,
                    header: AnyView(MonitorSectionHeader(collapsed: false, inspector: inspector)),
                    content: AnyView(MonitorSectionView(controls: controls, inspector: inspector)), closeDetail: { false })
                state.monitorHeight = 496
                let bounds = CGRect(x: 0, y: 0, width: 1300, height: 850)
                let layout = MenuBarExpansionLayout(screen: bounds, visible: bounds, barHeight: 30, anchorX: 800,
                                                    itemCount: count, hasNotice: false, monitor: 496)
                window.setContentSize(layout.frame.size)
                host.layoutSubtreeIfNeeded()
                try? await Task.sleep(for: .milliseconds(100))
                let previous = opens
                let point = NSPoint(x: window.frame.width - 48, y: window.frame.height - 21)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                        eventNumber: 1, clickCount: 1, pressure: 1)!
                    window.sendEvent(event)
                }
                try? await Task.sleep(for: .milliseconds(80))
                precondition(opens == previous + 1, "Top-right workbench button failed")
                precondition(countTiles(host) == count, "Wrong number of user application tiles")
                precondition(host.bounds.height == (count == 0 ? 496 : count <= 3 ? 607 : 624))
            }
        }
        print("Top-right workbench click and 0/1/3/6 user apps verified in both orders")
    }

    @MainActor static func main() async {
        _ = NSApplication.shared
        checkTrace()
        checkRings()
        let suite = "monitor.ui." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let power = PowerSleepController(defaults: defaults)
        let quick = QuickToolsStore(defaults: defaults)
        defer { power.shutdown(); quick.stop() }
        let controls = MonitorControls(power: power, quick: quick, defaults: defaults)
        await checkSections(controls: controls)
        for item in MonitorShortcut.allCases {
            precondition(FileManager.default.fileExists(atPath: controls.url(item).path))
        }
        for action in MonitorAction.allCases {
            precondition(NSImage(systemSymbolName: action.symbol, accessibilityDescription: nil) != nil, action.symbol)
        }
        controls.assign(.settings, url: MonitorShortcut.home.defaultURL)
        let copy = MonitorControls(power: power, quick: quick, defaults: defaults)
        precondition(copy.url(.settings).path == MonitorShortcut.home.defaultURL.path)
        controls.assign(.settings, url: nil)
        precondition(controls.url(.settings) == MonitorShortcut.settings.defaultURL)
        let profile = MonitorPowerProfile("  powermode            2", ac: true)!
        precondition(profile.command(restoreHigh: false) == "/usr/bin/pmset -c powermode 1")
        precondition(MonitorPowerProfile("lowpowermode 1", ac: false)?.command(restoreHigh: true) == "/usr/bin/pmset -b lowpowermode 0")
        precondition(MonitorPowerProfile("powermode 8", ac: true) == nil)
        for origin in [-1400, 0, 1440] {
            let visible = CGRect(x: origin, y: 30, width: 1400, height: 770)
            for x in [0, 400, 840] {
                let parent = CGRect(x: origin+x, y: 10, width: 548, height: 710)
                let placement = MonitorDetailPlacement(parent: parent, anchor: parent, visible: visible, height: 488)
                precondition(visible.contains(placement.frame) && !parent.intersects(placement.frame))
            }
        }
        let compact = CGRect(x: 0, y: 0, width: 640, height: 410)
        precondition(compact.contains(MonitorDetailPlacement(parent: compact, anchor: compact, visible: compact, height: 524).frame))
        let inspector = MonitorInspector()
        let section = MonitorSectionView(controls: controls, inspector: inspector)
        let window = NSPanel(contentRect: NSRect(x: 65, y: 64, width: 548, height: 454),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = NSHostingView(rootView: section)
        window.orderFrontRegardless()
        defer { inspector.close(); window.close() }
        try? await Task.sleep(for: .milliseconds(100))
        func zones(_ view: NSView) -> [MonitorHoverZone.Region] {
            if let zone = view as? MonitorHoverZone.Region { return [zone] }
            return view.subviews.flatMap(zones)
        }
        let regions = zones(window.contentView!)
        precondition(regions.count == 5)
        let cpu = regions.max(by: { $0.bounds.height < $1.bounds.height })!
        precondition(cpu.bounds.height == 218)
        let enter = NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil)!
        let exit = NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [],
            timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 2, trackingNumber: 0, userData: nil)!
        for region in regions {
            region.mouseEntered(with: enter)
            try? await Task.sleep(for: .milliseconds(370))
            precondition(inspector.metric == nil && window.childWindows?.isEmpty != false)
            region.mouseExited(with: exit)
        }
        func click(_ point: NSPoint) async {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 2, clickCount: 1, pressure: 1)!
                window.sendEvent(event)
            }
            try? await Task.sleep(for: .milliseconds(120))
        }
        let disk = NSPoint(x: 399, y: 401)
        await click(disk)
        precondition(inspector.metric == .disk && window.childWindows?.count == 1)
        cpu.mouseEntered(with: enter)
        try? await Task.sleep(for: .milliseconds(1150))
        precondition(inspector.metric == .disk && window.childWindows?.count == 1)
        cpu.mouseExited(with: exit)
        try? await Task.sleep(for: .milliseconds(420))
        precondition(inspector.metric == .disk)
        await click(NSPoint(x: 128, y: 346))
        precondition(inspector.metric == .cpu && window.childWindows?.count == 1)
        await click(NSPoint(x: 399, y: 292))
        precondition(inspector.metric == .memory && window.childWindows?.count == 1)
        await click(NSPoint(x: 399, y: 178))
        precondition(inspector.metric == .network && window.childWindows?.count == 1)
        await click(disk)
        precondition(inspector.metric == .disk && window.childWindows?.count == 1)
        await click(disk)
        precondition(inspector.metric == nil && window.childWindows?.isEmpty != false)
        print("All 5 hover zones inert, actual clicks open/switch/close details, moving across cards keeps selection")
    }
}
