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
                GatherDragHandle()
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
                        Button("解散当前分组", role: .destructive) { controller.dissolve(groupID) }
                        Button("解散所有分组", role: .destructive) { controller.dissolveAll() }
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
        .help(regionName.map { item.name + " · " + $0 } ?? item.name)
        .accessibilityLabel("切换到 " + item.name)
        .accessibilityValue(regionName ?? (active ? "当前应用" : ""))
    }
}

private struct GatherDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> GatherDragHandleView {
        let view = GatherDragHandleView()
        view.toolTip = "横向拖动调整位置（整栏均可拖动），双击居中"
        view.setAccessibilityLabel("拖动切换条")
        return view
    }

    func updateNSView(_ view: GatherDragHandleView, context: Context) {}
}

final class GatherDragHandleView: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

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
