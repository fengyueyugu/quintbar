import AppKit
import CryptoKit
import Foundation

enum ClipboardPayloadKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case text
    case image
    case fileURLs

    var id: Self { self }

    var title: String {
        switch self {
        case .text: return "文本"
        case .image: return "图片"
        case .fileURLs: return "文件"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "doc.plaintext"
        case .image: return "photo"
        case .fileURLs: return "doc.on.doc"
        }
    }
}

enum ClipboardFilterCategory: String, CaseIterable, Identifiable, Sendable {
    case all
    case pinned
    case text
    case image
    case fileURLs

    var id: Self { self }

    var title: String {
        switch self {
        case .all: return "全部"
        case .pinned: return "已固定"
        case .text: return "文本"
        case .image: return "图片"
        case .fileURLs: return "文件"
        }
    }

    func matches(_ item: ClipboardItemSummary) -> Bool {
        switch self {
        case .all: return true
        case .pinned: return item.isPinned
        case .text: return item.kind == .text
        case .image: return item.kind == .image
        case .fileURLs: return item.kind == .fileURLs
        }
    }
}

struct ClipboardPayload: Codable, Equatable, Sendable {
    var kind: ClipboardPayloadKind
    var text: String?
    var rtfData: Data?
    var pngData: Data?
    var filePaths: [String]?

    static func text(_ value: String, rtfData: Data? = nil) -> Self {
        Self(kind: .text, text: value, rtfData: rtfData, pngData: nil, filePaths: nil)
    }

    static func image(pngData: Data) -> Self {
        Self(kind: .image, text: nil, rtfData: nil, pngData: pngData, filePaths: nil)
    }

    static func files(_ paths: [String]) -> Self {
        Self(kind: .fileURLs, text: nil, rtfData: nil, pngData: nil, filePaths: paths)
    }
}

struct ClipboardItemSummary: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var createdAt: Date
    var kind: ClipboardPayloadKind
    var previewText: String
    var characterCount: Int?
    var byteCount: Int
    var imagePixelWidth: Int?
    var imagePixelHeight: Int?
    var filePaths: [String]?
    var sourceBundleID: String?
    var sourceAppName: String?
    var isPinned: Bool
    var contentHash: String

    func matchesQuery(_ rawQuery: String) -> Bool {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.lowercased().split(whereSeparator: \.isWhitespace)
        let haystack = [
            previewText,
            sourceAppName ?? "",
            sourceBundleID ?? "",
            (filePaths ?? []).joined(separator: " ")
        ].joined(separator: "\n").lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }
}

struct ClipboardCapturedCandidate: Equatable, Sendable {
    var kind: ClipboardPayloadKind
    var payload: ClipboardPayload
    var thumbnailPNG: Data?
    var previewText: String
    var characterCount: Int?
    var byteCount: Int
    var imagePixelWidth: Int?
    var imagePixelHeight: Int?
    var filePaths: [String]?
    var sourceBundleID: String?
    var sourceAppName: String?
    var contentHash: String
    var capturedAt: Date

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func condensedPreview(for raw: String, limit: Int = 240) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ↵ ")
        if collapsed.isEmpty {
            return "（空白文本 \(raw.count) 字符）"
        }
        if collapsed.count <= limit {
            return collapsed
        }
        return String(collapsed.prefix(limit)) + "…"
    }
}

struct ClipboardLimits: Equatable, Sendable {
    var maxItems: Int
    var maxTotalBytes: Int
    var maxSingleItemBytes: Int

    init(
        maxItems: Int = 100,
        maxTotalBytes: Int = 128 * 1024 * 1024,
        maxSingleItemBytes: Int = 16 * 1024 * 1024
    ) {
        self.maxItems = min(max(maxItems, 5), 500)
        self.maxTotalBytes = min(max(maxTotalBytes, 1 * 1024 * 1024), 512 * 1024 * 1024)
        self.maxSingleItemBytes = min(max(maxSingleItemBytes, 64 * 1024), self.maxTotalBytes)
    }
}

struct ClipboardSettings: Codable, Equatable, Sendable {
    static let storageKey = "clipboard.settings.v1"
    static let defaultExcludedBundleIDs: [String] = [
        "com.agilebits.onepassword7",
        "com.1password.1password",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords",
        "com.lastpass.LastPass",
        "org.keepassxc.keepassxc"
    ]

    var enabled: Bool = false
    var hasAcceptedPrivacyNotice: Bool = false
    var maxItems: Int = 100
    var maxTotalBytes: Int = 128 * 1024 * 1024
    var maxSingleItemBytes: Int = 16 * 1024 * 1024
    var clearOnQuit: Bool = false
    var autoPaste: Bool = false
    var excludedBundleIDs: [String] = Self.defaultExcludedBundleIDs

    var limits: ClipboardLimits {
        ClipboardLimits(
            maxItems: maxItems,
            maxTotalBytes: maxTotalBytes,
            maxSingleItemBytes: maxSingleItemBytes
        )
    }

    mutating func normalize() {
        let clamped = limits
        maxItems = clamped.maxItems
        maxTotalBytes = clamped.maxTotalBytes
        maxSingleItemBytes = clamped.maxSingleItemBytes
        var seen = Set<String>()
        excludedBundleIDs = excludedBundleIDs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .filter { seen.insert($0.lowercased()).inserted }
    }
}

final class ClipboardSettingsStore {
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = ClipboardSettings.storageKey) {
        self.defaults = defaults
        self.key = key
    }

    func load() -> ClipboardSettings {
        guard let data = defaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode(ClipboardSettings.self, from: data) else {
            return ClipboardSettings()
        }
        decoded.normalize()
        return decoded
    }

    func save(_ settings: ClipboardSettings) {
        var normalized = settings
        normalized.normalize()
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: key)
        }
    }
}

enum ClipboardSkipReason: Error, Equatable, Sendable {
    case unchanged
    case tornRead
    case disabledOrPaused
    case secureInputActive
    case excludedApplication(String)
    case concealedOrTransient(String)
    case selfReplay
    case emptyOrUnsupported
    case oversized(actualBytes: Int, limitBytes: Int)

    var userMessage: String? {
        switch self {
        case .oversized(let actual, let limit):
            let actualMB = Double(actual) / (1024.0 * 1024.0)
            let limitMB = Double(limit) / (1024.0 * 1024.0)
            return String(format: "上次复制的内容过大（%.1f MiB，单条上限 %.1f MiB），未记入剪贴板历史。", actualMB, limitMB)
        default:
            return nil
        }
    }
}

enum ClipboardError: LocalizedError, Equatable, Sendable {
    case storageUnavailable(String)
    case corruptedRecord
    case itemNotFound
    case itemTooLarge(actualBytes: Int, limitBytes: Int)
    case missingReferencedFiles([String])
    case pasteboardWriteFailed

    var errorDescription: String? {
        switch self {
        case .storageUnavailable(let detail):
            return "无法访问本机剪贴板加密存储：\(detail)"
        case .corruptedRecord:
            return "本机剪贴板加密记录校验未通过，可能已被外部修改。"
        case .itemNotFound:
            return "未找到该剪贴板历史记录。"
        case .itemTooLarge(let actual, let limit):
            let actualMB = Double(actual) / (1024.0 * 1024.0)
            let limitMB = Double(limit) / (1024.0 * 1024.0)
            return String(format: "单条内容（%.1f MiB）超过上限（%.1f MiB）。", actualMB, limitMB)
        case .missingReferencedFiles(let names):
            let preview = names.prefix(2).joined(separator: "、")
            let suffix = names.count > 2 ? " 等 \(names.count) 个文件" : ""
            return "原文件已不存在或被移动：\(preview)\(suffix)"
        case .pasteboardWriteFailed:
            return "无法写入系统剪贴板。"
        }
    }
}
