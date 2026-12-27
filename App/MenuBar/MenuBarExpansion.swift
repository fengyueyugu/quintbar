import AppKit
import ApplicationServices
import SwiftUI

struct MenuBarMonitorSection {
    let first: Bool
    let collapsed: Bool
    let header: AnyView
    let content: AnyView
    let closeDetail: () -> Bool
    var expandedHeight: CGFloat = 496
    var height: CGFloat { collapsed ? 42 : expandedHeight }
}

struct MenuBarExpansionLayout {
    static func inlineApps(count: Int, columns: Int) -> Bool {
        (1...3).contains(count) && count <= columns
    }

    let monitorHeight: CGFloat
    let frame: CGRect
    let columns: Int

    init(screen: CGRect, visible: CGRect, barHeight: CGFloat, anchorX: CGFloat, itemCount: Int, hasNotice: Bool, monitor: CGFloat = 0) {
        let margin = min(10, max(0, (visible.width - 1) / 2))
        let width = max(1, min(548, visible.width - margin * 2))
        columns = max(1, Int((width - 18) / 84))
        let rows = itemCount == 0 ? 0 : min(4, (itemCount + columns - 1) / columns)
        let header: CGFloat = 42
        let rowHeight: CGFloat = Self.inlineApps(count: itemCount, columns: columns) ? 47 : 64
        let appsHeight: CGFloat = rows == 0 ? (monitor == 0 ? header : 0) : header + 22 + CGFloat(rows) * rowHeight
        let top = max(visible.minY + 1, min(screen.maxY - barHeight, visible.maxY) - 7)
        let available = top - visible.minY
        let notice: CGFloat = hasNotice ? 29 : 0
        // Keep at least one app row usable, even on a short display.
        monitorHeight = min(monitor, max(0, available - min(appsHeight, 128) - notice))
        let height = max(1, min(appsHeight + notice + monitorHeight, available))
        let left = min(max(anchorX - width / 2, visible.minX + margin), visible.maxX - margin - width)
        frame = CGRect(x: left, y: top - height, width: width, height: height)
    }
}

@MainActor final class MenuBarExpansion: NSObject {
    private struct Placement {
        let display: MenuBarDisplay
        let x: CGFloat
        let statusItemArea: CGRect?
    }

    private enum Selection {
        case mirrored([MenuBarCommand])
        case activated(Bool)
    }

    private let state = MenuBarPanelState()
    private let preferences: MenuBarPreferences
    private lazy var overflowMonitor = MenuBarOverflowMonitor(preferences: preferences)
    private var panel: MenuBarPanelWindow?
    private var placement: Placement?
    private var reader: Task<MenuBarItems.Snapshot, Never>?
    private var activating: Task<Selection, Never>?
    private var generation = 0
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var releasePanel: Task<Void, Never>?
    var monitorSection: (() -> MenuBarMonitorSection?)?
    var monitorVisibilityChanged: ((Bool) -> Void)?

    func refreshMonitor() {
        guard placement != nil else { return }
        _ = state.monitor?.closeDetail()
        state.monitor = monitorSection?()
        monitorVisibilityChanged?(state.monitor != nil)
        layoutPanel()
    }

    var openWorkbench: ((MenuBarDisplay?) -> Void)?
    var requestAccessibility: (() -> Void)?

    init(preferences: MenuBarPreferences) {
        self.preferences = preferences
        super.init()
    }

    func preferencesChanged() {
        overflowMonitor.onClick = { [weak self] display, button in self?.toggleFromSystemOverflow(on: display, button: button) }
        overflowMonitor.update()
        guard let placement else { return }
        if case .permission = state.phase, AXIsProcessTrusted() {
            show(at: placement)
            return
        }
        if !AXIsProcessTrusted() {
            reader?.cancel()
            state.phase = .permission
        }
        state.scope = preferences.settings(for: placement.display.id).scope
        layoutPanel()
    }

    func stop() {
        close()
        discardPanel()
        overflowMonitor.stop()
    }

    private func toggleFromSystemOverflow(on display: MenuBarDisplay, button: CGRect) {
        if placement?.display.id == display.id && panel?.isVisible == true {
            close()
            return
        }
        let center = display.appKitPoint(CGPoint(x: button.midX, y: button.midY))
        let hitArea = CGRect(x: center.x - button.width / 2 - 3, y: center.y - button.height / 2 - 3,
                             width: button.width + 6, height: button.height + 6)
        show(at: Placement(display: display, x: center.x, statusItemArea: hitArea))
    }

    func toggle(statusButton: NSStatusBarButton, event: NSEvent?) {
        if panel?.isVisible == true {
            close()
            return
        }
        let buttonFrame = statusButton.window.map { $0.convertToScreen(statusButton.convert(statusButton.bounds, to: nil)) }
        let physicalClick = event?.type == .leftMouseUp || event?.type == .leftMouseDown
        let cursor = NSEvent.mouseLocation
        if physicalClick, let display = screenAtMenubar(cursor) {
            let height = display.barHeight + 4
            let width = max(44, statusButton.bounds.width)
            let center = buttonFrame.flatMap { $0.contains(cursor) ? $0.midX : nil } ?? cursor.x
            let clickArea = CGRect(x: center - width / 2, y: display.frame.maxY - height, width: width, height: height)
            show(at: Placement(display: display, x: cursor.x, statusItemArea: clickArea))
        } else if let frame = buttonFrame,
                  let display = screenAtMenubar(CGPoint(x: frame.midX, y: frame.midY)) {
            show(at: Placement(display: display, x: frame.midX, statusItemArea: frame.insetBy(dx: -4, dy: -4)))
        } else {
            toggle(on: NSScreen.main)
        }
    }

    func toggle(on screen: NSScreen?, anchor: CGRect? = nil) {
        if panel?.isVisible == true {
            close()
            return
        }
        guard let screen = screen ?? NSScreen.main, let display = MenuBarDisplay(screen: screen) else { return }
        if let anchor {
            show(at: Placement(display: display, x: anchor.midX, statusItemArea: anchor))
        } else {
            preview(display)
        }
    }

    func preview(_ display: MenuBarDisplay) {
        show(at: Placement(display: display, x: display.visibleFrame.maxX - 115, statusItemArea: nil))
    }

    func close() {
        generation &+= 1
        activating?.cancel()
        activating = nil
        reader?.cancel()
        reader = nil
        _ = state.monitor?.closeDetail()
        panel?.orderOut(nil)
        if state.monitor != nil { monitorVisibilityChanged?(false) }
        state.monitor = nil
        state.phase = .loading
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        placement = nil
        // Reuse the glass panel for immediate reopens, then release its backing
        // surfaces, SwiftUI tree and cached application icons while idle.
        if panel != nil && releasePanel == nil {
            releasePanel = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(8)) } catch { return }
                guard let self, self.placement == nil else { return }
                self.discardPanel()
            }
        }
    }

    private func discardPanel() {
        releasePanel?.cancel()
        releasePanel = nil
        panel?.contentView = nil
        panel?.close()
        panel = nil
    }

    private func screenAtMenubar(_ point: CGPoint) -> MenuBarDisplay? {
        NSScreen.screens.lazy.compactMap(MenuBarDisplay.init(screen:)).first { display in
            display.frame.insetBy(dx: 0, dy: -1).contains(point) &&
                display.frame.maxY - point.y <= display.barHeight + 4
        }
    }

    private func show(at placement: Placement, notice: String? = nil) {
        close()
        releasePanel?.cancel()
        releasePanel = nil
        self.placement = placement
        state.displayName = placement.display.name
        state.scope = preferences.settings(for: placement.display.id).scope
        state.notice = notice
        state.phase = AXIsProcessTrusted() ? .loading : .permission
        let window = panel ?? makePanel()
        panel = window
        refreshMonitor()
        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        monitorDismissal()

        guard case .loading = state.phase else { return }
        let apps = NSWorkspace.shared.runningApplications
        let appByPID = Dictionary(apps.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
        let candidates = apps.filter(MenuBarApplicationFilter.accepts).map(\.processIdentifier)
        let agent = apps.first { $0.bundleIdentifier == MenuBarItems.agentBundleID }?.processIdentifier
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let display = placement.display
        let displays = preferences.displays
        let worker = Task.detached(priority: .userInitiated) {
            MenuBarItems.read(processes: candidates, agent: agent, excluding: ownPID, display: display, displays: displays)
        }
        reader = worker
        let request = generation
        Task { [weak self] in
            let found = await worker.value
            guard let self, self.generation == request else { return }
            self.reader = nil
            if AXIsProcessTrusted() {
                let grouped = Dictionary(grouping: found.items, by: \.owner)
                var index: [pid_t: Int] = [:]
                self.state.phase = .items(found.items.enumerated().compactMap { offset, value in
                    guard let app = appByPID[value.owner] ?? NSRunningApplication(processIdentifier: value.owner),
                          MenuBarApplicationFilter.accepts(app) else { return nil }
                    index[value.owner, default: 0] += 1
                    let ordinal = (grouped[value.owner]?.count ?? 0) > 1 ? index[value.owner] : nil
                    return MenuBarPanelEntry(id: offset, item: value, hidden: found.hidden.contains(offset),
                                             app: app, ordinal: ordinal)
                })
            } else {
                self.state.phase = .permission
            }
            self.layoutPanel()
        }
    }

    private func makePanel() -> MenuBarPanelWindow {
        let window = MenuBarPanelWindow(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                        backing: .buffered, defer: false)
        window.title = MenuBarLabels.feature
        window.identifier = NSUserInterfaceItemIdentifier("QuintBarMenuBarExpansion")
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        window.acceptsMouseMovedEvents = true
        let host = NSHostingView(rootView: MenuBarExpansionView(state: state,
            select: { [weak self] in self?.select($0, secondary: false) },
            secondarySelect: { [weak self] in self?.select($0, secondary: true) },
            changeScope: { [weak self] scope in
                guard let self, let display = self.placement?.display else { return }
                self.state.scope = scope
                self.layoutPanel()
                self.preferences.setScope(scope, for: display.id)
            },
            requestAccess: { [weak self] in
                self?.close()
                self?.requestAccessibility?()
            },
            workbench: { [weak self] in
                guard let self else { return }
                let display = self.placement?.display
                self.close()
                self.openWorkbench?(display)
            }))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    private func layoutPanel() {
        guard let placement, let panel else { return }
        let display = placement.display
        var available = display.visibleFrame
        if let anchor = placement.statusItemArea, anchor.minY < available.maxY {
            available.size.height = max(1, anchor.minY - available.minY)
        }
        let layout = MenuBarExpansionLayout(screen: display.frame, visible: available,
                                            barHeight: display.barHeight, anchorX: placement.x,
                                            itemCount: state.entries.count, hasNotice: state.notice != nil,
                                            monitor: state.monitor?.height ?? 0)
        state.monitorHeight = layout.monitorHeight
        state.columns = layout.columns
        panel.setFrame(layout.frame, display: true)
    }

    private func monitorDismissal() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            self?.dismissIfOutside(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks.union(.keyDown)) { [weak self] event in
            if event.type == .keyDown {
                if self?.panel?.isVisible == true && event.keyCode == 53 {
                    if self?.state.monitor?.closeDetail() != true { self?.close() }
                    return nil
                }
            } else {
                self?.dismissIfOutside(event)
            }
            return event
        }
    }

    private func dismissIfOutside(_ event: NSEvent) {
        guard let panel, panel.isVisible, let placement else { return }
        let point = event.cgEvent.map { placement.display.appKitPoint($0.location) } ?? NSEvent.mouseLocation
        if panel.childWindows?.contains(where: { $0.isVisible && $0.frame.contains(point) }) == true { return }
        if !panel.frame.contains(point) && placement.statusItemArea?.contains(point) != true {
            close()
        }
    }

    private func select(_ entry: MenuBarPanelEntry, secondary: Bool = false) {
        guard let panel, let placement else { return }
        let cursor = NSEvent.mouseLocation
        let point = panel.frame.contains(cursor) ? cursor : CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        close()
        let request = generation
        let item = entry.item
        let display = placement.display
        let agent = NSRunningApplication.runningApplications(withBundleIdentifier: MenuBarItems.agentBundleID).first?.processIdentifier
        let selection = Task.detached(priority: .userInitiated) {
            guard let active = MenuBarItems.resolve(item, on: display, agent: agent), !Task.isCancelled else {
                return Selection.activated(false)
            }
            let commands = secondary
                ? MenuBarItems.commandsForItem(active)
                : MenuBarItems.commandsForHiddenItem(active, on: display.statusArea)
            if commands.contains(where: { $0.title != nil }) { return Selection.mirrored(commands) }
            let revealed = await MenuBarItems.revealHidden(active, on: display, agent: agent)
            guard !Task.isCancelled else { return Selection.activated(false) }
            guard let current = revealed ?? MenuBarItems.resolve(active, on: display, agent: agent),
                  !Task.isCancelled else { return Selection.activated(false) }
            return Selection.activated(secondary ? current.activateSecondary(on: display.statusArea) : current.activate())
        }
        activating = selection
        Task { [weak self] in
            let result = await selection.value
            guard let self, self.generation == request else { return }
            self.activating = nil
            switch result {
            case .mirrored(let commands):
                let menu = self.makeMenu(commands, title: entry.title)
                menu.popUp(positioning: nil, at: point, in: nil)
            case .activated(false):
                self.show(at: placement, notice: "「\(entry.title)」未响应，已刷新。可按住 ⌥ 点击系统双箭头使用原生菜单。")
            case .activated(true):
                break
            }
        }
    }

    private func makeMenu(_ commands: [MenuBarCommand], title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = false
        for command in commands {
            guard let title = command.title else {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: title, action: #selector(performMenuCommand(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = command
            item.isEnabled = command.enabled
            item.state = command.checked ? .on : .off
            if !command.children.isEmpty { item.submenu = makeMenu(command.children, title: title) }
            menu.addItem(item)
        }
        return menu
    }

    @objc private func performMenuCommand(_ sender: NSMenuItem) {
        guard let command = sender.representedObject as? MenuBarCommand else { return }
        Task.detached(priority: .userInitiated) { _ = command.activate() }
    }
}

private final class MenuBarPanelWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

struct MenuBarPanelEntry: Identifiable {
    let id: Int
    let item: MenuBarItem
    let hidden: Bool
    let title: String
    let help: String
    let icon: NSImage

    init(id: Int, item: MenuBarItem, hidden: Bool, app: NSRunningApplication?, ordinal: Int?) {
        self.id = id
        self.item = item
        self.hidden = hidden
        let owner = app?.localizedName ?? item.title ?? "应用"
        title = ordinal.map { item.title ?? "\(owner) · \($0)" } ?? owner
        help = item.title.flatMap { $0 == owner ? nil : "\(owner) · \($0)" } ?? title
        let source = item.iconData.flatMap { NSImage(data: $0) }
        icon = source ?? app?.icon ?? NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
    }
}

@MainActor final class MenuBarPanelState: ObservableObject {
    enum Phase {
        case loading, permission, items([MenuBarPanelEntry])
    }

    @Published var monitor: MenuBarMonitorSection?
    @Published var monitorHeight: CGFloat = 0
    @Published var phase: Phase = .loading
    @Published var notice: String?
    @Published var columns = 1
    @Published var scope = MenuBarScope.hidden
    @Published var displayName = ""

    var entries: [MenuBarPanelEntry] {
        guard case .items(let entries) = phase, entries.contains(where: \.hidden) else { return [] }
        return scope == .all ? entries : entries.filter(\.hidden)
    }
}

struct MenuBarExpansionView: View {
    @ObservedObject var state: MenuBarPanelState
    @Environment(\.colorScheme) private var scheme
    let select: (MenuBarPanelEntry) -> Void
    let secondarySelect: (MenuBarPanelEntry) -> Void
    let changeScope: (MenuBarScope) -> Void
    let requestAccess: () -> Void
    let workbench: () -> Void
    private var ink: MenuBarPalette { MenuBarPalette(scheme) }

    var body: some View {
        let entries = state.entries
        let monitorFirst = state.monitor.map { $0.first || entries.isEmpty } ?? false
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if monitorFirst, let monitor = state.monitor {
                    monitor.header
                } else if !entries.isEmpty {
                    applicationHeader(count: entries.count)
                } else {
                    compactHeader
                }
                Button(action: workbench) {
                    Label("工作台", systemImage: "arrow.up.right.square")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(ink.text.opacity(0.075), in: Capsule())
                }
                .buttonStyle(WorkbenchPress()).fixedSize()
                .accessibilityIdentifier("menu.workbench")
            }
            .padding(.horizontal, 14).frame(height: 42)
            if let notice = state.notice {
                Text(notice).font(.caption).foregroundStyle(ink.muted).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).frame(height: 29).padding(.horizontal, 14)
            }
            if monitorFirst, let monitor = state.monitor { monitorBody(monitor) }
            if !entries.isEmpty {
                if monitorFirst {
                    applicationHeader(count: entries.count).padding(.horizontal, 14).frame(height: 42)
                }
                applications(entries)
            }
            if !monitorFirst, let monitor = state.monitor {
                monitor.header.padding(.horizontal, 14).frame(height: 42)
                monitorBody(monitor)
            }
        }
        .font(.callout)
        .foregroundStyle(ink.text)
        .background(MenuBarBackdrop())
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(ink.text.opacity(0.16), lineWidth: 0.8).allowsHitTesting(false)
        }
    }

    /// When neither section has content, keep only the workbench entry and any
    /// needed access action. Never reserve a row for an empty application list.
    private var compactHeader: some View {
        HStack(spacing: 8) {
            Text("QuintBar").font(.headline)
            Spacer(minLength: 0)
            switch state.phase {
            case .loading: ProgressView().controlSize(.small).accessibilityLabel("正在读取菜单栏")
            case .permission:
                Button("授权辅助功能", action: requestAccess).buttonStyle(.plain).foregroundStyle(ink.blue)
            case .items: EmptyView()
            }
        }
    }

    @ViewBuilder private func monitorBody(_ monitor: MenuBarMonitorSection) -> some View {
        if !monitor.collapsed && state.monitorHeight > 42 {
            Group {
                if state.monitorHeight < monitor.height {
                    ScrollView { monitor.content }
                } else {
                    monitor.content
                }
            }.frame(height: state.monitorHeight - 42)
        }
    }

    private func applicationHeader(count: Int) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "menubar.rectangle").foregroundStyle(ink.blue).accessibilityHidden(true)
            Text("状态栏应用").font(.headline).fixedSize().accessibilityAddTraits(.isHeader)
            Text("\(count)").font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(ink.muted).padding(.horizontal, 6).padding(.vertical, 2)
                .background(ink.text.opacity(0.08), in: Capsule())
            Text(state.displayName).font(.caption).foregroundStyle(ink.muted).lineLimit(1)
                .truncationMode(.middle).layoutPriority(-1)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ForEach(MenuBarScope.allCases, id: \.self) { scope in
                    let selected = scope == state.scope
                    Button { changeScope(scope) } label: {
                        Text(scope == .hidden ? "被遮挡" : "全部")
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? ink.blue : ink.muted)
                            .frame(width: 50, height: 23)
                            .background(selected ? ink.blue.opacity(0.16) : Color.clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(scope.title)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(2).background(ink.text.opacity(0.05), in: Capsule())
        }.frame(maxWidth: .infinity)
    }

    private func applications(_ entries: [MenuBarPanelEntry]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let inline = MenuBarExpansionLayout.inlineApps(count: entries.count, columns: state.columns)
        let columns = min(entries.count, state.columns)
        return ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: columns), spacing: 5) {
                ForEach(entries) { item in
                    MenuBarExpansionTile(entry: item, inline: inline, action: { select(item) }, secondaryAction: { secondarySelect(item) })
                }
            }.padding(.horizontal, 7).padding(.vertical, 9)
        }
        .background {
            shape.fill(ink.glass.opacity(0.62))
            shape.fill(LinearGradient(colors: [ink.blue.opacity(0.065), ink.aqua.opacity(0.025), ink.purple.opacity(0.055)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(ink.text.opacity(0.085), lineWidth: 0.7).allowsHitTesting(false) }
        .padding(.horizontal, 14).padding(.bottom, 9)
        .accessibilityIdentifier("menu.applications")
    }
}

private struct MenuBarExpansionTile: View {
    let entry: MenuBarPanelEntry
    let inline: Bool
    let action: () -> Void
    let secondaryAction: () -> Void
    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        let ink = MenuBarPalette(scheme)
        let layout = inline ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 5))
        layout {
            Image(nsImage: entry.icon).resizable().scaledToFit().frame(width: 29, height: 29)
                .accessibilityHidden(true)
            Text(entry.title).font(.system(size: inline ? 12 : 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity).frame(height: inline ? 42 : 59)
        .foregroundStyle(hovered ? ink.blue : ink.text)
        .background(ink.blue.opacity(hovered ? 0.13 : 0), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(reduce ? nil : .easeOut(duration: 0.13), value: hovered)
        .contentShape(Rectangle())
        .overlay {
            MenuBarTileClickOverlay(
                onPrimary: action,
                onSecondary: secondaryAction,
                onHover: { hovered = $0 },
                toolTip: entry.help + "（左键打开 · 右键菜单）"
            )
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.help)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

private struct MenuBarTileClickOverlay: NSViewRepresentable {
    let onPrimary: () -> Void
    let onSecondary: () -> Void
    let onHover: (Bool) -> Void
    let toolTip: String

    func makeNSView(context: Context) -> MenuBarTileClickNSView {
        let view = MenuBarTileClickNSView()
        view.onPrimary = onPrimary
        view.onSecondary = onSecondary
        view.onHover = onHover
        view.toolTip = toolTip
        return view
    }

    func updateNSView(_ nsView: MenuBarTileClickNSView, context: Context) {
        nsView.onPrimary = onPrimary
        nsView.onSecondary = onSecondary
        nsView.onHover = onHover
        nsView.toolTip = toolTip
    }
}

final class MenuBarTileClickNSView: NSView {
    var onPrimary: (() -> Void)?
    var onSecondary: (() -> Void)?
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    private var pressedLeft = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let next = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        tracking = next
        addTrackingArea(next)
    }

    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            pressedLeft = false
            onSecondary?()
            return
        }
        pressedLeft = true
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedLeft = false }
        guard pressedLeft, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onPrimary?()
    }

    override func rightMouseDown(with event: NSEvent) {
        pressedLeft = false
        onSecondary?()
    }
}
