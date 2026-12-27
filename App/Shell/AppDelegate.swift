import AppKit
import SwiftUI
import Combine

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    let model = ToolModel()
    let menuInspector = MonitorInspector()
    lazy var menuBarExpansion = MenuBarExpansion(preferences: model.menuBarPreferences)
    lazy var statusItem = QuintBarStatusItem(model.menuBarPreferences)
    lazy var shakeMonitor = WindowShakeMonitor(controller: model.windowGather)
    let pointerShakeMenu = PointerShakeMenu()
    private var pointerShakeObservation: AnyCancellable?
    private var monitorRouteObservation: AnyCancellable?
    var statusMenu: NSMenu?
    var window: NSWindow?
    private var launched = false
    private var activationObserver: NSObjectProtocol?
    private var menuIconObserver: NSObjectProtocol?
    var activeStatusMenuScreen: NSScreen?
    var lastExternalApp: (running: ShortcutRunningApp, nsApp: NSRunningApplication)?
    lazy var shelfPanel = ShelfPanel(store: ShelfStore(
        persistentDirectory: URL.applicationSupportDirectory.appending(path: "QuintBar/Shelf", directoryHint: .isDirectory)
    ))
    let actions = QuickActionPanel()
    let quickToolsPanel = QuickToolsPanel()
    let notices = ActionFeedback()
    private var shelfObservation: AnyCancellable?
    private var captureObservation: AnyCancellable?
    private var workbenchDismissedForCapture = false
    lazy var frontAppShortcutPanel = FrontAppShortcutPanel { [weak self] chord in
        guard let self else { return }
        self.model.query(chord)
        self.showPanel()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppearanceMode.stored.apply()
        model.plugins.start()
        model.ensureFinderExtensionSessionIfNeeded()
        DispatchQueue.global(qos: .background).async { TemporaryMedia.afterLaunch() }
        installApplicationMenu()
        menuIconObserver = NotificationCenter.default.addObserver(
            forName: QuintBarMenuIcons.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.installApplicationMenu()
                self.updateRecordingIndicator(self.model.screenshots.shortRecording.state)
            }
        }
        statusItem.clicked = { [weak self] in self?.statusItemClicked($0) }
        statusItem.overflowClicked = { [weak self] window, showMenu in
            guard let self else { return }
            if showMenu {
                self.popUpToolMenu(on: window.screen)
            } else {
                self.activeStatusMenuScreen = nil
                self.menuBarExpansion.toggle(on: window.screen, anchor: window.frame)
            }
        }
        captureObservation = model.screenshots.$busy.removeDuplicates().sink { [weak self] busy in
            guard let self else { return }
            if busy { self.pointerShakeMenu.cancel() }
            self.statusItem.setCapturing(busy)
            self.shelfPanel.setCaptureHidden(busy || self.model.screenshots.shortRecording.state == .recording)
        }
        model.screenshots.onBeginScreenOperation = { [weak self] keepWorkbench in
            guard let self else { return nil }
            self.workbenchDismissedForCapture = !keepWorkbench || self.window?.isVisible != true
            self.actions.close()
            self.quickToolsPanel.close()
            self.model.keyLauncher.hidePanel(restorePreviousApp: false)
            self.frontAppShortcutPanel.close(restoreFocus: false)
            self.shakeMonitor.cancel()
            self.notices.close()
            if keepWorkbench { return self.window }
            self.window?.orderOut(nil)
            return nil
        }
        model.screenshots.onDismissCaptureMenus = { [weak self] in
            self?.menuBarExpansion.close()
            self?.statusMenu?.cancelTracking()
            NSApp.mainMenu?.cancelTracking()
        }
        let menu = NSMenu(title: "QuintBar")
        menu.delegate = self
        statusMenu = menu
        statusItem.start()
        SystemMonitor.shared.updateIcon = { [weak self] image, enabled in
            self?.statusItem.setMonitor(image, enabled: enabled)
        }
        let controls = model.monitorControls
        controls.dismiss = { [weak self] in self?.menuBarExpansion.close() }
        controls.settings = { [weak self] in
            self?.menuBarExpansion.close()
            self?.showFans()
        }
        controls.feedback = { [weak self] text in
            self?.notices.show(text, on: self?.currentInteractionScreen())
        }
        menuBarExpansion.monitorSection = { [weak self] in
            let monitor = SystemMonitor.shared
            guard let self, monitor.enabled else { return nil }
            let quickDisplayStrip = DisplayMenuBarQuickStrip(
                controller: self.model.displayModes,
                onOpenDisplaySettings: { [weak self] in
                    self?.menuBarExpansion.close()
                    self?.showDisplay()
                }
            )
            return MenuBarMonitorSection(
                first: monitor.first,
                collapsed: monitor.collapsed,
                header: AnyView(MonitorSectionHeader(collapsed: monitor.collapsed, inspector: self.menuInspector)),
                content: AnyView(MonitorSectionView(
                    controls: controls,
                    inspector: self.menuInspector,
                    extraFooter: AnyView(quickDisplayStrip)
                )),
                closeDetail: { [weak self] in self?.menuInspector.close() ?? false },
                expandedHeight: 564
            )
        }
        SystemMonitor.shared.layoutChanged = { [weak self] in
            self?.menuBarExpansion.refreshMonitor()
        }
        menuBarExpansion.monitorVisibilityChanged = { SystemMonitor.shared.setVisible(.menu, $0) }
        monitorRouteObservation = model.$route.map { $0 == .builtin(.fans) }
            .removeDuplicates().sink { [weak self] selected in
                self?.updateMonitorVisibility(selected: selected)
            }
        SystemMonitor.shared.restart()

        model.toggleMenuBar = { [weak self] in self?.toggleMenuBar() }
        model.previewMenuBar = { [weak self] in self?.menuBarExpansion.preview($0) }
        model.menuBarPreferences.onChange = { [weak self] in self?.menuBarExpansion.preferencesChanged() }
        menuBarExpansion.openWorkbench = { [weak self] display in
            self?.presentPanel(on: self?.screen(for: display))
        }
        model.onTrustChange = { [weak self] in
            self?.menuBarExpansion.preferencesChanged()
            self?.statusItem.refresh()
            self?.model.windowGather.scheduleProfileSwitch()
        }
        menuBarExpansion.requestAccessibility = { [weak self] in self?.model.requestAccessibility() }
        model.windowGather.onOpenWorkbench = { [weak self] display in
            guard let self else { return }
            self.model.page = .windowGather
            self.presentPanel(on: self.screen(for: display))
        }
        model.windowGather.onGatheringCompleted = { [weak self] in
            guard let self, self.model.page == .windowGather else { return }
            self.window?.close()
        }
        model.showGestureBindings = { [weak self] in self?.showPanel() }
        model.onShowFrontAppShortcuts = { [weak self] in self?.showFrontAppShortcuts() }
        model.onOpenShelf = { [weak self] in self?.showShelf() }
        model.showActions = { [weak self] in self?.quickActions() }
        model.showQuickTools = { [weak self] in self?.toggleQuickTools() }
        model.hasExternalApp = { [weak self] in self?.externalApp != nil }
        model.showFailure = { [weak self] text, page in
            self?.notices.show(text, on: self?.currentInteractionScreen()) { [weak self] in
                self?.model.page = page
                self?.showPanel()
            }
        }
        model.showToast = { [weak self] text, symbol in
            self?.notices.show(text, on: self?.currentInteractionScreen(), symbol: symbol, tint: .accentColor)
        }
        shelfObservation = shelfPanel.store.$items.map(\.count).removeDuplicates().sink { [weak self] in
            self?.model.shelfCount = $0
        }
        model.shelfItemCountProvider = { [weak self] in self?.shelfPanel.store.updateBlockingCount ?? 0 }
        model.workbenchFocusedProvider = { [weak self] in
            self?.window?.isKeyWindow == true || self?.quickToolsPanel.visible == true || self?.model.keyLauncher.isPanelVisible == true
        }
        model.screenshots.onRecordingState = { [weak self] state in
            self?.updateRecordingIndicator(state)
        }
        model.onlineUpdater.start()
        model.screenshots.onNeedsAttention = { [weak self] target in
            guard let self else { return }
            let page: ToolPage = switch target {
            case .capture: .screenshots
            case .recording: .recording
            case .recognition: .ocr
            }
            if self.model.page == page && self.window?.isKeyWindow == true { return }
            self.model.page = page
            self.showPanel()
        }
        model.screenshots.onRevision = { [weak self] in self?.shelfPanel.store.invalidateEarlierVersions(of: $0) }
        model.screenshots.isOnShelf = { [weak self] in self?.shelfPanel.store.containsImage($0) == true }
        shelfPanel.onPin = { [weak self] itemID in
            guard let self else { throw CancellationError() }
            let image = try await self.shelfPanel.store.imageForPin(id: itemID)
            try await self.model.screenshots.pinImage(image) {
                guard let item = self.shelfPanel.store.validatedItems(ids: [itemID]).first else { return false }
                return item.revision == image.revision && self.shelfPanel.isOpen
            }
        }
        shelfPanel.onTranslateImage = { [weak self] url in
            self?.model.imageTranslation.translateFile(url: url, presentFloatingPanel: true)
        }
        shelfPanel.onOpenImageTools = { [weak self] url in
            guard let self else { return }
            _ = self.model.imageTools.enqueue(urls: [url])
            self.model.page = .imageTools
            self.showPanel()
        }
        shelfPanel.onOpenPDFTools = { [weak self] url in
            guard let self else { return }
            _ = self.model.pdfTools.enqueue(urls: [url])
            self.model.page = .pdfTools
            self.showPanel()
        }
        model.screenshots.onStageCaptureToShelf = { [weak self] result, text in
            guard let self else { throw CancellationError() }
            try await self.shelfPanel.store.stage(result, text: text)
            self.shelfPanel.show(on: self.currentInteractionScreen())
        }
        model.screenshots.onTranslateImage = { [weak self] cgImage, title in
            self?.model.imageTranslation.translateCGImage(cgImage, title: title, presentFloatingPanel: true)
        }
        model.imageTools.onTranslateImage = { [weak self] url in
            self?.model.imageTranslation.translateFile(url: url, presentFloatingPanel: true)
        }
        QuickExecutor.onBuiltinTool = { [weak self] tool, urls in
            guard let self else { return }
            switch tool {
            case .clipboardHistory:
                self.model.clipboard.showPanel()
            case .keyLauncher:
                self.model.keyLauncher.showPanel()
            case .displayAssistant:
                self.model.page = .display
                self.showPanel()
            case .imageTranslation:
                let targetImage = urls.first(where: { ImageTranslationController.isSupportedImageExtension($0.pathExtension) }) ?? urls.first
                if let targetImage {
                    self.model.imageTranslation.translateFile(url: targetImage, presentFloatingPanel: true)
                } else {
                    self.model.page = .imageTranslation
                    self.showPanel()
                }
            case .imageTools:
                if !urls.isEmpty {
                    _ = self.model.imageTools.enqueue(urls: urls)
                }
                self.model.page = .imageTools
                self.showPanel()
            case .pdfTools:
                if !urls.isEmpty {
                    _ = self.model.pdfTools.enqueue(urls: urls)
                }
                self.model.page = .pdfTools
                self.showPanel()
            case .appUninstaller:
                self.model.page = .appUninstaller
                self.showPanel()
            }
        }
        model.imageTranslation.onRequestScreenAreaCapture = { [weak self] in
            guard let self else { return }
            self.model.screenshots.captureAreaForImageTranslation { [weak self] cgImage in
                self?.model.imageTranslation.translateCGImage(cgImage, title: "屏幕框选图片", presentFloatingPanel: true)
            }
        }
        model.clipboard.onTranslateImageData = { [weak self] data, title in
            guard let self, let nsImg = NSImage(data: data),
                  let cg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
            self.model.imageTranslation.translateCGImage(cg, title: title, presentFloatingPanel: true)
        }
        model.clipboard.onTranslateImageFileURL = { [weak self] url in
            self?.model.imageTranslation.translateFile(url: url, presentFloatingPanel: true)
        }
        model.clipboard.onOpenPDFFileURLs = { [weak self] urls in
            guard let self else { return }
            _ = self.model.pdfTools.enqueue(urls: urls)
            self.model.page = .pdfTools
            self.showPanel()
        }
        if QuintBarCapabilities.isFinderBuilt {
            FinderIntegration.shared.onStageFiles = { [weak self] urls in
                guard let self else { return }
                do {
                    _ = try self.shelfPanel.store.addFinderFiles(urls)
                    self.shelfPanel.show(on: self.currentInteractionScreen())
                } catch {
                    self.model.feedback = error.localizedDescription
                }
            }
            FinderIntegration.shared.onOpenImageTranslation = { [weak self] urls in
                guard let self else { return }
                let targetImage = urls.first(where: { ImageTranslationController.isSupportedImageExtension($0.pathExtension) }) ?? urls.first
                guard let targetImage else { return }
                self.model.imageTranslation.translateFile(url: targetImage, presentFloatingPanel: true)
            }
            FinderIntegration.shared.onOpenImageTools = { [weak self] urls in
                guard let self else { return }
                _ = self.model.imageTools.enqueue(urls: urls)
                self.model.page = .imageTools
                self.showPanel()
            }
            FinderIntegration.shared.onOpenPDFTools = { [weak self] urls in
                guard let self else { return }
                _ = self.model.pdfTools.enqueue(urls: urls)
                self.model.page = .pdfTools
                self.showPanel()
            }
            FinderIntegration.shared.onOpenSettings = { [weak self] in
                guard let self else { return }
                self.model.page = .finder
                self.showPanel()
            }
            FinderIntegration.shared.start()
        }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let activated = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            Task { @MainActor in
                guard let self else { return }
                if let app = activated,
                   app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
                   let bundleID = app.bundleIdentifier,
                   let url = app.bundleURL {
                    let item = ShortcutRunningApp(
                        id: bundleID,
                        pid: app.processIdentifier,
                        url: url,
                        name: app.localizedName ?? bundleID,
                        policy: app.activationPolicy
                    )
                    self.lastExternalApp = (item, app)
                }
                guard !self.model.trusted || self.model.wantsGestures || self.model.wantsSelection || self.model.keyboard.enabled ||
                        self.model.windowGather.isActive || self.model.menuBarPreferences.wantsSystemOverflowTakeover else { return }
                self.model.refreshAccess()
            }
        }
        model.refresh()
        model.crossScreen.startIfEnabledAtLaunch()
        model.keyboard.onPlaybackIssue = { [weak self] message in
            guard let self, !self.model.screenshots.busy else { return }
            self.notices.show(message, on: self.currentInteractionScreen()) { [weak self] in self?.showKeyboard() }
        }
        model.keyboard.start(trusted: model.trusted)
        model.windowGather.startGroupProfiles()
        model.windowGather.onShakenWindowFeedback = { [weak self] message in
            self?.notices.show(message, on: self?.currentInteractionScreen())
        }
        shakeMonitor.canPresent = { [weak self] in
            guard let self else { return false }
            return !self.model.screenshots.busy && !self.model.isMigratingConfiguration &&
                self.model.screenshots.shortRecording.state != .recording
        }
        shakeMonitor.didMove = { [weak self] in self?.model.cancelWindowDragSelection() }
        shakeMonitor.start()
        pointerShakeMenu.canPresent = { [weak self] in
            guard let self else { return false }
            let recording = self.model.screenshots.shortRecording.state
            return !self.model.screenshots.busy && (recording == .idle || recording.isReviewing) &&
                !self.model.isMigratingConfiguration && !self.model.shortcutsSuspended &&
                !self.actions.visible && !self.quickToolsPanel.visible && !self.model.keyLauncher.isPanelVisible &&
                !self.model.clipboard.isPanelVisible && !self.frontAppShortcutPanel.isOpen && self.activeStatusMenuScreen == nil
        }
        pointerShakeMenu.isReviewing = { [weak self] in self?.model.screenshots.shortRecording.state.isReviewing == true }
        pointerShakeMenu.willPresent = { [weak self] in
            self?.shakeMonitor.cancel()
            self?.menuBarExpansion.close()
        }
        pointerShakeMenu.onCommand = { [weak self] command in
            // Let NSMenu restore focus before the selection overlay asks for
            // keyboard input. Otherwise Esc can go to the previous app.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.model.pointerShakeMenuEnabled, self.pointerShakeMenu.canPresent() else { return }
                _ = self.model.dispatch(command, source: .menu)
            }
        }
        pointerShakeObservation = model.$pointerShakeMenuEnabled.removeDuplicates().sink { [weak self] enabled in
            if enabled { self?.pointerShakeMenu.start() } else { self?.pointerShakeMenu.stop() }
        }
        menuBarExpansion.preferencesChanged()
        launched = true
        if !UserDefaults.standard.bool(forKey: "hasOpenedPanel") {
            showPanel()
            UserDefaults.standard.set(true, forKey: "hasOpenedPanel")
        }
    }

    weak var recordingItem: NSMenuItem?

    private func updateRecordingIndicator(_ state: ShortRecordingState) {
        if let recordingItem {
            recordingItem.title = state.actionTitle
            recordingItem.isEnabled = state != .finalizing
            QuintBarMenuIcons.applyIcon(to: recordingItem, surface: .appAndDock, symbol: state.actionIcon)
        }
        let active = state == .recording
        shelfPanel.setCaptureHidden(model.screenshots.busy || active || state == .preparing)
        statusItem.setRecording(active, showIndicator: UserDefaults.standard.object(forKey: "recording.menuIndicator") as? Bool != false)
    }

    func screenAtPoint(_ point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(point) }
    }

    func screen(for display: MenuBarDisplay?) -> NSScreen? {
        guard let display else { return nil }
        return NSScreen.screens.first { MenuBarDisplay(screen: $0)?.id == display.id }
    }

    func currentInteractionScreen() -> NSScreen? {
        activeStatusMenuScreen ?? screenAtPoint(NSEvent.mouseLocation) ?? NSScreen.main ?? NSScreen.screens.first
    }

    @objc func showPanel() {
        presentPanel(on: currentInteractionScreen())
    }

    @objc func showPanelFromMenu() {
        presentPanel(on: currentInteractionScreen())
    }

    func presentPanel(on targetScreen: NSScreen?) {
        workbenchDismissedForCapture = false
        let resolvedScreen = targetScreen ?? currentInteractionScreen()
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1048, height: 710),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            panel.title = "QuintBar"
            panel.titleVisibility = .hidden
            panel.collectionBehavior.insert(.moveToActiveSpace)
            configureGlassWindow(panel)
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: ControlCenter(model: model))
            panel.contentMinSize = NSSize(width: 808, height: 568)
            panel.delegate = self
            window = panel
        }
        if let panel = window, let screen = resolvedScreen {
            let visible = screen.visibleFrame
            let targetSize = CGSize(
                width: min(max(panel.frame.width, panel.contentMinSize.width), visible.width),
                height: min(max(panel.frame.height, panel.contentMinSize.height), visible.height)
            )
            let origin = WindowGatherGeometry.centeredWindowOrigin(windowSize: targetSize, visibleFrame: visible)
            panel.setFrame(NSRect(origin: origin, size: targetSize), display: true)
            model.windowGather.updateTargetScreen(screen)
        }
        activeStatusMenuScreen = nil
        model.refresh()
        QuintBarAppKitCompat.activateApp()
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(nil)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard QuintBarCapabilities.isFinderBuilt else { return }
        FinderIntegration.shared.handle(urls: urls)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        restoreWindow()
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        let wasUsingTool = model.screenshots.busy || model.screenshots.ownsBackgroundFocus || model.windowGather.isBusy
        DispatchQueue.main.async { [weak self] in
            guard let self, self.launched, NSApp.isActive else { return }
            // System Settings may return to an already-key sheet; update both independent grants.
            self.model.refreshOnActivation()
            self.statusItem.refresh()
            self.menuBarExpansion.preferencesChanged()
            // A tool can activate QuintBar while the workbench is closed.
            guard NSApp.activationPolicy() == .regular else { return }
            if !self.workbenchDismissedForCapture && !wasUsingTool && !self.actions.visible && !self.quickToolsPanel.visible &&
                !self.model.keyLauncher.isPanelVisible && !self.model.clipboard.isPanelVisible &&
                !self.frontAppShortcutPanel.isOpen && NSApp.modalWindow == nil && !self.model.showingPermissions {
                self.restoreWindow()
            }
        }
    }

    private func restoreWindow() {
        guard !model.screenshots.busy, !model.screenshots.ownsBackgroundFocus, !model.windowGather.isBusy,
              !actions.visible, !quickToolsPanel.visible, !model.keyLauncher.isPanelVisible,
              !model.clipboard.isPanelVisible, !frontAppShortcutPanel.isOpen else { return }
        let documents = NSApp.orderedWindows.filter { $0.styleMask.contains(.titled) && $0.canBecomeMain }
        if let visible = documents.first(where: {
            $0.isVisible && !$0.isMiniaturized && ($0.isOnActiveSpace || $0 === window)
        }) {
            visible.makeKeyAndOrderFront(nil)
        } else if let minimized = NSApp.windows.first(where: { $0.isMiniaturized && $0.canBecomeMain }) {
            minimized.deminiaturize(nil)
            minimized.makeKeyAndOrderFront(nil)
        } else {
            showPanel()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.refresh()
        updateMonitorVisibility()
        if let screen = window?.screen {
            model.windowGather.updateTargetScreen(screen)
        }
    }

    private func updateMonitorVisibility(selected: Bool? = nil) {
        let visible = window?.isVisible == true && window?.isMiniaturized == false &&
            window?.occlusionState.contains(.visible) == true
        SystemMonitor.shared.setVisible(.settings, visible && (selected ?? (model.page == .fans)))
    }

    func windowDidChangeOcclusionState(_ notification: Notification) {
        updateMonitorVisibility()
    }

    func windowDidChangeScreen(_ notification: Notification) {
        if let screen = window?.screen {
            model.windowGather.updateTargetScreen(screen)
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        window = nil
        updateMonitorVisibility()
        model.windowGather.closeStagePreview()
        NSApp.setActivationPolicy(.accessory)
        // AppKit or an accessibility client can keep a closed NSWindow alive.
        // Detach the old view hierarchy after the current close event unwinds.
        DispatchQueue.main.async {
            guard !closed.isVisible else { return }
            closed.delegate = nil
            closed.contentView = nil
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.onlineUpdater.mayTerminateForInstallation() else { return .terminateCancel }
        if model.keyboard.saving {
            notices.show("正在保存键盘规则，请稍后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        if shelfPanel.store.hasPendingWrites {
            notices.show("暂存架正在保存，请稍后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        if model.appUninstaller.isUninstalling {
            notices.show("正在将应用移入废纸篓，请等待完成后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        if model.imageTools.isRunningBatch {
            notices.show("正在批量处理图片，请先取消或等待完成后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        if model.pdfTools.isBusy {
            notices.show("正在处理 PDF 文档，请先取消或等待完成后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        if model.imageTranslation.isTranslating {
            notices.show("正在执行图片翻译，请先取消或等待完成后再退出。", on: currentInteractionScreen())
            return .terminateCancel
        }
        let screen = model.powerSleep.blackout
        if screen.needsRestore && !screen.restore() {
            model.page = .power
            showPanel()
            let alert = NSAlert()
            alert.messageText = "尚未恢复内建屏亮度"
            alert.informativeText = "请先按亮度键调亮屏幕，或返回电源与休眠页面重试。退出后将无法再次恢复原亮度。"
            alert.addButton(withTitle: "返回重试")
            alert.addButton(withTitle: "仍然退出")
            guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        }
        return FinderIntegration.shared.shouldTerminate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        actions.close()
        quickToolsPanel.close()
        notices.close()
        monitorRouteObservation = nil
        SystemMonitor.shared.stop()
        statusItem.stop()
        shakeMonitor.stop()
        pointerShakeObservation?.cancel()
        pointerShakeMenu.stop()
        menuBarExpansion.stop()
        shelfPanel.shutdown()
        model.toolCommandHotKeys.shutdown()
        model.onlineUpdater.stop()
        model.stop()
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        shakeMonitor.cancel()
        pointerShakeMenu.updateDisplayFrames()
        menuBarExpansion.close()
        shelfPanel.repositionIfNeeded()
        model.displayModes.refresh()
        model.menuBarPreferences.refreshDisplays()
        statusItem.refresh(afterHostChange: true)
        model.windowGather.scheduleProfileSwitch()
        model.windowGather.refreshDiscovery()
        if model.windowGather.isActive {
            model.windowGather.layoutSwitcherWindow()
        }
    }

}
