import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum ImageOutputFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case keepOriginal
    case jpeg
    case png
    case heic
    case webp
    case tiff

    var id: Self { self }

    var title: String {
        switch self {
        case .keepOriginal: return "保持原格式"
        case .jpeg: return "JPEG (.jpg)"
        case .png: return "PNG (.png)"
        case .heic: return "HEIC (.heic)"
        case .webp: return "WebP (.webp)"
        case .tiff: return "TIFF (.tiff)"
        }
    }

    var shortLabel: String {
        switch self {
        case .keepOriginal: return "原格式"
        case .jpeg: return "JPEG"
        case .png: return "PNG"
        case .heic: return "HEIC"
        case .webp: return "WebP"
        case .tiff: return "TIFF"
        }
    }

    var utTypeIdentifier: String? {
        switch self {
        case .keepOriginal: return nil
        case .jpeg: return UTType.jpeg.identifier
        case .png: return UTType.png.identifier
        case .heic: return UTType.heic.identifier
        case .webp: return UTType.webP.identifier
        case .tiff: return UTType.tiff.identifier
        }
    }

    var preferredFileExtension: String? {
        switch self {
        case .keepOriginal: return nil
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .webp: return "webp"
        case .tiff: return "tiff"
        }
    }

    static func supportsLossyQuality(utType: String) -> Bool {
        let lower = utType.lowercased()
        return lower == UTType.jpeg.identifier.lowercased()
            || lower == UTType.heic.identifier.lowercased()
            || lower == UTType.webP.identifier.lowercased()
            || lower.contains("jpeg")
            || lower.contains("heic")
            || lower.contains("heif")
            || lower.contains("webp")
    }

    static func supportsAlphaChannel(utType: String) -> Bool {
        let lower = utType.lowercased()
        if lower == UTType.jpeg.identifier.lowercased() || lower.contains("jpeg") || lower.contains("bmp") {
            return false
        }
        return true
    }

    static func preferredExtension(forUTType utType: String, fallbackSourceExtension: String) -> String {
        let lower = utType.lowercased()
        if lower == UTType.jpeg.identifier.lowercased() { return "jpg" }
        if lower == UTType.png.identifier.lowercased() { return "png" }
        if lower == UTType.heic.identifier.lowercased() { return "heic" }
        if lower == UTType.webP.identifier.lowercased() { return "webp" }
        if lower == UTType.tiff.identifier.lowercased() { return "tiff" }
        if let preferred = UTType(utType)?.preferredFilenameExtension, !preferred.isEmpty {
            return preferred.lowercased()
        }
        let cleaned = fallbackSourceExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return cleaned.isEmpty ? "img" : cleaned
    }

    static func supportedDestinationTypeIdentifiers() -> Set<String> {
        let list = (CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []
        return Set(list.map { $0.lowercased() })
    }

    static func supportedSourceTypeIdentifiers() -> Set<String> {
        let list = (CGImageSourceCopyTypeIdentifiers() as? [String]) ?? []
        return Set(list.map { $0.lowercased() })
    }

    static func availableOutputFormats(
        destinationTypes: Set<String> = supportedDestinationTypeIdentifiers()
    ) -> [ImageOutputFormat] {
        let normalized = Set(destinationTypes.map { $0.lowercased() })
        return Self.allCases.filter { format in
            guard let id = format.utTypeIdentifier?.lowercased() else {
                return true // `.keepOriginal`
            }
            return normalized.contains(id)
        }
    }
}

struct ImageMatteColor: Codable, Equatable, Sendable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = ImageMatteColor(red: 1.0, green: 1.0, blue: 1.0)
    static let black = ImageMatteColor(red: 0.0, green: 0.0, blue: 0.0)

    var cgColor: CGColor {
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let comps: [CGFloat] = [
            CGFloat(min(max(red, 0), 1)),
            CGFloat(min(max(green, 0), 1)),
            CGFloat(min(max(blue, 0), 1)),
            1.0
        ]
        return CGColor(colorSpace: space, components: comps) ?? CGColor(gray: 1.0, alpha: 1.0)
    }
}

enum ImageOutputDestination: Codable, Equatable, Sendable {
    case sameDirectoryCopy
    case customDirectory(String)

    var customDirectoryURL: URL? {
        if case .customDirectory(let path) = self, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }
}

struct ImageJobOptions: Codable, Equatable, Sendable {
    var outputFormat: ImageOutputFormat = .keepOriginal
    var quality: Double = 0.82
    var maxLongEdge: Int? = nil
    /// Privacy default (Decision A3): strip GPS location tags by default.
    var stripGPS: Bool = true
    var stripAllMetadata: Bool = false
    var allowAnimatedFirstFrameFallback: Bool = false
    var matteColor: ImageMatteColor = .white
    var destination: ImageOutputDestination = .sameDirectoryCopy

    var clampedQuality: Double {
        min(max(quality, 0.10), 1.00)
    }

    var effectiveMaxLongEdge: Int? {
        guard let edge = maxLongEdge, edge >= 64 else { return nil }
        return min(edge, 32_768)
    }
}

struct ImageEstimateResult: Equatable, Sendable {
    var sourceBytes: Int
    var estimatedBytes: Int
    var sourceWidth: Int
    var sourceHeight: Int
    var outputWidth: Int
    var outputHeight: Int
    var resolvedUTType: String
    var hadGPSStripped: Bool
    var hadAlphaFlattened: Bool
    var previewData: Data

    var savingsBytes: Int {
        sourceBytes - estimatedBytes
    }

    var savingsPercentage: Double {
        guard sourceBytes > 0 else { return 0 }
        return (Double(sourceBytes - estimatedBytes) / Double(sourceBytes)) * 100.0
    }

    var sizeIncreased: Bool {
        estimatedBytes >= sourceBytes
    }
}

struct ImageProcessResult: Equatable, Sendable {
    var sourceURL: URL
    var outputURL: URL
    var sourceBytes: Int
    var outputBytes: Int
    var outputWidth: Int
    var outputHeight: Int
    var resolvedUTType: String
    var hadGPSStripped: Bool
    var hadAlphaFlattened: Bool
    var sizeIncreasedWarning: Bool

    var savingsPercentage: Double {
        guard sourceBytes > 0 else { return 0 }
        return (Double(sourceBytes - outputBytes) / Double(sourceBytes)) * 100.0
    }
}

enum ImageToolError: LocalizedError, Equatable, Sendable {
    case nonRegularFile(String)
    case unreadableOrTooLarge(String)
    case unsupportedInputFormat(String)
    case unsupportedOutputFormat(String)
    case animatedImageProtected(frameCount: Int)
    case decodeFailed(String)
    case encodeFailed(String)
    case outputWriteFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .nonRegularFile(let name):
            return "「\(name)」不是普通图片文件（不支持目录或符号链接）。"
        case .unreadableOrTooLarge(let detail):
            return "无法读取图片文件：\(detail)"
        case .unsupportedInputFormat(let name):
            return "当前 macOS 不支持读取「\(name)」的图像格式。"
        case .unsupportedOutputFormat(let format):
            return "当前 macOS 不支持导出为 \(format) 格式。"
        case .animatedImageProtected(let count):
            return "检测到多帧动图（共 \(count) 帧），默认不转换为静态图以免丢失动画；如需提取首帧请在设置中开启。"
        case .decodeFailed(let name):
            return "解码「\(name)」失败，文件可能已损坏。"
        case .encodeFailed(let detail):
            return "图像编码失败：\(detail)"
        case .outputWriteFailed(let detail):
            return "写入输出副本失败：\(detail)"
        case .cancelled:
            return "操作已取消。"
        }
    }
}
