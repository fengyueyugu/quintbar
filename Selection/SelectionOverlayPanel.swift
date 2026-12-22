import AppKit
import QuartzCore

final class SelectionButton: NSButton {
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    func setHovered(_ value: Bool) {
        hovered = value
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        if hovered || trackingPress {
            let fill = trackingPress ? NSColor.controlAccentColor.withAlphaComponent(0.22)
                                     : NSColor.labelColor.withAlphaComponent(0.10)
            fill.setFill()
            let rect = bounds.insetBy(dx: 1, dy: 3)
            NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
        }
        super.draw(dirtyRect)
    }

    var onPress: ((Bool) -> Void)?
    private(set) var trackingPress = false
    override var needsPanelToBecomeKey: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        trackingPress = true
        onPress?(true)
        needsDisplay = true
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let press = CABasicAnimation(keyPath: "transform.scale")
            press.fromValue = 1.0
            press.toValue = 0.94
            press.duration = 0.08
            press.fillMode = .forwards
            press.isRemovedOnCompletion = false
            layer?.add(press, forKey: "press")
        }
        defer {
            trackingPress = false
            onPress?(false)
            layer?.removeAnimation(forKey: "press")
            needsDisplay = true
        }
        super.mouseDown(with: event)
    }
}

/// Glass can adapt to a bright document while the non-key panel's symbols stay white.
private final class SelectionGlassFinish: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let line = 1 / (window?.backingScaleFactor ?? 1)
        let rect = bounds.insetBy(dx: line / 2, dy: line / 2)
        let capsule = NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2)
        if dark && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            NSColor.black.withAlphaComponent(0.54).setFill()
            capsule.fill()
        }
        NSColor.white.withAlphaComponent(dark ? 0.28 : 0.65).setStroke()
        capsule.lineWidth = line
        capsule.stroke()
    }
}

final class SelectionPanel: NSPanel {
    var onPress: ((Bool, Int) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private static let barHeight: CGFloat = 32
    private let toolbarWidth: CGFloat
    private let divider = NSBox()
    private var buttons: [SelectionButton] = []
    private var ruleButton: SelectionButton?
    private var ruleBundle: String?
    private var appName = ""
    private let feedback = NSStackView()
    private let feedbackLabel = NSTextField(labelWithString: "")
    private let feedbackIcon = NSImageView()
    var isTrackingPress: Bool { buttons.contains(where: { $0.trackingPress }) }

    init(target: AnyObject, action: Selector, style: SelectionStyle = SelectionStyle()) {
        let widths: [CGFloat] = style.actions.map { item in
            if style.compact { return 30 }
            return CGFloat((style.verification ? "验证复制" : item.title).count * 12 + 32)
        }
        let offersRules = !style.verification && target is SelectionCopyController
        toolbarWidth = widths.reduce(10, +) + (offersRules ? 34 : 0)
        let size = NSSize(width: toolbarWidth, height: Self.barHeight)
        super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .floating
        isReleasedWhenClosed = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let rect = NSRect(origin: .zero, size: size)
        // One continuous glass surface keeps the icons legible even when the panel isn't key.
        let controls = NSView(frame: rect)
        contentView = controls
        let glass = QuintBarAppKitCompat.makeSurfaceBackdrop(frame: rect, cornerRadius: rect.height / 2, tintAlpha: 0.16)
        glass.autoresizingMask = [.width, .height]
        if let blur = glass as? NSVisualEffectView { blur.blendingMode = .behindWindow }
        controls.addSubview(glass)
        let finish = SelectionGlassFinish(frame: rect)
        finish.autoresizingMask = [.width, .height]
        controls.addSubview(finish)

        func configure(_ button: SelectionButton, symbol: String, x: CGFloat, width: CGFloat) {
            button.frame = NSRect(x: x, y: 0, width: width, height: rect.height)
            button.wantsLayer = true
            button.setButtonType(.momentaryChange)
            button.isBordered = false
            button.refusesFirstResponder = true
            button.font = .systemFont(ofSize: 12, weight: .medium)
            button.contentTintColor = .labelColor
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            button.imagePosition = button.title.isEmpty ? .imageOnly : .imageLeading
            button.imageHugsTitle = true
            controls.addSubview(button)
        }

        var left: CGFloat = 5
        for (item, width) in zip(style.actions, widths) {
            let title = style.verification ? "验证复制" : item.title
            let button = SelectionButton(title: style.compact ? "" : title, target: target, action: action)
            button.onPress = { [weak self] tracking in self?.onPress?(tracking, item.rawValue) }
            configure(button, symbol: item.symbol, x: left, width: width)
            button.tag = item.rawValue
            button.toolTip = style.verification ? "复制到验证专用剪贴板" : item.title
            button.setAccessibilityLabel(button.toolTip)
            buttons.append(button)
            left += width
        }
        if offersRules {
            divider.boxType = .separator
            divider.frame = NSRect(x: left + 2, y: 9, width: 1, height: 14)
            controls.addSubview(divider)
            let more = SelectionButton(title: "", target: self, action: #selector(showRules(_:)))
            more.tag = -1
            more.setAccessibilityLabel("按应用控制")
            configure(more, symbol: "ellipsis", x: left + 5, width: 29)
            ruleButton = more
        }
        feedback.orientation = .horizontal
        feedback.spacing = 5
        feedback.alignment = .centerY
        feedback.translatesAutoresizingMaskIntoConstraints = false
        feedbackLabel.font = .systemFont(ofSize: 12, weight: .medium)
        feedbackIcon.imageScaling = .scaleProportionallyDown
        feedback.addArrangedSubview(feedbackIcon)
        feedback.addArrangedSubview(feedbackLabel)
        controls.addSubview(feedback)
        NSLayoutConstraint.activate([
            feedback.centerXAnchor.constraint(equalTo: controls.centerXAnchor),
            feedback.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            feedbackIcon.widthAnchor.constraint(equalToConstant: 16),
            feedbackIcon.heightAnchor.constraint(equalToConstant: 16)
        ])
        feedback.isHidden = true
    }

    func configureRules(bundle: String, name: String) {
        ruleBundle = bundle
        appName = name
        ruleButton?.toolTip = "调整 " + name + " 的划词显示"
    }

    @objc private func showRules(_ button: NSButton) {
        guard let ruleBundle else { return }
        let menu = NSMenu()
        let pause = menu.addItem(withTitle: "在 " + appName + " 暂停 1 小时", action: #selector(pauseHere), keyEquivalent: "")
        pause.target = self
        QuintBarMenuIcons.applyIcon(to: pause, surface: .selection, symbol: "pause.circle")
        let option = menu.addItem(withTitle: "在此应用仅按住 ⌥ 时显示", action: #selector(toggleOption), keyEquivalent: "")
        option.target = self
        option.state = SelectionRules.shared.optionApps.contains(ruleBundle) ? .on : .off
        QuintBarMenuIcons.applyIcon(to: option, surface: .selection, symbol: "option")
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: button)
    }

    @objc private func pauseHere() {
        if let ruleBundle { SelectionRules.shared.pause(ruleBundle) }
    }

    @objc private func toggleOption() {
        guard let ruleBundle else { return }
        let rules = SelectionRules.shared
        rules.update(ruleBundle, option: !rules.optionApps.contains(ruleBundle))
    }

    func showFeedback(for result: SelectionResult) {
        showFeedback(result.message, symbol: result.success ? "checkmark" : "exclamationmark.circle",
                     color: result.success ? .systemGreen : .systemOrange)
    }

    func showFeedback(_ message: String, symbol: String, color: NSColor) {
        divider.isHidden = true
        ruleButton?.isHidden = true
        buttons.forEach { $0.isHidden = true }
        feedbackLabel.stringValue = message
        feedbackIcon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        feedbackIcon.contentTintColor = color
        feedback.isHidden = false
        let width = max(74, feedbackLabel.intrinsicContentSize.width + 40)
        var origin = CGPoint(x: frame.midX - width / 2, y: frame.minY)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - width - 4)
        }
        setFrame(NSRect(origin: origin, size: NSSize(width: width, height: frame.height)), display: true)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            feedback.wantsLayer = true
            let appear = CABasicAnimation(keyPath: "opacity")
            appear.fromValue = 0.45
            appear.toValue = 1.0
            appear.duration = 0.12
            feedback.layer?.add(appear, forKey: "receipt")
        }
    }

    func present(near point: NSPoint, within screen: NSRect) {
        feedback.isHidden = true
        divider.isHidden = ruleBundle == nil
        ruleButton?.setHovered(false)
        ruleButton?.isHidden = ruleBundle == nil
        buttons.forEach { $0.setHovered(false); $0.isHidden = false }
        setContentSize(NSSize(width: toolbarWidth, height: Self.barHeight))
        let size = frame.size
        let x = max(screen.minX + 4, min(point.x - size.width / 2, screen.maxX - size.width - 4))
        let upper = point.y + 12
        let y = upper + size.height < screen.maxY ? upper : point.y - size.height - 12
        setFrameOrigin(CGPoint(x: x, y: max(screen.minY + 4, y)))
        orderFrontRegardless()
    }
}
