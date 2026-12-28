import AppKit

/// QuintBar uses its rendered D2-1 artwork for the Dock, and the matching geometric Q
/// with a 1/5 lower-right bar as a monochrome template where macOS supplies the tint.
enum Brand {
    private static let installedIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
    private static let statusMark = template(size: 17)

    static func mark(size: CGFloat, template monochrome: Bool = false) -> NSImage {
        if monochrome { return size == 17 ? statusMark : template(size: size) }
        let bounds = NSRect(x: 0, y: 0, width: size, height: size)
        let artwork = installedIcon ?? template(size: size)
        return NSImage(size: bounds.size, flipped: false) { _ in
            artwork.draw(in: bounds)
            return true
        }
    }

    private static func template(size: CGFloat) -> NSImage {
        let icon = NSImage(size: NSSize(width: size, height: size), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.saveGState()
            defer { c.restoreGState() }
            c.scaleBy(x: size / 20, y: size / 20)
            c.setStrokeColor(NSColor.black.cgColor)
            c.setLineWidth(2.35)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.addArc(center: CGPoint(x: 9.4, y: 9.4), radius: 6.0,
                     startAngle: 0.39 * .pi, endAngle: 0.11 * .pi, clockwise: false)
            c.strokePath()
            c.setLineWidth(2.55)
            c.move(to: CGPoint(x: 12.1, y: 12.1))
            c.addLine(to: CGPoint(x: 16.3, y: 16.3))
            c.strokePath()
            return true
        }
        icon.isTemplate = true
        return icon
    }
}
