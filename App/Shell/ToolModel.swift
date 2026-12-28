import AppKit
import ApplicationServices
import Combine
import FinderSync
import ServiceManagement
import UserNotifications

enum ToolPage: String, CaseIterable, Identifiable {
    case overview, settings, quickTools, keyLauncher, clipboard, windowGather, display, menuBar, gestures, keyboard, shortcuts, finder, pdfTools, appUninstaller, selection, screenshots, recording, ocr, imageTranslation, imageTools, fans, power, interconnect
    var id: Self { self }

    var title: String {
        switch self {
        case .overview: "工作台"
        case .settings: "通用设置"
        case .quickTools: "快捷工具"
        case .keyLauncher: "键位直达"
        case .clipboard: "剪贴板历史"
        case .windowGather: "窗口汇聚"
        case .display: "显示器"
        case .menuBar: MenuBarLabels.feature
        case .keyboard: "键盘管理"
        case .shortcuts: "快捷键查询"
        case .screenshots: "屏幕截图"
        case .recording: "录制视频"
        case .ocr: "屏幕 OCR"
        case .imageTranslation: "图片翻译"
        case .imageTools: "图片处理"
        case .fans: "系统监控"
        case .power: "电源与休眠"
        case .interconnect: "设备互联"
        case .gestures: "触控板手势"
        case .finder: "Finder 扩展"
        case .pdfTools: "PDF 处理"
        case .appUninstaller: "应用卸载"
        case .selection: "屏幕划词"
        }
    }

    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .settings: "gearshape"
        case .quickTools: "magnifyingglass"
        case .keyLauncher: "square.grid.3x2"
        case .clipboard: "doc.on.clipboard"
        case .windowGather: "macwindow.on.rectangle"
        case .display: "display.2"
        case .menuBar: "menubar.rectangle"
        case .keyboard: "keyboard"
        case .shortcuts: "command.square"
        case .screenshots: "camera.viewfinder"
        case .recording: "record.circle"
        case .ocr: "text.viewfinder"
        case .imageTranslation: "character.bubble"
        case .imageTools: "photo.on.rectangle.angled"
        case .fans: "waveform.path.ecg"
        case .power: "bolt.shield"
        case .interconnect: "rectangle.connected.to.line.below"
        case .gestures: "hand.tap"
        case .finder: "folder"
        case .pdfTools: "doc.richtext"
        case .appUninstaller: "trash.square"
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
    var showToast: ((String, String) -> Void)?
    var hasExternalApp: (() -> Bool)?

    static func destination(_ target: ShortcutReviewTarget) -> ToolPage {
        switch target {
        case .gesture: return .gestures
        case .screenshots, .scrollCapture: return .screenshots
        case .recording: return .recording
        case .actions: return .settings
        case .quickTools: return .quickTools
        case .keyLauncher: return .keyLauncher
        case .clipboardHistory: return .clipboard
        case .imageTranslation: return .imageTranslation
        case .frontApp: return .shortcuts
        case .menuBar: return .menuBar
        case .shelf: return .settings
        case .recognition: return .ocr
        case .repeatArea: return .screenshots
        case .displayBrightnessUp, .displayBrightnessDown, .toggleNightShift: return .display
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
            if let klHit = keyLauncher.hasDirectConflict(with: key) {
                actionKeyError = "组合键 \(key.displayName) 已分配给\(klHit)，请更换其他组合键。"
                return
            }
        }
        do {
            try quickActionKey.replace(with: key)
            if let key { settings.set(try JSONEncoder().encode(key), forKey: "actions.shortcut") }
            else { settings.removeObject(forKey: "actions.shortcut") }
            actionsKey = key
            actionKeyError = nil
            keyLauncher.refreshConflictChecks()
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
    let keyLauncher = KeyLauncherController(recordingShortcutProvider: { ShortcutRecorder.isRecording })
    let clipboard = ClipboardController()
    let imageTools = ImageToolsController()
    let imageTranslation = ImageTranslationController()
    let pdfTools = PDFToolsController()
    let appUninstaller = AppUninstallerController()
    let screenshots = ScreenshotTool()
    let menuBarPreferences = MenuBarPreferences()
    let windowGather = WindowGatherController()
    let powerSleep = PowerSleepController()
    let crossScreen = CrossScreenLinkController()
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
                imageBatchActive: self.imageTools.isRunningBatch,
                pdfBatchActive: self.pdfTools.isBusy,
                imageTranslationActive: self.imageTranslation.isTranslating || self.imageTranslation.isFloatingPanelVisible,
                appUninstallActive: self.appUninstaller.isUninstalling,
                displayConfirmationPending: self.displayModes.pendingConfirmation != nil,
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
            for item in self.keyLauncher.activeDirectChordsForInspection() {
                list.append(("键位直达（\(item.keyLegend) → \(item.targetTitle)）", item.chord))
            }
            return list
        }
    )
    private var hotKeyConflictObservation: AnyCancellable?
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
    @Published private(set) var finderToolbarPinned = false
    @Published private(set) var hasDuplicateInstance = false
    private static let finderToolbarRegisteredKey = "finder.toolbarItemRegistered.v1"
    @Published private(set) var screenAllowed = false
    @Published private(set) var notificationAuthorized = false
    @Published private(set) var notificationStatusText = "按需申请"
    @Published private(set) var accessPromptIssued = false
    let identity = PermissionIdentity.current()
    private let permissions: PermissionProbe
    private var permissionRefresh: Task<Void, Never>?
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
    var isGestureTestVisible: Bool { gestureController.isTestWindowVisible }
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
        gestureController.onLocalTrackpadReadyChange = { [weak self] ready in
            self?.crossScreen.updateHostTrackpadAvailable(ready)
        }
        gestureController.onControlledDemandChange = { [weak self] wantsActions, wantsPreview, extraMask in
            self?.crossScreen.updateControlledGestureDemand(
                wantsGestures: wantsActions, previewActive: wantsPreview, extraMask: extraMask)
        }
        gestureController.shouldRouteToRemotePeer = { [weak self] localPreviewFocused in
            self?.crossScreen.shouldRouteGestureToControlledPeer(hostLocalPreviewFocused: localPreviewFocused) == true
        }
        gestureController.onRelayFrameToPeer = { [weak self] device, kind, duration, progress, interval, points in
            self?.crossScreen.sendRelayedGestureFrame(CrossScreenGestureFrame(
                device: device, kind: kind, duration: duration, progress: progress, interval: interval, points: points))
        }
        crossScreen.onPeerGestureDemandChanged = { [weak self] demand in
            guard let self else { return }
            self.gestureController.setRemotePeerDemand(
                wantsActions: demand?.wantsGestures == true,
                wantsPreview: demand?.previewActive == true,
                extraMask: demand?.extraMask ?? 0
            )
        }
        crossScreen.onHostTrackpadAvailabilityChanged = { [weak self] available in
            self?.gestureController.setRemoteTrackpadAvailable(available)
        }
        crossScreen.onRelayedGestureFrame = { [weak self] frame in
            self?.gestureController.receiveRelayedFrame(
                device: frame.device, kind: frame.kind, duration: frame.duration,
                progress: frame.progress, interval: frame.interval, points: frame.points)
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
            if kind == .captureArea || kind == .scrollCapture || kind == .translateImage || (kind == .toggleRecording && recording == .idle) {
                guard CGPreflightScreenCaptureAccess() else { return .unauthorized("需要屏幕录制权限") }
            }
            switch kind {
            case .captureArea: self.screenshots.captureArea()
            case .scrollCapture: self.screenshots.captureScrollingArea()
            case .toggleRecording: self.screenshots.startShortRecording()
            case .openShelf: self.onOpenShelf?()
            case .quickActions: self.showActions?()
            case .quickTools: self.showQuickTools?()
            case .keyLauncher: self.keyLauncher.togglePanel()
            case .clipboardHistory: self.clipboard.togglePanel()
            case .translateImage:
                self.screenshots.captureAreaForImageTranslation { [weak self] cgImage in
                    self?.imageTranslation.translateCGImage(cgImage, title: "屏幕框选图片", presentFloatingPanel: true)
                }
            case .displayBrightnessUp:
                if let msg = self.displayModes.stepBrightnessOnMouseDisplay(by: 0.0625) {
                    self.showToast?(msg, "sun.max.fill")
                }
            case .displayBrightnessDown:
                if let msg = self.displayModes.stepBrightnessOnMouseDisplay(by: -0.0625) {
                    self.showToast?(msg, "sun.min.fill")
                }
            case .toggleNightShift:
                let on = self.displayModes.toggleNightShift()
                self.showToast?(on ? "已开启夜晚护眼" : "已关闭夜晚护眼", on ? "moon.stars.fill" : "moon")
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
            if let klHit = self.keyLauncher.hasDirectConflict(with: chord) {
                return klHit
            }
            return nil
        }
        screenshots.suggestFreeHotKey = { [weak self] excluding in
            guard let self else { return nil }
            let candidates: [ShortcutChord] = [
                ShortcutChord(keyCode: 0, modifiers: [.control, .shift, .command]),   // ^⇧⌘A
                ShortcutChord(keyCode: 0, modifiers: [.option, .shift, .command]),    // ⌥⇧⌘A
                ShortcutChord(keyCode: 0, modifiers: [.control, .option, .command]),  // ^⌥⌘A
                ShortcutChord(keyCode: 1, modifiers: [.control, .option, .command]),  // ^⌥⌘S
                ShortcutChord(keyCode: 1, modifiers: [.control, .shift, .command]),   // ^⇧⌘S
                ShortcutChord(keyCode: 1, modifiers: [.option, .shift, .command]),    // ⌥⇧⌘S
                ShortcutChord(keyCode: 21, modifiers: [.control, .shift, .command]),  // ^⇧⌘4
                ShortcutChord(keyCode: 21, modifiers: [.option, .shift, .command])    // ⌥⇧⌘4
            ]
            return candidates.first { candidate in
                candidate != excluding &&
                candidate != self.screenshots.recordingHotKey &&
                self.screenshots.externalHotKeyConflict?(candidate) == nil &&
                CarbonSlot.inspect(candidate) == .available
            }
        }
        keyLauncher.reservedHotKeysProvider = { [weak self] in
            guard let self else { return [] }
            var list: [(String, ShortcutChord)] = []
            if let cap = self.screenshots.hotKey { list.append(("全局截图", cap)) }
            if let rec = self.screenshots.recordingHotKey { list.append(("录制视频", rec)) }
            if let act = self.actionsKey { list.append(("快捷操作", act)) }
            for item in self.toolCommandHotKeys.bindings {
                list.append(("「\(item.command.label)」", item.chord))
            }
            return list
        }
        keyLauncher.onOpenWorkbenchSettings = { [weak self] in
            guard let self else { return }
            self.page = .keyLauncher
            self.showGestureBindings?()
        }
        keyLauncher.onTriggerBuiltinAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .captureArea: _ = self.dispatch(.captureArea, source: .menu)
            case .scrollCapture: _ = self.dispatch(.scrollCapture, source: .menu)
            case .recognizeText: _ = self.dispatch(.recognizeRegion, source: .menu)
            case .translateArea: _ = self.dispatch(.translateImage, source: .menu)
            case .openImageTranslation:
                self.page = .imageTranslation
                self.showGestureBindings?()
            case .clipboardHistory: _ = self.dispatch(.clipboardHistory, source: .menu)
            case .openShelf: _ = self.dispatch(.openShelf, source: .menu)
            case .quickTools: _ = self.dispatch(.quickTools, source: .menu)
            case .openPDFTools:
                self.page = .pdfTools
                self.showGestureBindings?()
            case .openImageTools:
                self.page = .imageTools
                self.showGestureBindings?()
            case .openAppUninstaller:
                self.page = .appUninstaller
                self.showGestureBindings?()
            case .openDisplayAssistant:
                self.page = .display
                self.showGestureBindings?()
            case .brightnessUp: _ = self.dispatch(.displayBrightnessUp, source: .menu)
            case .brightnessDown: _ = self.dispatch(.displayBrightnessDown, source: .menu)
            case .toggleNightShift: _ = self.dispatch(.toggleNightShift, source: .menu)
            }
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
        keyLauncher.start()
        hotKeyConflictObservation = Publishers.Merge3(
            toolCommandHotKeys.$bindings.dropFirst().map { _ in () },
            screenshots.$hotKey.dropFirst().map { _ in () },
            screenshots.$recordingHotKey.dropFirst().map { _ in () }
        ).sink { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.keyLauncher.refreshConflictChecks()
            }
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
        keyLauncher.reloadFromDefaults()
        refresh()
    }

    func refresh() {
        refreshAccess()
        let screen = permissions.screen()
        screenshots.refreshScreenPermission(allowed: screen)
        if screenAllowed != screen { screenAllowed = screen }
        let finder = QuintBarCapabilities.isFinderBuilt ? FIFinderSyncController.isExtensionEnabled : false
        if finderEnabled != finder { finderEnabled = finder }
        let toolbarPinned: Bool
        #if !QUINTBAR_DISABLE_FINDER
        toolbarPinned = finder ? FinderDisplaySettings.isToolbarItemPresent(extensionID: resolvedFinderExtensionID()) : false
        #else
        toolbarPinned = false
        #endif
        if finderToolbarPinned != toolbarPinned { finderToolbarPinned = toolbarPinned }
        let duplicate = Bundle.main.bundleIdentifier.map {
            NSRunningApplication.runningApplications(withBundleIdentifier: $0).count > 1
        } ?? false
        if hasDuplicateInstance != duplicate { hasDuplicateInstance = duplicate }
        let login = SMAppService.mainApp.status
        if loginStatus != login { loginStatus = login }
        refreshNotificationStatus()
    }

    func refreshOnActivation() {
        permissionRefresh?.cancel()
        refresh()
        crossScreen.refreshStatus()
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
        case .keyLauncher:
            let count = keyLauncher.configuration.bindings.count
            if count == 0 { return "物理键帽一键启动" }
            return keyLauncher.configuration.directTriggerEnabled
                ? "已绑 \(count) 键 · \(keyLauncher.configuration.directModifier.symbolPrefix) 直达"
                : "已绑定 \(count) 个键位"
        case .imageTranslation:
            return imageTranslation.isTranslating ? "正在识别翻译…" : "多语种原位译文覆盖"
        case .imageTools:
            return imageTools.items.isEmpty ? "离线压缩与格式转换" : "队列 \(imageTools.items.count) 张图片"
        case .pdfTools:
            return pdfTools.items.isEmpty ? "分级压缩与拆分合并" : "队列 \(pdfTools.items.count) 份 PDF"
        case .appUninstaller:
            return appUninstaller.apps.isEmpty ? "扫描体积与安全卸载" : "已发现 \(appUninstaller.apps.count) 款应用"
        case .clipboard:
            if !clipboard.settings.enabled { return "已关闭" }
            if clipboard.isPaused { return "已暂停" }
            return "\(clipboard.items.count) 条加密记录"
        case .interconnect:
            let snapshot = crossScreen.snapshot
            if !snapshot.enabled { return "已关闭" }
            if snapshot.paused { return "已断开接力" }
            return snapshot.phase.text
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
        showTest(on: nil)
    }

    func showTest(on screen: NSScreen?) {
        guard QuintBarCapabilities.isGesturesBuilt else {
            feedback = QuintBarCapabilities.disabledReason(for: .gestures)
            return
        }
        gestureController.showTestWindow(on: screen)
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
            let failedServices = services.filter { !Self.runTCCReset(service: $0, bundleID: bundleID) }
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

    nonisolated private static func runTCCReset(service: String, bundleID: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", service, bundleID]
        do {
            try process.run()
        } catch {
            return false
        }
        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        if !process.isRunning { done.signal() }
        if done.wait(timeout: .now() + 5.0) == .timedOut {
            process.terminate()
            _ = done.wait(timeout: .now() + 0.5)
            return false
        }
        return process.terminationStatus == 0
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
            let ok = exitOK
            for attempt in 0..<4 {
                if attempt > 0 { try? await Task.sleep(for: .milliseconds(250)) }
                let ready = await MainActor.run { [weak self] () -> Bool in
                    guard let self else { return true }
                    #if !QUINTBAR_DISABLE_FINDER
                    FinderBridge.invalidateCachedPeer()
                    #endif
                    self.refresh()
                    return self.finderEnabled
                }
                if ready { break }
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                if self.finderEnabled {
                    self.addFinderToolbarButton(force: false)
                    self.finderActivationMessage = self.finderToolbarPinned
                        ? "已启用 Finder 扩展，并已将「QuintBar」按钮加入 Finder 工具栏。"
                        : "已启用 Finder 右键扩展，现在可在 Finder 中直接右键使用。"
                } else {
                    self.finderActivationMessage = ok
                        ? "已请求启用扩展，请在弹出的系统扩展设置中确认勾选「QuintBar」。"
                        : "请在系统扩展设置中手动勾选「QuintBar Finder」。"
                    FIFinderSyncController.showExtensionManagementInterface()
                }
            }
        }
    }

    private func resolvedFinderExtensionID() -> String {
        let appexURL = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/QuintBarFinder.appex")
        let fallbackExtID = (Bundle.main.bundleIdentifier ?? "local.quintbar.app") + ".finder"
        return (Bundle(url: appexURL)?.bundleIdentifier).flatMap { $0.isEmpty ? nil : $0 } ?? fallbackExtID
    }

    func addFinderToolbarButton(force: Bool = true) {
        #if !QUINTBAR_DISABLE_FINDER
        guard QuintBarCapabilities.isFinderBuilt else { return }
        guard force || Bundle.main.bundleURL.pathExtension == "app" else { return }
        guard force || !settings.bool(forKey: Self.finderToolbarRegisteredKey) else { return }
        let extID = resolvedFinderExtensionID()
        do {
            let inserted = try FinderDisplaySettings.ensureToolbarItem(extensionID: extID)
            let present = inserted || FinderDisplaySettings.isToolbarItemPresent(extensionID: extID)
            if present {
                settings.set(true, forKey: Self.finderToolbarRegisteredKey)
            }
            NSLog("QuintBar Finder toolbar registration: extID=%@ force=%d inserted=%d present=%d", extID, force ? 1 : 0, inserted ? 1 : 0, present ? 1 : 0)
            if finderToolbarPinned != present { finderToolbarPinned = present }
            if force {
                if inserted {
                    finderActivationMessage = "已将「QuintBar」自动添加到 Finder 工具栏，Finder 正在刷新。"
                } else if present {
                    finderActivationMessage = "「QuintBar」已在 Finder 工具栏中。"
                } else {
                    finderActivationMessage = "暂未读取到 Finder 工具栏配置，请在 Finder 中先打开任意窗口后再试。"
                }
            }
        } catch {
            NSLog("QuintBar Finder toolbar registration failed: %@", error.localizedDescription)
            if force {
                finderActivationMessage = error.localizedDescription
            }
        }
        #endif
    }

    func ensureFinderExtensionSessionIfNeeded() {
        guard QuintBarCapabilities.isFinderBuilt,
              Bundle.main.bundleURL.pathExtension == "app" else { return }
        guard FIFinderSyncController.isExtensionEnabled else {
            NSLog("QuintBar Finder extension reported disabled at launch; skipping toolbar auto-pin.")
            return
        }
        let appexURL = Bundle.main.bundleURL.appendingPathComponent("Contents/PlugIns/QuintBarFinder.appex")
        guard FileManager.default.fileExists(atPath: appexURL.path) else { return }
        let extID = resolvedFinderExtensionID()
        guard NSRunningApplication.runningApplications(withBundleIdentifier: extID).isEmpty else {
            addFinderToolbarButton(force: false)
            return
        }
        // Re-enabling after `ignore` strips the toolbar item unless we clear the
        // one-shot registration flag first (matches Scripts/install.sh).
        settings.removeObject(forKey: Self.finderToolbarRegisteredKey)
        Task.detached(priority: .utility) {
            for args in [["-e", "ignore", "-i", extID], ["-a", appexURL.path], ["-e", "use", "-i", extID]] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
                p.arguments = args
                try? p.run()
                p.waitUntilExit()
                try? await Task.sleep(for: .milliseconds(200))
            }
            await MainActor.run { [weak self] in
                self?.addFinderToolbarButton(force: false)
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
        hotKeyConflictObservation = nil
        keyLauncher.stop()
        if displayModes.pendingConfirmation != nil {
            displayModes.revertDisplayModeChange()
        }
        displayModes.restoreAllSoftwareGamma()
        quickTools.stop()
        keyboard.stop()
        plugins.stop()
        permissionRefresh?.cancel()
        notificationRefreshTask?.cancel()
        windowGather.stop()
        powerSleep.shutdown()
        crossScreen.shutdown()
        clipboard.shutdown()
        imageTools.cancelBatch()
        pdfTools.cancelActiveTask()
        imageTranslation.cancelTranslation()
        appUninstaller.cancelScan()
        screenshots.cancel()
        gestureController.stop()
        selectionController.setEnabled(false)
    }
}
