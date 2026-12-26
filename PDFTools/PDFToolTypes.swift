import CoreGraphics
import Foundation
import UniformTypeIdentifiers

enum PDFToolMode: String, CaseIterable, Identifiable, Sendable {
    case compress
    case workshop

    var id: Self { self }

    var title: String {
        switch self {
        case .compress: return "批量压缩"
        case .workshop: return "页面工坊（拆分 / 合并 / 旋转）"
        }
    }

    var shortTitle: String {
        switch self {
        case .compress: return "批量压缩"
        case .workshop: return "页面工坊"
        }
    }
}

enum PDFCompressionPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case highFidelity
    case balanced
    case maximumSavings

    var id: Self { self }

    var title: String {
        switch self {
        case .highFidelity: return "高清保真"
        case .balanced: return "均衡推荐"
        case .maximumSavings: return "极限瘦身"
        }
    }

    var detailLabel: String {
        switch self {
        case .highFidelity: return "220 DPI · JPEG 85%"
        case .balanced: return "144 DPI · JPEG 68%"
        case .maximumSavings: return "96 DPI · JPEG 48%"
        }
    }

    var caption: String {
        switch self {
        case .highFidelity:
            return "适合含精细图表、合同扫描件与印刷阅读（图像上限 220 DPI，高质量编码）。"
        case .balanced:
            return "日常邮件发送、汇报材料与归档首选，大幅缩减嵌入大图体积同时保持屏幕清晰。"
        case .maximumSavings:
            return "针对超限附件的最大幅度图像降采样（96 DPI），小字号扫描件可能轻微变柔。"
        }
    }

    var targetDPI: Int {
        switch self {
        case .highFidelity: return 220
        case .balanced: return 144
        case .maximumSavings: return 96
        }
    }

    var maxImagePixels: Int {
        switch self {
        case .highFidelity: return 2200
        case .balanced: return 1400
        case .maximumSavings: return 900
        }
    }

    var jpegQuality: Double {
        switch self {
        case .highFidelity: return 0.85
        case .balanced: return 0.68
        case .maximumSavings: return 0.48
        }
    }
}

enum PDFOutputDestination: Codable, Equatable, Sendable {
    case sameDirectoryCopy
    case customDirectory(String)

    var customDirectoryURL: URL? {
        if case .customDirectory(let path) = self, !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return nil
    }
}

enum PDFExportImageFormat: String, CaseIterable, Codable, Identifiable, Sendable {
    case png
    case jpeg

    var id: Self { self }

    var title: String {
        switch self {
        case .png: return "PNG"
        case .jpeg: return "JPEG"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    var utTypeIdentifier: String {
        switch self {
        case .png: return UTType.png.identifier
        case .jpeg: return UTType.jpeg.identifier
        }
    }
}

struct PDFCompressionOptions: Codable, Equatable, Sendable {
    var preset: PDFCompressionPreset = .balanced
    /// Must be explicitly acknowledged when a PDF carries `/Sig` digital signatures, because
    /// re-encoding streams invalidates cryptographic byte-range signatures in the output copy.
    var allowSignedDocumentCopy: Bool = false
    /// Optional value-add on macOS 13+: for pure image scanned PDFs without selectable text,
    /// embed an offline Vision OCR text layer during compression.
    var embedOCRLayerForScannedPDF: Bool = false
    /// Re-encrypts password-protected PDF copies with the unlocked password by default so
    /// encrypted source documents never silently turn into plaintext copies on disk.
    var preserveEncryptionOnOutput: Bool = true
    var destination: PDFOutputDestination = .sameDirectoryCopy

    init(
        preset: PDFCompressionPreset = .balanced,
        allowSignedDocumentCopy: Bool = false,
        embedOCRLayerForScannedPDF: Bool = false,
        preserveEncryptionOnOutput: Bool = true,
        destination: PDFOutputDestination = .sameDirectoryCopy
    ) {
        self.preset = preset
        self.allowSignedDocumentCopy = allowSignedDocumentCopy
        self.embedOCRLayerForScannedPDF = embedOCRLayerForScannedPDF
        self.preserveEncryptionOnOutput = preserveEncryptionOnOutput
        self.destination = destination
    }

    enum CodingKeys: String, CodingKey {
        case preset
        case allowSignedDocumentCopy
        case embedOCRLayerForScannedPDF
        case preserveEncryptionOnOutput
        case destination
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.preset = try c.decodeIfPresent(PDFCompressionPreset.self, forKey: .preset) ?? .balanced
        self.allowSignedDocumentCopy = try c.decodeIfPresent(Bool.self, forKey: .allowSignedDocumentCopy) ?? false
        self.embedOCRLayerForScannedPDF = try c.decodeIfPresent(Bool.self, forKey: .embedOCRLayerForScannedPDF) ?? false
        self.preserveEncryptionOnOutput = try c.decodeIfPresent(Bool.self, forKey: .preserveEncryptionOnOutput) ?? true
        self.destination = try c.decodeIfPresent(PDFOutputDestination.self, forKey: .destination) ?? .sameDirectoryCopy
    }
}

struct PDFPreflightReport: Equatable, Sendable {
    var sourceBytes: Int64
    var pageCount: Int
    var isEncrypted: Bool
    var isLocked: Bool
    var hasDigitalSignature: Bool
    var hasInteractiveForms: Bool
    var hasSelectableTextLayer: Bool
    var outlineCount: Int

    var riskBadges: [String] {
        var list: [String] = []
        if isLocked { list.append("需密码解锁") }
        if hasDigitalSignature { list.append("含数字签名") }
        if hasInteractiveForms { list.append("含交互表单") }
        if !isLocked && !hasSelectableTextLayer && pageCount > 0 { list.append("纯扫描/无文字层") }
        return list
    }
}

struct PDFCompressResult: Equatable, Sendable {
    var sourceURL: URL
    var outputURL: URL
    var sourceBytes: Int64
    var outputBytes: Int64
    var pageCount: Int
    var preservedTextLayer: Bool
    var preservedOutlines: Int
    var signatureInvalidatedInCopy: Bool
    var embeddedOCRLayer: Bool
    var preservedEncryption: Bool = false
    var sizeIncreasedWarning: Bool

    var savingsBytes: Int64 {
        sourceBytes - outputBytes
    }

    var savingsPercentage: Double {
        guard sourceBytes > 0 else { return 0 }
        return (Double(sourceBytes - outputBytes) / Double(sourceBytes)) * 100.0
    }
}

struct PDFWorkshopResult: Equatable, Sendable {
    var outputURLs: [URL]
    var totalOutputPages: Int
    var summary: String
}

enum PDFToolError: LocalizedError, Equatable, Sendable {
    case nonRegularFile(String)
    case unreadableOrTooLarge(String)
    case invalidPDF(String)
    case passwordRequired(String)
    case incorrectPassword(String)
    case digitalSignatureConfirmationRequired(String)
    case invalidPageRange(String)
    case emptyPageSelection
    case insufficientFilesForMerge
    case processingFailed(String)
    case outputWriteFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .nonRegularFile(let name):
            return "「\(name)」不是普通 PDF 文件（已拒绝符号链接或目录）。"
        case .unreadableOrTooLarge(let detail):
            return "无法读取 PDF 文件：\(detail)"
        case .invalidPDF(let name):
            return "「\(name)」不是有效的 PDF 文档，或文件头已损坏。"
        case .passwordRequired(let name):
            return "「\(name)」受打开密码保护，请先输入密码解锁后再处理。"
        case .incorrectPassword(let name):
            return "「\(name)」的密码不正确，无法解锁文档。"
        case .digitalSignatureConfirmationRequired(let name):
            return "检测到「\(name)」包含数字签名（/Sig）：压缩重编码会导致副本中的电子签章失效（原文件不受影响）。请先勾选「知晓副本签名将失效」后再执行。"
        case .invalidPageRange(let detail):
            return "页码范围格式有误：\(detail)"
        case .emptyPageSelection:
            return "至少需要保留 1 页有效页面。"
        case .insufficientFilesForMerge:
            return "合并操作至少需要队列中包含 2 份已解锁的 PDF 文档。"
        case .processingFailed(let detail):
            return "PDF 处理失败：\(detail)"
        case .outputWriteFailed(let detail):
            return "写入输出副本失败：\(detail)"
        case .cancelled:
            return "已取消处理。"
        }
    }
}
