import AppKit
import ApplicationServices
import Carbon
import Combine
import Foundation

enum ClipboardActivateOutcome: Equatable, Sendable {
    case pastedToFrontApp
    case copiedOnly(notice: String)
    case failed(String)
}

@MainActor
final class ClipboardController: ObservableObject {
    @Published private(set) var settings: ClipboardSettings
    @Published private(set) var items: [ClipboardItemSummary] = []
    @Published private(set) var isPaused: Bool = false
    @Published var query: String = "" {
        didSet { reconcileSelection() }
    }
    @Published var category: ClipboardFilterCategory = .all {
        didSet { reconcileSelection() }
    }
    @Published var selectedID: UUID?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    var onTranslateImageData: ((Data, String) -> Void)?
    var onTranslateImageFileURL: ((URL) -> Void)?
    var onOpenPDFFileURLs: (([URL]) -> Void)?

    let store: ClipboardCryptoStore
    private let settingsStore: ClipboardSettingsStore
    private let pasteboard: ClipboardPasteboardAdapter
    private let monitor: ClipboardMonitor
    private let isAccessibilityTrusted: () -> Bool
    private let isSecureInputEnabled: () -> Bool
    private let pasteKeyPoster: () -> Bool
    private let pasteDelayMilliseconds: Int
    private let hasExternalPasteTargetOverride: (() -> Bool)?

    private var panelController: ClipboardPanelWindowController?
    private var previousFrontmostApp: NSRunningApplication?
    private var showClearConfirmation = false

    init(
        store: ClipboardCryptoStore = ClipboardCryptoStore(),
        defaults: UserDefaults = .standard,
        pasteboard: ClipboardPasteboardAdapter = SystemClipboardPasteboardAdapter(),
        pollIntervalMilliseconds: Int = 350,
        pasteDelayMilliseconds: Int = 65,
        isAccessibilityTrusted: @escaping () -> Bool = { AXIsProcessTrusted() },
        isSecureInputEnabled: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        frontmostAppProvider: (() -> ClipboardFrontmostApp)? = nil,
        hasExternalPasteTargetOverride: (() -> Bool)? = nil,
        pasteKeyPoster: @escaping () -> Bool = { ClipboardController.postCommandV() }
    ) {
        self.store = store
        self.settingsStore = ClipboardSettingsStore(defaults: defaults)
        let loadedSettings = self.settingsStore.load()
        self.settings = loadedSettings
        self.pasteboard = pasteboard
        self.isAccessibilityTrusted = isAccessibilityTrusted
        self.isSecureInputEnabled = isSecureInputEnabled
        self.hasExternalPasteTargetOverride = hasExternalPasteTargetOverride
        self.pasteKeyPoster = pasteKeyPoster
        self.pasteDelayMilliseconds = max(0, pasteDelayMilliseconds)

        let appProvider = frontmostAppProvider ?? {
            let app = NSWorkspace.shared.frontmostApplication
            return ClipboardFrontmostApp(bundleID: app?.bundleIdentifier, localizedName: app?.localizedName)
        }
        self.monitor = ClipboardMonitor(
            pasteboard: pasteboard,
            store: store,
            pollIntervalMilliseconds: pollIntervalMilliseconds,
            isSecureInputEnabled: isSecureInputEnabled,
            frontmostAppProvider: appProvider
        )

        reloadFromStore()
        bindMonitorCallbacks()
        if loadedSettings.enabled {
            monitor.applySettings(loadedSettings, paused: false)
        }
    }

    // MARK: - Derived State

    var filteredItems: [ClipboardItemSummary] {
        items.filter { item in
            category.matches(item) && item.matchesQuery(query)
        }
    }

    var selectedItem: ClipboardItemSummary? {
        let visible = filteredItems
        if let selectedID, let match = visible.first(where: { $0.id == selectedID }) {
            return match
        }
        return visible.first
    }

    var totalStoredBytes: Int {
        items.reduce(0) { $0 + max(0, $1.byteCount) }
    }

    var accessibilityGranted: Bool {
        isAccessibilityTrusted()
    }

    var isPanelVisible: Bool {
        panelController?.window?.isVisible == true
    }

    // MARK: - Settings & Lifecycle

    func setEnabled(_ enabled: Bool) {
        settings.enabled = enabled
        if enabled {
            settings.hasAcceptedPrivacyNotice = true
            isPaused = false
        }
        errorMessage = nil
        persistAndApplySettings()
        statusMessage = enabled ? "剪贴板加密记录已开启" : "剪贴板记录已关闭（后台不再监听）"
    }

    func setPaused(_ paused: Bool) {
        guard settings.enabled else { return }
        isPaused = paused
        monitor.applySettings(settings, paused: paused)
        statusMessage = paused ? "已暂停记录剪贴板变化" : "已恢复记录剪贴板变化"
    }

    func togglePaused() {
        setPaused(!isPaused)
    }

    func setMaxItems(_ count: Int) {
        settings.maxItems = count
        settings.normalize()
        persistAndApplySettings()
        if let trimmed = try? store.applyLimits(settings.limits) {
            items = trimmed
            reconcileSelection()
        }
    }

    func setMaxTotalMegabytes(_ megabytes: Int) {
        settings.maxTotalBytes = max(16, min(512, megabytes)) * 1024 * 1024
        settings.normalize()
        persistAndApplySettings()
        if let trimmed = try? store.applyLimits(settings.limits) {
            items = trimmed
            reconcileSelection()
        }
    }

    func setClearOnQuit(_ value: Bool) {
        settings.clearOnQuit = value
        persistAndApplySettings()
    }

    func setAutoPaste(_ value: Bool) {
        settings.autoPaste = value
        persistAndApplySettings()
    }

    func addExcludedBundleID(_ rawID: String) {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        settings.excludedBundleIDs.append(trimmed)
        settings.normalize()
        persistAndApplySettings()
    }

    func removeExcludedBundleID(_ id: String) {
        settings.excludedBundleIDs.removeAll { $0.caseInsensitiveCompare(id) == .orderedSame }
        persistAndApplySettings()
    }

    func resetExcludedBundleIDs() {
        settings.excludedBundleIDs = ClipboardSettings.defaultExcludedBundleIDs
        persistAndApplySettings()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func reloadFromStore() {
        do {
            items = try store.loadSummaries()
            errorMessage = nil
        } catch let error as ClipboardError {
            items = []
            errorMessage = error.localizedDescription
        } catch {
            items = []
            errorMessage = error.localizedDescription
        }
        reconcileSelection()
    }

    @discardableResult
    func pollNowForTesting() -> Result<ClipboardItemSummary, ClipboardSkipReason> {
        let result = monitor.pollOnceSync()
        if case .success = result {
            reloadFromStore()
        }
        return result
    }

    func shutdown() {
        monitor.stop()
        hidePanel(restorePreviousApp: false)
        if settings.clearOnQuit {
            try? store.purgeAll()
            items.removeAll()
            selectedID = nil
        }
    }

    // MARK: - Item Operations

    func selectNext() {
        let visible = filteredItems
        guard !visible.isEmpty else { selectedID = nil; return }
        guard let current = selectedID, let idx = visible.firstIndex(where: { $0.id == current }) else {
            selectedID = visible[0].id
            return
        }
        let nextIdx = min(idx + 1, visible.count - 1)
        selectedID = visible[nextIdx].id
    }

    func selectPrevious() {
        let visible = filteredItems
        guard !visible.isEmpty else { selectedID = nil; return }
        guard let current = selectedID, let idx = visible.firstIndex(where: { $0.id == current }) else {
            selectedID = visible[0].id
            return
        }
        let prevIdx = max(idx - 1, 0)
        selectedID = visible[prevIdx].id
    }

    func togglePin(id: UUID) {
        guard let current = items.first(where: { $0.id == id }) else { return }
        do {
            items = try store.setPinned(!current.isPinned, id: id)
            reconcileSelection()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteItem(id: UUID) {
        do {
            items = try store.delete(id: id)
            reconcileSelection()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func clearAllHistory() {
        do {
            try store.purgeAll()
            items.removeAll()
            selectedID = nil
            errorMessage = nil
            statusMessage = "已清空全部本机剪贴板历史与密钥"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadPreviewPayload(for id: UUID) -> ClipboardPayload? {
        try? store.readPayload(id: id, maxSingleItemBytes: settings.maxSingleItemBytes)
    }

    func loadThumbnailImage(for id: UUID) -> NSImage? {
        if let thumbData = store.readThumbnailData(id: id), let image = NSImage(data: thumbData) {
            return image
        }
        if let payload = loadPreviewPayload(for: id), let png = payload.pngData {
            return NSImage(data: png)
        }
        return nil
    }

    @discardableResult
    func activateVisibleIndex(_ zeroBasedIndex: Int, plainTextOnly: Bool = false) -> ClipboardActivateOutcome {
        let visible = filteredItems
        guard visible.indices.contains(zeroBasedIndex) else {
            return .failed("索引超出当前可见列表范围。")
        }
        let target = visible[zeroBasedIndex]
        selectedID = target.id
        return activateItem(id: target.id, plainTextOnly: plainTextOnly)
    }

    @discardableResult
    func activateSelected(plainTextOnly: Bool = false) -> ClipboardActivateOutcome {
        guard let target = selectedItem else {
            return .failed("没有选中的剪贴板记录。")
        }
        return activateItem(id: target.id, plainTextOnly: plainTextOnly)
    }

    @discardableResult
    func activateItem(id: UUID, plainTextOnly: Bool = false) -> ClipboardActivateOutcome {
        errorMessage = nil
        let rawPayload: ClipboardPayload
        do {
            rawPayload = try store.readPayload(id: id, maxSingleItemBytes: settings.maxSingleItemBytes)
        } catch {
            let msg = error.localizedDescription
            errorMessage = msg
            return .failed(msg)
        }

        var effectivePayload = rawPayload
        var partialFileWarning: String?

        if rawPayload.kind == .fileURLs && !plainTextOnly {
            let paths = rawPayload.filePaths ?? []
            var existing: [String] = []
            var missing: [String] = []
            for path in paths {
                if FileManager.default.fileExists(atPath: path) {
                    existing.append(path)
                } else {
                    missing.append(URL(fileURLWithPath: path).lastPathComponent)
                }
            }
            if existing.isEmpty {
                let err = ClipboardError.missingReferencedFiles(missing.isEmpty ? ["未知文件"] : missing)
                let msg = err.localizedDescription
                errorMessage = msg
                return .failed(msg)
            }
            if !missing.isEmpty {
                effectivePayload = .files(existing)
                partialFileWarning = "已写回仍存在的 \(existing.count) 个文件（\(missing.count) 个已移动或删除）"
            }
        } else if rawPayload.kind == .image && plainTextOnly {
            // Image does not carry plain text; fall back to normal image writeback.
            effectivePayload = rawPayload
        }

        guard pasteboard.writePayload(effectivePayload, plainTextOnly: plainTextOnly && rawPayload.kind != .image) else {
            let msg = ClipboardError.pasteboardWriteFailed.localizedDescription
            errorMessage = msg
            return .failed(msg)
        }

        if let promoted = try? store.touch(id: id) {
            items = promoted
            selectedID = id
        }

        let targetApp = previousFrontmostApp
        let hasValidTarget = hasExternalPasteTargetOverride?() ?? (targetApp != nil && targetApp?.isTerminated == false)
        hidePanel(restorePreviousApp: true)

        guard settings.autoPaste else {
            let notice = partialFileWarning ?? (plainTextOnly ? "已作为纯文本写回剪贴板" : "已写回系统剪贴板")
            statusMessage = notice
            return .copiedOnly(notice: notice)
        }

        guard hasValidTarget else {
            let notice = partialFileWarning ?? "已写回系统剪贴板（无外部目标输入窗口，未触发自动粘贴）"
            statusMessage = notice
            return .copiedOnly(notice: notice)
        }

        if isSecureInputEnabled() {
            let notice = "系统处于密码/安全输入状态，已仅写回剪贴板"
            statusMessage = notice
            return .copiedOnly(notice: notice)
        }

        guard isAccessibilityTrusted() else {
            let notice = "已写回剪贴板（授权辅助功能后可自动粘贴）"
            statusMessage = notice
            return .copiedOnly(notice: notice)
        }

        if pasteDelayMilliseconds == 0 {
            let ok = pasteKeyPoster()
            let notice = ok ? "已写回并自动粘贴" : "已写回剪贴板（自动粘贴投递失败）"
            statusMessage = notice
            return ok ? .pastedToFrontApp : .copiedOnly(notice: notice)
        } else {
            let poster = pasteKeyPoster
            let delay = pasteDelayMilliseconds
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
                guard let self else { return }
                if let targetApp, !targetApp.isTerminated {
                    _ = targetApp.activate(options: [])
                }
                // Re-verify SecureInput and Accessibility AFTER the target window regains focus!
                guard !self.isSecureInputEnabled(), self.isAccessibilityTrusted() else {
                    self.statusMessage = "目标处于安全输入或未授权状态，已仅写回剪贴板"
                    return
                }
                let ok = poster()
                self.statusMessage = ok ? "已写回并自动粘贴" : "已写回剪贴板"
            }
            statusMessage = partialFileWarning ?? "已写回并发送自动粘贴"
            return .pastedToFrontApp
        }
    }

    // MARK: - Floating Panel Presentation

    func togglePanel() {
        if isPanelVisible {
            hidePanel(restorePreviousApp: true)
        } else {
            showPanel()
        }
    }

    func showPanel() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousFrontmostApp = front
        } else {
            previousFrontmostApp = nil
        }
        reloadFromStore()
        category = .all
        query = ""
        selectedID = filteredItems.first?.id
        if panelController == nil {
            panelController = ClipboardPanelWindowController(controller: self)
        }
        panelController?.presentCentered()
    }

    func hidePanel(restorePreviousApp: Bool) {
        let target = previousFrontmostApp
        previousFrontmostApp = nil
        panelController?.dismiss()
        if restorePreviousApp, let target, !target.isTerminated {
            _ = target.activate(options: [])
        }
    }

    // MARK: - Private Helpers

    private func bindMonitorCallbacks() {
        monitor.onItemsUpdated = { [weak self] updated in
            guard let self else { return }
            self.items = updated
            self.reconcileSelection()
        }
        monitor.onSkipped = { [weak self] reason in
            if let message = reason.userMessage {
                self?.statusMessage = message
            }
        }
        monitor.onError = { [weak self] error in
            self?.errorMessage = error.localizedDescription
        }
    }

    private func persistAndApplySettings() {
        settingsStore.save(settings)
        monitor.applySettings(settings, paused: isPaused)
    }

    private func reconcileSelection() {
        let visible = filteredItems
        guard !visible.isEmpty else {
            selectedID = nil
            return
        }
        if let current = selectedID, visible.contains(where: { $0.id == current }) {
            return
        }
        selectedID = visible[0].id
    }

    nonisolated private static func postCommandV() -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            return false
        }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
        return true
    }
}
