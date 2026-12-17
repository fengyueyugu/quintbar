import AppKit
import SwiftUI

struct GatherSwitcherBarView: View {
    @ObservedObject var controller: WindowGatherController
    @Environment(\.colorScheme) private var scheme
    @State private var hoveredPID: pid_t?
    let groupID: UUID

    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        if let group = controller.group(id: groupID) {
            HStack(spacing: 6) {
                GatherDragHandle(
                    groupName: group.name,
                    isDisabled: controller.isBusy,
                    onCenter: { controller.resetSwitcherPosition(groupID: groupID) },
                    onEdit: { controller.beginEditing(groupID, openWorkbench: true) },
                    onDissolve: { controller.dissolve(groupID) },
                    onDissolveAll: { controller.dissolveAll() }
                )
                .frame(width: 18, height: 36)

                if group.apps.count > 20 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(group.apps) { item in appButton(item, in: group) }
                        }
                    }
                    .scrollIndicators(.hidden)
                } else {
                    HStack(spacing: 4) {
                        ForEach(group.apps) { item in appButton(item, in: group) }
                    }
                }

                Divider().frame(height: 22).padding(.horizontal, 2)

                HStack(spacing: 4) {
                    Button {
                        controller.setMode(group.mode == .tiled ? .maximized : .tiled, in: groupID)
                    } label: {
                        Image(systemName: group.mode.symbol)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(group.mode == .tiled ? accent : .primary)
                            .frame(width: 28, height: 28)
                            .background {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill((group.mode == .tiled ? accent : .primary).opacity(group.mode == .tiled ? 0.18 : 0.08))
                            }
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkbenchPress())
                    .help(group.mode.rawValue + " · 点击切换平铺模式")
                    .accessibilityLabel("切换平铺模式")
                    .accessibilityValue(group.mode.rawValue)

                    Button { controller.beginEditing(groupID, openWorkbench: true) } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkbenchPress())
                    .help("编辑" + group.name)
                    .accessibilityLabel("打开汇聚设置")

                    Menu {
                        Button(role: .destructive) { controller.dissolve(groupID) } label: {
                            QuintBarMenuLabel("解散当前分组", surface: .windowGather, symbol: "xmark.circle")
                        }
                        Button(role: .destructive) { controller.dissolveAll() } label: {
                            QuintBarMenuLabel("解散所有分组", surface: .windowGather, symbol: "trash")
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.red)
                            .frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("解散分组")
                    .accessibilityLabel("解散分组")
                }
                .fixedSize(horizontal: true, vertical: false)
            }
            .disabled(controller.isBusy)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(WorkbenchSurface(radius: 22, tint: accent.opacity(0.05), prominence: .floating))
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .tint(WorkbenchColors.controlTint(for: scheme))
        }
    }

    private func appButton(_ item: GatheredAppItem, in group: WindowGatherGroup) -> some View {
        let active = group.activePID == item.pid
        let region = group.layout.region(for: item.pid)
        let front = group.mode == .tiled && group.front(in: region) == item.pid
        let hovered = hoveredPID == item.pid
        let regionName = group.mode == .tiled ? group.layout.preset.regions[region] : nil
        return Button { controller.focusApp(item.pid, in: groupID) } label: {
            VStack(spacing: 2) {
                Image(nsImage: controller.icon(for: item.pid))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 26, height: 26)
                Circle()
                    .fill(active || front ? accent : .clear)
                    .frame(width: 4, height: 4)
            }
            .frame(width: 38, height: 38)
            .background {
                RoundedRectangle(cornerRadius: 10)
                    .fill(active ? accent.opacity(scheme == .dark ? 0.24 : 0.16) : .primary.opacity(hovered ? 0.09 : 0))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(active ? accent.opacity(0.55) : .clear, lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over in hoveredPID = over ? item.pid : (hoveredPID == item.pid ? nil : hoveredPID) }
        .contextMenu {
            Button { controller.focusApp(item.pid, in: groupID) } label: {
                QuintBarMenuLabel("切换到 " + item.name, surface: .windowGather, symbol: "macwindow")
            }
            let regions = Array(group.layout.preset.regions.enumerated()).filter { idx, _ in
                group.mode != .tiled || idx != region
            }
            if !regions.isEmpty {
                Divider()
                ForEach(regions, id: \.offset) { idx, title in
                    Button { controller.moveApp(item.pid, toRegion: idx, in: groupID) } label: {
                        QuintBarMenuLabel("移到" + title, surface: .windowGather, symbol: "rectangle.split.2x1")
                    }
                }
            }
            Divider()
            Button {
                controller.setMode(group.mode == .tiled ? .maximized : .tiled, in: groupID)
            } label: {
                QuintBarMenuLabel(
                    group.mode == .tiled ? "切换为全部最大化" : "切换为按布局平铺",
                    surface: .windowGather,
                    symbol: group.mode == .tiled ? "rectangle.inset.filled" : "rectangle.split.2x2"
                )
            }
            Button { controller.resetSwitcherPosition(groupID: groupID) } label: {
                QuintBarMenuLabel("切换条居中", surface: .windowGather, symbol: "align.horizontal.center")
            }
            Button { controller.beginEditing(groupID, openWorkbench: true) } label: {
                QuintBarMenuLabel("编辑" + group.name + "…", surface: .windowGather, symbol: "slider.horizontal.3")
            }
            Divider()
            Button(role: .destructive) { controller.removeApp(item.pid, from: groupID) } label: {
                QuintBarMenuLabel("从当前分组移除", surface: .windowGather, symbol: "minus.circle")
            }
        }
        .help(regionName.map { item.name + " · " + $0 } ?? item.name)
        .accessibilityLabel("切换到 " + item.name)
        .accessibilityValue(regionName ?? (active ? "当前应用" : ""))
    }
}

private struct GatherDragHandle: NSViewRepresentable {
    let groupName: String
    let isDisabled: Bool
    let onCenter: () -> Void
    let onEdit: () -> Void
    let onDissolve: () -> Void
    let onDissolveAll: () -> Void

    func makeNSView(context: Context) -> GatherDragHandleView {
        let view = GatherDragHandleView()
        view.toolTip = "横向拖动调整位置（整栏均可拖动），双击居中，右键更多操作"
        view.setAccessibilityLabel("拖动切换条")
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: GatherDragHandleView, context: Context) {
        view.groupName = groupName
        view.isDisabled = isDisabled
        view.onCenter = onCenter
        view.onEdit = onEdit
        view.onDissolve = onDissolve
        view.onDissolveAll = onDissolveAll
    }
}

final class GatherDragHandleView: NSView {
    var groupName = "当前分组"
    var isDisabled = false
    var onCenter: (() -> Void)?
    var onEdit: (() -> Void)?
    var onDissolve: (() -> Void)?
    var onDissolveAll: (() -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control), let menu = self.menu(for: event) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !isDisabled else { return nil }
        let menu = NSMenu(title: groupName)
        menu.autoenablesItems = false
        func add(_ title: String, symbol: String, action: Selector) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            QuintBarMenuIcons.applyIcon(to: item, surface: .windowGather, symbol: symbol)
            menu.addItem(item)
        }
        add("切换条居中", symbol: "align.horizontal.center", action: #selector(centerAction))
        add("编辑\(groupName)…", symbol: "slider.horizontal.3", action: #selector(editAction))
        menu.addItem(.separator())
        add("解散当前分组", symbol: "xmark.circle", action: #selector(dissolveAction))
        add("解散所有分组", symbol: "trash", action: #selector(dissolveAllAction))
        return menu
    }

    @objc private func centerAction() { onCenter?() }
    @objc private func editAction() { onEdit?() }
    @objc private func dissolveAction() { onDissolve?() }
    @objc private func dissolveAllAction() { onDissolveAll?() }

    override func draw(_ dirtyRect: NSRect) {
        let dot: CGFloat = 2.6
        let colGap: CGFloat = 4.6
        let rowGap: CGFloat = 5.4
        let startX = (bounds.width - (dot + colGap)) / 2
        let startY = (bounds.height - (dot + rowGap * 2)) / 2
        NSColor.secondaryLabelColor.withAlphaComponent(0.56).setFill()
        for col in 0..<2 {
            for row in 0..<3 {
                let rect = NSRect(x: startX + CGFloat(col) * colGap,
                                  y: startY + CGFloat(row) * rowGap,
                                  width: dot, height: dot)
                NSBezierPath(ovalIn: rect).fill()
            }
        }
    }
}
