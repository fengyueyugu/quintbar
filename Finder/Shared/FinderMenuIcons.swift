import AppKit
import Foundation

enum FinderMenuIcons {
    static let newFilesSubmenuKey = "_nestNewFiles"
    static let newFilesSubmenuSymbol = "doc.badge.plus"

    private static let cachedBrand16 = renderBrandLogo(size: 16)
    private static let cachedBrand18 = renderBrandLogo(size: 18)

    /// Renders QuintBar's refined geometric Q logo badge with explicit @1x/@2x/@3x sRGB bitmaps
    /// for QuintBar's own Finder menu root item and toolbar button.
    static func brandLogoImage(size: CGFloat = 16) -> NSImage {
        if size == 16 { return cachedBrand16 }
        if size == 18 { return cachedBrand18 }
        return renderBrandLogo(size: size)
    }

    /// Action, template, and toggle menu items always use their semantic monochrome icon.
    static func finderMenuImage(symbol: String, style: FinderMenuIconStyle = .monochrome, size: CGFloat = 16) -> NSImage {
        monochromeSymbolImage(symbol, size: size, forFinderIPC: true)
    }

    static func previewImage(symbol: String, style: FinderMenuIconStyle = .monochrome, size: CGFloat = 16) -> NSImage {
        monochromeSymbolImage(symbol, size: size, forFinderIPC: false)
    }

    static func monochromeSymbolImage(
        _ symbol: String,
        fallback: String = "doc",
        size: CGFloat = 16,
        forFinderIPC: Bool = false
    ) -> NSImage {
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: max(11, size * 0.80), weight: .regular)
        let configured = base?.withSymbolConfiguration(config) ?? base

        if !forFinderIPC {
            let img = (configured?.copy() as? NSImage) ?? NSImage(size: NSSize(width: size, height: size))
            img.isTemplate = true
            return img
        }

        // Finder reconstructs FIFinderSync menu images via `-[NSImage initWithData:]`, which resets
        // `isTemplate` to false. Rasterize @1x/@2x/@3x tinted to the active macOS menu appearance.
        let isDark: Bool = {
            if let app = NSApp,
               app.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
                return true
            }
            return UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        }()
        let tint = isDark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90)
            : NSColor(srgbRed: 0.11, green: 0.12, blue: 0.14, alpha: 0.86)
        let out = makeMultiScaleBitmapImage(size: size) { ctx, logical in
            guard let configured else { return }
            let srcSize = configured.size
            guard srcSize.width > 0, srcSize.height > 0 else { return }
            let maxSide = size * 0.86
            let scale = min(maxSide / srcSize.width, maxSide / srcSize.height)
            let drawSize = NSSize(width: srcSize.width * scale, height: srcSize.height * scale)
            let rect = NSRect(
                x: (logical.width - drawSize.width) / 2,
                y: (logical.height - drawSize.height) / 2,
                width: drawSize.width,
                height: drawSize.height
            )
            configured.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            ctx.setBlendMode(.sourceIn)
            ctx.setFillColor(tint.cgColor)
            ctx.fill(CGRect(origin: .zero, size: logical))
        }
        out.isTemplate = true
        return out
    }

    private static func renderBrandLogo(size: CGFloat) -> NSImage {
        let out = makeMultiScaleBitmapImage(size: size) { ctx, _ in
            ctx.saveGState()
            defer { ctx.restoreGState() }
            // Normalize drawing into a 20x20 top-left coordinate system matching QuintBar's Brand Q geometry.
            ctx.translateBy(x: 0, y: size)
            ctx.scaleBy(x: size / 20.0, y: -size / 20.0)

            let cardRect = CGRect(x: 1.0, y: 1.0, width: 18.0, height: 18.0)
            let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 4.8, cornerHeight: 4.8, transform: nil)

            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let bgGrad = CGGradient(
                   colorsSpace: space,
                   colors: [
                       NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1.0).cgColor,
                       NSColor(srgbRed: 0.925, green: 0.935, blue: 0.955, alpha: 1.0).cgColor,
                   ] as CFArray,
                   locations: [0.0, 1.0]
               ) {
                ctx.saveGState()
                ctx.addPath(cardPath)
                ctx.clip()
                ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 10, y: 1.0), end: CGPoint(x: 10, y: 19.0), options: [])
                // Single crisp hairline border inside the clipped edge (no double rim).
                ctx.addPath(cardPath)
                ctx.setStrokeColor(NSColor(srgbRed: 0.14, green: 0.16, blue: 0.20, alpha: 0.22).cgColor)
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                ctx.restoreGState()
            }

            // Optically balanced charcoal Q ring with symmetric gap for the signature bar.
            ctx.setStrokeColor(NSColor(srgbRed: 0.17, green: 0.19, blue: 0.23, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.3)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addArc(
                center: CGPoint(x: 9.4, y: 9.4),
                radius: 4.8,
                startAngle: 0.39 * .pi,
                endAngle: 0.11 * .pi,
                clockwise: false
            )
            ctx.strokePath()

            // Crisp knockout halo separating the orange bar cleanly from the Q ring at small sizes.
            ctx.setStrokeColor(NSColor(srgbRed: 0.96, green: 0.965, blue: 0.975, alpha: 1.0).cgColor)
            ctx.setLineWidth(3.6)
            ctx.move(to: CGPoint(x: 11.7, y: 11.7))
            ctx.addLine(to: CGPoint(x: 15.2, y: 15.2))
            ctx.strokePath()

            // Refined signature terracotta-orange 1/5 lower-right bar.
            ctx.setStrokeColor(NSColor(srgbRed: 0.91, green: 0.34, blue: 0.13, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.45)
            ctx.move(to: CGPoint(x: 11.7, y: 11.7))
            ctx.addLine(to: CGPoint(x: 15.2, y: 15.2))
            ctx.strokePath()
        }
        out.isTemplate = false
        return out
    }

    private static func makeMultiScaleBitmapImage(
        size: CGFloat,
        draw: (CGContext, CGSize) -> Void
    ) -> NSImage {
        let logical = NSSize(width: size, height: size)
        let image = NSImage(size: logical)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        for scale in [1, 2, 3] {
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
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            draw(ctx, logical)
            NSGraphicsContext.restoreGraphicsState()
            if let cg = ctx.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cg)
                rep.size = logical
                image.addRepresentation(rep)
            }
        }
        return image
    }
}
