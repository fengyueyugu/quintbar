import AppKit
import CoreText

/// A data change updates the image, but only a selection or style change changes
/// its width. The settings preview uses exactly the same image as the status item.
struct MonitorStatus: Equatable {
    struct Column: Equatable {
        let metric: MonitorMetric
        let top, bottom: String

        init(_ metric: MonitorMetric, sample: SystemSample) {
            self.metric = metric
            switch metric {
            case .network:
                top = Self.speed(sample.network?.up)
                bottom = Self.speed(sample.network?.down)
            case .cpu:
                top = "CPU"
                bottom = SystemSample.percent(sample.cpu?.load)
            case .memory:
                top = "内存"
                bottom = SystemSample.percent(sample.memory?.fraction)
            case .disk:
                top = "磁盘"
                bottom = SystemSample.percent(sample.disk?.fraction)
            case .thermal:
                top = sample.temperature.map { String(format: "%.0f°C", $0) } ?? "—°C"
                bottom = sample.speeds.max().map { "\($0) 转" } ?? "—"
            }
        }

        static func speed(_ rate: Double?) -> String {
            guard let rate, rate.isFinite, rate >= 0 else { return "—" }
            if rate == 0 { return "0 KB/s" }
            var number = rate
            var unit = 0
            while number >= 999.5 && unit < 4 { number /= 1000; unit += 1 }
            let precision = unit >= 2 && number < 99.95 ? 1 : 0
            return String(format: "%.*f", precision, number) + " " + ["B/s", "KB/s", "MB/s", "GB/s", "TB/s"][unit]
        }

        var spoken: String {
            switch metric {
            case .network: return "上传 \(top)，下载 \(bottom)"
            case .thermal: return "芯片温度 \(top)，最高风扇转速 \(bottom)"
            default: return "\(top) \(bottom)"
            }
        }

        var summary: String { metric == .network ? "↑ \(top)  ↓ \(bottom)" : "\(top) \(bottom)" }
    }

    let columns: [Column]
    let inline: Bool

    init(metrics: [MonitorMetric], sample: SystemSample, inline: Bool) {
        self.columns = metrics.map { Column($0, sample: sample) }
        self.inline = inline
    }

    @MainActor func image() -> NSImage {
        let painter = StatusPainter(inline: inline)
        let widths = columns.map { painter.width($0.metric) }
        let gap: CGFloat = 9
        let size = CGSize(width: 2 + widths.reduce(0, +) + CGFloat(max(0, columns.count - 1)) * gap, height: 22)
        let image = NSImage(size: size)
        // Materialize both scales for menu bars hosted outside the app process.
        for scale: CGFloat in [1, 2] {
            guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            var x: CGFloat = 1
            for (column, width) in zip(columns, widths) {
                painter.draw(column, x: x, width: width, scale: scale, in: context)
                x += width + gap
            }
            NSGraphicsContext.restoreGraphicsState()
            if let cgImage = context.makeImage() {
                let rep = NSBitmapImageRep(cgImage: cgImage)
                rep.size = size
                image.addRepresentation(rep)
            }
        }
        image.isTemplate = true
        image.accessibilityDescription = columns.map(\.spoken).joined(separator: "，")
        return image
    }
}

@MainActor private struct StatusPainter {
    let inline: Bool
    private let font: NSFont
    private let small = NSFont.systemFont(ofSize: 8.5, weight: .semibold)
    private let symbolWidth: CGFloat = 16

    init(inline: Bool) {
        self.inline = inline
        font = NSFont.monospacedDigitSystemFont(ofSize: inline ? 11 : 9.5, weight: .medium)
    }

    private func measure(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    private var rateWidth: CGFloat { measure("99.9 MB/s") + 11 }

    func width(_ metric: MonitorMetric) -> CGFloat {
        switch metric {
        case .network: return inline ? 2 * rateWidth + 5 : rateWidth
        case .thermal: return inline ? symbolWidth + measure("125°C  20000 转") : measure("20000 转")
        default: return measure("100%") + (inline ? symbolWidth : 0)
        }
    }

    func draw(_ column: MonitorStatus.Column, x: CGFloat, width: CGFloat, scale: CGFloat, in context: CGContext) {
        func text(_ string: String, at start: CGFloat, in space: CGFloat, center: CGFloat,
                  right: Bool = false, label: Bool = false) {
            let face = label ? small : font
            let attributes: [NSAttributedString.Key: Any] = [.font: face, .foregroundColor: NSColor.black]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
            let bounds = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            guard bounds.width > 0, bounds.height > 0 else { return }
            let shift = right ? space - bounds.width : (space - bounds.width) / 2
            let point = CGPoint(x: start + shift - bounds.minX, y: center - bounds.midY)
            context.saveGState()
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: (point.x * scale).rounded() / scale, y: (point.y * scale).rounded() / scale)
            CTLineDraw(line, context)
            context.restoreGState()
        }

        func speed(_ value: String, up: Bool, start: CGFloat, center: CGFloat) {
            let dy: CGFloat = up ? 1 : -1
            let mid = start + 3.5
            context.saveGState()
            context.setStrokeColor(CGColor(gray: 0, alpha: 1))
            context.setLineWidth(1)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: .init(x: mid, y: center - 3.5 * dy))
            context.addLine(to: .init(x: mid, y: center + 3.5 * dy))
            context.move(to: .init(x: mid - 2.6, y: center + 0.9 * dy))
            context.addLine(to: .init(x: mid, y: center + 3.5 * dy))
            context.addLine(to: .init(x: mid + 2.6, y: center + 0.9 * dy))
            context.strokePath()
            context.restoreGState()
            text(value, at: start + 11, in: rateWidth - 11, center: center, right: true)
        }

        if column.metric == .network {
            speed(column.top, up: true, start: x, center: inline ? 11 : 16)
            speed(column.bottom, up: false, start: inline ? x + rateWidth + 5 : x, center: inline ? 11 : 6)
        } else if inline {
            let symbol = NSImage(systemSymbolName: column.metric.symbol, accessibilityDescription: nil)
            if let symbol, symbol.size.width > 0, symbol.size.height > 0 {
                let factor = 13 / max(symbol.size.width, symbol.size.height)
                let w = symbol.size.width * factor, h = symbol.size.height * factor
                symbol.draw(in: NSRect(x: x + (13 - w) / 2, y: 11 - h / 2, width: w, height: h))
            }
            let value = column.metric == .thermal ? column.top + "  " + column.bottom : column.bottom
            text(value, at: x + symbolWidth, in: width - symbolWidth, center: 11)
        } else {
            text(column.top, at: x, in: width, center: 16, label: column.metric != .thermal)
            text(column.bottom, at: x, in: width, center: 6)
        }
    }
}
