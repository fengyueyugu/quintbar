import AppKit
import ScreenCaptureKit

/// Holds the window ordering and frozen display pixels captured at the moment
/// capture was triggered. Full-screen freezing preserves transient UI such as
/// Control Center popovers (e.g. Wi-Fi), Launchpad, Dock, menus and exact app
/// z-order without raising QuintBar in front of what the user is viewing.
struct CaptureScene {
    var windows: [CGRect] = []
    var menus: [CGRect] = []
    var ownMenus: Set<CGWindowID> = []
    var tiles: [CaptureTile] = []
    var frozenFullScreen = false

    /// Group adjacent submenus on each display. Include shadows and the
    /// highlighted menu title, without retaining an entire desktop by default.
    func menuRegion(on screen: CGRect) -> CGRect? {
        var area = CGRect.null
        for menu in menus where menu.intersects(screen) {
            area = area.union(menu.intersection(screen))
        }
        guard !area.isNull else { return nil }
        return area.insetBy(dx: -48, dy: -64).integral.intersection(screen)
    }

    /// Captures every physical display verbatim before activating QuintBar or
    /// hiding any transient panels, guaranteeing true WYSIWYG freezing.
    @MainActor static func freezeAllDisplays(displays: [CaptureDisplay],
                                             including ownWindows: Set<CGWindowID> = [],
                                             includeOwnMenus: Bool = true,
                                             excludeOwn: Bool = false) async throws -> Self {
        guard let top = NSScreen.screens.first?.frame.maxY else { throw AreaCaptureError.displayChanged }
        guard CGPreflightScreenCaptureAccess() else { throw AreaCaptureError.permission }
        try Task.checkCancellation()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        var scene = await CaptureSnapTargets.scene(primaryTop: top, screens: displays.map(\.frame),
                                                   including: ownWindows, includeOwnMenus: includeOwnMenus,
                                                   includeAllOwn: !excludeOwn)
        let ownPID = getpid()
        let hiddenOwn = excludeOwn ? content.windows.filter {
            $0.owningApplication?.processID == ownPID && !ownWindows.contains($0.windowID)
        } : []
        for screen in NSScreen.screens {
            guard let id = CaptureDisplay.id(of: screen),
                  let display = content.displays.first(where: { $0.displayID == id }) else {
                throw AreaCaptureError.displayChanged
            }
            // In WYSIWYG mode exclude nothing so every visible layer (Control Center
            // Wi-Fi popover, Launchpad, Dock, Spotlight, IME, menus, and exact z-order)
            // stays frozen verbatim.
            let filter = SCContentFilter(display: display, excludingWindows: hiddenOwn)
            scene.tiles.append(try await CaptureRaster.captureTile(screen.frame, on: screen, filter: filter))
        }
        guard displays == CaptureDisplay.current else { throw AreaCaptureError.displayChanged }
        scene.frozenFullScreen = !scene.tiles.isEmpty
        return scene
    }

    @MainActor static func prepare(displays: [CaptureDisplay], including ownWindows: Set<CGWindowID>,
                                   includeOwnMenus: Bool) async throws -> Self {
        guard let top = NSScreen.screens.first?.frame.maxY else { throw AreaCaptureError.displayChanged }
        var scene = await CaptureSnapTargets.scene(primaryTop: top, screens: displays.map(\.frame),
                                                  including: ownWindows, includeOwnMenus: includeOwnMenus)
        try await scene.freezeMenus(displays: displays, including: ownWindows)
        return scene
    }

    @MainActor mutating func freezeMenus(displays: [CaptureDisplay], including ownWindows: Set<CGWindowID>) async throws {
        try Task.checkCancellation()
        guard !menus.isEmpty else { return }
        guard CGPreflightScreenCaptureAccess() else { throw AreaCaptureError.permission }
        // Capture before activation: taking keyboard focus or clicking the
        // overlay can dismiss an NSMenu or a status item popover immediately.
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        let allowed = ownWindows.union(ownMenus)
        let hidden = content.windows.filter {
            $0.owningApplication?.processID == getpid() && !allowed.contains($0.windowID)
        }
        for screen in NSScreen.screens {
            guard let rect = menuRegion(on: screen.frame) else { continue }
            guard let id = CaptureDisplay.id(of: screen),
                  let display = content.displays.first(where: { $0.displayID == id }) else {
                throw AreaCaptureError.displayChanged
            }
            let filter = SCContentFilter(display: display, excludingWindows: hidden)
            tiles.append(try await CaptureRaster.captureTile(rect, on: screen, filter: filter))
        }
        guard displays == CaptureDisplay.current else { throw AreaCaptureError.displayChanged }
    }

    /// Reuse the frozen pixels for selection, resizing and keyboard nudges.
    /// When all displays are frozen, crop/compose directly from them (including
    /// cross-display selections) without ever touching live capture.
    @MainActor func capture(_ rect: CGRect, live: (CGRect) async throws -> CGImage) async throws -> CGImage {
        let overlapping = tiles.filter { $0.rect.intersects(rect) }
        guard !overlapping.isEmpty else { return try await live(rect) }
        if let tile = overlapping.first(where: { $0.rect.contains(rect) }) {
            return try await CaptureWorker.shared.run { try CaptureRaster.compose(tiles: [tile], in: rect) }
        }
        if frozenFullScreen {
            return try await CaptureWorker.shared.run { try CaptureRaster.compose(tiles: overlapping, in: rect) }
        }
        let fresh = try await live(rect)
        return try await CaptureWorker.shared.run {
            try overlapping.reduce(fresh) { image, tile in
                try CaptureRaster.reframe(tile.image, from: tile.rect, to: rect, adding: image)
            }
        }
    }
}
