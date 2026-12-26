import AppKit
import CoreGraphics
import CoreText
import Foundation

enum ImageOverlayRenderer {
    struct BackgroundSample {
        var medianR: UInt8
        var medianG: UInt8
        var medianB: UInt8
        var luminanceStdDev: Double

        var relativeLuminance: Double {
            0.2126 * (Double(medianR) / 255.0)
                + 0.7152 * (Double(medianG) / 255.0)
                + 0.0722 * (Double(medianB) / 255.0)
        }

        var isComplexTexture: Bool {
            luminanceStdDev >= 28.0
        }
    }

    /// Renders `blocks` with effective translations onto a full-resolution copy of `sourceImage`
    /// using perimeter median background sampling (or local soft-blurred frosted plate on complex textures)
    /// and binary-searched `CoreText` multi-line typesetting.
    static func renderTranslatedImage(
        sourceImage: CGImage,
        blocks: [ImageTextBlock]
    ) throws -> CGImage {
        let width = sourceImage.width
        let height = sourceImage.height
        guard width > 0, height > 0 else {
            throw ImageTranslationError.renderFailed
        }

        let activeBlocks = blocks.filter(\.hasEffectiveTranslation)
        if activeBlocks.isEmpty {
            return sourceImage
        }

        let bytesPerRow = width * 4
        var rawPixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        guard let ctx = CGContext(
            data: &rawPixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw ImageTranslationError.renderFailed
        }

        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.interpolationQuality = .high
        ctx.draw(sourceImage, in: fullRect)

        // Snapshot unmodified source pixels for accurate perimeter sampling before painting adjacent overlays.
        let referencePixels = rawPixels

        for block in activeBlocks {
            let norm = block.boundingBox
            let rawRect = CGRect(
                x: norm.minX * CGFloat(width),
                y: norm.minY * CGFloat(height),
                width: norm.width * CGFloat(width),
                height: norm.height * CGFloat(height)
            )
            let pad = max(2.5, min(6.0, rawRect.height * 0.08))
            let plateRect = rawRect.insetBy(dx: -pad, dy: -pad).intersection(fullRect).integral
            guard plateRect.width >= 8, plateRect.height >= 8 else { continue }

            let sample = samplePerimeter(
                pixels: referencePixels,
                width: width,
                height: height,
                cgRect: plateRect
            )

            let cornerRadius = min(8.0, max(3.0, plateRect.height * 0.16))
            let platePath = CGPath(
                roundedRect: plateRect,
                cornerWidth: cornerRadius,
                cornerHeight: cornerRadius,
                transform: nil
            )

            let textColor: NSColor
            if sample.isComplexTexture {
                // Fast CPU downscale-upscale local blur inside `plateRect` + high-contrast translucent scrim
                drawLocalSoftBlur(in: ctx, sourceImage: sourceImage, plateRect: plateRect, platePath: platePath, space: space)
                let useDarkPlate = sample.relativeLuminance < 0.62
                ctx.saveGState()
                ctx.addPath(platePath)
                if useDarkPlate {
                    ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.80))
                    textColor = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1.0)
                } else {
                    ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 0.86))
                    textColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0)
                }
                ctx.fillPath()
                ctx.addPath(platePath)
                ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: useDarkPlate ? 0.16 : 0.45))
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                ctx.restoreGState()
            } else {
                // Clean solid/smooth surface erasure matching exact local background median hue
                let bgR = CGFloat(sample.medianR) / 255.0
                let bgG = CGFloat(sample.medianG) / 255.0
                let bgB = CGFloat(sample.medianB) / 255.0
                ctx.saveGState()
                ctx.addPath(platePath)
                ctx.setFillColor(CGColor(srgbRed: bgR, green: bgG, blue: bgB, alpha: 0.97))
                ctx.fillPath()
                ctx.restoreGState()

                textColor = sample.relativeLuminance >= 0.52
                    ? NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
                    : NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1.0)
            }

            drawAutoFittedText(
                block.translatedText,
                in: plateRect,
                estimatedLines: block.estimatedLineCount,
                textColor: textColor,
                context: ctx
            )
        }

        guard let output = ctx.makeImage() else {
            throw ImageTranslationError.renderFailed
        }
        return output
    }

    // MARK: - Perimeter Pixel Ring Sampler

    static func samplePerimeter(
        pixels: [UInt8],
        width: Int,
        height: Int,
        cgRect: CGRect
    ) -> BackgroundSample {
        // Remember: `cgRect` uses bottom-left origin (y=0 at bottom), while `pixels` row 0 is at TOP (`memY = height - 1 - cgY`).
        let left = max(0, Int(cgRect.minX) - 2)
        let right = min(width - 1, Int(cgRect.maxX) + 2)
        let bottomCG = max(0, Int(cgRect.minY) - 2)
        let topCG = min(height - 1, Int(cgRect.maxY) + 2)

        var rs: [UInt8] = []
        var gs: [UInt8] = []
        var bs: [UInt8] = []
        var lums: [Double] = []

        func record(cgX: Int, cgY: Int) {
            let clampedX = min(max(cgX, 0), width - 1)
            let clampedCGY = min(max(cgY, 0), height - 1)
            let memY = height - 1 - clampedCGY
            let offset = (memY * width + clampedX) * 4
            guard offset + 2 < pixels.count else { return }
            let r = pixels[offset]
            let g = pixels[offset + 1]
            let b = pixels[offset + 2]
            rs.append(r)
            gs.append(g)
            bs.append(b)
            lums.append(0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b))
        }

        let stepX = max(1, (right - left) / 28)
        for x in stride(from: left, through: right, by: stepX) {
            record(cgX: x, cgY: topCG)
            record(cgX: x, cgY: bottomCG)
        }
        let stepY = max(1, (topCG - bottomCG) / 20)
        for y in stride(from: bottomCG, through: topCG, by: stepY) {
            record(cgX: left, cgY: y)
            record(cgX: right, cgY: y)
        }

        guard !rs.isEmpty else {
            return BackgroundSample(medianR: 245, medianG: 245, medianB: 245, luminanceStdDev: 0)
        }

        rs.sort()
        gs.sort()
        bs.sort()
        let mid = rs.count / 2
        let meanL = lums.reduce(0, +) / Double(lums.count)
        let variance = lums.reduce(0) { acc, v in acc + (v - meanL) * (v - meanL) } / Double(lums.count)

        return BackgroundSample(
            medianR: rs[mid],
            medianG: gs[mid],
            medianB: bs[mid],
            luminanceStdDev: sqrt(variance)
        )
    }

    private static func drawLocalSoftBlur(
        in ctx: CGContext,
        sourceImage: CGImage,
        plateRect: CGRect,
        platePath: CGPath,
        space: CGColorSpace
    ) {
        // Note: `sourceImage.cropping(to:)` uses top-left pixel coordinates!
        let imgH = CGFloat(sourceImage.height)
        let topLeftRect = CGRect(
            x: plateRect.minX,
            y: imgH - plateRect.maxY,
            width: plateRect.width,
            height: plateRect.height
        ).integral

        guard let cropped = sourceImage.cropping(to: topLeftRect) else { return }
        let tinyW = max(4, Int(plateRect.width / 7.0))
        let tinyH = max(4, Int(plateRect.height / 7.0))
        guard let smallCtx = CGContext(
            data: nil,
            width: tinyW,
            height: tinyH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return }

        smallCtx.interpolationQuality = .medium
        smallCtx.draw(cropped, in: CGRect(x: 0, y: 0, width: tinyW, height: tinyH))
        guard let blurred = smallCtx.makeImage() else { return }

        ctx.saveGState()
        ctx.addPath(platePath)
        ctx.clip()
        ctx.interpolationQuality = .high
        ctx.draw(blurred, in: plateRect)
        ctx.restoreGState()
    }

    // MARK: - CoreText Binary-Search Auto-Fit Typesetter

    private static func drawAutoFittedText(
        _ text: String,
        in plateRect: CGRect,
        estimatedLines: Int,
        textColor: NSColor,
        context: CGContext
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let insetX = min(8.0, max(3.0, plateRect.width * 0.04))
        let insetY = min(5.0, max(2.0, plateRect.height * 0.06))
        let textBox = plateRect.insetBy(dx: insetX, dy: insetY)
        guard textBox.width >= 6, textBox.height >= 6 else { return }

        let minSize: CGFloat = max(8.5, min(11.0, textBox.height * 0.32))
        let roughLineH = textBox.height / CGFloat(max(1, estimatedLines))
        let maxSize: CGFloat = min(68.0, max(minSize + 1.0, roughLineH * 0.92))

        var low = minSize
        var high = maxSize
        var bestFontSize = minSize
        var bestSuggestedSize = CGSize(width: textBox.width, height: textBox.height)

        for _ in 0..<8 {
            let mid = (low + high) * 0.5
            let framesetter = makeFramesetter(text: trimmed, fontSize: mid, color: textColor)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: 0),
                nil,
                CGSize(width: textBox.width, height: CGFloat.greatestFiniteMagnitude),
                nil
            )
            if suggested.height <= textBox.height + 1.0 && suggested.width <= textBox.width + 1.5 {
                bestFontSize = mid
                bestSuggestedSize = suggested
                low = mid
            } else {
                high = mid
            }
        }

        let finalFramesetter = makeFramesetter(text: trimmed, fontSize: bestFontSize, color: textColor)
        let fittedH = min(textBox.height, ceil(bestSuggestedSize.height) + 2.0)
        // Vertically center the fitted paragraph inside `textBox`
        let centeredRect = CGRect(
            x: textBox.minX,
            y: textBox.minY + max(0, (textBox.height - fittedH) * 0.5),
            width: textBox.width,
            height: fittedH
        )
        let framePath = CGPath(rect: centeredRect, transform: nil)
        let ctFrame = CTFramesetterCreateFrame(finalFramesetter, CFRange(location: 0, length: 0), framePath, nil)

        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(ctFrame, context)
        context.restoreGState()
    }

    private static func makeFramesetter(text: String, fontSize: CGFloat, color: NSColor) -> CTFramesetter {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = max(1.0, fontSize * 0.12)
        para.lineBreakMode = .byWordWrapping
        para.alignment = .left

        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: para
        ]
        let attrString = NSAttributedString(string: text, attributes: attrs)
        return CTFramesetterCreateWithAttributedString(attrString as CFAttributedString)
    }
}
