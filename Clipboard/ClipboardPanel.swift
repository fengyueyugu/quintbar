import AppKit
import SwiftUI

@MainActor
final class ClipboardHistoryNSPanel: NSPanel {
    var onKeyEvent: ((NSEvent) -> Bool)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEvent?(event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, onKeyEvent?(event) == true {
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ClipboardPanelWindowController: NSObject, NSWindowDelegate {
    private unowned let controller: ClipboardController
    private(set) var window: ClipboardHistoryNSPanel?

    init(controller: ClipboardController) {
        self.controller = controller
        super.init()
    }

    func presentCentered() {
        let panel = ensurePanel()
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first
        if let visible = activeScreen?.visibleFrame {
            let size = panel.frame.size
            let origin = NSPoint(
                x: round(visible.midX - size.width / 2),
                y: round(visible.midY - size.height / 2 + 24)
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

    private func ensurePanel() -> ClipboardHistoryNSPanel {
        if let existing = window { return existing }
        let frame = NSRect(x: 0, y: 0, width: 760, height: 480)
        let panel = ClipboardHistoryNSPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "QuintBar 剪贴板历史"
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.delegate = self

        let backdrop = QuintBarAppKitCompat.makeSurfaceBackdrop(frame: NSRect(origin: .zero, size: frame.size), cornerRadius: 16)
        backdrop.autoresizingMask = [.width, .height]
        let hosting = NSHostingView(rootView: ClipboardPanelView(controller: controller))
        hosting.frame = backdrop.bounds
        hosting.autoresizingMask = [.width, .height]
        QuintBarAppKitCompat.attachContent(hosting, toSurface: backdrop)
        panel.contentView = backdrop

        panel.onKeyEvent = { [weak self] event in
            guard let self else { return false }
            return self.handleKeyEvent(event)
        }

        window = panel
        return panel
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        // Yield Return, Arrows, and Esc to the active IME composition session (e.g. Chinese Pinyin marked text).
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 53: // Esc
            controller.hidePanel(restorePreviousApp: true)
            return true
        case 125: // Down arrow
            controller.selectNext()
            return true
        case 126: // Up arrow
            controller.selectPrevious()
            return true
        case 36, 76: // Return / Enter
            let plainOnly = flags.contains(.option)
            _ = controller.activateSelected(plainTextOnly: plainOnly)
            return true
        case 51 where flags.contains(.command): // Cmd + Delete
            if let selected = controller.selectedItem {
                controller.deleteItem(id: selected.id)
                return true
            }
            return false
        case 35 where flags.contains(.command): // Cmd + P
            if let selected = controller.selectedItem {
                controller.togglePin(id: selected.id)
                return true
            }
            return false
        default:
            return false
        }
    }
}

struct ClipboardPanelView: View {
    @ObservedObject var controller: ClipboardController
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            contentArea
            Divider()
            footerBar
        }
        .frame(width: 760, height: 480)
        .onAppear {
            searchFocused = true
        }
    }

    private var headerBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("搜索剪贴板文本、来源应用或文件名…", text: $controller.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($searchFocused)
                    .quintbarFocusEffectDisabled()
                if !controller.query.isEmpty {
                    Button {
                        controller.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索词")
                }
                statusBadge
            }
            HStack(spacing: 6) {
                ForEach(ClipboardFilterCategory.allCases) { cat in
                    Button {
                        controller.category = cat
                    } label: {
                        Text(cat.title)
                            .font(.system(size: 12, weight: controller.category == cat ? .semibold : .regular))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                controller.category == cat
                                    ? Color.accentColor.opacity(0.18)
                                    : Color.primary.opacity(0.05),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("\(controller.filteredItems.count) / \(controller.items.count) 条")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var statusBadge: some View {
        if !controller.settings.enabled {
            Text("记录未启用")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.orange.opacity(0.12), in: Capsule())
        } else if controller.isPaused {
            Text("已暂停")
                .font(.caption.weight(.medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color.orange.opacity(0.12), in: Capsule())
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        let visible = controller.filteredItems
        if visible.isEmpty {
            QuintBarEmptyStateView(
                controller.items.isEmpty ? "暂无剪贴板记录" : "没有匹配的历史记录",
                systemImage: "doc.on.clipboard",
                description: controller.settings.enabled
                    ? "复制文本、图片或 Finder 文件后会自动加密保存在本机。"
                    : "剪贴板历史当前处于关闭状态，开启后才会在本机加密记录。"
            ) {
                if !controller.settings.enabled {
                    Button("开启剪贴板历史") {
                        controller.setEnabled(true)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        } else {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(visible) { item in
                                ClipboardRowView(
                                    item: item,
                                    isSelected: controller.selectedItem?.id == item.id,
                                    onSelect: { controller.selectedID = item.id },
                                    onActivate: { _ = controller.activateItem(id: item.id, plainTextOnly: false) },
                                    onTogglePin: { controller.togglePin(id: item.id) },
                                    onDelete: { controller.deleteItem(id: item.id) }
                                )
                                .id(item.id)
                            }
                        }
                        .padding(8)
                    }
                    .quintbarOnChange(of: controller.selectedID) { _, next in
                        if let next {
                            proxy.scrollTo(next, anchor: .center)
                        }
                    }
                }
                .frame(width: 390)

                Divider()

                ClipboardPreviewPane(controller: controller, item: controller.selectedItem)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 14) {
            Text(controller.settings.autoPaste ? "↩ 写回并粘贴" : "↩ 写回剪贴板")
            Text("⌥↩ 纯文本")
            Text("⌘P 固定")
            Text("⌘⌫ 删除")
            Text("⎋ 关闭")
            Spacer()
            if let error = controller.errorMessage {
                Text(error)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else if let status = controller.statusMessage {
                Text(status)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

private struct ClipboardRowView: View {
    let item: ClipboardItemSummary
    let isSelected: Bool
    let onSelect: () -> Void
    let onActivate: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? .white : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.previewText)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? .white : .primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    if let app = item.sourceAppName, !app.isEmpty {
                        Text(app)
                    }
                    Text(Self.relativeTime(item.createdAt))
                    Text(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file))
                }
                .font(.system(size: 11))
                .foregroundStyle(isSelected ? .white.opacity(0.82) : .secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(isSelected ? .white : .orange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onActivate)
        .onTapGesture(count: 1, perform: onSelect)
        .contextMenu {
            Button(item.isPinned ? "取消固定" : "固定此条", action: onTogglePin)
            Button("删除此条", role: .destructive, action: onDelete)
        }
    }

    private static func relativeTime(_ date: Date) -> String {
        let seconds = max(0, Int(Date().timeIntervalSince(date)))
        if seconds < 60 { return "刚刚" }
        if seconds < 3600 { return "\(seconds / 60) 分钟前" }
        if seconds < 86400 { return "\(seconds / 3600) 小时前" }
        return "\(seconds / 86400) 天前"
    }
}

private struct ClipboardPreviewPane: View {
    @ObservedObject var controller: ClipboardController
    let item: ClipboardItemSummary?

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label(item.kind.title, systemImage: item.kind.symbol)
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Button(item.isPinned ? "取消固定" : "固定") {
                        controller.togglePin(id: item.id)
                    }
                    .controlSize(.small)
                    Button("写回") {
                        _ = controller.activateItem(id: item.id, plainTextOnly: false)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                Divider()

                switch item.kind {
                case .text:
                    let fullText = controller.loadPreviewPayload(for: item.id)?.text ?? item.previewText
                    ScrollView {
                        Text(fullText)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                case .image:
                    VStack(spacing: 8) {
                        if let image = controller.loadThumbnailImage(for: item.id) {
                            Image(nsImage: image)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxWidth: .infinity, maxHeight: 280)
                                .background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }
                        if let w = item.imagePixelWidth, let h = item.imagePixelHeight {
                            Text("像素尺寸：\(w) × \(h) · \(ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .fileURLs:
                    let paths = item.filePaths ?? []
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(paths, id: \.self) { path in
                                let exists = FileManager.default.fileExists(atPath: path)
                                HStack(spacing: 6) {
                                    Image(systemName: exists ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(exists ? .green : .orange)
                                        .font(.caption)
                                    Text(path)
                                        .font(.system(size: 12, design: .monospaced))
                                        .lineLimit(2)
                                        .truncationMode(.middle)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(14)
        } else {
            Spacer()
        }
    }
}
