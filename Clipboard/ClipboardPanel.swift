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
                y: round(visible.midY - size.height / 2 + 28)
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
        let frame = NSRect(x: 0, y: 0, width: 792, height: 504)
        let panel = ClipboardHistoryNSPanel(
            contentRect: frame,
            styleMask: [.nonactivatingPanel, .borderless],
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

        let hosting = NSHostingView(rootView: ClipboardPanelView(controller: controller))
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        panel.onKeyEvent = { [weak self] event in
            guard let self else { return false }
            return self.handleKeyEvent(event)
        }

        window = panel
        return panel
    }

    private func handleKeyEvent(_ event: NSEvent) -> Bool {
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() {
            return false
        }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])

        // Cmd+1 ... Cmd+9 instant quick-paste
        if flags == .command || flags == [.command, .option] {
            if let chars = event.charactersIgnoringModifiers,
               chars.count == 1,
               let digit = Int(chars),
               (1...9).contains(digit) {
                if !event.isARepeat {
                    _ = controller.activateVisibleIndex(digit - 1, plainTextOnly: flags.contains(.option))
                }
                return true
            }
        }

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
        case 35 where flags == .command: // Cmd + P
            if let selected = controller.selectedItem {
                controller.togglePin(id: selected.id)
                return true
            }
            return false
        case 17 where flags == .command: // Cmd + T -> translate selected image / image file
            if let selected = controller.selectedItem,
               ClipboardPanelActions.canTranslate(item: selected, controller: controller) {
                if !event.isARepeat {
                    ClipboardPanelActions.translate(item: selected, controller: controller)
                }
                return true
            }
            return false
        default:
            return false
        }
    }
}

@MainActor
enum ClipboardPanelActions {
    private static let supportedImageExts: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"
    ]

    static func firstExistingImageURL(in paths: [String]?) -> URL? {
        guard let paths else { return nil }
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard supportedImageExts.contains(url.pathExtension.lowercased()) else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                return url
            }
        }
        return nil
    }

    static func existingPDFURLs(in paths: [String]?) -> [URL] {
        guard let paths else { return [] }
        var out: [URL] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard url.pathExtension.lowercased() == "pdf" else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                out.append(url)
            }
        }
        return out
    }

    static func canTranslate(item: ClipboardItemSummary, controller: ClipboardController) -> Bool {
        switch item.kind {
        case .image:
            return controller.onTranslateImageData != nil
        case .fileURLs:
            return controller.onTranslateImageFileURL != nil && firstExistingImageURL(in: item.filePaths) != nil
        case .text:
            return false
        }
    }

    static func translate(item: ClipboardItemSummary, controller: ClipboardController) {
        switch item.kind {
        case .image:
            guard let onTranslate = controller.onTranslateImageData,
                  let png = controller.loadPreviewPayload(for: item.id)?.pngData
                    ?? controller.loadThumbnailImage(for: item.id)?.tiffRepresentation else { return }
            controller.hidePanel(restorePreviousApp: false)
            onTranslate(png, item.previewText)
        case .fileURLs:
            guard let onTranslateURL = controller.onTranslateImageFileURL,
                  let firstImageURL = firstExistingImageURL(in: item.filePaths) else { return }
            controller.hidePanel(restorePreviousApp: false)
            onTranslateURL(firstImageURL)
        case .text:
            break
        }
    }

    static func canOpenPDFs(item: ClipboardItemSummary, controller: ClipboardController) -> Bool {
        item.kind == .fileURLs && controller.onOpenPDFFileURLs != nil && !existingPDFURLs(in: item.filePaths).isEmpty
    }

    static func openPDFs(item: ClipboardItemSummary, controller: ClipboardController) {
        let pdfs = existingPDFURLs(in: item.filePaths)
        guard !pdfs.isEmpty, let onOpenPDFs = controller.onOpenPDFFileURLs else { return }
        controller.hidePanel(restorePreviousApp: false)
        onOpenPDFs(pdfs)
    }
}

struct ClipboardPanelView: View {
    @ObservedObject var controller: ClipboardController
    @FocusState private var searchFocused: Bool
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        VStack(spacing: 0) {
            headerBar
            Rectangle()
                .fill(.primary.opacity(0.09))
                .frame(height: 1)
            contentArea
            Rectangle()
                .fill(.primary.opacity(0.09))
                .frame(height: 1)
            footerBar
        }
        .frame(width: 792, height: 504)
        .background {
            WorkbenchBackdrop()
        }
        .clipShape(outerShape)
        .overlay {
            outerShape
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.16 : 0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .onAppear {
            searchFocused = true
        }
    }

    private var headerBar: some View {
        VStack(spacing: 11) {
            HStack(spacing: 11) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(accent)

                TextField("搜索剪贴板文本、来源应用或文件名…", text: $controller.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .regular))
                    .focused($searchFocused)
                    .quintbarFocusEffectDisabled()

                if !controller.query.isEmpty {
                    Button {
                        controller.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .workbenchSecondaryText()
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索词")
                }

                statusPill

                Button {
                    controller.hidePanel(restorePreviousApp: true)
                } label: {
                    ClipboardKeycap(text: "Esc")
                }
                .buttonStyle(.plain)
                .help("关闭面板（Esc）")
            }

            HStack(spacing: 6) {
                ForEach(ClipboardFilterCategory.allCases) { cat in
                    let active = controller.category == cat
                    let count = categoryCount(cat)
                    Button {
                        controller.category = cat
                    } label: {
                        HStack(spacing: 5) {
                            Text(cat.title)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                            if count > 0 || cat == .all {
                                Text("\(count)")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        active ? accent.opacity(0.22) : Color.primary.opacity(0.06),
                                        in: Capsule()
                                    )
                            }
                        }
                        .foregroundStyle(active ? accent : Color.primary.opacity(0.78))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(active ? accent.opacity(scheme == .dark ? 0.16 : 0.10) : Color.primary.opacity(0.035))
                        )
                        .overlay {
                            if active {
                                Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1)
                            }
                        }
                    }
                    .buttonStyle(WorkbenchPress())
                }
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(controller.totalStoredBytes), countStyle: .file))
                    .font(.system(size: 11.5, design: .rounded).monospacedDigit())
                    .workbenchTertiaryText()
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 15)
        .padding(.bottom, 12)
    }

    private func categoryCount(_ cat: ClipboardFilterCategory) -> Int {
        controller.items.filter { cat.matches($0) }.count
    }

    @ViewBuilder
    private var statusPill: some View {
        if !controller.settings.enabled {
            Label("记录未启用", systemImage: "pause.circle")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(WorkbenchColors.attention(for: scheme))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(WorkbenchColors.attention(for: scheme).opacity(0.14), in: Capsule())
        } else if controller.isPaused {
            Label("已暂停", systemImage: "pause.circle.fill")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(WorkbenchColors.attention(for: scheme))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(WorkbenchColors.attention(for: scheme).opacity(0.14), in: Capsule())
        }
    }

    @ViewBuilder
    private var contentArea: some View {
        let visible = controller.filteredItems
        if visible.isEmpty {
            QuintBarEmptyStateView(
                controller.items.isEmpty ? "剪贴板历史为空" : "没有匹配的记录",
                systemImage: "doc.on.clipboard",
                description: controller.settings.enabled
                    ? "复制文本、截图或 Finder 文件后，会自动以 AES-GCM 加密保存在本机。"
                    : "剪贴板历史当前未启用；开启后仅在本机 0700/0600 目录下加密记录。"
            ) {
                if !controller.settings.enabled {
                    Button("立即开启剪贴板记录") {
                        controller.setEnabled(true)
                    }
                    .workbenchGlassButton(prominent: true)
                    .tint(WorkbenchColors.controlTint(for: scheme))
                }
            }
        } else {
            HStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                                ClipboardRowView(
                                    item: item,
                                    quickIndex: index < 9 ? (index + 1) : nil,
                                    thumbnail: item.kind == .image ? controller.loadThumbnailImage(for: item.id) : nil,
                                    isSelected: controller.selectedItem?.id == item.id,
                                    accent: accent,
                                    onSelect: { controller.selectedID = item.id },
                                    onActivate: { _ = controller.activateItem(id: item.id, plainTextOnly: false) },
                                    onTogglePin: { controller.togglePin(id: item.id) },
                                    onDelete: { controller.deleteItem(id: item.id) },
                                    onTranslate: ClipboardPanelActions.canTranslate(item: item, controller: controller)
                                        ? { ClipboardPanelActions.translate(item: item, controller: controller) }
                                        : nil,
                                    onOpenPDFs: ClipboardPanelActions.canOpenPDFs(item: item, controller: controller)
                                        ? { ClipboardPanelActions.openPDFs(item: item, controller: controller) }
                                        : nil
                                )
                                .id(item.id)
                            }
                        }
                        .padding(10)
                    }
                    .quintbarOnChange(of: controller.selectedID) { _, next in
                        if let next {
                            proxy.scrollTo(next, anchor: .center)
                        }
                    }
                }
                .frame(width: 396)
                .background(Color.primary.opacity(scheme == .dark ? 0.025 : 0.018))

                Rectangle()
                    .fill(.primary.opacity(0.09))
                    .frame(width: 1)

                ClipboardPreviewPane(controller: controller, item: controller.selectedItem, accent: accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 14) {
            legendItem(keys: ["↩"], label: controller.settings.autoPaste ? "写回并粘贴" : "写回")
            legendItem(keys: ["⌥", "↩"], label: "纯文本")
            legendItem(keys: ["⌘1…9"], label: "直达")
            legendItem(keys: ["⌘P"], label: "固定")
            legendItem(keys: ["⌘⌫"], label: "删除")
            Spacer(minLength: 8)
            if let error = controller.errorMessage {
                Text(error)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.red)
                    .lineLimit(1)
            } else if let status = controller.statusMessage {
                Text(status)
                    .font(.system(size: 11.5))
                    .workbenchSecondaryText()
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
    }

    private func legendItem(keys: [String], label: String) -> some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { k in
                ClipboardKeycap(text: k)
            }
            Text(label)
                .font(.system(size: 11.5))
                .workbenchSecondaryText()
        }
    }
}

struct ClipboardKeycap: View {
    let text: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
            .workbenchSecondaryText()
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.09 : 0.06))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
            }
    }
}

private struct ClipboardRowView: View {
    let item: ClipboardItemSummary
    let quickIndex: Int?
    let thumbnail: NSImage?
    let isSelected: Bool
    let accent: Color
    let onSelect: () -> Void
    let onActivate: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void
    var onTranslate: (() -> Void)? = nil
    var onOpenPDFs: (() -> Void)? = nil

    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        HStack(spacing: 11) {
            leadingVisual

            VStack(alignment: .leading, spacing: 3) {
                Text(item.previewText)
                    .font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                HStack(spacing: 6) {
                    if let app = item.sourceAppName, !app.isEmpty {
                        Text(app)
                            .fontWeight(.medium)
                        Text("·")
                    }
                    Text(Self.relativeTime(item.createdAt))
                    Text("·")
                    Text(metadataBadge)
                }
                .font(.system(size: 11).monospacedDigit())
                .workbenchSecondaryText()
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
            }

            if let quickIndex {
                Text("⌘\(quickIndex)")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isSelected ? accent : WorkbenchColors.tertiaryText(for: scheme))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(isSelected ? accent.opacity(0.14) : Color.primary.opacity(0.04))
                    )
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if isSelected {
                shape.fill(accent.opacity(scheme == .dark ? 0.19 : 0.11))
            } else if hovered {
                shape.fill(Color.primary.opacity(scheme == .dark ? 0.055 : 0.04))
            }
        }
        .overlay {
            if isSelected {
                shape.strokeBorder(accent.opacity(scheme == .dark ? 0.36 : 0.28), lineWidth: 1)
            }
        }
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onTapGesture(count: 2, perform: onActivate)
        .onTapGesture(count: 1, perform: onSelect)
        .contextMenu {
            if let onTranslate {
                Button {
                    onTranslate()
                } label: {
                    Label("翻译图片… (⌘T)", systemImage: "character.bubble")
                }
                Divider()
            } else if let onOpenPDFs {
                Button {
                    onOpenPDFs()
                } label: {
                    Label("处理 PDF…", systemImage: "doc.richtext")
                }
                Divider()
            }
            Button(controllerActionTitle) { onActivate() }
            Button(item.isPinned ? "取消固定 (⌘P)" : "固定在历史中 (⌘P)", action: onTogglePin)
            Divider()
            Button("删除此条 (⌘⌫)", role: .destructive, action: onDelete)
        }
    }

    private var controllerActionTitle: String {
        "写回系统剪贴板"
    }

    @ViewBuilder
    private var leadingVisual: some View {
        if item.kind == .image, let thumbnail {
            Image(nsImage: thumbnail)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 34, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(.primary.opacity(0.16), lineWidth: 0.75)
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.22) : Color.primary.opacity(0.06))
                Image(systemName: item.kind.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isSelected ? accent : .secondary)
            }
            .frame(width: 34, height: 34)
        }
    }

    private var metadataBadge: String {
        switch item.kind {
        case .text:
            if let chars = item.characterCount {
                return "\(chars) 字符"
            }
            return ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file)
        case .image:
            if let w = item.imagePixelWidth, let h = item.imagePixelHeight {
                return "\(w)×\(h)"
            }
            return ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file)
        case .fileURLs:
            let count = item.filePaths?.count ?? 1
            return "\(count) 个项目"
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
    let accent: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let item {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label(item.kind.title, systemImage: item.kind.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)

                    if let appName = item.sourceAppName, !appName.isEmpty {
                        Text(appName)
                            .font(.system(size: 11.5, weight: .medium))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .workbenchSecondaryText()
                    }

                    Spacer(minLength: 4)

                    Button {
                        controller.togglePin(id: item.id)
                    } label: {
                        Image(systemName: item.isPinned ? "pin.fill" : "pin")
                            .foregroundStyle(item.isPinned ? accent : .primary.opacity(0.82))
                    }
                    .controlSize(.small)
                    .workbenchGlassButton()
                    .help(item.isPinned ? "取消固定（⌘P）" : "固定此记录（⌘P）")

                    if item.kind != .image {
                        Button("纯文本") {
                            _ = controller.activateItem(id: item.id, plainTextOnly: true)
                        }
                        .controlSize(.small)
                        .workbenchGlassButton()
                    }

                    if ClipboardPanelActions.canTranslate(item: item, controller: controller) {
                        Button("翻译图片") {
                            ClipboardPanelActions.translate(item: item, controller: controller)
                        }
                        .controlSize(.small)
                        .workbenchGlassButton()
                    } else if ClipboardPanelActions.canOpenPDFs(item: item, controller: controller) {
                        Button("处理 PDF") {
                            ClipboardPanelActions.openPDFs(item: item, controller: controller)
                        }
                        .controlSize(.small)
                        .workbenchGlassButton()
                    }

                    Button(controller.settings.autoPaste ? "粘贴" : "写回") {
                        _ = controller.activateItem(id: item.id, plainTextOnly: false)
                    }
                    .controlSize(.small)
                    .workbenchGlassButton(prominent: true)
                    .tint(WorkbenchColors.controlTint(for: scheme))
                }

                metadataStrip(for: item)

                Rectangle()
                    .fill(.primary.opacity(0.08))
                    .frame(height: 1)

                previewContent(for: item)
            }
            .padding(16)
        } else {
            Spacer()
        }
    }

    private func firstExistingImageURL(in paths: [String]?) -> URL? {
        guard let paths else { return nil }
        let exts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"]
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard exts.contains(url.pathExtension.lowercased()) else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                return url
            }
        }
        return nil
    }

    private func existingPDFURLs(in paths: [String]?) -> [URL] {
        guard let paths else { return [] }
        var out: [URL] = []
        for path in paths {
            let url = URL(fileURLWithPath: path)
            guard url.pathExtension.lowercased() == "pdf" else { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue {
                out.append(url)
            }
        }
        return out
    }

    private func metadataStrip(for item: ClipboardItemSummary) -> some View {
        HStack(spacing: 12) {
            if let chars = item.characterCount {
                Label("\(chars) 字符", systemImage: "character.cursor.ibeam")
            }
            if let w = item.imagePixelWidth, let h = item.imagePixelHeight {
                Label("\(w) × \(h) px", systemImage: "aspectratio")
            }
            Label(
                ByteCountFormatter.string(fromByteCount: Int64(item.byteCount), countStyle: .file),
                systemImage: "internaldrive"
            )
            Spacer()
        }
        .font(.system(size: 11.5).monospacedDigit())
        .workbenchTertiaryText()
    }

    @ViewBuilder
    private func previewContent(for item: ClipboardItemSummary) -> some View {
        switch item.kind {
        case .text:
            let fullText = controller.loadPreviewPayload(for: item.id)?.text ?? item.previewText
            ScrollView {
                Text(fullText)
                    .font(.system(size: 13, design: .monospaced))
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 1)
            }

        case .image:
            VStack(spacing: 10) {
                if let image = controller.loadThumbnailImage(for: item.id) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035))
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(.primary.opacity(0.10), lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contextMenu {
                            if ClipboardPanelActions.canTranslate(item: item, controller: controller) {
                                Button {
                                    ClipboardPanelActions.translate(item: item, controller: controller)
                                } label: {
                                    Label("翻译图片…", systemImage: "character.bubble")
                                }
                                Divider()
                            }
                            Button {
                                _ = controller.activateItem(id: item.id, plainTextOnly: false)
                            } label: {
                                Label(controller.settings.autoPaste ? "写回并粘贴" : "写回系统剪贴板", systemImage: "doc.on.clipboard")
                            }
                            Button {
                                controller.togglePin(id: item.id)
                            } label: {
                                Label(item.isPinned ? "取消固定" : "固定在历史中", systemImage: item.isPinned ? "pin.slash" : "pin")
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .fileURLs:
            let paths = item.filePaths ?? []
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(paths, id: \.self) { path in
                        let url = URL(fileURLWithPath: path)
                        let exists = FileManager.default.fileExists(atPath: path)
                        let isImageFile = exists && ClipboardPanelActions.firstExistingImageURL(in: [path]) != nil
                        let isPDFFile = exists && !ClipboardPanelActions.existingPDFURLs(in: [path]).isEmpty
                        HStack(spacing: 10) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                                .resizable()
                                .frame(width: 24, height: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(url.lastPathComponent)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .lineLimit(1)
                                Text((path as NSString).abbreviatingWithTildeInPath)
                                    .font(.system(size: 11, design: .monospaced))
                                    .workbenchSecondaryText()
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            if exists {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                } label: {
                                    Image(systemName: "arrow.right.circle")
                                        .workbenchSecondaryText()
                                }
                                .buttonStyle(.plain)
                                .help("在 Finder 中定位")
                            } else {
                                Text("已移动")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(WorkbenchColors.attention(for: scheme))
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .contextMenu {
                            if isImageFile, let onTranslateURL = controller.onTranslateImageFileURL {
                                Button {
                                    controller.hidePanel(restorePreviousApp: false)
                                    onTranslateURL(url)
                                } label: {
                                    Label("翻译图片…", systemImage: "character.bubble")
                                }
                                Divider()
                            } else if isPDFFile, let onOpenPDFs = controller.onOpenPDFFileURLs {
                                Button {
                                    controller.hidePanel(restorePreviousApp: false)
                                    onOpenPDFs([url])
                                } label: {
                                    Label("处理 PDF…", systemImage: "doc.richtext")
                                }
                                Divider()
                            }
                            if exists {
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([url])
                                } label: {
                                    Label("在 Finder 中显示", systemImage: "folder")
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
