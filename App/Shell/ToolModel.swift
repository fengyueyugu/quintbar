import AppKit
import ApplicationServices
import Combine
import FinderSync
import Security
import ServiceManagement
import UserNotifications

enum ToolPage: String, CaseIterable, Identifiable {
    case overview, settings, quickTools, windowGather, display, menuBar, gestures, keyboard, shortcuts, finder, selection, screenshots, recording, ocr, fans, power
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "工作台"
        case .settings: "通用设置"
        case .quickTools: "快捷工具"
        case .windowGather: "窗口汇聚"
        case .display: "显示器"
        case .menuBar: MenuBarLabels.feature
        case .keyboard: "键盘管理"
        case .shortcuts: "快捷键查询"
        case .screenshots: "屏幕截图"
        case .recording: "录制视频"
        case .ocr: "屏幕 OCR"
        case .fans: "系统监控"
        case .power: "电源与休眠"
        case .gestures: "触控板手势"
        case .finder: "Finder 扩展"
        case .selection: "屏幕划词"
        }
    }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .settings: "gearshape"
        case .quickTools: "magnifyingglass"
        case .windowGather: "macwindow.on.rectangle"
        case .display: "display"
        case .menuBar: "menubar.rectangle"
        case .keyboard: "keyboard"
        case .shortcuts: "command.square"
        case .screenshots: "camera.viewfinder"
        case .recording: "record.circle"
        case .ocr: "text.viewfinder"
        case .fans: "waveform.path.ecg"
        case .power: "bolt.shield"
        case .gestures: "hand.tap"
        case .finder: "folder"
        case .selection: "text.cursor"
        }
    }
}

struct PermissionProbe {
    var accessibility: () -> Bool = { AXIsProcessTrusted() }
    var screen: () -> Bool = { CGPreflightScreenCaptureAccess() }
    var prompt: () -> Void = {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }
}

struct PermissionStatus {
    let trusted: Bool
    let screenAllowed: Bool
    var accessibility: String { trusted ? "辅助功能可用" : "辅助功能待授权" }
    var capture: String { screenAllowed ? "截图与录屏可用" : "截图与录屏待授权" }
}

enum WorkbenchRoute: Equatable {
    case builtin(ToolPage)
    case plugin(String)
}

@MainActor final class ToolModel: ObservableObject {
    let plugins: PluginLibrary
    private var pluginObservation: AnyCancellable?
    @Published private(set) var route: WorkbenchRoute = .builtin(.overview)
    // Existing menu, hotkey and repair actions always navigate back to a built-in page.
    var page: ToolPage {
        get {
            if case .builtin(let page) = route { return page }
            return .settings
        }
        set { route = .builtin(newValue) }
    }
    var activePlugin: PluginListing? {
        guard case .plugin(let id) = route else { return nil }
        return plugins.enabled.first { $0.id == id }
    }

    func navigate(_ destination: WorkbenchRoute) {
        if case .plugin(let id) = destination {
            guard plugins.enabled.contains(where: { $0.id == id }) else { page = .settings; return }
            highlightedShortcut = nil
        }
        route = destination
    }
    @Published var highlightedShortcut: String?
    @Published var shelfCount = 0
    @Published var actionsKey: ShortcutChord?
    @Published var actionKeyError: String?
    @Published var pointerShakeMenuEnabled: Bool {
        didSet { settings.set(pointerShakeMenuEnabled, forKey: "actions.shakeMenu") }
    }
    private var clearHighlight: Task<Void, Never>?
    private let quickActionKey = CaptureHotKey(purpose: .actions)
    var showActions: (() -> Void)?
    var showQuickTools: (() -> Void)?
    var showFailure: ((String, ToolPage) -> Void)?
    var hasExternalApp: (() -> Bool)?

    static func destination(_ target: ShortcutReviewTarget) -> ToolPage {
        switch target {
        case .gesture: return .gestures
        case .screenshots, .scrollCapture: return .screenshots
        case .recording: return .recording
        case .actions: return .settings
        case .quickTools: return .quickTools
        case .frontApp: return .shortcuts
        case .menuBar: return .menuBar
        case .shelf: return .settings
        case .recognition: return .ocr
        case .repeatArea: return .screenshots
        case .workspace: return .windowGather
        }
    }

    func revealShortcut(_ target: ShortcutReviewTarget) {
        clearHighlight?.cancel()
        highlightedShortcut = target.row
        page = Self.destination(target)
        clearHighlight = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.highlightedShortcut = nil
        }
    }

    func setActionsKey(_ key: ShortcutChord?) {
        if let key {
            if key == screenshots.hotKey {
                actionKeyError = "组合键 \(key.displayName) 已分配给全局截图，请更换其他组合键。"
                return
            }
            if key == screenshots.recordingHotKey {
                actionKeyError = "组合键 \(key.displayName) 已分配给录制视频，请更换其他组合键。"
                return
            }
            if let hit = toolCommandHotKeys.bindings.first(where: { $0.chord == key }) {
                actionKeyError = "组合键 \(key.displayName) 已分配给「\(hit.command.label)」，请更换其他组合键。"
                return
            }
        }
        do {
            try quickActionKey.replace(with: key)
            if let key { settings.set(try JSONEncoder().encode(key), forKey: "actions.shortcut") }
            else { settings.removeObject(forKey: "actions.shortcut") }
            actionsKey = key
            actionKeyError = nil
        } catch { actionKeyError = error.localizedDescription }
    }

    var shortcutsSuspended: Bool { gestureController.testing || ShortcutRecorder.isRecording }

    func dispatch(_ command: QuintBarCommand, source: ToolCommandSource) -> ToolCommandOutcome {
        let result = toolCommandDispatcher.dispatch(command, context: ToolCommandContext(
            source: source, isPreviewMode: gestureController.testing, isRecordingShortcut: ShortcutRecorder.isRecording))
        if case .dispatched = result { return result }
        if !shortcutsSuspended {
            showFailure?(Self.describe(result), Self.destination(.command(command)))
        }
        return result
    }
    @Published var pendingGestureAdoption: GestureAdoptionRequest?
    var showGestureBindings: (() -> Void)?
    var toggleMenuBar: (() -> Void)?
    var previewMenuBar: ((MenuBarDisplay) -> Void)?
    @Published var querySeed: ShortcutChord?
    let keyboard: KeyboardController
    let quickTools = QuickToolsStore()
    let screenshots = ScreenshotTool()
    let menuBarPreferences = MenuBarPreferences()
    let windowGather = WindowGatherController()
    let powerSleep = PowerSleepController()
    lazy var monitorControls = MonitorControls(power: powerSleep, quick: quickTools)
    let displayModes = DisplayModeController()
    let toolCommandDispatcher = ToolCommandDispatcher()
    var shelfItemCountProvider: (() -> Int)?
    @Published var isMigratingConfiguration = false
    var workbenchFocusedProvider: (() -> Bool)?
    lazy var onlineUpdater: OnlineUpdateController = OnlineUpdateController(
        readiness: UpdateReadiness { [weak self] in
            guard let self else { return UpdateActivityState() }
            return UpdateActivityState(
                screenshotBusy: self.screenshots.busy,
                windowGatherBusy: self.windowGather.isBusy,
                windowGatherHasActiveGroups: self.windowGather.assignedAppCount > 0,
                pinnedScreenshotCount: self.screenshots.pinnedCount,
                shelfItemCount: self.shelfItemCountProvider?() ?? 0,
                ocrPreviewOpen: self.screenshots.isOCRPreviewOpen,
                shortRecordingActiveOrReview: self.screenshots.isRecordingOrReviewing,
                finderTransferActive: FinderIntegration.shared.activeID != nil,
                fanAuthorizationActive: FanController.shared.busy || FanController.shared.mayStop,
                powerSessionActive: self.powerSleep.hasActiveSession,
                pluginSessionActive: self.plugins.hasActiveSessionOrPlayback,
                configMigrationActive: self.isMigratingConfiguration,
                workbenchFocused: self.workbenchFocusedProvider?() ?? false
            )
        },
        source: GitHubSourceUpdate.bundled
    )
    lazy var toolCommandHotKeys = ToolCommandHotKeys(
        captureHotKeyProvider: { [weak self] in self?.screenshots.hotKey },
        reservedHotKeysProvider: { [weak self] in
            guard let self else { return [] }
            var list: [(String, ShortcutChord)] = []
            if let rec = self.screenshots.recordingHotKey { list.append(("录制视频", rec)) }
            if let act = self.actionsKey { list.append(("快捷操作", act)) }
            return list
        }
    )
    var onShowFrontAppShortcuts: (() -> Void)?
    var onOpenShelf: (() -> Void)?
    var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1" }

    func query(_ seed: ShortcutChord?) {
        querySeed = seed
        page = .shortcuts
    }
    @Published private(set) var wantsGestures: Bool
    @Published private(set) var wantsSelection: Bool
    @Published private(set) var trusted = false
    @Published private(set) var finderEnabled = false
    @Published private(set) var screenAllowed = false
    @Published private(set) var notificationAuthorized = false
    @Published private(set) var notificationStatusText = "按需申请"
    @Published private(set) var accessPromptIssued = false
    let identity = PermissionIdentity.current()
    private let permissions: PermissionProbe
    private var permissionRefresh: Task<Void, Never>?
    private var signingTrustTask: Task<Void, Never>?
    private var lastSigningTrustCheck: TimeInterval = 0
    private var notificationRefreshTask: Task<Void, Never>?
    var onTrustChange: (() -> Void)?
    var permissionStatus: PermissionStatus { PermissionStatus(trusted: trusted, screenAllowed: screenAllowed) }
    @Published private(set) var gestureDetail = ""
    @Published private(set) var lastGestureAction: String?
    @Published private(set) var lastSelectionResult: String?
    @Published private(set) var loginStatus = SMAppService.Status.notRegistered
    @Published var feedback: String?
    @Published var showingPermissions = false
    @Published var showingPluginManager = false
    @Published var showingVersionHistory = false

    private let gestureController = GestureController()
    private let selectionController = SelectionCopyController()
    func cancelWindowDragSelection() { selectionController.cancelWindowDrag() }
    private let settings = UserDefaults.standard
    private var gesturesRunning = false
    private var selectionRunning = false

    init(permissions: PermissionProbe = .init(), plugins: PluginLibrary? = nil, keyboard: KeyboardController? = nil) {
        self.keyboard = keyboard ?? KeyboardController()
        self.plugins = plugins ?? PluginLibrary()
        self.permissions = permissions
        pointerShakeMenuEnabled = settings.object(forKey: "actions.shakeMenu") as? Bool ?? true
        wantsGestures = QuintBarCapabilities.isGesturesBuilt && settings.bool(forKey: "gestures.enabled")
        wantsSelection = settings.bool(forKey: "selection.enabled")
        selectionController.onOutcome = { [weak self] result in
            if self?.lastSelectionResult != result { self?.lastSelectionResult = result }
        }
        gestureController.onActionOutcome = { [weak self] message in
            self?.lastGestureAction = message
        }
        gestureController.onStatusChange = { [weak self] message in
            self?.gestureDetail = message
        }
        gestureController.onAdopt = { [weak self] request in
            guard let self else { return }
            pendingGestureAdoption = request
            page = .gestures
            showGestureBindings?()
        }
        gestureController.onToolCommand = { [weak self] command, desc in
            guard let self else { return }
            let outcome = self.dispatch(command, source: .gesture)
            self.lastGestureAction = desc + " · " + Self.describe(outcome)
        }
        toolCommandDispatcher.onRecognizeRegion = { [weak self] in
            guard let self else { return .blocked("应用未就绪") }
            guard !self.screenshots.busy else { return .busy("当前正在截屏或取字") }
            guard CGPreflightScreenCaptureAccess() else {
                self.screenshots.captureTextArea()
                return .unauthorized("需要屏幕录制权限")
            }
            self.screenshots.captureTextArea()
            return .dispatched("已发起框选取字")
        }
        toolCommandDispatcher.onRepeatCapture = { [weak self] in
            guard let self else { return .blocked("应用未就绪") }
            guard self.screenshots.lastRegion != nil else { return .blocked("尚无上次截图选区") }
            guard !self.screenshots.busy else { return .busy("当前正在使用截屏工具") }
            guard CGPreflightScreenCaptureAccess() else { return .unauthorized("需要屏幕录制权限") }
            self.screenshots.repeatArea()
            return .dispatched("已发起重复截图")
        }
        toolCommandDispatcher.onRestoreWorkspace = { [weak self] id in
            guard let self else { return .blocked("应用未就绪") }
            guard !self.windowGather.isBusy else { return .busy("窗口调整中，请稍后重试") }
            if self.windowGather.showWorkspacePreview(id: id) {
                return .dispatched("已打开工作区恢复预览")
            }
            return .missingTemplate(id)
        }
        toolCommandDispatcher.onShowFrontAppShortcuts = { [weak self] in
            guard let self, let show = self.onShowFrontAppShortcuts else { return .blocked("速查面板未就绪") }
            guard self.hasExternalApp?() == true else { return .blocked("请先切换到要速查的应用") }
            show()
            return .dispatched("已打开当前应用快捷键速查")
        }
        toolCommandDispatcher.onToggleMenuBar = { [weak self] in
            guard let self, let toggle = self.toggleMenuBar else { return .blocked("菜单栏面板尚未就绪。") }
            guard !self.screenshots.busy else { return .busy("请先完成当前屏幕操作。") }
            toggle()
            return .dispatched("已切换菜单栏面板")
        }
        toolCommandDispatcher.onQuickTool = { [weak self] kind in
            guard let self else { return .blocked("工具尚未就绪") }
            let recording = self.screenshots.shortRecording.state
            if kind == .toggleRecording {
                switch recording {
                case .finalizing: return .busy("正在生成视频，请稍候。")
                case .selecting, .preparing, .recording:
                    self.screenshots.startShortRecording()
                    return .dispatched(recording.actionTitle)
                case .idle, .review: break
                }
            }
            guard !self.screenshots.busy else { return .busy("请先完成当前屏幕操作。") }
            if kind == .captureArea || kind == .scrollCapture || (kind == .toggleRecording && recording == .idle) {
                guard CGPreflightScreenCaptureAccess() else { return .unauthorized("需要屏幕录制权限") }
            }
            switch kind {
            case .captureArea: self.screenshots.captureArea()
            case .scrollCapture: self.screenshots.captureScrollingArea()
            case .toggleRecording: self.screenshots.startShortRecording()
            case .openShelf: self.onOpenShelf?()
            case .quickActions: self.showActions?()
            case .quickTools: self.showQuickTools?()
            default: return .blocked("此操作不受支持。")
            }
            return .dispatched(QuintBarCommand(kind: kind).label)
        }
        windowGather.affectedBindingsForWorkspace = { [weak self] templateID in
            var affected: [String] = []
            for rule in GestureBindingStore.shared.bindings {
                if case .toolCommand(let cmd) = rule.action, cmd.workspaceID == templateID {
                    affected.append("手势：\(rule.trigger.label)（\(rule.scope.label)）")
                }
            }
            if let self {
                for hk in self.toolCommandHotKeys.bindings where hk.command.workspaceID == templateID {
                    affected.append("热键：\(hk.chord.displayName)")
                }
            }
            return affected
        }
        toolCommandHotKeys.onTrigger = { [weak self] command in
            guard let self else { return }
            _ = self.dispatch(command, source: .hotkey)
        }
        screenshots.canUseDirectHotKey = { [weak self] in self?.shortcutsSuspended == false }
        screenshots.externalHotKeyConflict = { [weak self] chord in
            guard let self else { return nil }
            if self.actionsKey == chord { return "快捷操作" }
            if let hit = self.toolCommandHotKeys.bindings.first(where: { $0.chord == chord }) {
                return "「\(hit.command.label)」"
            }
            return nil
        }
        toolCommandHotKeys.loadPersisted()
        quickActionKey.pressed = { [weak self] in
            guard let self, !self.shortcutsSuspended else { return }
            self.showActions?()
        }
        if let data = settings.data(forKey: "actions.shortcut"),
           let key = try? JSONDecoder().decode(ShortcutChord.self, from: data) {
            actionsKey = key
            setActionsKey(key)
        }
        pluginObservation = self.plugins.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        self.plugins.didChange = { [weak self] in
            guard let self else { return }
            if case .plugin = self.route, self.activePlugin == nil { self.page = .settings }
            if let pinned = self.settings.string(forKey: "actions.pinned"), pinned.hasPrefix("plugin."),
               !self.plugins.enabled.contains(where: { "plugin." + $0.id == pinned }) {
                self.settings.removeObject(forKey: "actions.pinned")
            }
        }
    }

    private static func describe(_ outcome: ToolCommandOutcome) -> String {
        switch outcome {
        case .dispatched(let msg): return msg
        case .blocked(let msg): return msg
        case .busy(let msg): return msg
        case .unauthorized(let msg): return msg
        case .missingTemplate: return "工作区模板不存在，请重新绑定"
        }
    }

    func reloadMigratedPreferences() {
        if let shake = settings.object(forKey: "actions.shakeMenu") as? Bool,
           pointerShakeMenuEnabled != shake {
            pointerShakeMenuEnabled = shake
        }
        let nextWantsGestures = QuintBarCapabilities.isGesturesBuilt && settings.bool(forKey: "gestures.enabled")
        if wantsGestures != nextWantsGestures {
            wantsGestures = nextWantsGestures
        }
        GestureBindingStore.shared.reloadFromDefaults()
        screenshots.reloadPreferences()
        windowGather.reloadWorkspaceTemplates()
        refresh()
    }

    func refresh() {
        refreshAccess()
        let screen = permissions.screen()
        screenshots.refreshScreenPermission(allowed: screen)
        if screenAllowed != screen { screenAllowed = screen }
        let finder = QuintBarCapabilities.isFinderBuilt ? FIFinderSyncController.isExtensionEnabled : false
        if finderEnabled != finder { finderEnabled = finder }
        let login = SMAppService.mainApp.status
        if loginStatus != login { loginStatus = login }
        refreshSigningCertificateTrust()
        refreshNotificationStatus()
    }

    func refreshOnActivation() {
        permissionRefresh?.cancel()
        refresh()
        // Settings can activate us just before the new grant becomes visible to the process.
        guard !trusted || !screenAllowed else { return }
        permissionRefresh = Task { [weak self] in
            for delay in [300, 850] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self else { return }
                self.refresh()
                if self.trusted && self.screenAllowed { return }
            }
        }
    }

    func refreshAccess() {
        let access = permissions.accessibility()
        if trusted != access {
            trusted = access
            onTrustChange?()
        }
        keyboard.setTrusted(access)
        if access && accessPromptIssued { accessPromptIssued = false }
        let allowGestures = QuintBarCapabilities.isGesturesBuilt && wantsGestures && access
        if gesturesRunning != allowGestures {
            gesturesRunning = allowGestures
            gestureController.setEnabled(allowGestures)
        }
        let allowSelection = wantsSelection && access
        if selectionRunning != allowSelection {
            selectionRunning = allowSelection
            selectionController.setEnabled(allowSelection)
        }
    }

    func enable(_ tool: ToolPage, _ enabled: Bool) {
        switch tool {
        case .gestures:
            guard QuintBarCapabilities.isGesturesBuilt else {
                feedback = QuintBarCapabilities.disabledReason(for: .gestures)
                return
            }
            wantsGestures = enabled
            settings.set(enabled, forKey: "gestures.enabled")
        case .selection:
            wantsSelection = enabled
            settings.set(enabled, forKey: "selection.enabled")
        default: return
        }
        refresh()
        // Enabling a tool records the user's intent. Only the permission button opens a system request.
    }

    func status(for tool: ToolPage) -> String {
        switch tool {
        case .overview, .settings, .quickTools, .menuBar, .shortcuts, .screenshots, .recording, .ocr, .fans: return ""
        case .keyboard: return keyboard.running ? "运行中" : (keyboard.enabled ? "已暂停" : "已关闭")
        case .display: return displayModes.summaryStatus
        case .power: return powerSleep.summaryStatus
        case .windowGather:
            return windowGather.isActive ? "\(windowGather.groups.count) 个分组 · \(windowGather.assignedAppCount) 个应用" : "桌面分组与平铺"
        case .finder:
            guard QuintBarCapabilities.isFinderBuilt else { return "当前构建未包含" }
            return finderEnabled ? "已启用扩展" : "扩展未启用（右键菜单暂未生效）"
        case .selection:
            return wantsSelection ? (trusted ? "已开启" : "等待授权") : "已关闭"
        case .gestures:
            guard QuintBarCapabilities.isGesturesBuilt else { return "当前构建未包含" }
            guard wantsGestures else { return "已关闭" }
            guard trusted else { return "等待授权" }
            return gestureDetail.isEmpty ? "已开启" : gestureDetail
        }
    }

    func showTest() {
        guard QuintBarCapabilities.isGesturesBuilt else {
            feedback = QuintBarCapabilities.disabledReason(for: .gestures)
            return
        }
        gestureController.showTestWindow()
    }

    func requestAccessibility() {
        refreshAccess()
        guard !trusted else { return }
        // This records UI history only. TCC may be reset without changing false to true.
        accessPromptIssued = true
        permissions.prompt()
        refreshOnActivation()
    }

    @Published var permissionResetMessage: String?

    func resetPermissions() {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else {
            permissionResetMessage = "无法获取应用 Bundle ID，请手动在系统设置中移除旧副本。"
            return
        }
        permissionResetMessage = "正在清除授权记录…"
        Task.detached {
            let services = ["Accessibility", "ScreenCapture"]
            var failed: [String] = []
            for service in services {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                process.arguments = ["reset", service, bundleID]
                do {
                    try process.run()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 {
                        failed.append(service)
                    }
                } catch {
                    failed.append(service)
                }
            }
            let failedServices = failed
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.accessPromptIssued = false
                self.screenshots.resetScreenPermissionPromptState()
                self.refresh()
                if failedServices.isEmpty {
                    self.permissionResetMessage = "已清除旧授权记录，请点击上方「申请」重新授权。"
                } else {
                    self.permissionResetMessage = "部分记录清除失败（\(failedServices.joined(separator: ", "))），请尝试在系统设置中手动移除。"
                }
            }
        }
    }

    @Published var signingCertificateTrusted = true

    /// Returns the bundled signing certificate URL only when it actually signed the running executable.
    /// Ad-hoc or `local-signing.py` builds never prompt the user to trust an unrelated certificate.
    private nonisolated static func activeBundledSigningCertificateURL() -> URL? {
        guard let url = Bundle.main.url(forResource: "QuintBarSigning", withExtension: "cer"),
              let bundledDER = try? Data(contentsOf: url),
              SecCertificateCreateWithData(nil, bundledDER as CFData) != nil else {
            return nil
        }
        var selfCode: SecCode?
        var staticCode: SecStaticCode?
        var signingInfo: CFDictionary?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode,
              SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess,
              let info = signingInfo as? [String: Any],
              let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
              let leaf = certs.first else {
            return nil
        }
        let leafDER = SecCertificateCopyData(leaf) as Data
        return leafDER == bundledDER ? url : nil
    }

    var hasBundledSigningCertificate: Bool {
        Self.activeBundledSigningCertificateURL() != nil
    }

    private nonisolated static func evaluateBundledCertificateTrust(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let cert = SecCertificateCreateWithData(nil, data as CFData) else {
            return true
        }
        let policy = SecPolicyCreateWithProperties(kSecPolicyAppleCodeSigning, nil)
        var trust: SecTrust?
        let status = SecTrustCreateWithCertificates(cert, policy, &trust)
        guard status == errSecSuccess, let trust else { return false }
        var error: CFError?
        return SecTrustEvaluateWithError(trust, &error)
    }

    func refreshSigningCertificateTrust(force: Bool = false) {
        guard let url = Self.activeBundledSigningCertificateURL() else {
            if !signingCertificateTrusted { signingCertificateTrusted = true }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if !force {
            if signingTrustTask != nil { return }
            if lastSigningTrustCheck > 0, now - lastSigningTrustCheck < 15 { return }
        }
        signingTrustTask?.cancel()
        lastSigningTrustCheck = now
        signingTrustTask = Task.detached(priority: .utility) { [url] in
            let isTrusted = Self.evaluateBundledCertificateTrust(url)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.signingTrustTask = nil
                if self.signingCertificateTrusted != isTrusted {
                    self.signingCertificateTrusted = isTrusted
                }
            }
        }
    }

    func trustBundledSigningCertificate() {
        guard let certURL = Self.activeBundledSigningCertificateURL() else {
            permissionResetMessage = "当前构建未使用内置开发者证书，无需导入。"
            return
        }
        permissionResetMessage = "请在系统弹窗中验证密码或触控 ID 以信任代码签名证书…"
        let keychainPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Keychains/login.keychain-db").path
        Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
            process.arguments = [
                "add-trusted-cert", "-d", "-r", "trustRoot",
                "-p", "codeSign", "-k", keychainPath, certURL.path
            ]
            var succeeded = false
            do {
                try process.run()
                process.waitUntilExit()
                succeeded = (process.terminationStatus == 0)
            } catch {
                succeeded = false
            }
            let didSucceed = succeeded
            let isTrustedNow = Self.evaluateBundledCertificateTrust(certURL)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.lastSigningTrustCheck = ProcessInfo.processInfo.systemUptime
                self.signingCertificateTrusted = isTrustedNow
                #if !QUINTBAR_DISABLE_FINDER
                FinderBridge.invalidateCachedPeer()
                #endif
                if didSucceed && isTrustedNow {
                    self.permissionResetMessage = "已按代码签名策略信任开发者证书，后续版本更新将自动保留授权。"
                } else if didSucceed {
                    self.permissionResetMessage = "证书已导入，请重新检查确认信任状态。"
                } else {
                    self.permissionResetMessage = "证书信任已取消或失败，可稍后重试。"
                }
            }
        }
    }

    func refreshNotificationStatus() {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return }
        notificationRefreshTask?.cancel()
        notificationRefreshTask = Task { [weak self] in
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            guard !Task.isCancelled, let self else { return }
            let authorized: Bool
            let label: String
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                authorized = true
                label = "已授权"
            case .denied:
                authorized = false
                label = "已关闭"
            case .notDetermined:
                authorized = false
                label = "按需申请"
            @unknown default:
                authorized = false
                label = "按需申请"
            }
            if self.notificationAuthorized != authorized { self.notificationAuthorized = authorized }
            if self.notificationStatusText != label { self.notificationStatusText = label }
        }
    }

    func requestNotifications() {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return }
        Task { [weak self] in
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            self?.refreshNotificationStatus()
        }
    }

    func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openFinderSettings() {
        guard QuintBarCapabilities.isFinderBuilt else {
            feedback = QuintBarCapabilities.disabledReason(for: .finder)
            return
        }
        FIFinderSyncController.showExtensionManagementInterface()
    }

    @Published var finderActivationMessage: String?

    func enableFinderExtension() {
        guard QuintBarCapabilities.isFinderBuilt else {
            feedback = QuintBarCapabilities.disabledReason(for: .finder)
            return
        }
        finderActivationMessage = "正在启用 Finder 右键扩展…"
        let appexURL = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/QuintBarFinder.appex")
        let fallbackExtID = (Bundle.main.bundleIdentifier ?? "local.quintbar.app") + ".finder"
        let extID = (Bundle(url: appexURL)?.bundleIdentifier).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackExtID
        Task.detached {
            let ignore = Process()
            ignore.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            ignore.arguments = ["-e", "ignore", "-i", extID]
            try? ignore.run()
            ignore.waitUntilExit()
            try? await Task.sleep(for: .milliseconds(200))

            if FileManager.default.fileExists(atPath: appexURL.path) {
                let add = Process()
                add.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
                add.arguments = ["-a", appexURL.path]
                try? add.run()
                add.waitUntilExit()
            }
            let use = Process()
            use.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
            use.arguments = ["-e", "use", "-i", extID]
            var exitOK = false
            do {
                try use.run()
                use.waitUntilExit()
                exitOK = (use.terminationStatus == 0)
            } catch {
                exitOK = false
            }
            try? await Task.sleep(for: .milliseconds(250))
            let ok = exitOK
            await MainActor.run { [weak self] in
                guard let self else { return }
                #if !QUINTBAR_DISABLE_FINDER
                FinderBridge.invalidateCachedPeer()
                #endif
                self.refresh()
                if self.finderEnabled {
                    self.finderActivationMessage = "已启用 Finder 右键扩展，现在可在 Finder 中直接右键使用。"
                } else {
                    self.finderActivationMessage = ok
                        ? "已请求启用扩展，请在弹出的系统扩展设置中确认勾选「QuintBar」。"
                        : "请在系统扩展设置中手动勾选「QuintBar Finder」。"
                    FIFinderSyncController.showExtensionManagementInterface()
                }
            }
        }
    }

    func ensureFinderExtensionSessionIfNeeded() {
        guard QuintBarCapabilities.isFinderBuilt,
              Bundle.main.bundleURL.pathExtension == "app",
              FIFinderSyncController.isExtensionEnabled else { return }
        let appexURL = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/QuintBarFinder.appex")
        guard FileManager.default.fileExists(atPath: appexURL.path) else { return }
        let fallbackExtID = (Bundle.main.bundleIdentifier ?? "local.quintbar.app") + ".finder"
        let extID = (Bundle(url: appexURL)?.bundleIdentifier).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackExtID
        guard NSRunningApplication.runningApplications(withBundleIdentifier: extID).isEmpty else { return }
        Task.detached(priority: .utility) {
            for args in [["-e", "ignore", "-i", extID], ["-a", appexURL.path], ["-e", "use", "-i", extID]] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
                p.arguments = args
                try? p.run()
                p.waitUntilExit()
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
    }

    func changeLogin(_ enable: Bool) {
        do {
            if enable { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
        } catch {
            feedback = "登录项设置失败。\(error.localizedDescription)"
        }
        refresh()
    }

    func stop() {
        quickTools.stop()
        keyboard.stop()
        plugins.stop()
        permissionRefresh?.cancel()
        signingTrustTask?.cancel()
        notificationRefreshTask?.cancel()
        windowGather.stop()
        powerSleep.shutdown()
        screenshots.cancel()
        gestureController.stop()
        selectionController.setEnabled(false)
    }
}
