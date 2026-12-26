import AppKit
import CoreGraphics
import CoreText
import Foundation

enum ImageOverlayRenderer {
    struct BackgroundSample {
        var medianR: UInt8
        var medianG: UInt8
        var medianB: UInt8
        var luminanceIQR: Double

        var relativeLuminance: Double {
            0.2126 * (Double(medianR) / 255.0)
                + 0.7152 * (Double(medianG) / 255.0)
                + 0.0722 * (Double(medianB) / 255.0)
        }

        /// Uses interquartile range (`P75 - P25`) rather than standard deviation so 10-20% outlier strokes
        /// from adjacent text lines never trick a solid UI card into rendering a frosted blur plate.
        var isComplexTexture: Bool {
            luminanceIQR >= 36.0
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
            let padX = max(3.5, min(8.0, rawRect.height * 0.12))
            let padY = max(3.5, min(7.0, rawRect.height * 0.14))
            var plateRect = rawRect.insetBy(dx: -padX, dy: -padY).intersection(fullRect).integral
            guard plateRect.width >= 10, plateRect.height >= 10 else { continue }

            let layoutPlan = planAutoFittedText(
                block.translatedText,
                in: plateRect,
                canvasRect: fullRect,
                estimatedLines: block.estimatedLineCount
            )
            guard let layoutPlan else { continue }
            plateRect = layoutPlan.expandedPlateRect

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
                    ctx.setFillColor(CGColor(srgbRed: 0.08, green: 0.09, blue: 0.11, alpha: 0.82))
                    textColor = NSColor(srgbRed: 0.98, green: 0.98, blue: 0.99, alpha: 1.0)
                } else {
                    ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 0.88))
                    textColor = NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 1.0)
                }
                ctx.fillPath()
                ctx.addPath(platePath)
                ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: useDarkPlate ? 0.16 : 0.45))
                ctx.setLineWidth(1.0)
                ctx.strokePath()
                ctx.restoreGState()
            } else {
                // Clean solid/smooth surface erasure matching exact local background median hue (100% opaque so zero original glyph ghosting bleeds through)
                let bgR = CGFloat(sample.medianR) / 255.0
                let bgG = CGFloat(sample.medianG) / 255.0
                let bgB = CGFloat(sample.medianB) / 255.0
                ctx.saveGState()
                ctx.addPath(platePath)
                ctx.setFillColor(CGColor(srgbRed: bgR, green: bgG, blue: bgB, alpha: 1.0))
                ctx.fillPath()
                ctx.restoreGState()

                textColor = sample.relativeLuminance >= 0.52
                    ? NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 1.0)
                    : NSColor(srgbRed: 0.97, green: 0.98, blue: 0.99, alpha: 1.0)
            }

            drawPlannedText(layoutPlan, textColor: textColor, context: ctx)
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
            return BackgroundSample(medianR: 245, medianG: 245, medianB: 245, luminanceIQR: 0)
        }

        rs.sort()
        gs.sort()
        bs.sort()
        lums.sort()
        let mid = rs.count / 2
        let q1 = lums[lums.count / 4]
        let q3 = lums[(lums.count * 3) / 4]

        return BackgroundSample(
            medianR: rs[mid],
            medianG: gs[mid],
            medianB: bs[mid],
            luminanceIQR: max(0, q3 - q1)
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

    // MARK: - CoreText Binary-Search Auto-Fit Typesetter (100% Visible Glyph Guarantee)

    private struct TextLayoutPlan {
        var trimmedText: String
        var fontSize: CGFloat
        var expandedPlateRect: CGRect
        var ctFrameRect: CGRect
    }

    private static func planAutoFittedText(
        _ text: String,
        in initialPlateRect: CGRect,
        canvasRect: CGRect,
        estimatedLines: Int
    ) -> TextLayoutPlan? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let utf16Len = (trimmed as NSString).length
        guard utf16Len > 0 else { return nil }

        let insetX = min(7.0, max(2.5, initialPlateRect.width * 0.025))
        let textWidth = initialPlateRect.width - insetX * 2.0
        guard textWidth >= 8 else { return nil }

        // Allow CJK ascender/descender headroom above Vision's tight Latin x-height bounding box.
        let targetMaxTextH = initialPlateRect.height * 1.22 + 5.0
        let minSize: CGFloat = 8.0
        let roughLineH = initialPlateRect.height / CGFloat(max(1, estimatedLines))
        let maxSize: CGFloat = min(64.0, max(minSize + 2.0, roughLineH * 0.94))

        func measure(fontSize: CGFloat) -> (fitsAll: Bool, suggestedH: CGFloat) {
            let fs = makeFramesetter(text: trimmed, fontSize: fontSize, color: .white)
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                fs,
                CFRange(location: 0, length: 0),
                nil,
                CGSize(width: textWidth, height: CGFloat.greatestFiniteMagnitude),
                nil
            )
            guard suggested.height <= targetMaxTextH else {
                return (false, suggested.height)
            }
            let probeH = ceil(suggested.height) + max(6.0, fontSize * 0.30)
            let probePath = CGPath(rect: CGRect(x: 0, y: 0, width: textWidth, height: probeH), transform: nil)
            let frame = CTFramesetterCreateFrame(fs, CFRange(location: 0, length: 0), probePath, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            return (visible.location == 0 && visible.length >= utf16Len, suggested.height)
        }

        var low = minSize
        var high = maxSize
        var bestFontSize = minSize
        var bestSuggestedH = measure(fontSize: minSize).suggestedH

        for _ in 0..<10 {
            let mid = (low + high) * 0.5
            let m = measure(fontSize: mid)
            if m.fitsAll {
                bestFontSize = mid
                bestSuggestedH = m.suggestedH
                low = mid
            } else {
                high = mid
            }
        }

        let frameH = ceil(bestSuggestedH) + max(8.0, bestFontSize * 0.35)
        let neededPlateH = max(initialPlateRect.height, ceil(bestSuggestedH) + max(6.0, bestFontSize * 0.26))
        let extraH = max(0, neededPlateH - initialPlateRect.height)
        let expandedPlate = initialPlateRect
            .insetBy(dx: 0, dy: -extraH * 0.5)
            .intersection(canvasRect)
            .integral

        // CoreText draws lines downward starting from `ctFrameRect.maxY`; align `maxY` so the rendered
        // glyph block (`bestSuggestedH` tall) is optically centered around `expandedPlate.midY`.
        let topY = expandedPlate.midY + ceil(bestSuggestedH) * 0.5
        let ctFrameRect = CGRect(
            x: expandedPlate.minX + insetX,
            y: topY - frameH,
            width: textWidth,
            height: frameH
        )

        return TextLayoutPlan(
            trimmedText: trimmed,
            fontSize: bestFontSize,
            expandedPlateRect: expandedPlate,
            ctFrameRect: ctFrameRect
        )
    }

    private static func drawPlannedText(
        _ plan: TextLayoutPlan,
        textColor: NSColor,
        context: CGContext
    ) {
        let finalFramesetter = makeFramesetter(text: plan.trimmedText, fontSize: plan.fontSize, color: textColor)
        let framePath = CGPath(rect: plan.ctFrameRect, transform: nil)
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
