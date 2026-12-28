import AppKit
import Combine
import Foundation

@MainActor
final class AppUninstallerController: ObservableObject {
    @Published private(set) var apps: [InstalledAppRecord] = []
    @Published private(set) var isScanningApps: Bool = false
    @Published private(set) var sizedAppCount: Int = 0
    @Published var query: String = "" {
        didSet {
            if oldValue != query { reconcileFilteredSelection() }
        }
    }
    @Published var sortOrder: AppSortOrder = .sizeDescending {
        didSet {
            if oldValue != sortOrder { reconcileFilteredSelection() }
        }
    }
    @Published var hideProtectedApps: Bool = true {
        didSet {
            if oldValue != hideProtectedApps { reconcileFilteredSelection() }
        }
    }
    @Published var selectedAppID: String? {
        didSet {
            if oldValue != selectedAppID {
                loadResidualsForSelectedApp()
            }
        }
    }
    @Published private(set) var residualScan = AppResidualScanResult(items: [], tccSkippedCount: 0)
    @Published private(set) var isScanningResiduals: Bool = false
    @Published private(set) var isUninstalling: Bool = false
    @Published var pendingRunningAppToQuit: InstalledAppRecord?
    @Published var lastReceipt: AppUninstallReceipt?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    private let inventoryScanner: AppInventoryScanner
    private let residualScanner: AppResidualScanner
    private let backgroundServiceInspector: AppBackgroundServiceInspector
    private let executor: AppUninstallExecutor
    private let lastUsedDateProvider: @Sendable (URL) -> Date?

    private var scanTask: Task<Void, Never>?
    private var residualTask: Task<Void, Never>?
    private var lastCompletedScanAt: Date?
    nonisolated static let defaultScanCacheTTL: TimeInterval = 300

    init(
        inventoryScanner: AppInventoryScanner = AppInventoryScanner(),
        residualScanner: AppResidualScanner = AppResidualScanner(),
        backgroundServiceInspector: AppBackgroundServiceInspector? = nil,
        executor: AppUninstallExecutor? = nil,
        lastUsedDateProvider: @escaping @Sendable (URL) -> Date? = { AppInventoryScanner.spotlightLastUsedDate(for: $0) }
    ) {
        self.inventoryScanner = inventoryScanner
        self.residualScanner = residualScanner
        let inspector = backgroundServiceInspector
            ?? AppBackgroundServiceInspector(userHomeDirectory: residualScanner.userHomeDirectory)
        self.backgroundServiceInspector = inspector
        self.executor = executor ?? AppUninstallExecutor(
            scanner: inventoryScanner,
            userHomeDirectory: residualScanner.userHomeDirectory,
            backgroundServiceInspector: inspector
        )
        self.lastUsedDateProvider = lastUsedDateProvider
    }

    // MARK: - Derived Filtering & Sorting

    var filteredApps: [InstalledAppRecord] {
        let visible = apps.filter { record in
            if hideProtectedApps && record.isProtected { return false }
            return record.matchesQuery(query)
        }
        return visible.sorted { lhs, rhs in
            switch sortOrder {
            case .sizeDescending:
                let ls = lhs.allocatedBytes ?? -1
                let rs = rhs.allocatedBytes ?? -1
                if ls != rs { return ls > rs }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending

            case .leastRecentlyUsed:
                switch (lhs.lastUsedAt, rhs.lastUsedAt) {
                case (nil, .some): return true
                case (.some, nil): return false
                case (.some(let ld), .some(let rd)) where ld != rd:
                    return ld < rd
                default:
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }

            case .nameAscending:
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }
    }

    var selectedApp: InstalledAppRecord? {
        let visible = filteredApps
        if let selectedAppID, let found = visible.first(where: { $0.id == selectedAppID }) {
            return found
        }
        return visible.first
    }

    private func reconcileFilteredSelection() {
        let visible = filteredApps
        guard !visible.isEmpty else {
            if selectedAppID != nil {
                selectedAppID = nil
            } else {
                residualScan = AppResidualScanResult(items: [], tccSkippedCount: 0)
            }
            return
        }
        if let current = selectedAppID, visible.contains(where: { $0.id == current }) {
            return
        }
        selectedAppID = visible[0].id
    }

    var uninstallableCount: Int {
        apps.filter { !$0.isProtected }.count
    }

    var selectedResidualCount: Int {
        residualScan.items.filter(\.isSelected).count
    }

    // MARK: - Two-Stage Cancellable Scan

    func startScanIfStale(maxAge: TimeInterval = defaultScanCacheTTL) {
        guard !isScanningApps else { return }
        if !apps.isEmpty,
           let lastCompletedScanAt,
           Date().timeIntervalSince(lastCompletedScanAt) < maxAge {
            return
        }
        startScan()
    }

    func startScan() {
        scanTask?.cancel()
        errorMessage = nil
        isScanningApps = true
        sizedAppCount = 0
        statusMessage = "正在扫描本机已安装应用…"

        let scanner = inventoryScanner
        let dateProvider = lastUsedDateProvider

        scanTask = Task { [weak self] in
            let discovered = await Task.detached(priority: .userInitiated) {
                scanner.discoverApplications(lastUsedDateProvider: dateProvider)
            }.value

            guard !Task.isCancelled, let self else { return }
            self.apps = discovered
            if self.selectedAppID == nil || !discovered.contains(where: { $0.id == self.selectedAppID }) {
                self.selectedAppID = self.filteredApps.first?.id
            } else {
                self.loadResidualsForSelectedApp()
            }

            // Stage 2: compute bundle disk allocation sizes asynchronously with cancellation support.
            for record in discovered {
                if Task.isCancelled { break }
                let appURL = record.url
                let size = await Task.detached(priority: .utility) {
                    AppInventoryScanner.computeAllocatedBytes(at: appURL)
                }.value
                guard !Task.isCancelled else { break }
                if let idx = self.apps.firstIndex(where: { $0.id == record.id }) {
                    self.apps[idx].allocatedBytes = size ?? 0
                }
                self.sizedAppCount += 1
            }

            guard !Task.isCancelled else { return }
            self.lastCompletedScanAt = Date()
            self.isScanningApps = false
            self.statusMessage = "扫描完成：共 \(self.apps.count) 款应用（其中 \(self.uninstallableCount) 款可移入废纸篓）"
        }
    }

    func runScanNowForTesting() async {
        startScan()
        await scanTask?.value
        await residualTask?.value
    }

    func cancelScan() {
        guard isScanningApps else { return }
        scanTask?.cancel()
        scanTask = nil
        isScanningApps = false
        statusMessage = "已取消扫描"
    }

    // MARK: - Residual Inspection & Selection

    func loadResidualsForSelectedApp() {
        residualTask?.cancel()
        guard let target = selectedApp, !target.isProtected else {
            residualScan = AppResidualScanResult(items: [], tccSkippedCount: 0)
            isScanningResiduals = false
            return
        }
        isScanningResiduals = true
        let scanner = residualScanner
        let serviceInspector = backgroundServiceInspector
        let targetID = target.id
        let otherBundleIDs = Set(
            apps.map { $0.bundleID.lowercased() }
                .filter { $0 != target.bundleID.lowercased() }
        )

        residualTask = Task { [weak self] in
            let scanResult = await Task.detached(priority: .userInitiated) {
                var result = scanner.scanResiduals(for: target, otherInstalledBundleIDs: otherBundleIDs)
                result.backgroundServices = serviceInspector.inspectServices(
                    for: target,
                    otherInstalledBundleIDs: otherBundleIDs
                )
                return result
            }.value
            guard !Task.isCancelled, let self, self.selectedApp?.id == targetID else { return }
            self.residualScan = scanResult
            self.isScanningResiduals = false
        }
    }

    func toggleResidualSelection(id: String) {
        guard let idx = residualScan.items.firstIndex(where: { $0.id == id }) else { return }
        residualScan.items[idx].isSelected.toggle()
    }

    /// Selects ONLY `.exactBundleID` items; never auto-selects `.needsManualReview` items.
    func selectAllExactResiduals() {
        for idx in residualScan.items.indices where residualScan.items[idx].confidence == .exactBundleID {
            residualScan.items[idx].isSelected = true
        }
    }

    func deselectAllResiduals() {
        for idx in residualScan.items.indices {
            residualScan.items[idx].isSelected = false
        }
    }

    // MARK: - Uninstall Execution

    func performUninstallSelected(requestQuitIfRunning: Bool = false) async {
        guard let target = selectedApp, !isUninstalling else { return }
        errorMessage = nil
        pendingRunningAppToQuit = nil
        isUninstalling = true
        defer { isUninstalling = false }

        do {
            let receipt = try await executor.uninstall(
                app: target,
                residuals: residualScan.items,
                backgroundServices: residualScan.backgroundServices,
                requestQuitIfRunning: requestQuitIfRunning
            )
            lastReceipt = receipt
            apps.removeAll { $0.id == target.id }
            residualScan = AppResidualScanResult(items: [], tccSkippedCount: 0)
            selectedAppID = filteredApps.first?.id

            let movedBytes = ByteCountFormatter.string(
                fromByteCount: receipt.totalEstimatedBytesMovedToTrash,
                countStyle: .file
            )
            var note = "已将「\(receipt.appName)」及 \(receipt.residualsRecycled.count) 项关联数据移入废纸篓（估算 \(movedBytes)，可在废纸篓右键「放回原处」恢复）"
            if !receipt.stoppedBackgroundServices.isEmpty {
                note += "；已自动停用 \(receipt.stoppedBackgroundServices.count) 项用户态后台服务。"
            }
            if !receipt.failedBackgroundServices.isEmpty {
                note += "；\(receipt.failedBackgroundServices.count) 项后台服务未能停用。"
            }
            if !receipt.remainingAdminServices.isEmpty {
                note += "；另有 \(receipt.remainingAdminServices.count) 项系统级守护进程/扩展需管理员清理。"
            }
            if !receipt.failedResiduals.isEmpty {
                note += "；\(receipt.failedResiduals.count) 项残留因权限或占用未能移入。"
            }
            statusMessage = note
        } catch AppUninstallError.runningProcessesActive {
            pendingRunningAppToQuit = target
            errorMessage = "「\(target.name)」正在运行，请确认是否请求其正常退出后再卸载。"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Finder Helpers

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openSystemTrash() {
        if let trashURL = try? FileManager.default.url(
            for: .trashDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) {
            NSWorkspace.shared.open(trashURL)
        }
    }

    func copyAdminCleanupCommands(_ commands: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(commands, forType: .string)
        statusMessage = "已复制管理员清理命令到剪贴板，可在终端粘贴执行"
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func dismissReceiptAdminNotice() {
        lastReceipt = nil
    }
}
