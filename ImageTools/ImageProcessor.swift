import CoreGraphics
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageProcessor {
    static let maxInputFileBytes: Int64 = 200 * 1024 * 1024

    private static let supportedFileExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"
    ]

    static func isLikelySupportedImageFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        let ext = url.pathExtension.lowercased()
        if supportedFileExtensions.contains(ext) {
            return true
        }
        if !ext.isEmpty, let utType = UTType(filenameExtension: ext), utType.conforms(to: .image) {
            return true
        }
        return false
    }

    static func validateRegularInputFile(_ url: URL) throws -> Int {
        guard url.isFileURL, url.path.hasPrefix("/"), !url.path.contains("\0") else {
            throw ImageToolError.nonRegularFile(url.lastPathComponent)
        }
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw ImageToolError.unreadableOrTooLarge(String(cString: strerror(errno)))
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else {
            throw ImageToolError.nonRegularFile(url.lastPathComponent)
        }
        guard info.st_size > 0 else {
            throw ImageToolError.unreadableOrTooLarge("文件大小为 0 字节。")
        }
        guard info.st_size <= maxInputFileBytes else {
            throw ImageToolError.unreadableOrTooLarge("单张图片超过 200 MiB 安全上限。")
        }
        return Int(info.st_size)
    }

    static func estimate(
        url: URL,
        options: ImageJobOptions,
        destinationTypes: Set<String> = ImageOutputFormat.supportedDestinationTypeIdentifiers()
    ) throws -> ImageEstimateResult {
        if Task.isCancelled { throw ImageToolError.cancelled }
        let sourceBytes = try validateRegularInputFile(url)
        let encoded = try autoreleasepool {
            try encodeInMemory(
                url: url,
                sourceBytes: sourceBytes,
                options: options,
                destinationTypes: destinationTypes
            )
        }
        return ImageEstimateResult(
            sourceBytes: sourceBytes,
            estimatedBytes: encoded.data.count,
            sourceWidth: encoded.sourceWidth,
            sourceHeight: encoded.sourceHeight,
            outputWidth: encoded.outputWidth,
            outputHeight: encoded.outputHeight,
            resolvedUTType: encoded.resolvedUTType,
            hadGPSStripped: encoded.hadGPSStripped,
            hadAlphaFlattened: encoded.hadAlphaFlattened,
            previewData: encoded.data
        )
    }

    static func processToCopy(
        url: URL,
        options: ImageJobOptions,
        destinationTypes: Set<String> = ImageOutputFormat.supportedDestinationTypeIdentifiers()
    ) throws -> ImageProcessResult {
        if Task.isCancelled { throw ImageToolError.cancelled }
        let sourceBytes = try validateRegularInputFile(url)
        let encoded = try autoreleasepool {
            try encodeInMemory(
                url: url,
                sourceBytes: sourceBytes,
                options: options,
                destinationTypes: destinationTypes
            )
        }
        if Task.isCancelled { throw ImageToolError.cancelled }

        let targetExt = ImageOutputFormat.preferredExtension(
            forUTType: encoded.resolvedUTType,
            fallbackSourceExtension: url.pathExtension
        )
        let outputURL = try ImageOutputNaming.writeCopyAtomically(
            encoded.data,
            forSource: url,
            targetExtension: targetExt,
            isFormatConversion: encoded.isFormatConversion,
            destination: options.destination
        )

        let sizeIncreased = encoded.data.count >= sourceBytes
        return ImageProcessResult(
            sourceURL: url.standardizedFileURL,
            outputURL: outputURL,
            sourceBytes: sourceBytes,
            outputBytes: encoded.data.count,
            outputWidth: encoded.outputWidth,
            outputHeight: encoded.outputHeight,
            resolvedUTType: encoded.resolvedUTType,
            hadGPSStripped: encoded.hadGPSStripped,
            hadAlphaFlattened: encoded.hadAlphaFlattened,
            sizeIncreasedWarning: sizeIncreased
        )
    }

    // MARK: - Core Decode -> Transform -> Sanitize -> Encode Pipeline

    private struct EncodedBuffer {
        let data: Data
        let sourceWidth: Int
        let sourceHeight: Int
        let outputWidth: Int
        let outputHeight: Int
        let resolvedUTType: String
        let isFormatConversion: Bool
        let hadGPSStripped: Bool
        let hadAlphaFlattened: Bool
    }

    private static func encodeInMemory(
        url: URL,
        sourceBytes: Int,
        options: ImageJobOptions,
        destinationTypes: Set<String>
    ) throws -> EncodedBuffer {
        _ = sourceBytes
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, srcOptions as CFDictionary) else {
            throw ImageToolError.unsupportedInputFormat(url.lastPathComponent)
        }
        let frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else {
            throw ImageToolError.decodeFailed(url.lastPathComponent)
        }
        if frameCount > 1 && !options.allowAnimatedFirstFrameFallback {
            throw ImageToolError.animatedImageProtected(frameCount: frameCount)
        }

        let sourceUTType = (CGImageSourceGetType(source) as String?) ?? UTType.png.identifier
        let resolvedUTType: String
        let isFormatConversion: Bool
        if let requestedType = options.outputFormat.utTypeIdentifier {
            resolvedUTType = requestedType
            isFormatConversion = requestedType.caseInsensitiveCompare(sourceUTType) != .orderedSame
        } else {
            resolvedUTType = sourceUTType
            isFormatConversion = false
        }

        let normalizedDestTypes = Set(destinationTypes.map { $0.lowercased() })
        guard normalizedDestTypes.contains(resolvedUTType.lowercased()) else {
            throw ImageToolError.unsupportedOutputFormat(options.outputFormat.shortLabel)
        }

        let rawProps = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let rawW = (rawProps[kCGImagePropertyPixelWidth] as? Int) ?? 0
        let rawH = (rawProps[kCGImagePropertyPixelHeight] as? Int) ?? 0
        let orientation = (rawProps[kCGImagePropertyOrientation] as? Int) ?? 1
        let swapsDimensions = (5...8).contains(orientation)
        let orientedSourceW = swapsDimensions ? rawH : rawW
        let orientedSourceH = swapsDimensions ? rawW : rawH

        // Decode with EXIF orientation baked into upright pixels and optional downscaling (never upscale).
        let sourceLongSide = max(orientedSourceW, orientedSourceH)
        let targetMaxPixel: Int = {
            if let limit = options.effectiveMaxLongEdge, sourceLongSide > 0 {
                return min(limit, sourceLongSide)
            } else if let limit = options.effectiveMaxLongEdge {
                return limit
            } else {
                return max(sourceLongSide, 1)
            }
        }()

        var didBakeTransform = false
        let decodedImage: CGImage = try {
            if sourceLongSide > 0 {
                let thumbOpts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: targetMaxPixel
                ]
                if let transformed = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
                    didBakeTransform = true
                    return transformed
                }
            }
            guard let direct = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                throw ImageToolError.decodeFailed(url.lastPathComponent)
            }
            let directLongSide = max(direct.width, direct.height)
            if let limit = options.effectiveMaxLongEdge, limit < directLongSide, directLongSide > 0 {
                let scale = Double(limit) / Double(directLongSide)
                let scaledW = max(1, Int((Double(direct.width) * scale).rounded()))
                let scaledH = max(1, Int((Double(direct.height) * scale).rounded()))
                if let resized = Self.resizeCGImage(direct, width: scaledW, height: scaledH) {
                    return resized
                }
            }
            return direct
        }()

        if Task.isCancelled { throw ImageToolError.cancelled }

        let finalSourceW = orientedSourceW > 0 ? orientedSourceW : decodedImage.width
        let finalSourceH = orientedSourceH > 0 ? orientedSourceH : decodedImage.height

        // Composite onto opaque matte background when converting transparent image to opaque format (e.g. JPEG).
        let imageHasAlpha = Self.hasAlphaChannel(decodedImage, properties: rawProps)
        let targetSupportsAlpha = ImageOutputFormat.supportsAlphaChannel(utType: resolvedUTType)
        let finalImage: CGImage
        let hadAlphaFlattened: Bool
        if imageHasAlpha && !targetSupportsAlpha {
            finalImage = try flattenAlpha(of: decodedImage, matte: options.matteColor)
            hadAlphaFlattened = true
        } else {
            finalImage = decodedImage
            hadAlphaFlattened = false
        }

        // Metadata sanitization: strip `{GPS}` by default (or all camera metadata if requested),
        // and reset Orientation to 1 because upright orientation is already baked into `finalImage`.
        let dimensionsChanged = (finalImage.width != finalSourceW) || (finalImage.height != finalSourceH)
        let (destProperties, hadGPSStripped) = buildDestinationProperties(
            from: rawProps,
            resolvedUTType: resolvedUTType,
            options: options,
            hadAlphaFlattened: hadAlphaFlattened,
            didBakeTransform: didBakeTransform,
            dimensionsChanged: dimensionsChanged
        )

        let outData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            outData as CFMutableData,
            resolvedUTType as CFString,
            1,
            nil
        ) else {
            throw ImageToolError.unsupportedOutputFormat(resolvedUTType)
        }
        CGImageDestinationAddImage(destination, finalImage, destProperties as CFDictionary)
        guard CGImageDestinationFinalize(destination), outData.length > 0 else {
            throw ImageToolError.encodeFailed(url.lastPathComponent)
        }

        return EncodedBuffer(
            data: outData as Data,
            sourceWidth: finalSourceW,
            sourceHeight: finalSourceH,
            outputWidth: finalImage.width,
            outputHeight: finalImage.height,
            resolvedUTType: resolvedUTType,
            isFormatConversion: isFormatConversion,
            hadGPSStripped: hadGPSStripped,
            hadAlphaFlattened: hadAlphaFlattened
        )
    }

    private static func hasAlphaChannel(_ image: CGImage, properties: [CFString: Any]) -> Bool {
        if let propAlpha = properties[kCGImagePropertyHasAlpha] as? Bool, propAlpha {
            return true
        }
        switch image.alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly:
            return true
        case .none, .noneSkipFirst, .noneSkipLast:
            return false
        @unknown default:
            return false
        }
    }

    private static func flattenAlpha(of image: CGImage, matte: ImageMatteColor) throws -> CGImage {
        let width = image.width
        let height = image.height
        let space: CGColorSpace = {
            if let srcSpace = image.colorSpace, srcSpace.model == .rgb {
                return srcSpace
            }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw ImageToolError.encodeFailed("无法创建透明背景合成画布。")
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(matte.cgColor)
        ctx.fill(rect)
        ctx.draw(image, in: rect)
        guard let flattened = ctx.makeImage() else {
            throw ImageToolError.encodeFailed("合成透明通道底色失败。")
        }
        return flattened
    }

    private static func resizeCGImage(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        let space: CGColorSpace = {
            if let srcSpace = image.colorSpace, srcSpace.model == .rgb { return srcSpace }
            return CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        }()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static let iptcLocationKeys: [CFString] = [
        kCGImagePropertyIPTCCity,
        kCGImagePropertyIPTCSubLocation,
        kCGImagePropertyIPTCProvinceState,
        kCGImagePropertyIPTCCountryPrimaryLocationName,
        kCGImagePropertyIPTCCountryPrimaryLocationCode,
        kCGImagePropertyIPTCContentLocationName,
        kCGImagePropertyIPTCContentLocationCode
    ]

    private static func buildDestinationProperties(
        from rawProps: [CFString: Any],
        resolvedUTType: String,
        options: ImageJobOptions,
        hadAlphaFlattened: Bool,
        didBakeTransform: Bool,
        dimensionsChanged: Bool
    ) -> (properties: [CFString: Any], hadGPSStripped: Bool) {
        let hadGPSDict: Bool = {
            if let gps = rawProps[kCGImagePropertyGPSDictionary] as? [AnyHashable: Any], !gps.isEmpty {
                return true
            }
            return rawProps[kCGImagePropertyGPSDictionary] != nil
        }()
        let hadIPTCLocation: Bool = {
            guard let iptc = rawProps[kCGImagePropertyIPTCDictionary] as? [CFString: Any] else { return false }
            return iptcLocationKeys.contains { iptc[$0] != nil }
        }()
        let hadAnyLocation = hadGPSDict || hadIPTCLocation

        var out: [CFString: Any]
        let strippedGPS: Bool
        if options.stripAllMetadata {
            out = [:]
            strippedGPS = hadAnyLocation
        } else {
            out = rawProps
            if options.stripGPS {
                out.removeValue(forKey: kCGImagePropertyGPSDictionary)
                if var iptc = out[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
                    for key in iptcLocationKeys {
                        iptc.removeValue(forKey: key)
                    }
                    if didBakeTransform {
                        iptc.removeValue(forKey: kCGImagePropertyIPTCImageOrientation)
                    }
                    if iptc.isEmpty {
                        out.removeValue(forKey: kCGImagePropertyIPTCDictionary)
                    } else {
                        out[kCGImagePropertyIPTCDictionary] = iptc
                    }
                }
                strippedGPS = hadAnyLocation
            } else if didBakeTransform, var iptc = out[kCGImagePropertyIPTCDictionary] as? [CFString: Any] {
                iptc.removeValue(forKey: kCGImagePropertyIPTCImageOrientation)
                out[kCGImagePropertyIPTCDictionary] = iptc
                strippedGPS = false
            } else {
                strippedGPS = false
            }

            if didBakeTransform {
                out[kCGImagePropertyOrientation] = 1
                if var tiff = out[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                    tiff[kCGImagePropertyTIFFOrientation] = 1
                    out[kCGImagePropertyTIFFDictionary] = tiff
                }
            }
            if (didBakeTransform || dimensionsChanged),
               var exif = out[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif.removeValue(forKey: kCGImagePropertyExifPixelXDimension)
                exif.removeValue(forKey: kCGImagePropertyExifPixelYDimension)
                out[kCGImagePropertyExifDictionary] = exif
            }
        }

        if didBakeTransform || options.stripAllMetadata {
            out[kCGImagePropertyOrientation] = 1
        }
        if hadAlphaFlattened {
            out[kCGImagePropertyHasAlpha] = false
        }
        if ImageOutputFormat.supportsLossyQuality(utType: resolvedUTType) {
            out[kCGImageDestinationLossyCompressionQuality] = options.clampedQuality
        }
        if !ImageOutputFormat.supportsAlphaChannel(utType: resolvedUTType) {
            out[kCGImageDestinationBackgroundColor] = options.matteColor.cgColor
        }
        return (out, strippedGPS)
    }
}
