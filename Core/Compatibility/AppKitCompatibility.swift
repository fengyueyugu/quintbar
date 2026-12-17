import AppKit
import Foundation

/// Centralized AppKit compatibility shims spanning macOS 13–27 SDKs and runtimes.
/// Keeps all `#if QUINTBAR_SDK_MACOS_*` compile guards out of feature business logic.
enum QuintBarAppKitCompat {
    /// Activates the application on macOS 13 (legacy API) and macOS 14+ (modern API).
    static func activateApp(_ app: NSApplication? = nil) {
        let perform: @MainActor () -> Void = {
            let target = app ?? NSApplication.shared
            #if QUINTBAR_SDK_MACOS_14 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=5.9))
            if #available(macOS 14.0, *) {
                target.activate()
                return
            }
            #endif
            target.activate(ignoringOtherApps: true)
        }
        if Thread.isMainThread {
            MainActor.assumeIsolated(perform)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(perform) }
        }
    }

    /// Creates a menu section header on macOS 14+, falling back to a disabled styled title item on macOS 13.
    @MainActor
    static func sectionHeader(title: String) -> NSMenuItem {
        #if QUINTBAR_SDK_MACOS_14 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=5.9))
        if #available(macOS 14.0, *) {
            return NSMenuItem.sectionHeader(title: title)
        }
        #endif
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
        return item
    }

    /// Ensures menu item symbol images remain visible on macOS 27+ while compiling cleanly on older SDKs.
    @MainActor
    static func applyPreferredImageVisibility(to item: NSMenuItem) {
        #if QUINTBAR_SDK_MACOS_27 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.4))
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .visible
        }
        #endif
    }

    /// Applies `.glass` bezel styling on macOS 26+ SDK/runtime when Reduce Transparency is off,
    /// falling back to borderless styling on older macOS / SDKs.
    @MainActor
    static func applySelectionButtonBezel(to button: NSButton, reduceTransparency: Bool) {
        #if QUINTBAR_SDK_MACOS_26 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.2))
        if #available(macOS 26.0, *), !reduceTransparency {
            button.bezelStyle = .glass
            button.isBordered = true
            return
        }
        #endif
        button.isBordered = false
    }

    /// Creates a floating card backdrop surface:
    /// - Reduce Transparency -> opaque `NSBox`
    /// - macOS 26+ SDK & runtime -> `NSGlassEffectView`
    /// - macOS 13–15 (or older SDKs) -> `NSVisualEffectView(.popover)`
    @MainActor
    static func makeSurfaceBackdrop(
        frame: NSRect,
        cornerRadius: CGFloat,
        tintAlpha: CGFloat = 0.32
    ) -> NSView {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
            let opaque = NSBox(frame: frame)
            opaque.boxType = .custom
            opaque.borderWidth = 0
            opaque.fillColor = .windowBackgroundColor
            opaque.cornerRadius = cornerRadius
            return opaque
        }
        #if QUINTBAR_SDK_MACOS_26 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.2))
        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView(frame: frame)
            glass.cornerRadius = cornerRadius
            glass.tintColor = NSColor.windowBackgroundColor.withAlphaComponent(tintAlpha)
            return glass
        }
        #endif
        let effect = NSVisualEffectView(frame: frame)
        effect.material = .popover
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = cornerRadius
        effect.layer?.masksToBounds = true
        return effect
    }

    /// Attaches a content container to a surface created by `makeSurfaceBackdrop`.
    @MainActor
    static func attachContent(_ content: NSView, toSurface surface: NSView) {
        #if QUINTBAR_SDK_MACOS_26 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.2))
        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            glass.contentView = content
            return
        }
        #endif
        surface.addSubview(content)
    }

    /// Diagonal corner resize cursor on macOS 15+ SDK/runtime, falling back to `.crosshair` on older SDKs/OS.
    enum ResizeCorner {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    static func frameResizeCursor(for corner: ResizeCorner) -> NSCursor {
        #if QUINTBAR_SDK_MACOS_15 || (!QUINTBAR_SDK_EXPLICIT && compiler(>=6.0))
        if #available(macOS 15.0, *) {
            let position: NSCursor.FrameResizePosition
            switch corner {
            case .topLeft: position = .topLeft
            case .topRight: position = .topRight
            case .bottomLeft: position = .bottomLeft
            case .bottomRight: position = .bottomRight
            }
            return .frameResize(position: position, directions: .all)
        }
        #endif
        return .crosshair
    }
}

// MARK: - Configurable Menu Icons (Brand Colorful Logo vs Tailored Monochrome Symbol)

enum QuintBarMenuIconChoice: String, CaseIterable, Identifiable, Sendable {
    case brandColor
    case monochrome

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brandColor: return "彩色品牌图标"
        case .monochrome: return "语义无色图标"
        }
    }

    var shortTitle: String {
        switch self {
        case .brandColor: return "彩色 Logo"
        case .monochrome: return "语义无色"
        }
    }
}

enum QuintBarMenuSurface: String, CaseIterable, Identifiable, Sendable {
    case finder
    case statusBar
    case appAndDock
    case pointerShake
    case capturePin
    case shelf
    case windowGather
    case selection

    var id: String { rawValue }
    var storageKey: String { "menuIcons.surface.\(rawValue)" }

    var title: String {
        switch self {
        case .finder: return "Finder 右键菜单"
        case .statusBar: return "状态栏右键菜单"
        case .appAndDock: return "主菜单与程序坞菜单"
        case .pointerShake: return "鼠标晃动快捷菜单"
        case .capturePin: return "钉图浮窗右键菜单"
        case .shelf: return "暂存架右键菜单"
        case .windowGather: return "窗口汇聚与切换条菜单"
        case .selection: return "划词复制规则菜单"
        }
    }

    var caption: String {
        switch self {
        case .finder: return "Finder 扩展新建文件与右键操作（也可在 Finder 扩展页按单项单独切换）"
        case .statusBar: return "状态栏 QuintBar 图标右键弹出的全功能菜单"
        case .appAndDock: return "应用顶部主菜单与程序坞图标右键菜单"
        case .pointerShake: return "连续往返晃动鼠标弹出的指针旁快捷菜单"
        case .capturePin: return "钉在屏幕上的参考截图右键菜单"
        case .shelf: return "暂存架条目右键钉图、快览与移除菜单"
        case .windowGather: return "顶部悬浮切换条、布局编辑器与分组操作菜单"
        case .selection: return "划词浮层的应用暂停与按住 ⌥ 显示规则菜单"
        }
    }

    var previewSymbol: String {
        switch self {
        case .finder: return "folder"
        case .statusBar: return "menubar.rectangle"
        case .appAndDock: return "dock.rectangle"
        case .pointerShake: return "computermouse"
        case .capturePin: return "pin"
        case .shelf: return "tray.full"
        case .windowGather: return "macwindow.on.rectangle"
        case .selection: return "text.cursor"
        }
    }
}

enum QuintBarMenuIcons {
    static let didChangeNotification = Notification.Name("QuintBarMenuIconsDidChange")
    private static let cachedBrand16 = renderBrandLogo(size: 16)

    static func style(for surface: QuintBarMenuSurface, defaults: UserDefaults = .standard) -> QuintBarMenuIconChoice {
        guard let raw = defaults.string(forKey: surface.storageKey),
              let choice = QuintBarMenuIconChoice(rawValue: raw) else {
            return .brandColor
        }
        return choice
    }

    static func setStyle(_ choice: QuintBarMenuIconChoice, for surface: QuintBarMenuSurface, defaults: UserDefaults = .standard) {
        defaults.set(choice.rawValue, forKey: surface.storageKey)
        NotificationCenter.default.post(name: didChangeNotification, object: surface)
    }

    static func brandLogoImage(size: CGFloat = 16) -> NSImage {
        if size == 16 { return cachedBrand16 }
        return renderBrandLogo(size: size)
    }

    static func monochromeImage(symbol: String, fallback: String = "circle", size: CGFloat = 16) -> NSImage {
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: max(11, size * 0.78), weight: .medium)
        let img = ((base?.withSymbolConfiguration(config) ?? base)?.copy() as? NSImage)
            ?? NSImage(size: NSSize(width: size, height: size))
        img.isTemplate = true
        return img
    }

    static func image(for surface: QuintBarMenuSurface, symbol: String, fallback: String = "circle", size: CGFloat = 16) -> NSImage {
        switch style(for: surface) {
        case .brandColor:
            return brandLogoImage(size: size)
        case .monochrome:
            return monochromeImage(symbol: symbol, fallback: fallback, size: size)
        }
    }

    @MainActor
    static func applyIcon(
        to item: NSMenuItem,
        surface: QuintBarMenuSurface,
        symbol: String,
        fallback: String = "circle",
        size: CGFloat = 16
    ) {
        item.image = image(for: surface, symbol: symbol, fallback: fallback, size: size)
        QuintBarAppKitCompat.applyPreferredImageVisibility(to: item)
    }

    private static func renderBrandLogo(size: CGFloat) -> NSImage {
        let logical = NSSize(width: size, height: size)
        let image = NSImage(size: logical)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        for scale in [1, 2] {
            let pixels = max(1, Int((size * CGFloat(scale)).rounded()))
            guard let ctx = CGContext(
                data: nil,
                width: pixels,
                height: pixels,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            ctx.translateBy(x: 0, y: size)
            ctx.scaleBy(x: size / 20.0, y: -size / 20.0)

            let cardRect = CGRect(x: 1.2, y: 1.2, width: 17.6, height: 17.6)
            let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 4.6, cornerHeight: 4.6, transform: nil)
            if let bgGrad = CGGradient(
                colorsSpace: space,
                colors: [
                    NSColor(srgbRed: 0.99, green: 0.99, blue: 1.00, alpha: 1.0).cgColor,
                    NSColor(srgbRed: 0.91, green: 0.92, blue: 0.95, alpha: 1.0).cgColor,
                ] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.saveGState()
                ctx.addPath(cardPath)
                ctx.clip()
                ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 10, y: 1.2), end: CGPoint(x: 10, y: 18.8), options: [])
                ctx.restoreGState()
            }
            ctx.addPath(cardPath)
            ctx.setStrokeColor(NSColor(srgbRed: 0.16, green: 0.18, blue: 0.22, alpha: 0.20).cgColor)
            ctx.setLineWidth(0.85)
            ctx.strokePath()

            ctx.setStrokeColor(NSColor(srgbRed: 0.22, green: 0.24, blue: 0.28, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.45)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addArc(center: CGPoint(x: 9.6, y: 9.6), radius: 5.05,
                       startAngle: 0.44 * .pi, endAngle: 0.10 * .pi, clockwise: false)
            ctx.strokePath()

            ctx.setStrokeColor(NSColor(srgbRed: 0.95, green: 0.35, blue: 0.10, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.7)
            ctx.move(to: CGPoint(x: 11.9, y: 11.9))
            ctx.addLine(to: CGPoint(x: 15.6, y: 15.6))
            ctx.strokePath()

            if let cg = ctx.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = logical
                image.addRepresentation(rep)
            }
        }
        image.isTemplate = false
        return image
    }
}
