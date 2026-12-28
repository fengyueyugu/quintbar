import AppKit
import Quartz

@MainActor final class QuickToolsWindow: NSPanel {
    static let width: CGFloat = 700
    static let headerHeight: CGFloat = 80
    static let rowHeight: CGFloat = 56
    static let footerHeight: CGFloat = 32
    static let maxVisibleRows = 8
    static let cornerRadius: CGFloat = 18

    // Transparent padding around the visible panel so a custom CoreAnimation drop shadow renders smoothly
    // with `window.hasShadow = false`, eliminating WindowServer square corner artifacts on macOS 26.x.
    static let shadowSideInset: CGFloat = 32
    static let shadowTopInset: CGFloat = 20
    static let shadowBottomInset: CGFloat = 38

    static let accent = NSColor(name: "QuintBarQuickAccent") { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return isDark
            ? NSColor(srgbRed: 1.0, green: 0.69, blue: 0.51, alpha: 1)
            : NSColor(srgbRed: 0.63, green: 0.22, blue: 0.12, alpha: 1)
    }

    static func placeholderAttributes(for appearance: NSAppearance?) -> [NSAttributedString.Key: Any] {
        let isDark = (appearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let color = isDark
            ? NSColor(white: 1.0, alpha: 0.28)
            : NSColor(white: 0.0, alpha: 0.28)
        return [
            .font: NSFont.systemFont(ofSize: 27, weight: .light),
            .foregroundColor: color
        ]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    let input = NSTextField()
    let table = QuickResultTable()
    let logo = NSButton()
    private let rootContainer = QuickPassthroughView()
    private let shadowView = QuickShadowView(cornerRadius: QuickToolsWindow.cornerRadius)
    let panelSurface = QuickFlippedView()
    private let vibrancySurface: NSView
    private let tintView = QuickRoundedTintView(cornerRadius: QuickToolsWindow.cornerRadius)
    private let rimView = QuickInnerRimView(cornerRadius: QuickToolsWindow.cornerRadius)
    private let appearanceWatcher: DynamicLayerView
    private let headerDivider = DynamicLayerView { view in
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        view.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.14 : 0.10).cgColor
    }
    private let footerDivider = DynamicLayerView { view in
        let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        view.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.12 : 0.08).cgColor
    }
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private let footerLeft = NSTextField(labelWithString: "")
    private let footerRight = NSTextField(labelWithString: "")
    private var preview: QLPreviewView?
    private(set) var previewedURL: URL?
    private let previewTitle = NSTextField(labelWithString: "")
    private let confirmation = QuickFlippedView()
    private let question = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    let cancelButton = NSButton(title: "取消", target: nil, action: nil)
    let confirmButton = NSButton(title: "确认执行  ⌘↩", target: nil, action: nil)

    private let screenFrame: NSRect
    private let panelWidth: CGFloat
    private var panelHeight: CGFloat = QuickToolsWindow.headerHeight
    private var placeholderText = ""
    private var usingAccentFooter = false
    var keyHandler: ((NSEvent) -> Bool)?
    var previewContextMenuHandler: ((NSPoint, NSView) -> Void)?
    var previewing: Bool { preview != nil }

    /// Visible panel bounds inside screen coordinates (excludes transparent shadow margin).
    var panelFrame: NSRect {
        NSRect(
            x: frame.minX + Self.shadowSideInset,
            y: frame.minY + Self.shadowBottomInset,
            width: panelWidth,
            height: panelHeight
        )
    }

    init(on screen: NSScreen?) {
        screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        panelWidth = min(Self.width, screenFrame.width - 32 - Self.shadowSideInset * 2)
        let initialPanelRect = NSRect(x: Self.shadowSideInset, y: Self.shadowTopInset, width: panelWidth, height: Self.headerHeight)
        let initialWindowRect = NSRect(
            x: 0, y: 0,
            width: panelWidth + Self.shadowSideInset * 2,
            height: Self.headerHeight + Self.shadowTopInset + Self.shadowBottomInset
        )
        let initialIsDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        vibrancySurface = QuintBarAppKitCompat.makeStableFloatingBackdrop(
            frame: initialPanelRect,
            cornerRadius: Self.cornerRadius,
            isDark: initialIsDark
        )
        var appearanceRefresh: ((DynamicLayerView) -> Void)?
        appearanceWatcher = DynamicLayerView { view in appearanceRefresh?(view) }

        super.init(contentRect: initialWindowRect,
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "QuintBar 快捷工具"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        // Disable WindowServer's rectangular borderless-panel shadow; we render a crisp masked CoreAnimation shadow instead.
        hasShadow = false
        hidesOnDeactivate = false
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        acceptsMouseMovedEvents = true

        rootContainer.frame = initialWindowRect
        rootContainer.autoresizingMask = [.width, .height]
        contentView = rootContainer

        shadowView.frame = initialWindowRect
        shadowView.autoresizingMask = [.width, .height]
        shadowView.update(panelRect: initialPanelRect, isDark: initialIsDark)
        rootContainer.addSubview(shadowView)

        panelSurface.frame = initialPanelRect
        rootContainer.addSubview(panelSurface)

        vibrancySurface.frame = panelSurface.bounds
        vibrancySurface.autoresizingMask = [.width, .height]
        panelSurface.addSubview(vibrancySurface)

        tintView.frame = panelSurface.bounds
        tintView.autoresizingMask = [.width, .height]
        panelSurface.addSubview(tintView)

        rimView.frame = panelSurface.bounds
        rimView.autoresizingMask = [.width, .height]
        panelSurface.addSubview(rimView)

        rootContainer.activeRect = { [weak self] in
            self?.panelSurface.frame ?? .zero
        }

        appearanceRefresh = { [weak self] view in
            guard let self else { return }
            let isDark = view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            QuintBarAppKitCompat.updateStableFloatingBackdrop(
                self.vibrancySurface, isDark: isDark, cornerRadius: Self.cornerRadius
            )
            self.tintView.update(isDark: isDark)
            self.rimView.update(isDark: isDark)
            self.shadowView.update(panelRect: self.panelSurface.frame, isDark: isDark)
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                self.applyTextColors(isDark: isDark)
                self.applyPlaceholder()
            }
        }

        appearanceWatcher.frame = .zero
        panelSurface.addSubview(appearanceWatcher)

        // Seamless Alfred-style single search bar header without a heavy inset pill.
        input.frame = NSRect(x: 24, y: 19, width: panelWidth - 98, height: 42)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.font = .systemFont(ofSize: 34, weight: .light)
        input.textColor = .labelColor
        input.usesSingleLineMode = true
        input.cell?.isScrollable = true
        input.setAccessibilityLabel("搜索应用、文件、项目或系统指令")
        panelSurface.addSubview(input)
        initialFirstResponder = input

        logo.frame = NSRect(x: panelWidth - 64, y: 17, width: 46, height: 46)
        logo.isBordered = false
        logo.title = ""
        logo.image = Brand.mark(size: 42)
        logo.imagePosition = .imageOnly
        logo.imageScaling = .scaleProportionallyDown
        logo.alphaValue = 0.88
        logo.toolTip = "快捷工具设置  ⌘,"
        logo.setAccessibilityLabel("快捷工具设置")
        panelSurface.addSubview(logo)

        headerDivider.frame = NSRect(x: 16, y: Self.headerHeight, width: panelWidth - 32, height: 0.75)
        headerDivider.isHidden = true
        panelSurface.addSubview(headerDivider)

        footerDivider.frame = NSRect(x: 16, y: Self.headerHeight, width: panelWidth - 32, height: 0.75)
        footerDivider.isHidden = true
        panelSurface.addSubview(footerDivider)

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.scrollerStyle = .overlay
        table.style = .plain
        table.backgroundColor = .clear
        table.headerView = nil
        table.intercellSpacing = .zero
        table.rowHeight = Self.rowHeight
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.allowsColumnReordering = false
        table.setAccessibilityLabel("搜索结果")
        let column = NSTableColumn(identifier: .init("result"))
        column.width = panelWidth - 16
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scroll.documentView = table
        panelSurface.addSubview(scroll)

        message.frame = NSRect(x: 24, y: Self.headerHeight + 17, width: panelWidth - 48, height: 22)
        message.font = .systemFont(ofSize: 14.5, weight: .regular)
        message.textColor = .secondaryLabelColor
        message.lineBreakMode = .byTruncatingMiddle
        panelSurface.addSubview(message)

        for label in [footerLeft, footerRight] {
            label.font = .systemFont(ofSize: 11.5, weight: .regular)
            label.lineBreakMode = .byTruncatingMiddle
            label.isHidden = true
            panelSurface.addSubview(label)
        }
        footerLeft.textColor = Self.accent
        footerRight.textColor = .tertiaryLabelColor
        footerRight.alignment = .right

        previewTitle.font = .systemFont(ofSize: 13, weight: .medium)
        previewTitle.textColor = .secondaryLabelColor
        previewTitle.lineBreakMode = .byTruncatingMiddle
        panelSurface.addSubview(previewTitle)

        confirmation.frame = NSRect(x: 0, y: Self.headerHeight, width: panelWidth, height: 148)
        confirmation.isHidden = true
        question.frame = NSRect(x: 24, y: 24, width: panelWidth - 48, height: 28)
        question.font = .systemFont(ofSize: 19, weight: .semibold)
        question.textColor = .labelColor
        question.lineBreakMode = .byTruncatingMiddle
        detail.frame = NSRect(x: 24, y: 58, width: panelWidth - 48, height: 42)
        detail.font = .systemFont(ofSize: 13.5)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byTruncatingTail
        cancelButton.frame = NSRect(x: panelWidth - 250, y: 104, width: 84, height: 32)
        confirmButton.frame = NSRect(x: panelWidth - 156, y: 104, width: 132, height: 32)
        confirmButton.bezelStyle = .rounded
        cancelButton.bezelStyle = .rounded
        confirmButton.bezelColor = Self.accent
        for view in [question, detail, cancelButton, confirmButton] { confirmation.addSubview(view) }
        panelSurface.addSubview(confirmation)

        // Trigger initial appearance styling cleanly.
        appearanceWatcher.viewDidChangeEffectiveAppearance()
        showResults(count: 0, message: "")
    }

    func setPlaceholder(_ text: String) {
        placeholderText = text
        applyPlaceholder()
    }

    private func applyTextColors(isDark: Bool) {
        let primary = isDark ? NSColor(white: 1.0, alpha: 0.92) : NSColor(white: 0.08, alpha: 0.92)
        let secondary = isDark ? NSColor(white: 1.0, alpha: 0.62) : NSColor(white: 0.08, alpha: 0.62)
        let tertiary = isDark ? NSColor(white: 1.0, alpha: 0.44) : NSColor(white: 0.08, alpha: 0.46)
        input.textColor = primary
        if let editor = input.currentEditor() as? NSTextView {
            editor.textColor = primary
            editor.insertionPointColor = primary
        }
        message.textColor = secondary
        previewTitle.textColor = secondary
        question.textColor = primary
        detail.textColor = secondary
        footerRight.textColor = tertiary
        footerLeft.textColor = usingAccentFooter ? Self.accent : tertiary
    }

    private func applyPlaceholder() {
        guard !placeholderText.isEmpty else {
            input.placeholderAttributedString = nil
            return
        }
        let attrs = Self.placeholderAttributes(for: appearanceWatcher.effectiveAppearance)
        input.placeholderAttributedString = NSAttributedString(string: placeholderText, attributes: attrs)
    }

    private func resize(height: CGFloat) {
        panelHeight = height
        // Place the visible search bar comfortably in the upper-middle third, just like Alfred.
        let top = min(screenFrame.maxY - 24, screenFrame.midY + 240)
        let visibleRect = NSRect(x: round(screenFrame.midX - panelWidth / 2), y: round(top - height),
                                 width: panelWidth, height: height)
        let windowRect = NSRect(
            x: visibleRect.minX - Self.shadowSideInset,
            y: visibleRect.minY - Self.shadowBottomInset,
            width: visibleRect.width + Self.shadowSideInset * 2,
            height: visibleRect.height + Self.shadowTopInset + Self.shadowBottomInset
        )
        let localPanelRect = NSRect(x: Self.shadowSideInset, y: Self.shadowTopInset,
                                    width: panelWidth, height: height)
        if frame != windowRect { setFrame(windowRect, display: true) }
        panelSurface.frame = localPanelRect
        let isDark = appearanceWatcher.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        shadowView.frame = NSRect(origin: .zero, size: windowRect.size)
        shadowView.update(panelRect: localPanelRect, isDark: isDark)
    }

    func showResults(count: Int, message text: String, fileQuery: QuickFileQuery? = nil, fallbackNote: String? = nil) {
        hidePreview()
        confirmation.isHidden = true
        let expanded = count > 0 || !text.isEmpty || fileQuery != nil
        headerDivider.isHidden = !expanded
        scroll.isHidden = count == 0
        message.isHidden = count > 0 || text.isEmpty
        message.stringValue = text

        let showFooterBar = count > 0 || fileQuery != nil
        let footer: CGFloat = showFooterBar ? Self.footerHeight : 0
        let maxRows = min(Self.maxVisibleRows, max(1, Int((screenFrame.height - 128 - footer) / Self.rowHeight)))
        let listHeight = CGFloat(min(count, maxRows)) * Self.rowHeight
        let bodyHeight: CGFloat
        if count > 0 {
            bodyHeight = Self.headerHeight + 6 + listHeight + 6
        } else if !text.isEmpty {
            bodyHeight = Self.headerHeight + 56
        } else {
            bodyHeight = Self.headerHeight
        }
        resize(height: bodyHeight + footer)

        footerDivider.isHidden = !showFooterBar
        footerLeft.isHidden = !showFooterBar
        footerRight.isHidden = !showFooterBar
        if showFooterBar {
            footerDivider.frame = NSRect(x: 16, y: bodyHeight, width: panelWidth - 32, height: 0.75)
            footerLeft.frame = NSRect(x: 20, y: bodyHeight + 7, width: max(0, panelWidth - 332), height: 18)
            footerRight.frame = NSRect(x: panelWidth - 308, y: bodyHeight + 7, width: 288, height: 18)
            if let fileQuery {
                let names = fileQuery.words.map { "「" + $0 + "」" }.joined(separator: " ")
                var summary = names.isEmpty ? "最近修改的文件" : "文件名含 " + names
                if let type = fileQuery.typeName { summary += "  ·  " + type }
                if names.isEmpty && fileQuery.typeName == nil { summary += "  ·  支持拼音或「xx ppt」" }
                usingAccentFooter = true
                footerLeft.textColor = Self.accent
                footerLeft.stringValue = summary
                footerRight.stringValue = "空格分词"
            } else if let fallbackNote {
                usingAccentFooter = true
                footerLeft.textColor = Self.accent
                footerLeft.stringValue = fallbackNote
                footerRight.stringValue = "↩ 打开  ⌘Y 预览  → 更多"
            } else {
                let isDark = appearanceWatcher.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                usingAccentFooter = false
                footerLeft.textColor = isDark ? NSColor(white: 1.0, alpha: 0.44) : NSColor(white: 0.08, alpha: 0.46)
                footerLeft.stringValue = "共 \(count) 项"
                footerRight.stringValue = "↩ 执行  Tab 补全  ⌘1–8 直达"
            }
        }

        scroll.frame = NSRect(x: 8, y: Self.headerHeight + 6, width: panelWidth - 16, height: listHeight)
        table.frame.size.width = scroll.contentSize.width
        table.tableColumns.first?.width = scroll.contentSize.width
        table.reloadData()
    }

    func showFileKeys(for operation: QuickOperation, navigating: Bool, searchingFiles: Bool = false) {
        guard !footerRight.isHidden else { return }
        switch operation {
        case .reveal:
            footerRight.stringValue = (searchingFiles && !navigating)
                ? "空格分词  ⌘Y 预览  → 更多"
                : "空格预览  ⌘Y 预览  → 更多"
        case .project:
            footerRight.stringValue = (searchingFiles && !navigating)
                ? "空格分词  → 更多操作"
                : "↩ Finder  空格 iTerm  → 更多"
        case .complete:
            footerRight.stringValue = "↩ / Tab 筛选对象  ⌘1–8 直达"
        case .system(let cmd) where cmd.defaultConfirmation:
            footerRight.stringValue = "↩ 进入确认  Tab 补全  ⌘1–8 直达"
        case .system, .running, .eject:
            footerRight.stringValue = "↩ 执行  Tab 补全  ⌘1–8 直达"
        case .builtinTool:
            footerRight.stringValue = "↩ 打开工具  ⌘1–8 直达"
        case .launch:
            footerRight.stringValue = "↩ 打开应用  → 更多  ⌘1–8 直达"
        case .settings:
            footerRight.stringValue = "↩ 设置文件搜索范围"
        default:
            break
        }
    }

    func beginLookup() {
        // Keep the last painted rows in place during a short lookup to avoid flicker.
        if scroll.isHidden { showResults(count: 0, message: "正在搜索…") }
    }

    func showPreview(_ url: URL) {
        footerDivider.isHidden = true
        footerLeft.isHidden = true
        footerRight.isHidden = true
        scroll.isHidden = true
        message.isHidden = true
        confirmation.isHidden = true
        headerDivider.isHidden = false
        let height = max(160, min(440, screenFrame.height / 2 - 12))
        resize(height: height + Self.headerHeight + 40)
        previewedURL = url
        previewTitle.frame = NSRect(x: 20, y: Self.headerHeight + 9, width: panelWidth - 40, height: 20)
        if QuickOperation.isSupportedImageFile(url) {
            previewTitle.stringValue = url.lastPathComponent + "   ·   ⌘T 翻译图片   ·   右键更多   ·   空格关闭预览"
        } else if QuickOperation.isSupportedPDFFile(url) {
            previewTitle.stringValue = url.lastPathComponent + "   ·   ⌘T 处理 PDF   ·   右键更多   ·   空格关闭预览"
        } else {
            previewTitle.stringValue = url.lastPathComponent + "   ·   右键更多   ·   空格关闭预览"
        }
        previewTitle.isHidden = false
        if preview == nil {
            let bounds = NSRect(x: 10, y: Self.headerHeight + 34, width: panelWidth - 20, height: height)
            guard let view = QLPreviewView(frame: bounds, style: .normal) else { return }
            view.autostarts = false
            view.shouldCloseWithWindow = false
            preview = view
            panelSurface.addSubview(view)
        }
        preview?.previewItem = url as NSURL
    }

    func hidePreview() {
        previewedURL = nil
        previewTitle.isHidden = true
        preview?.close()
        preview?.removeFromSuperview()
        preview = nil
    }

    func showConfirmation(title: String, warning: String) {
        hidePreview()
        footerDivider.isHidden = true
        footerLeft.isHidden = true
        footerRight.isHidden = true
        message.isHidden = true
        scroll.isHidden = true
        headerDivider.isHidden = false
        confirmation.isHidden = false
        question.stringValue = "确认" + title + "？"
        detail.stringValue = warning
        resize(height: Self.headerHeight + 148)
    }

    private var composing: Bool { (input.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    func triggerPreviewContextMenu(at point: NSPoint? = nil) -> Bool {
        guard previewing, let previewContextMenuHandler else { return false }
        let target = point ?? NSPoint(x: panelSurface.bounds.midX, y: panelSurface.bounds.midY)
        previewContextMenuHandler(target, panelSurface)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if previewing,
           event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            let point = panelSurface.convert(event.locationInWindow, from: nil)
            if preview?.frame.contains(point) == true || previewTitle.frame.contains(point) == true,
               let previewContextMenuHandler {
                previewContextMenuHandler(point, panelSurface)
                return
            }
        }
        if event.type == .keyDown, !composing, keyHandler?(event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if !composing, keyHandler?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

final class QuickFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class QuickPassthroughView: NSView {
    override var isFlipped: Bool { true }
    var activeRect: (() -> NSRect)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let rect = activeRect?(), !rect.contains(point) { return nil }
        return super.hitTest(point)
    }
}

/// Draws a soft floating-panel drop shadow strictly *outside* the rounded panel silhouette
/// using an even-odd hole mask so translucent glass behind the panel is never darkened.
private final class QuickShadowView: NSView {
    override var isFlipped: Bool { true }
    private let cornerRadius: CGFloat
    private let caster = CAShapeLayer()
    private let cutoutMask = CAShapeLayer()

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(caster)
        cutoutMask.fillRule = .evenOdd
        layer?.mask = cutoutMask
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(panelRect: NSRect, isDark: Bool) {
        guard let root = layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let panelPath = CGPath(roundedRect: panelRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        caster.frame = root.bounds
        caster.path = panelPath
        caster.fillColor = NSColor.black.cgColor
        caster.shadowPath = panelPath
        caster.shadowColor = NSColor.black.cgColor
        caster.shadowOpacity = isDark ? 0.48 : 0.24
        caster.shadowRadius = 16
        caster.shadowOffset = CGSize(width: 0, height: 10)

        let outer = CGMutablePath()
        outer.addRect(root.bounds.insetBy(dx: -80, dy: -80))
        outer.addPath(panelPath)
        cutoutMask.frame = root.bounds
        cutoutMask.path = outer
        CATransaction.commit()
    }
}

/// Light tint wash clipped inside the exact rounded panel shape.
private final class QuickRoundedTintView: NSView {
    override var isFlipped: Bool { true }
    private let cornerRadius: CGFloat
    private let fillLayer = CAShapeLayer()
    private var isDark = false

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(fillLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        refresh()
    }

    func update(isDark: Bool) {
        self.isDark = isDark
        refresh()
    }

    private func refresh() {
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fillLayer.frame = bounds
        fillLayer.path = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        if opaque {
            fillLayer.fillColor = NSColor.clear.cgColor
        } else {
            fillLayer.fillColor = isDark
                ? NSColor(srgbRed: 0.09, green: 0.09, blue: 0.11, alpha: 0.22).cgColor
                : NSColor(srgbRed: 0.99, green: 0.99, blue: 1.0, alpha: 0.26).cgColor
        }
        CATransaction.commit()
    }
}

/// Crisp 0.75 pt inner hairline rim drawn strictly inside the rounded panel edge.
private final class QuickInnerRimView: NSView {
    override var isFlipped: Bool { true }
    private let cornerRadius: CGFloat
    private let rimLayer = CAShapeLayer()
    private var isDark = false

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        rimLayer.fillColor = nil
        rimLayer.lineWidth = 0.75
        layer?.addSublayer(rimLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        refresh()
    }

    func update(isDark: Bool) {
        self.isDark = isDark
        refresh()
    }

    private func refresh() {
        let inset: CGFloat = 0.4
        let rect = bounds.insetBy(dx: inset, dy: inset)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rimLayer.frame = bounds
        rimLayer.path = CGPath(
            roundedRect: rect,
            cornerWidth: max(1, cornerRadius - inset),
            cornerHeight: max(1, cornerRadius - inset),
            transform: nil
        )
        rimLayer.strokeColor = isDark
            ? NSColor(white: 1.0, alpha: 0.16).cgColor
            : NSColor(white: 0.0, alpha: 0.12).cgColor
        CATransaction.commit()
    }
}

private final class DynamicLayerView: NSView {
    private let refresh: (DynamicLayerView) -> Void
    init(refresh: @escaping (DynamicLayerView) -> Void) {
        self.refresh = refresh
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { refresh(self) }
    }
}

final class QuickResultTable: NSTableView {
    var clicked: ((Int, Bool) -> Void)?
    override var acceptsFirstResponder: Bool { false }
    override func mouseDown(with event: NSEvent) { click(event, menu: event.modifierFlags.contains(.control)) }
    override func rightMouseDown(with event: NSEvent) { click(event, menu: true) }

    private func click(_ event: NSEvent, menu: Bool) {
        let index = row(at: convert(event.locationInWindow, from: nil))
        if index >= 0 { clicked?(index, menu) }
    }
}

final class QuickResultCell: NSTableCellView {
    private let iconBadge = NSView()
    private let artwork = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let badge = NSTextField(labelWithString: "")
    private let keycap = NSView()
    private let hint = NSTextField(labelWithString: "")
    private var currentResult: QuickResult?
    private var isSymbolArtwork = false
    private var currentRow = 0
    private var isSelectedRow = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        iconBadge.wantsLayer = true
        iconBadge.layer?.cornerRadius = 10
        artwork.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 16.5, weight: .regular)
        subtitle.font = .systemFont(ofSize: 12)
        badge.font = .systemFont(ofSize: 11, weight: .medium)
        badge.alignment = .right
        keycap.wantsLayer = true
        keycap.layer?.cornerRadius = 6
        hint.font = .systemFont(ofSize: 12.5, weight: .medium)
        hint.alignment = .center
        title.lineBreakMode = .byTruncatingMiddle
        subtitle.lineBreakMode = .byTruncatingMiddle
        addSubview(iconBadge)
        addSubview(artwork)
        addSubview(title)
        addSubview(subtitle)
        addSubview(badge)
        addSubview(keycap)
        keycap.addSubview(hint)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        highlight(isSelectedRow, row: currentRow)
    }

    override func layout() {
        super.layout()
        iconBadge.frame = NSRect(x: 12, y: 9, width: 38, height: 38)
        if isSymbolArtwork {
            artwork.frame = NSRect(x: 19, y: 16, width: 24, height: 24)
        } else {
            artwork.frame = NSRect(x: 12, y: 9, width: 38, height: 38)
        }
        let textX: CGFloat = 62
        let trailingReserved: CGFloat = 102
        let textWidth = max(40, bounds.width - textX - trailingReserved)
        title.frame = NSRect(x: textX, y: 27, width: textWidth, height: 22)
        subtitle.frame = NSRect(x: textX, y: 8, width: textWidth, height: 16)
        badge.frame = NSRect(x: bounds.width - 96, y: 20, width: 38, height: 16)
        keycap.frame = NSRect(x: bounds.width - 50, y: 16, width: 36, height: 24)
        hint.frame = NSRect(x: 0, y: 3, width: 36, height: 18)
    }

    func configure(_ result: QuickResult, row: Int, selected: Bool) {
        currentResult = result
        subtitle.stringValue = result.subtitle
        badge.stringValue = result.category
        toolTip = result.subtitle
        setAccessibilityLabel(result.title + "，" + result.category + "，" + result.subtitle)
        if let url = result.iconURL {
            isSymbolArtwork = false
            iconBadge.isHidden = true
            artwork.image = NSWorkspace.shared.icon(forFile: url.path)
            artwork.contentTintColor = nil
        } else {
            isSymbolArtwork = true
            iconBadge.isHidden = false
            artwork.image = NSImage(systemSymbolName: result.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 18, weight: .medium))
            artwork.contentTintColor = QuickToolsWindow.accent
        }
        needsLayout = true
        highlight(selected, row: row)
    }

    func highlight(_ selected: Bool, row: Int) {
        currentRow = row
        isSelectedRow = selected
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = QuickToolsWindow.accent
            let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast

            layer?.cornerRadius = 10
            layer?.backgroundColor = selected
                ? accent.withAlphaComponent(isDark ? 0.22 : 0.13).cgColor
                : NSColor.clear.cgColor
            if selected && highContrast {
                layer?.borderWidth = 1.0
                layer?.borderColor = accent.withAlphaComponent(0.65).cgColor
            } else {
                layer?.borderWidth = 0
                layer?.borderColor = nil
            }

            if isSymbolArtwork {
                iconBadge.layer?.backgroundColor = accent
                    .withAlphaComponent(selected ? (isDark ? 0.28 : 0.18) : (isDark ? 0.14 : 0.10)).cgColor
                artwork.contentTintColor = accent
            }

            if let currentResult {
                applyTitle(currentResult, selected: selected, accent: accent)
            }

            subtitle.textColor = selected
                ? NSColor.labelColor.withAlphaComponent(isDark ? 0.78 : 0.72)
                : .secondaryLabelColor
            badge.textColor = selected
                ? accent.withAlphaComponent(isDark ? 0.92 : 0.88)
                : NSColor.labelColor.withAlphaComponent(isDark ? 0.36 : 0.42)

            let shortcutText = selected ? "↩" : (row < 9 ? "⌘\(row + 1)" : "")
            hint.stringValue = shortcutText
            keycap.isHidden = shortcutText.isEmpty
            if selected {
                keycap.layer?.backgroundColor = accent.withAlphaComponent(isDark ? 0.26 : 0.16).cgColor
                hint.textColor = accent
                hint.font = .systemFont(ofSize: 13.5, weight: .semibold)
            } else {
                keycap.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.065 : 0.055).cgColor
                hint.textColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.48 : 0.48)
                hint.font = .systemFont(ofSize: 11.5, weight: .medium)
            }
        }
    }

    private func applyTitle(_ result: QuickResult, selected: Bool, accent: NSColor) {
        let baseWeight: NSFont.Weight = selected ? .medium : .regular
        let baseFont = NSFont.systemFont(ofSize: 16.5, weight: baseWeight)
        let attributed = NSMutableAttributedString(
            string: result.title,
            attributes: [.font: baseFont, .foregroundColor: NSColor.labelColor]
        )
        if !result.matchRanges.isEmpty {
            let matchFont = NSFont.systemFont(ofSize: 16.5, weight: .semibold)
            for range in result.matchRanges {
                guard range.lowerBound >= result.title.startIndex,
                      range.upperBound <= result.title.endIndex else { continue }
                let nsRange = NSRange(range, in: result.title)
                guard nsRange.location != NSNotFound, nsRange.length > 0 else { continue }
                attributed.addAttributes([.font: matchFont, .foregroundColor: accent], range: nsRange)
            }
        }
        title.attributedStringValue = attributed
    }
}
