import Darwin
import Foundation

enum AppProtectionReason: Equatable, Sendable {
    case systemProtected(String)
    case selfApplication
    case readOnlyOrManaged(String)

    var badgeTitle: String {
        switch self {
        case .systemProtected: return "系统保护"
        case .selfApplication: return "当前运行自身"
        case .readOnlyOrManaged: return "只读目录"
        }
    }

    var explanation: String {
        switch self {
        case .systemProtected(let detail): return detail
        case .selfApplication: return "不能在 QuintBar 运行期间卸载 QuintBar 自身。"
        case .readOnlyOrManaged(let detail): return detail
        }
    }
}

enum AppSortOrder: String, CaseIterable, Identifiable, Sendable {
    case sizeDescending
    case leastRecentlyUsed
    case nameAscending

    var id: Self { self }

    var title: String {
        switch self {
        case .sizeDescending: return "按占用大小（大 → 小）"
        case .leastRecentlyUsed: return "按最久未使用"
        case .nameAscending: return "按名称（A → Z）"
        }
    }
}

struct InstalledAppRecord: Identifiable, Equatable, Sendable {
    var id: String { url.path }
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let deviceID: dev_t
    let inode: ino_t
    var allocatedBytes: Int64?
    var lastUsedAt: Date?
    let protection: AppProtectionReason?

    var isProtected: Bool {
        protection != nil
    }

    func matchesQuery(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.lowercased().split(whereSeparator: \.isWhitespace)
        let haystack = "\(name)\n\(bundleID)\n\(url.path)".lowercased()
        return tokens.allSatisfy { haystack.contains($0) }
    }
}

enum AppResidualCategory: String, CaseIterable, Identifiable, Sendable {
    case applicationSupport = "应用支持数据"
    case caches = "缓存"
    case preferences = "偏好设置"
    case containers = "沙箱容器"
    case groupContainers = "共享容器"
    case savedState = "窗口恢复状态"
    case httpStorages = "网络存储"
    case webKit = "WebKit 数据"
    case logs = "日志"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .applicationSupport: return "folder.badge.gearshape"
        case .caches: return "externaldrive.badge.timemachine"
        case .preferences: return "slider.horizontal.3"
        case .containers, .groupContainers: return "shippingbox"
        case .savedState: return "macwindow"
        case .httpStorages, .webKit: return "globe"
        case .logs: return "doc.text"
        }
    }
}

enum AppResidualConfidence: String, Equatable, Sendable {
    case exactBundleID
    case needsManualReview

    var label: String {
        switch self {
        case .exactBundleID: return "Bundle ID 精确匹配"
        case .needsManualReview: return "名称匹配（请人工核对）"
        }
    }
}

struct AppResidualItem: Identifiable, Equatable, Sendable {
    var id: String { url.path }
    let url: URL
    let relativeDisplayPath: String
    let category: AppResidualCategory
    let confidence: AppResidualConfidence
    let allocatedBytes: Int64
    let deviceID: dev_t
    let inode: ino_t
    /// Safety baseline (Decision A4): EVERY associated data item defaults to unselected.
    var isSelected: Bool = false
}

struct AppResidualScanResult: Equatable, Sendable {
    var items: [AppResidualItem]
    var tccSkippedCount: Int

    var exactItems: [AppResidualItem] {
        items.filter { $0.confidence == .exactBundleID }
    }

    var reviewItems: [AppResidualItem] {
        items.filter { $0.confidence == .needsManualReview }
    }

    var selectedTotalBytes: Int64 {
        items.filter(\.isSelected).reduce(0) { $0 + max(0, $1.allocatedBytes) }
    }
}

struct RecycledItemRecord: Equatable, Sendable {
    let originalURL: URL
    let trashedURL: URL
    let allocatedBytes: Int64
}

struct FailedRecycleRecord: Equatable, Sendable {
    let url: URL
    let reason: String
}

struct AppUninstallReceipt: Equatable, Sendable {
    let appName: String
    let appBundleID: String
    let appRecycled: RecycledItemRecord
    let residualsRecycled: [RecycledItemRecord]
    let failedResiduals: [FailedRecycleRecord]

    var totalEstimatedBytesMovedToTrash: Int64 {
        appRecycled.allocatedBytes + residualsRecycled.reduce(0) { $0 + max(0, $1.allocatedBytes) }
    }
}

enum AppUninstallError: LocalizedError, Equatable, Sendable {
    case protectedApplication(String)
    case runningProcessesActive(appName: String, pids: [pid_t])
    case identityChangedOrReplaced(String)
    case unsafeResidualPath(String)
    case recycleAppFailed(String)

    var errorDescription: String? {
        switch self {
        case .protectedApplication(let detail):
            return "受保护应用不可卸载：\(detail)"
        case .runningProcessesActive(let name, _):
            return "「\(name)」仍在运行中，请先保存未完成工作并退出应用后再移入废纸篓。"
        case .identityChangedOrReplaced(let name):
            return "「\(name)」在磁盘上的文件身份已发生变化或被替换，已中止操作以防误删，请重新扫描。"
        case .unsafeResidualPath(let path):
            return "关联路径未通过安全边界复核，已拒绝移入废纸篓：\(path)"
        case .recycleAppFailed(let detail):
            return "未能将应用移入废纸篓（关联配置未被删除）：\(detail)"
        }
    }
}
