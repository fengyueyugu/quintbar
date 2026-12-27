import AppKit
import Quartz

@MainActor final class QuickToolsWindow: NSPanel {
    static let width: CGFloat = 578
    static let rowHeight: CGFloat = 46
    static let accent = NSColor(srgbRed: 0.334, green: 0.094, blue: 0.437, alpha: 1)

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    let input = NSTextField()
    let table = QuickResultTable()
    let logo = NSButton()
    private let backdrop = QuickBackdrop()
    private let fieldBackground = NSView()
    private let scroll = NSScrollView()
    private let message = NSTextField(labelWithString: "")
    private let fileFilter = NSTextField(labelWithString: "")
    private let fileKeys = NSTextField(labelWithString: "")
    private var preview: QLPreviewView?
    private(set) var previewedURL: URL?
    private let previewTitle = NSTextField(labelWithString: "")
    private let confirmation = NSView()
    private let question = NSTextField(labelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    let cancelButton = NSButton(title: "取消", target: nil, action: nil)
    let confirmButton = NSButton(title: "确认执行  ⌘↩", target: nil, action: nil)

    private let screenFrame: NSRect
    var keyHandler: ((NSEvent) -> Bool)?
    var previewContextMenuHandler: ((NSPoint, NSView) -> Void)?
    var previewing: Bool { preview != nil }

    init(on screen: NSScreen?) {
        screenFrame = (screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let width = min(Self.width, screenFrame.width - 24)
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: 66),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        title = "QuintBar 快捷工具"
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false
        level = .floating
        animationBehavior = .none
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        appearance = NSAppearance(named: .aqua)
        acceptsMouseMovedEvents = true

        backdrop.frame = NSRect(x: 0, y: 0, width: width, height: 66)
        backdrop.material = .popover
        backdrop.blendingMode = .behindWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 5
        backdrop.layer?.masksToBounds = true
        contentView = backdrop
        let tint = NSView(frame: backdrop.bounds)
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        tint.layer?.backgroundColor = NSColor(white: 0.99, alpha: opaque ? 1 : 0.61).cgColor
        backdrop.addSubview(tint)

        let fieldWidth = width - 79
        fieldBackground.frame = NSRect(x: 9, y: 8, width: fieldWidth, height: 50)
        fieldBackground.wantsLayer = true
        fieldBackground.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.09).cgColor
        backdrop.addSubview(fieldBackground)
        input.frame = NSRect(x: 17, y: 12, width: fieldWidth - 16, height: 42)
        input.isBordered = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.font = .systemFont(ofSize: 33, weight: .light)
        input.textColor = .black
        input.usesSingleLineMode = true
        input.cell?.isScrollable = true
        input.setAccessibilityLabel("搜索应用、文件、项目或系统指令")
        backdrop.addSubview(input)
        initialFirstResponder = input
        logo.frame = NSRect(x: width - 60, y: 7, width: 52, height: 52)
        logo.isBordered = false
        logo.title = ""
        logo.image = Brand.mark(size: 50)
        logo.imagePosition = .imageOnly
        logo.imageScaling = .scaleProportionallyDown
        logo.toolTip = "快捷工具设置  ⌘,"
        logo.setAccessibilityLabel("快捷工具设置")
        backdrop.addSubview(logo)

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
        column.width = width - 18
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        scroll.documentView = table
        backdrop.addSubview(scroll)
        message.frame = NSRect(x: 19, y: 73, width: width - 38, height: 21)
        message.font = .systemFont(ofSize: 14)
        message.textColor = .secondaryLabelColor
        message.lineBreakMode = .byTruncatingMiddle
        backdrop.addSubview(message)
        for label in [fileFilter, fileKeys] {
            label.font = .systemFont(ofSize: 11.5)
            label.lineBreakMode = .byTruncatingMiddle
            label.isHidden = true
            backdrop.addSubview(label)
        }
        fileFilter.textColor = Self.accent
        fileKeys.textColor = NSColor(white: 0.33, alpha: 1)
        fileKeys.alignment = .right
        previewTitle.font = .systemFont(ofSize: 13, weight: .medium)
        previewTitle.lineBreakMode = .byTruncatingMiddle
        backdrop.addSubview(previewTitle)

        confirmation.frame = NSRect(x: 9, y: 66, width: width - 18, height: 116)
        confirmation.isHidden = true
        question.frame = NSRect(x: 10, y: 83, width: width - 38, height: 24)
        question.font = .systemFont(ofSize: 17, weight: .semibold)
        question.lineBreakMode = .byTruncatingMiddle
        detail.frame = NSRect(x: 10, y: 41, width: width - 38, height: 40)
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        detail.maximumNumberOfLines = 2
        detail.lineBreakMode = .byTruncatingTail
        cancelButton.frame = NSRect(x: width - 232, y: 4, width: 76, height: 32)
        confirmButton.frame = NSRect(x: width - 155, y: 4, width: 131, height: 32)
        confirmButton.bezelColor = Self.accent
        for view in [question, detail, cancelButton, confirmButton] { confirmation.addSubview(view) }
        backdrop.addSubview(confirmation)
        showResults(count: 0, message: "")
    }

    private func resize(height: CGFloat) {
        // Keep the query still as the results grow downwards, including on secondary displays.
        let top = min(screenFrame.maxY - 12, screenFrame.midY + 204)
        let rect = NSRect(x: round(screenFrame.midX - frame.width / 2), y: round(top - height),
                          width: frame.width, height: height)
        if frame != rect { setFrame(rect, display: true) }
    }

    func showResults(count: Int, message text: String, fileQuery: QuickFileQuery? = nil) {
        hidePreview()
        confirmation.isHidden = true
        scroll.isHidden = count == 0
        message.isHidden = count > 0 || text.isEmpty
        message.stringValue = text
        let footer: CGFloat = fileQuery == nil ? 0 : 23
        let maxRows = min(6, max(1, Int((screenFrame.height - 100 - footer) / Self.rowHeight)))
        let listHeight = CGFloat(min(count, maxRows)) * Self.rowHeight
        let bodyHeight = count > 0 ? 74 + listHeight : (text.isEmpty ? 66 : 103)
        resize(height: bodyHeight + footer)
        fileFilter.isHidden = fileQuery == nil
        fileKeys.isHidden = fileQuery == nil
        if let fileQuery {
            let names = fileQuery.words.map { "「" + $0 + "」" }.joined(separator: " ")
            var detail = names.isEmpty ? "文件搜索" : "文件名含 " + names
            if let type = fileQuery.typeName { detail += "  ·  " + type }
            if names.isEmpty && fileQuery.typeName == nil { detail += "  ·  试试 xx ppt" }
            fileFilter.stringValue = detail
            fileKeys.stringValue = "空格分词"
            fileFilter.frame = NSRect(x: 14, y: bodyHeight - 1, width: max(0, frame.width - 250), height: 17)
            fileKeys.frame = NSRect(x: frame.width - 232, y: bodyHeight - 1, width: 218, height: 17)
        }
        scroll.frame = NSRect(x: 9, y: 66, width: frame.width - 18, height: listHeight)
        table.frame.size.width = scroll.contentSize.width
        table.tableColumns.first?.width = scroll.contentSize.width
        table.reloadData()
    }

    func showFileKeys(for operation: QuickOperation, navigating: Bool) {
        guard !fileKeys.isHidden else { return }
        switch operation {
        case .reveal: fileKeys.stringValue = navigating ? "空格预览    → 更多操作" : "空格分词    ⌘Y 预览    → 更多操作"
        case .project: fileKeys.stringValue = navigating ? "空格打开 iTerm    → 更多操作" : "空格分词    → 更多操作"
        case .settings: fileKeys.stringValue = "回车设置搜索范围"
        default: break
        }
    }

    func beginLookup() {
        // Keep the last painted rows in place during a short lookup. The controller already
        // invalidated their actions. Shrinking the window on every keystroke causes flicker.
        if scroll.isHidden { showResults(count: 0, message: "正在搜索…") }
    }

    func showPreview(_ url: URL) {
        fileFilter.isHidden = true
        fileKeys.isHidden = true
        scroll.isHidden = true
        message.isHidden = true
        confirmation.isHidden = true
        let height = max(120, min(390, screenFrame.height / 2 - 18))
        resize(height: height + 100)
        previewedURL = url
        previewTitle.frame = NSRect(x: 14, y: 69, width: frame.width - 28, height: 20)
        if QuickOperation.isSupportedImageFile(url) {
            previewTitle.stringValue = url.lastPathComponent + "   ·   ⌘T 翻译图片   ·   右键更多   ·   空格关闭预览"
        } else if QuickOperation.isSupportedPDFFile(url) {
            previewTitle.stringValue = url.lastPathComponent + "   ·   ⌘T 处理 PDF   ·   右键更多   ·   空格关闭预览"
        } else {
            previewTitle.stringValue = url.lastPathComponent + "   ·   右键更多   ·   空格关闭预览"
        }
        previewTitle.isHidden = false
        if preview == nil {
            let bounds = NSRect(x: 9, y: 92, width: frame.width - 18, height: height)
            guard let view = QLPreviewView(frame: bounds, style: .normal) else { return }
            view.autostarts = false
            view.shouldCloseWithWindow = false
            preview = view
            backdrop.addSubview(view)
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
        fileFilter.isHidden = true
        fileKeys.isHidden = true
        message.isHidden = true
        scroll.isHidden = true
        confirmation.isHidden = false
        question.stringValue = "确认" + title + "？"
        detail.stringValue = warning
        resize(height: 190)
    }

    private var composing: Bool { (input.currentEditor() as? NSTextView)?.hasMarkedText() == true }

    func triggerPreviewContextMenu(at point: NSPoint? = nil) -> Bool {
        guard previewing, let previewContextMenuHandler else { return false }
        let target = point ?? NSPoint(x: backdrop.bounds.midX, y: backdrop.bounds.midY)
        previewContextMenuHandler(target, backdrop)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        if previewing,
           event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) {
            let point = backdrop.convert(event.locationInWindow, from: nil)
            if preview?.frame.contains(point) == true || previewTitle.frame.contains(point) == true,
               let previewContextMenuHandler {
                previewContextMenuHandler(point, backdrop)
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

private final class QuickBackdrop: NSVisualEffectView {
    override var isFlipped: Bool { true }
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
    private let artwork = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let subtitle = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        artwork.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 18, weight: .regular)
        subtitle.font = .systemFont(ofSize: 12)
        hint.font = .systemFont(ofSize: 16)
        hint.alignment = .right
        title.lineBreakMode = .byTruncatingMiddle
        subtitle.lineBreakMode = .byTruncatingMiddle
        for view in [artwork, title, subtitle, hint] { addSubview(view) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        artwork.frame = NSRect(x: 4, y: 3, width: 40, height: 40)
        title.frame = NSRect(x: 46, y: 20, width: bounds.width - 102, height: 23)
        subtitle.frame = NSRect(x: 46, y: 5, width: bounds.width - 102, height: 16)
        hint.frame = NSRect(x: bounds.width - 55, y: 12, width: 44, height: 21)
    }

    func configure(_ result: QuickResult, row: Int, selected: Bool) {
        title.stringValue = result.title
        subtitle.stringValue = result.subtitle
        toolTip = result.subtitle
        setAccessibilityLabel(result.title + "，" + result.subtitle)
        if let url = result.iconURL {
            artwork.image = NSWorkspace.shared.icon(forFile: url.path)
        } else {
            artwork.image = NSImage(systemSymbolName: result.icon, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 25, weight: .regular))
        }
        highlight(selected, row: row)
    }

    func highlight(_ selected: Bool, row: Int) {
        let accent = QuickToolsWindow.accent
        layer?.backgroundColor = selected ? accent.cgColor : NSColor.clear.cgColor
        title.textColor = selected ? .white : .labelColor
        subtitle.textColor = selected ? .white.withAlphaComponent(0.84) : NSColor(white: 0.36, alpha: 1)
        hint.textColor = selected ? .white : accent
        hint.stringValue = selected ? "↩" : (row < 9 ? "⌘\(row + 1)" : "")
        artwork.contentTintColor = selected ? .white : accent
    }
}
