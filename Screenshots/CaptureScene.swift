import AppKit
import ScreenCaptureKit

/// The window ordering and the pixels of transient menus belong to the same
/// selection session. Regular windows still use the live region capture path.
struct CaptureScene {
    var windows: [CGRect] = []
    var menus: [CGRect] = []
    var ownMenus: Set<CGWindowID> = []
    var tiles: [CaptureTile] = []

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

    /// Reuse the pre-click pixels for selection, resizing and keyboard nudges.
    /// If the region extends beyond the menu, fill only the remainder from the
    /// ordinary capture. Never include the picker or its annotation toolbar.
    @MainActor func capture(_ rect: CGRect, live: (CGRect) async throws -> CGImage) async throws -> CGImage {
        let overlapping = tiles.filter { $0.rect.intersects(rect) }
        guard !overlapping.isEmpty else { return try await live(rect) }
        if let tile = overlapping.first(where: { $0.rect.contains(rect) }) {
            return try await CaptureWorker.shared.run { try CaptureRaster.compose(tiles: [tile], in: rect) }
        }
        let fresh = try await live(rect)
        return try await CaptureWorker.shared.run {
            try overlapping.reduce(fresh) { image, tile in
                try CaptureRaster.reframe(tile.image, from: tile.rect, to: rect, adding: image)
            }
        }
    }
}
