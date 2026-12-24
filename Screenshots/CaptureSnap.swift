import AppKit

/// A front-to-back snapshot in global AppKit points. Pointer movement never queries WindowServer.
struct CaptureSnapTargets {
    struct Target: Equatable {
        let rect: CGRect
        let isScreen: Bool
    }

    let screens: [CGRect]
    let windows: [CGRect]
    var menus: [CGRect] = []

    func target(at point: CGPoint) -> Target? {
        // A non-flipped AppKit mouse point includes the top edge of a display.
        guard let screen = screens.first(where: { NSMouseInRect(point, $0, false) })
                ?? screens.first(where: { $0.contains(point) }) else { return nil }
        // The cursor often remains on the title or status item that opened
        // the menu. Bridge the small gap above the popup without selecting icons.
        if !menus.isEmpty, screen.maxY - point.y <= 44,
           !menus.contains(where: { NSMouseInRect(point, $0, false) }),
           let menu = menus.first(where: {
               $0.intersects(screen) && $0.maxY >= screen.maxY - 80 && $0.maxY < point.y
                   && $0.minX <= point.x && point.x < $0.maxX
           }) {
            let rect = menu.intersection(screen)
            if rect.width >= 3, rect.height >= 3 { return Target(rect: rect, isScreen: false) }
        }
        for window in windows where NSMouseInRect(point, window, false) {
            let visible = window.intersection(screen)
            guard visible.width >= 3, visible.height >= 3 else { continue }
            return Target(rect: visible, isScreen: visible == screen)
        }
        return Target(rect: screen, isScreen: true)
    }

    // Freeze the window IDs before the picker exists. SwiftUI sheets are
    // separate windows, so the host and its visible sheets must travel together.
    @MainActor static func workbenchIDs(_ window: NSWindow?) -> Set<CGWindowID> {
        guard let window, window.isVisible, !window.isMiniaturized,
              window.windowNumber > 0 else { return [] }
        var ids: Set<CGWindowID> = [CGWindowID(window.windowNumber)]
        if let sheet = window.attachedSheet { ids.formUnion(workbenchIDs(sheet)) }
        return ids
    }

    static func visibleWindows(primaryTop: CGFloat, including ownWindows: Set<CGWindowID> = []) async -> [CGRect] {
        await scene(primaryTop: primaryTop, screens: [], including: ownWindows).windows
    }

    static func scene(primaryTop: CGFloat, screens: [CGRect], including ownWindows: Set<CGWindowID>,
                      includeOwnMenus: Bool = true, includeAllOwn: Bool = false) async -> CaptureScene {
        let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                               kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = getpid()
        var scene = CaptureScene()
        for row in rows {
            guard let candidate = window(row, primaryTop: primaryTop, screens: screens,
                                         excluding: ownPID, including: ownWindows,
                                         includeAllOwn: includeAllOwn) else { continue }
            if candidate.ownID != nil && candidate.isMenu && !includeOwnMenus { continue }
            scene.windows.append(candidate.rect)
            if candidate.isMenu {
                scene.menus.append(candidate.rect)
                if let id = candidate.ownID { scene.ownMenus.insert(id) }
            }
        }
        return scene
    }

    static func windowRect(_ row: [String: Any], primaryTop: CGFloat, excluding pid: pid_t,
                           including ownWindows: Set<CGWindowID> = []) -> CGRect? {
        window(row, primaryTop: primaryTop, screens: [], excluding: pid, including: ownWindows)?.rect
    }

    struct Window {
        let rect: CGRect
        let isMenu: Bool
        let ownID: CGWindowID?
    }

    static func window(_ row: [String: Any], primaryTop: CGFloat, screens: [CGRect],
                       excluding pid: pid_t, including ownWindows: Set<CGWindowID> = [],
                       includeAllOwn: Bool = false) -> Window? {
        guard let owner = row[kCGWindowOwnerPID as String] as? pid_t,
              let level = row[kCGWindowLayer as String] as? Int,
              level >= NSWindow.Level.normal.rawValue, level <= NSWindow.Level.popUpMenu.rawValue,
              row[kCGWindowIsOnscreen as String] as? Bool != false,
              (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
              let raw = row[kCGWindowBounds as String] as? NSDictionary,
              let bounds = CGRect(dictionaryRepresentation: raw),
              bounds.width >= 24, bounds.height >= 24 else { return nil }
        // Quartz's global origin is the upper left of the primary display, even
        // when another display currently has keyboard focus.
        let rect = CGRect(x: bounds.minX, y: primaryTop - bounds.maxY,
                          width: bounds.width, height: bounds.height).integral
        // NSMenu and its submenus use popUpMenu. Status-item popovers can
        // instead be normal, floating or status-bar panels tucked below the bar.
        let popup = level == NSWindow.Level.popUpMenu.rawValue
        let topPanel = rect.width >= 48 && rect.height >= 36 && screens.contains { screen in
            let gap = screen.maxY - rect.maxY
            return screen.intersects(rect) && (-1...80).contains(gap) && rect.minY < screen.maxY - 48
                && rect.width < screen.width * 0.9 && rect.height < screen.height * 0.95
                && (level >= NSWindow.Level.floating.rawValue || (gap >= 12 && rect.width <= 600))
        }
        let menu = popup || topPanel
        guard menu || level <= NSWindow.Level.modalPanel.rawValue else { return nil }
        let ownID = owner == pid ? row[kCGWindowNumber as String] as? CGWindowID : nil
        if owner == pid && !includeAllOwn {
            // Continue excluding our HUD, result cards and pins, even if they
            // sit near the menu bar. Only real menus and opted-in windows return.
            guard let ownID, ownWindows.contains(ownID) || popup
                    || (topPanel && level == NSWindow.Level.statusBar.rawValue) else { return nil }
        }
        return Window(rect: rect, isMenu: menu, ownID: ownID)
    }
}

/// Only the veil, its cutout and the hint move. No screen images are read or
/// redrawn while hovering. The cutout and outline share one interpolated path.
@MainActor final class CaptureSnapOverlay {
    private let veil = CAShapeLayer()
    private let badge = CALayer()
    private let label = CATextLayer()

    init(parent: CALayer, scale: CGFloat) {
        veil.frame = parent.bounds
        veil.contentsScale = scale
        veil.fillRule = .evenOdd
        veil.fillColor = NSColor.black.withAlphaComponent(0.37).cgColor
        veil.strokeColor = NSColor(srgbRed: 0.59, green: 0.95, blue: 0.82, alpha: 1).cgColor
        veil.lineWidth = 2
        veil.masksToBounds = true
        // Keep even a full-screen cutout hit-testable by WindowServer.
        veil.backgroundColor = NSColor.black.withAlphaComponent(1 / 255).cgColor
        badge.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        badge.cornerRadius = 6
        label.contentsScale = scale
        badge.addSublayer(label)
        veil.addSublayer(badge)
        parent.addSublayer(veil)
    }

    func remove() { veil.removeFromSuperlayer() }

    func show(_ rect: CGRect, hint: String, animated: Bool) {
        let visible = rect.intersection(veil.bounds)
        let hidden = visible.isEmpty || rect.width < 3 || rect.height < 3
        if hidden && badge.isHidden { return }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let path = CGMutablePath()
        // Clip at the canvas, not the cutout, so a cross-screen drag has no seam.
        path.addRect(veil.bounds.insetBy(dx: -3, dy: -3))
        if hidden {
            veil.removeAnimation(forKey: "path")
            badge.removeAnimation(forKey: "position")
            veil.path = path
            badge.isHidden = true
            return
        }
        path.addRect(rect.insetBy(dx: 1, dy: 1))
        let text = NSAttributedString(string: hint, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let width = ceil(size.width) + 20, height = ceil(size.height) + 10
        let x = min(visible.minX + 12, veil.bounds.maxX - width - 12)
        let y = visible.maxY + height + 8 <= veil.bounds.maxY - 8 ? visible.maxY + 8 : visible.maxY - height - 12
        let frame = CGRect(x: max(8, x), y: max(8, y), width: width, height: height)

        // Interrupt from the in-flight geometry, never queue transitions behind the pointer.
        if animated, !badge.isHidden, veil.path != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            animate(veil, key: "path", from: veil.presentation()?.path ?? veil.path, to: path)
            animate(badge, key: "position", from: badge.presentation()?.position ?? badge.position,
                    to: CGPoint(x: frame.midX, y: frame.midY))
        } else {
            veil.removeAnimation(forKey: "path")
            badge.removeAnimation(forKey: "position")
        }
        veil.path = path
        badge.isHidden = false
        badge.frame = frame
        label.frame = badge.bounds.insetBy(dx: 10, dy: 5)
        label.string = text
    }

    private func animate(_ layer: CALayer, key: String, from: Any?, to: Any) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = 0.09
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: key)
    }
}
