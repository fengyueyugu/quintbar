import AppKit
import Foundation

// MARK: - Menus & Command Actions

extension AppDelegate {
    func installApplicationMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let commands = NSMenu(title: "QuintBar")
        appItem.submenu = commands
        @discardableResult
        func addMain(_ title: String, _ selector: Selector, symbol: String, key: String = "", target: AnyObject? = self) -> NSMenuItem {
            let item = commands.addItem(withTitle: title, action: selector, keyEquivalent: key)
            item.target = target
            QuintBarMenuIcons.applyIcon(to: item, surface: .appAndDock, symbol: symbol)
            return item
        }
        addMain("打开 QuintBar 工具面板", #selector(showPanel), symbol: "square.grid.2x2", key: ",")
        addMain("快捷操作…", #selector(quickActions), symbol: "command", key: "k")
        addMain("快捷工具…", #selector(quickTools), symbol: "magnifyingglass", key: "k")
            .keyEquivalentModifierMask = [.command, .shift]
        addMain("检查更新…", #selector(showUpdatesFromMenu), symbol: "arrow.triangle.2.circlepath")
        commands.addItem(.separator())
        addMain("开始截图", #selector(capture), symbol: "camera.viewfinder")
        addMain("滚动长截图", #selector(captureScrollingArea), symbol: "rectangle.expand.vertical")
        addMain("屏幕 OCR…", #selector(captureTextArea), symbol: "text.viewfinder")
        addMain("框选图片翻译", #selector(captureTranslateArea), symbol: "character.bubble")
        addMain("图片翻译…", #selector(showImageTranslation), symbol: "character.bubble")
        addMain("图片压缩与格式转换…", #selector(showImageTools), symbol: "photo.on.rectangle.angled")
        addMain("PDF 压缩与页面工坊…", #selector(showPDFTools), symbol: "doc.richtext")
        recordingItem = addMain("开始录制", #selector(startShortRecording), symbol: "record.circle")
        addMain("暂存架…", #selector(showShelf), symbol: "tray.full")
        addMain("键位直达浮窗…", #selector(toggleKeyLauncherPanel), symbol: "square.grid.3x2")
        addMain("剪贴板历史…", #selector(toggleClipboardHistoryPanel), symbol: "doc.on.clipboard")
        commands.addItem(.separator())
        addMain("窗口汇聚…", #selector(showWindowGather), symbol: "macwindow.on.rectangle")
        addMain("显示器与屏幕亮度…", #selector(showDisplay), symbol: "display.2")
        addMain(MenuBarLabels.feature, #selector(toggleMenuBar), symbol: "menubar.rectangle")
        addMain(MenuBarLabels.options + "…", #selector(showMenuBarSettings), symbol: "slider.horizontal.3")
        addMain("键位直达设置…", #selector(showKeyLauncherSettings), symbol: "square.grid.3x2")
        addMain("键盘管理…", #selector(showKeyboard), symbol: "keyboard")
        addMain("当前应用快捷键…", #selector(showFrontAppShortcuts), symbol: "command.square")
        addMain("设备互联…", #selector(showCrossScreen), symbol: "rectangle.connected.to.line.below")
        addMain("应用卸载…", #selector(showAppUninstaller), symbol: "trash.square")
        if QuintBarCapabilities.isGesturesBuilt {
            addMain("测试手势…", #selector(showTest), symbol: "hand.tap")
        }
        commands.addItem(.separator())
        addMain("隐藏 QuintBar", #selector(NSApplication.hide(_:)), symbol: "eye.slash", key: "h", target: nil)
        addMain("退出 QuintBar", #selector(quit), symbol: "power", key: "q")
        let editItem = NSMenuItem()
        main.addItem(editItem)
        let edit = NSMenu(title: "编辑")
        editItem.submenu = edit
        edit.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(.separator())
        edit.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windows = NSMenu(title: "窗口")
        windowItem.submenu = windows
        windows.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        @discardableResult
        func add(_ title: String, _ selector: Selector, symbol: String) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            item.target = self
            QuintBarMenuIcons.applyIcon(to: item, surface: .appAndDock, symbol: symbol)
            return item
        }
        let shots = model.screenshots
        add("打开 QuintBar 工作台", #selector(showPanelFromMenu), symbol: "square.grid.2x2")
        add("快捷操作…", #selector(quickActions), symbol: "command")
        add("快捷工具…", #selector(quickTools), symbol: "magnifyingglass")
        menu.addItem(.separator())
        add(shots.busy ? "取消截图" : "开始截图", #selector(capture), symbol: "camera.viewfinder")
        if !shots.busy {
            add("滚动长截图", #selector(captureScrollingArea), symbol: "rectangle.expand.vertical")
            add("框选识别文字", #selector(captureTextArea), symbol: "text.viewfinder")
        }
        if shots.isRecordingOrReviewing || !shots.busy {
            let state = shots.shortRecording.state
            add(state.actionTitle, #selector(startShortRecording), symbol: state.actionIcon).isEnabled = state != .finalizing
        }
        let shelfCount = shelfPanel.store.items.count
        add(shelfCount > 0 ? "暂存架（\(shelfCount)）" : "暂存架", #selector(showShelf), symbol: "tray.full")
        add("图片翻译…", #selector(showImageTranslation), symbol: "character.bubble")
        add("图片压缩与格式转换…", #selector(showImageTools), symbol: "photo.on.rectangle.angled")
        add("PDF 压缩与页面工坊…", #selector(showPDFTools), symbol: "doc.richtext")
        add("键位直达浮窗…", #selector(toggleKeyLauncherPanel), symbol: "square.grid.3x2")
        add("剪贴板历史…", #selector(toggleClipboardHistoryPanel), symbol: "doc.on.clipboard")
        menu.addItem(.separator())
        add("窗口汇聚…", #selector(showWindowGather), symbol: "macwindow.on.rectangle")
        add("显示器与屏幕亮度…", #selector(showDisplay), symbol: "display.2")
        add("设备互联…", #selector(showCrossScreen), symbol: "rectangle.connected.to.line.below")
        add(MenuBarLabels.feature, #selector(toggleMenuBar), symbol: "menubar.rectangle")
        add(MenuBarLabels.options + "…", #selector(showMenuBarSettings), symbol: "slider.horizontal.3")
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refresh()
        menu.removeAllItems()
        @discardableResult
        func add(_ title: String, _ selector: Selector, symbol: String, key: String = "",
                 into target: NSMenu? = nil) -> NSMenuItem {
            let item = (target ?? menu).addItem(withTitle: title, action: selector, keyEquivalent: key)
            item.target = self
            QuintBarMenuIcons.applyIcon(to: item, surface: .statusBar, symbol: symbol)
            return item
        }
        func section(_ title: String) {
            menu.addItem(.separator())
            menu.addItem(QuintBarAppKitCompat.sectionHeader(title: title))
        }
        let shots = model.screenshots

        add("打开 QuintBar 工作台", #selector(showPanelFromMenu), symbol: "square.grid.2x2")
        add("快捷操作…", #selector(quickActions), symbol: "command")
        add("快捷工具…", #selector(quickTools), symbol: "magnifyingglass")

        section("截图、录屏与取字")
        add(shots.busy ? "取消截图" : "开始截图", #selector(capture), symbol: "camera.viewfinder")
        if !shots.busy {
            add("滚动长截图", #selector(captureScrollingArea), symbol: "rectangle.expand.vertical")
            add("框选识别文字", #selector(captureTextArea), symbol: "text.viewfinder")
            if shots.lastRegion != nil { add("重复上次选区", #selector(repeatCapture), symbol: "arrow.counterclockwise") }
            if shots.recent != nil { add("上次截图", #selector(showRecentCapture), symbol: "photo") }
        }
        if shots.isRecordingOrReviewing || !shots.busy {
            let state = shots.shortRecording.state
            add(state.actionTitle, #selector(startShortRecording), symbol: state.actionIcon).isEnabled = state != .finalizing
        }
        if shots.pinnedCount > 0 { add("关闭全部钉图", #selector(closeCapturePins), symbol: "pin.slash") }
        let shelfCount = shelfPanel.store.items.count
        add(shelfCount > 0 ? "暂存架（\(shelfCount)）" : "暂存架", #selector(showShelf), symbol: "tray.full")
        add("图片翻译…", #selector(showImageTranslation), symbol: "character.bubble")
        add("图片压缩与格式转换…", #selector(showImageTools), symbol: "photo.on.rectangle.angled")
        add("PDF 压缩与页面工坊…", #selector(showPDFTools), symbol: "doc.richtext")

        section("窗口与桌面")
        add("窗口汇聚…", #selector(showWindowGather), symbol: "macwindow.on.rectangle")
        if model.displayModes.displays.isEmpty {
            model.displayModes.refresh()
        }
        let dispMenu = NSMenu(title: "显示器与屏幕亮度")
        if let activeDisp = model.displayModes.activeMouseDisplay {
            let hdr = NSMenuItem(
                title: "\(activeDisp.name) · \(Int((activeDisp.brightness * 100).rounded()))%（\(activeDisp.brightnessChannel.badgeTitle)）",
                action: nil,
                keyEquivalent: ""
            )
            hdr.isEnabled = false
            dispMenu.addItem(hdr)
            dispMenu.addItem(.separator())
        }
        add("当前屏幕亮度 +10%", #selector(stepDisplayBrightnessUpFromMenu), symbol: "sun.max.fill", into: dispMenu)
        add("当前屏幕亮度 -10%", #selector(stepDisplayBrightnessDownFromMenu), symbol: "sun.min.fill", into: dispMenu)
        for (pct, label) in [(25, "设为 25% 亮度"), (50, "设为 50% 亮度"), (75, "设为 75% 亮度"), (100, "设为 100% 亮度")] {
            add(label, #selector(applyDisplayBrightnessPresetFromMenu(_:)), symbol: "sun.max", into: dispMenu).tag = pct
        }
        dispMenu.addItem(.separator())
        let nightOn = model.displayModes.nightShift.isSupported
            ? model.displayModes.nightShift.isEnabled
            : model.displayModes.displays.contains(where: { $0.warmth > 0.05 })
        let nightItem = add("夜晚护眼（夜览）", #selector(toggleNightShiftFromMenu), symbol: "moon.stars.fill", into: dispMenu)
        nightItem.state = nightOn ? .on : .off
        dispMenu.addItem(.separator())
        add("打开显示器与屏幕助手…", #selector(showDisplay), symbol: "display.2", into: dispMenu)
        let dispRootTitle: String = {
            if let activeDisp = model.displayModes.activeMouseDisplay {
                return "显示器（\(Int((activeDisp.brightness * 100).rounded()))%\(nightOn ? " · 夜览" : "")）"
            }
            return "显示器与屏幕亮度"
        }()
        let dispRoot = NSMenuItem(title: dispRootTitle, action: nil, keyEquivalent: "")
        QuintBarMenuIcons.applyIcon(to: dispRoot, surface: .statusBar, symbol: "display.2")
        dispRoot.submenu = dispMenu
        menu.addItem(dispRoot)
        if !model.windowGather.workspaceTemplates.isEmpty {
            let wsMenu = NSMenu(title: "恢复工作区")
            for template in model.windowGather.workspaceTemplates {
                add(template.name, #selector(previewWorkspaceFromMenu(_:)), symbol: "macwindow", into: wsMenu).representedObject = template.id
            }
            let wsRoot = NSMenuItem(title: "恢复工作区", action: nil, keyEquivalent: "")
            QuintBarMenuIcons.applyIcon(to: wsRoot, surface: .statusBar, symbol: "rectangle.3.group")
            wsRoot.submenu = wsMenu
            menu.addItem(wsRoot)
        }
        add(MenuBarLabels.feature, #selector(toggleMenuBar), symbol: "menubar.rectangle")

        if !model.plugins.enabled.isEmpty {
            section("用户自定义")
            for plugin in model.plugins.enabled.prefix(6) {
                add(plugin.manifest.name, #selector(openPluginFromMenu(_:)), symbol: plugin.symbol).representedObject = plugin.id
            }
            if model.plugins.enabled.count > 6 {
                add("管理全部插件…", #selector(showPluginManagerFromMenu), symbol: "ellipsis.circle")
            }
        }

        section("输入")
        let klCount = model.keyLauncher.configuration.bindings.count
        let klMenu = NSMenu(title: "键位直达")
        add("弹出键位直达浮窗", #selector(toggleKeyLauncherPanel), symbol: "square.grid.3x2", into: klMenu)
        let klDirect = add(
            "免弹窗直达（\(model.keyLauncher.configuration.directModifier.symbolPrefix) + 键位）",
            #selector(toggleKeyLauncherDirectFromMenu),
            symbol: "bolt.horizontal.circle",
            into: klMenu
        )
        klDirect.state = model.keyLauncher.configuration.directTriggerEnabled ? .on : .off
        klMenu.addItem(.separator())
        add("键位直达设置…", #selector(showKeyLauncherSettings), symbol: "gearshape", into: klMenu)
        let klTitle = klCount > 0 ? "键位直达（\(klCount)）" : "键位直达"
        let klRoot = NSMenuItem(title: klTitle, action: nil, keyEquivalent: "")
        QuintBarMenuIcons.applyIcon(to: klRoot, surface: .statusBar, symbol: "square.grid.3x2")
        klRoot.submenu = klMenu
        menu.addItem(klRoot)
        let clip = model.clipboard
        let clipMenu = NSMenu(title: "剪贴板历史")
        add("打开剪贴板历史面板", #selector(toggleClipboardHistoryPanel), symbol: "doc.on.clipboard", into: clipMenu)
        let clipEnable = add("启用剪贴板加密记录", #selector(toggleClipboardEnabled), symbol: "lock.shield", into: clipMenu)
        clipEnable.state = clip.settings.enabled ? .on : .off
        if clip.settings.enabled {
            add(clip.isPaused ? "恢复记录" : "暂停记录", #selector(toggleClipboardPaused),
                symbol: clip.isPaused ? "play.circle" : "pause.circle", into: clipMenu)
        }
        if !clip.items.isEmpty {
            clipMenu.addItem(.separator())
            add("清空剪贴板历史…", #selector(clearClipboardHistoryFromMenu), symbol: "trash", into: clipMenu)
        }
        clipMenu.addItem(.separator())
        add("剪贴板历史设置…", #selector(showClipboardSettings), symbol: "gearshape", into: clipMenu)
        let clipTitle = !clip.settings.enabled ? "剪贴板历史 · 已关闭" : (clip.isPaused ? "剪贴板历史 · 已暂停" : "剪贴板历史（\(clip.items.count)）")
        let clipRoot = NSMenuItem(title: clipTitle, action: nil, keyEquivalent: "")
        QuintBarMenuIcons.applyIcon(to: clipRoot, surface: .statusBar, symbol: "doc.on.clipboard")
        clipRoot.submenu = clipMenu
        menu.addItem(clipRoot)
        add(model.wantsGestures && !model.trusted ? "触控板手势（等待授权）" : "触控板手势", #selector(toggleGestures),
            symbol: "hand.tap").state = model.wantsGestures ? .on : .off
        add(model.wantsSelection && !model.trusted ? "屏幕划词（等待授权）" : "屏幕划词", #selector(toggleSelection),
            symbol: "text.cursor").state = model.wantsSelection ? .on : .off
        add("键盘管理…", #selector(showKeyboard), symbol: "keyboard")
        if model.keyboard.rules.active {
            add(model.keyboard.enabled ? "暂停键盘规则" : "启用键盘规则", #selector(toggleKeyboard),
                symbol: model.keyboard.enabled ? "pause.circle" : "play.circle")
        }
        add("快捷键查询…", #selector(showShortcuts), symbol: "command")
        add("当前应用速查", #selector(showFrontAppShortcuts), symbol: "command.square")

        section("文件与设备")
        add("Finder 扩展…", #selector(showFinder), symbol: "folder")
        add("PDF 压缩与页面工坊…", #selector(showPDFTools), symbol: "doc.richtext")
        add("应用卸载…", #selector(showAppUninstaller), symbol: "trash.square")
        add("系统监控…", #selector(showFans), symbol: "waveform.path.ecg")
        add("电源与休眠（\(model.powerSleep.mode.title)）…", #selector(showPower), symbol: "bolt.shield")

        section("设备互联")
        let cross = model.crossScreen.snapshot
        let crossTitle = !cross.enabled ? "设备互联 · 已关闭" : (cross.paused ? "设备互联 · 已断开接力" : "设备互联 · \(cross.phase.text)")
        let crossRoot = NSMenuItem(title: crossTitle, action: nil, keyEquivalent: "")
        QuintBarMenuIcons.applyIcon(to: crossRoot, surface: .statusBar, symbol: "rectangle.connected.to.line.below")
        let crossMenu = NSMenu(title: "设备互联")
        let crossState = NSMenuItem(title: "\(cross.phase.text) · \(cross.statusText)", action: nil, keyEquivalent: "")
        crossState.isEnabled = false
        crossMenu.addItem(crossState)
        crossMenu.addItem(.separator())
        let enableItem = add("启用通用控制有线增强", #selector(toggleCrossScreenEnabled), symbol: "dot.radiowaves.left.and.right", into: crossMenu)
        enableItem.state = cross.enabled ? .on : .off
        if cross.enabled {
            crossMenu.addItem(.separator())
            if cross.role == .host {
                if cross.paused {
                    add("恢复连接", #selector(toggleCrossScreenPause), symbol: "play.circle", into: crossMenu)
                } else {
                    add("一键断开（带走设备前）", #selector(terminateCrossScreen), symbol: "power", into: crossMenu)
                }
            } else {
                let note = NSMenuItem(title: "一键断开请在主控端操作", action: nil, keyEquivalent: "")
                note.isEnabled = false
                crossMenu.addItem(note)
            }
            if cross.transport.connected {
                add("点亮对端屏幕", #selector(wakeCrossScreenPeer), symbol: "sun.max", into: crossMenu)
            }
        }
        crossMenu.addItem(.separator())
        add("系统显示器排列（2~3 屏）…", #selector(openCrossScreenDisplays), symbol: "display.2", into: crossMenu)
        add("打开设备互联…", #selector(showCrossScreen), symbol: "rectangle.connected.to.line.below", into: crossMenu)
        crossRoot.submenu = crossMenu
        menu.addItem(crossRoot)

        menu.addItem(.separator())
        add("权限与签名…", #selector(showPermissions), symbol: "lock.shield")
        add(model.onlineUpdater.phase.hasNewVersion ? "版本与更新（有新版本）…" : "版本与更新…",
            #selector(showUpdatesFromMenu), symbol: "arrow.triangle.2.circlepath")
        if !model.trusted && (model.wantsGestures || model.wantsSelection || model.keyboard.enabled) {
            add("打开辅助功能设置…", #selector(openPermissions), symbol: "hand.raised")
        }
        add("退出 QuintBar", #selector(quit), symbol: "power", key: "q")
    }


    @objc func statusItemClicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseDown || event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popUpToolMenu(on: screenAtPoint(NSEvent.mouseLocation) ?? button.window?.screen)
        } else {
            activeStatusMenuScreen = nil
            menuBarExpansion.toggle(statusButton: button, event: event)
        }
    }

    func popUpToolMenu(on screen: NSScreen?) {
        activeStatusMenuScreen = screen
        defer { activeStatusMenuScreen = nil }
        menuBarExpansion.close()
        statusMenu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    @objc func toggleMenuBar() { menuBarExpansion.toggle(on: currentInteractionScreen()) }
    @objc func showWindowGather() {
        model.page = .windowGather
        presentPanel(on: currentInteractionScreen())
    }
    @objc func previewWorkspaceFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        model.page = .windowGather
        let displayID = currentInteractionScreen().flatMap(MenuBarDisplay.init(screen:))?.id
        _ = model.windowGather.showWorkspacePreview(id: id, invocationDisplayID: displayID)
    }
    @objc func showMenuBarSettings() {
        let screen = currentInteractionScreen()
        openMenuBarSettings(display: screen.flatMap(MenuBarDisplay.init(screen:)), explicitScreen: screen)
    }

    func openMenuBarSettings(display: MenuBarDisplay?, explicitScreen: NSScreen? = nil) {
        if let display { model.menuBarPreferences.selectedDisplay = display.id }
        model.page = .menuBar
        presentPanel(on: explicitScreen ?? screen(for: display) ?? currentInteractionScreen())
    }
    @objc func toggleGestures() { model.enable(.gestures, !model.wantsGestures) }
    @objc func toggleSelection() { model.enable(.selection, !model.wantsSelection) }
    @objc func showTest() { model.showTest(on: currentInteractionScreen()) }
    @objc func openPermissions() { model.openAccessibilitySettings() }
    @objc func showPermissions() { showPanel(); model.showingPermissions = true }
    @objc func showUpdatesFromMenu() {
        showPanel()
        model.showingVersionHistory = true
        model.onlineUpdater.checkNow()
    }
    @objc func openPluginFromMenu(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        model.navigate(.plugin(id))
        showPanel()
    }
    @objc func showPluginManagerFromMenu() {
        showPanel()
        model.showingPluginManager = true
    }
    @objc func showKeyboard() { model.page = .keyboard; showPanel() }
    @objc func showImageTranslation() { model.page = .imageTranslation; showPanel() }
    @objc func captureTranslateArea() { _ = model.dispatch(.translateImage, source: .menu) }
    @objc func showImageTools() { model.page = .imageTools; showPanel() }
    @objc func showPDFTools() { model.page = .pdfTools; showPanel() }
    @objc func showAppUninstaller() { model.page = .appUninstaller; showPanel() }
    @objc func showClipboardSettings() { model.page = .clipboard; showPanel() }
    @objc func toggleClipboardHistoryPanel() { _ = model.dispatch(.clipboardHistory, source: .menu) }
    @objc func toggleClipboardEnabled() {
        let next = !model.clipboard.settings.enabled
        model.clipboard.setEnabled(next)
        model.objectWillChange.send()
        if next { showClipboardSettings() }
    }
    @objc func toggleClipboardPaused() {
        model.clipboard.togglePaused()
        model.objectWillChange.send()
    }
    @objc func clearClipboardHistoryFromMenu() {
        QuintBarAppKitCompat.activateApp()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清空全部剪贴板历史？"
        alert.informativeText = "将永久删除本机加密保存的全部剪贴板记录（含已固定项）并重置本地密钥，无法恢复。"
        alert.addButton(withTitle: "立即清空")
        alert.addButton(withTitle: "取消")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.clipboard.clearAllHistory()
        model.objectWillChange.send()
    }
    @objc func showCrossScreen() { model.page = .interconnect; showPanel() }
    @objc func toggleCrossScreenEnabled() {
        let next = !model.crossScreen.snapshot.enabled
        model.crossScreen.setEnabled(next)
        model.objectWillChange.send()
        if next { model.page = .interconnect; showPanel() }
    }
    @objc func toggleCrossScreenPause() {
        if model.crossScreen.snapshot.paused { model.crossScreen.resume() }
        else { _ = model.crossScreen.terminateInterconnect() }
        model.objectWillChange.send()
    }
    @objc func wakeCrossScreenPeer() {
        model.crossScreen.requestPeerWake()
        model.objectWillChange.send()
    }
    @objc func openCrossScreenDisplays() {
        model.crossScreen.openDisplaysSettings()
    }
    @objc func terminateCrossScreen() {
        guard model.crossScreen.terminateInterconnect() else { return }
        model.objectWillChange.send()
        let message = model.crossScreen.snapshot.needsUniversalControlReview
            ? "已暂停保活；请点此核对关闭系统通用控制，避免带走后光标飘走。"
            : "已临时关闭本机系统通用控制并暂停保活，回来点「恢复连接」即可恢复。"
        notices.show(message, on: currentInteractionScreen()) { [weak self] in
            self?.showCrossScreen()
        }
    }
    @objc func toggleKeyboard() {
        model.keyboard.setEnabled(!model.keyboard.enabled)
        if model.keyboard.enabled && !model.keyboard.running { showKeyboard() }
    }
    @objc func showShortcuts() { model.query(nil); showPanel() }
    var externalApp: NSRunningApplication? {
        if let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() { return app }
        if let last = lastExternalApp?.nsApp, !last.isTerminated { return last }
        return nil
    }

    @objc func quickTools() {
        _ = model.dispatch(.quickTools, source: .menu)
    }

    func toggleQuickTools() {
        if quickToolsPanel.visible { quickToolsPanel.close(); return }
        guard !model.shortcutsSuspended, !model.isMigratingConfiguration, NSApp.modalWindow == nil else { return }
        let screen = currentInteractionScreen()
        actions.close()
        model.keyLauncher.hidePanel(restorePreviousApp: false)
        menuBarExpansion.close()
        frontAppShortcutPanel.close(restoreFocus: false)
        quickToolsPanel.show(store: model.quickTools, screen: screen, settings: { [weak self] in
            self?.model.page = .quickTools
            self?.presentPanel(on: screen)
        }, failure: { [weak self] message in
            self?.model.showFailure?(message, .quickTools)
        })
    }

    @objc func quickActions() {
        quickToolsPanel.close()
        model.keyLauncher.hidePanel(restorePreviousApp: false)
        actions.toggle(model: model, screen: currentInteractionScreen(), external: externalApp,
            navigate: { [weak self] destination in
                self?.model.navigate(destination)
                self?.showPanel()
            }, selectFiles: { [weak self] in
                guard let self else { return }
                let picker = NSOpenPanel()
                picker.allowsMultipleSelection = true
                picker.canChooseDirectories = false
                picker.prompt = "放入暂存架"
                guard picker.runModal() == .OK else { return }
                do {
                    _ = try self.shelfPanel.store.addFinderFiles(picker.urls)
                    self.showShelf()
                } catch {
                    self.model.showFailure?(error.localizedDescription, .finder)
                }
            })
    }

    @objc func showFrontAppShortcuts() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ownPID,
           let bundleID = front.bundleIdentifier,
           let url = front.bundleURL {
            let item = ShortcutRunningApp(
                id: bundleID,
                pid: front.processIdentifier,
                url: url,
                name: front.localizedName ?? bundleID,
                policy: front.activationPolicy
            )
            frontAppShortcutPanel.show(app: item, previousApp: front)
            return
        }
        if let saved = lastExternalApp, !saved.nsApp.isTerminated {
            frontAppShortcutPanel.show(app: saved.running, previousApp: saved.nsApp)
            return
        }
        model.feedback = "当前没有可速查的外部前台应用，请先切换到目标应用后再试。"
    }
    @objc func showFans() { model.page = .fans; showPanel() }
    @objc func showDisplay() { model.page = .display; showPanel() }
    @objc func stepDisplayBrightnessUpFromMenu() {
        if let msg = model.displayModes.stepBrightnessOnMouseDisplay(by: 0.10) {
            notices.show(msg, on: currentInteractionScreen(), symbol: "sun.max.fill", tint: .accentColor)
        }
    }
    @objc func stepDisplayBrightnessDownFromMenu() {
        if let msg = model.displayModes.stepBrightnessOnMouseDisplay(by: -0.10) {
            notices.show(msg, on: currentInteractionScreen(), symbol: "sun.min.fill", tint: .accentColor)
        }
    }
    @objc func applyDisplayBrightnessPresetFromMenu(_ sender: NSMenuItem) {
        if model.displayModes.displays.isEmpty { model.displayModes.refresh() }
        guard let disp = model.displayModes.activeMouseDisplay else { return }
        let pct = min(100, max(0, sender.tag))
        model.displayModes.setBrightness(Double(pct) / 100.0, for: disp.id)
        notices.show("\(disp.name) 亮度 \(pct)%", on: currentInteractionScreen(), symbol: "sun.max.fill", tint: .accentColor)
    }
    @objc func toggleNightShiftFromMenu() {
        let on = model.displayModes.toggleNightShift()
        notices.show(on ? "已开启夜晚护眼" : "已关闭夜晚护眼", on: currentInteractionScreen(),
                     symbol: on ? "moon.stars.fill" : "moon", tint: .accentColor)
    }
    @objc func showKeyLauncherSettings() { model.page = .keyLauncher; showPanel() }
    @objc func toggleKeyLauncherPanel() { _ = model.dispatch(.keyLauncher, source: .menu) }
    @objc func toggleKeyLauncherDirectFromMenu() {
        let next = !model.keyLauncher.configuration.directTriggerEnabled
        model.keyLauncher.setDirectTriggerEnabled(next)
        model.objectWillChange.send()
    }
    @objc func showPower() { model.page = .power; showPanel() }
    @objc func capture() {
        if model.screenshots.busy { model.screenshots.cancel() }
        else { model.screenshots.capture() }
    }
    @objc func repeatCapture() { model.screenshots.repeatArea() }
    @objc func captureTextArea() { model.screenshots.captureTextArea() }
    @objc func startShortRecording() { model.screenshots.startShortRecording() }
    @objc func captureScrollingArea() { model.screenshots.captureScrollingArea() }
    @objc func showRecentCapture() { model.screenshots.showRecentResult() }
    @objc func closeCapturePins() { model.screenshots.closePins(asking: true) }
    @objc func showFinder() { model.page = .finder; showPanel() }
    @objc func showShelf() { shelfPanel.show(on: currentInteractionScreen()) }
    @objc func quit() { NSApp.terminate(nil) }
}
