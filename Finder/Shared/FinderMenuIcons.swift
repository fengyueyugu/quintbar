import AppKit
import Foundation

enum FinderMenuIcons {
    static let newFilesSubmenuKey = "_nestNewFiles"
    static let newFilesSubmenuSymbol = "doc.badge.plus"

    private static let cachedBrand16 = renderBrandLogo(size: 16)

    /// Renders QuintBar's colorful geometric Q logo badge with explicit @1x and @2x sRGB bitmaps
    /// so both native AppKit menus and FinderSync IPC render full-color Retina icons cleanly.
    static func brandLogoImage(size: CGFloat = 16) -> NSImage {
        if size == 16 { return cachedBrand16 }
        return renderBrandLogo(size: size)
    }

    static func finderMenuImage(symbol: String, style: FinderMenuIconStyle, size: CGFloat = 16) -> NSImage {
        switch style {
        case .brandColor:
            return brandLogoImage(size: size)
        case .monochrome:
            return monochromeSymbolImage(symbol, size: size, forFinderIPC: true)
        }
    }

    static func previewImage(symbol: String, style: FinderMenuIconStyle, size: CGFloat = 16) -> NSImage {
        switch style {
        case .brandColor:
            return brandLogoImage(size: size)
        case .monochrome:
            return monochromeSymbolImage(symbol, size: size, forFinderIPC: false)
        }
    }

    static func monochromeSymbolImage(
        _ symbol: String,
        fallback: String = "doc",
        size: CGFloat = 16,
        forFinderIPC: Bool = false
    ) -> NSImage {
        let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: fallback, accessibilityDescription: nil)
        let config = NSImage.SymbolConfiguration(pointSize: max(11, size * 0.78), weight: .medium)
        let configured = base?.withSymbolConfiguration(config) ?? base

        if !forFinderIPC {
            let img = (configured?.copy() as? NSImage) ?? NSImage(size: NSSize(width: size, height: size))
            img.isTemplate = true
            return img
        }

        // Finder reconstructs FIFinderSync menu images via `-[NSImage initWithData:]`, which resets
        // `isTemplate` to false. Rasterize @1x/@2x tinted to the active macOS menu appearance.
        let isDark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        let tint = isDark
            ? NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.90)
            : NSColor(srgbRed: 0.10, green: 0.11, blue: 0.13, alpha: 0.86)
        let out = makeMultiScaleBitmapImage(size: size) { ctx, logical in
            guard let configured else { return }
            let srcSize = configured.size
            guard srcSize.width > 0, srcSize.height > 0 else { return }
            let maxSide = size * 0.84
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

            let cardRect = CGRect(x: 1.2, y: 1.2, width: 17.6, height: 17.6)
            let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 4.6, cornerHeight: 4.6, transform: nil)

            if let space = CGColorSpace(name: CGColorSpace.sRGB),
               let bgGrad = CGGradient(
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

            // Dark slate-charcoal Q ring
            ctx.setStrokeColor(NSColor(srgbRed: 0.22, green: 0.24, blue: 0.28, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.45)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addArc(
                center: CGPoint(x: 9.6, y: 9.6),
                radius: 5.05,
                startAngle: 0.44 * .pi,
                endAngle: 0.10 * .pi,
                clockwise: false
            )
            ctx.strokePath()

            // Signature vibrant QuintBar orange 1/5 lower-right bar
            ctx.setStrokeColor(NSColor(srgbRed: 0.95, green: 0.35, blue: 0.10, alpha: 1.0).cgColor)
            ctx.setLineWidth(2.7)
            ctx.move(to: CGPoint(x: 11.9, y: 11.9))
            ctx.addLine(to: CGPoint(x: 15.6, y: 15.6))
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
