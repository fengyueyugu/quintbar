import CoreGraphics
import Foundation

enum ImageTranslationTargetLanguage: String, CaseIterable, Codable, Identifiable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case traditionalChinese = "zh-Hant"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .traditionalChinese: return "繁體中文"
        }
    }

    var promptName: String {
        switch self {
        case .simplifiedChinese: return "Simplified Chinese (简体中文)"
        case .english: return "English"
        case .japanese: return "Japanese (日本語)"
        case .traditionalChinese: return "Traditional Chinese (繁體中文)"
        }
    }
}

enum ImageTranslationEnginePreference: String, CaseIterable, Codable, Identifiable, Sendable {
    case autoOffline
    case appleSystem
    case localOMLX
    case customOpenAI

    var id: String { rawValue }

    var title: String {
        switch self {
        case .autoOffline: return "自动离线优先"
        case .appleSystem: return "Apple 系统翻译"
        case .localOMLX: return "本机 oMLX"
        case .customOpenAI: return "自定义端点"
        }
    }
}

struct ImageTranslationSettings: Codable, Equatable, Sendable {
    static let defaultLocalEndpoint = "http://127.0.0.1:8000/v1"

    var enginePreference: ImageTranslationEnginePreference = .autoOffline
    var targetLanguage: ImageTranslationTargetLanguage = .simplifiedChinese
    var localEndpointBaseURL: String = Self.defaultLocalEndpoint
    var localModelID: String = "auto"
    /// Privacy baseline (Decision D4): strictly false by default. Non-loopback hosts are blocked unless explicitly enabled.
    var allowRemoteEndpoint: Bool = false
    var customEndpointBaseURL: String = ""
    var customModelID: String = ""
}

struct RecognizedLineFragment: Equatable, Sendable {
    let text: String
    /// Normalized `[0, 1]` Vision coordinates with bottom-left origin.
    let boundingBox: CGRect
    let confidence: Float
}

struct ImageTextBlock: Identifiable, Equatable, Sendable {
    let id: UUID
    let sourceText: String
    /// Normalized `[0, 1]` Vision coordinates with bottom-left origin.
    let boundingBox: CGRect
    let estimatedLineCount: Int
    let detectedLanguageCode: String?
    var translatedText: String

    init(
        id: UUID = UUID(),
        sourceText: String,
        boundingBox: CGRect,
        estimatedLineCount: Int,
        detectedLanguageCode: String?,
        translatedText: String = ""
    ) {
        self.id = id
        self.sourceText = sourceText
        self.boundingBox = boundingBox
        self.estimatedLineCount = max(1, estimatedLineCount)
        self.detectedLanguageCode = detectedLanguageCode
        self.translatedText = translatedText
    }

    var hasEffectiveTranslation: Bool {
        let trimmed = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed != sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct TranslationBatchOutcome: Equatable, Sendable {
    var translations: [String]
    var engineUsedLabel: String
}

enum ImageTranslationError: LocalizedError, Equatable, Sendable {
    case nonRegularFile(String)
    case unreadableImage(String)
    case noRecognizableText
    case allTextAlreadyInTargetLanguage(String)
    case appleTranslationUnavailableOnOS
    case appleLanguagePackNotInstalled(source: String, target: String)
    case remoteEndpointBlockedByPrivacyGate(String)
    case invalidEndpointURL(String)
    case endpointRequestFailed(String)
    case renderFailed
    case outputWriteFailed(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .nonRegularFile(let name):
            return "「\(name)」不是普通图片文件（已拒绝符号链接或目录）。"
        case .unreadableImage(let detail):
            return "无法读取待翻译的图片：\(detail)"
        case .noRecognizableText:
            return "图片中未识别到可翻译的清晰文字。"
        case .allTextAlreadyInTargetLanguage(let target):
            return "图片中的文字已是\(target)，无需重复翻译。"
        case .appleTranslationUnavailableOnOS:
            return "当前 macOS 版本低于 15.0，不支持 Apple 原生翻译框架；请启用本机 oMLX（127.0.0.1:8000）或自定义端点。"
        case .appleLanguagePackNotInstalled(let src, let tgt):
            return "系统尚未下载 \(src) → \(tgt) 离线翻译语言包（可在「系统设置 → 通用 → 语言与地区 → 翻译语言」下载，或使用本机 oMLX 离线引擎）。"
        case .remoteEndpointBlockedByPrivacyGate(let host):
            return "隐私门禁已拦截非本机地址「\(host)」：默认仅允许连接 127.0.0.1 / localhost；如需请求外部服务，请先开启「允许连接非本机远端 API」。"
        case .invalidEndpointURL(let raw):
            return "翻译服务端点地址无效：\(raw)"
        case .endpointRequestFailed(let detail):
            return "离线/自定义翻译引擎调用失败：\(detail)"
        case .renderFailed:
            return "合成译文覆盖图像失败。"
        case .outputWriteFailed(let detail):
            return "保存译文图片副本失败：\(detail)"
        case .cancelled:
            return "已取消图片翻译。"
        }
    }
}
