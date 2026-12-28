import AppKit
import SwiftUI

extension QuickToolsTests {
    static func snapshot(_ view: NSView, name: String, appearance: NSAppearance.Name? = nil) throws {
        if let appearance, let window = view.window {
            window.appearance = NSAppearance(named: appearance)
            view.appearance = NSAppearance(named: appearance)
            view.needsDisplay = true
        }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: image)
        let url = URL(fileURLWithPath: "build/quick-tools/\(name).png")
        try image.representation(using: .png, properties: [:])!.write(to: url)
    }

    static func checkTransparentCorners(_ view: NSView, label: String, line: UInt = #line) throws {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let image = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw CocoaError(.fileReadUnknown) }
        view.cacheDisplay(in: view.bounds, to: image)
        let maxX = image.pixelsWide - 1
        let maxY = image.pixelsHigh - 1
        for (x, y) in [(0, 0), (maxX, 0), (0, maxY), (maxX, maxY)] {
            let alpha = image.colorAt(x: x, y: y)?.alphaComponent ?? 1
            check(alpha < 0.02, "\(label) 四角边缘应完全透明无白边 (pixel \(x),\(y) alpha=\(alpha))", line: line)
        }
    }

    static func interaction() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let apps = ["Utilities/Console", "Contacts", "Utilities/ColorSync Utility", "Mission Control",
                    "Utilities/Digital Color Meter", "Utilities/VoiceOver Utility", "Calculator"].map { path in
            let url = URL(fileURLWithPath: "/System/Applications/" + path + ".app")
            return QuickApplication(name: url.deletingPathExtension().lastPathComponent, url: url)
        } + ["OpenCode", "Visual Studio Code", "Compressor", "ColorPanel"].map {
            QuickApplication(name: $0, url: URL(fileURLWithPath: "/Applications/\($0).app"))
        } + [QuickApplication(name: "活动监视器", url: URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app"))]
        let slides = ["XX 项目提案.pptx", "XX 年度销售复盘.ppt", "产品规划 - XX 二季度汇报.pptx"]
        for name in slides + ["XX PPT 讲稿.pdf", "XX 预算明细.xlsx", "其他汇报.pptx"] {
            try Data().write(to: files.appendingPathComponent(name))
        }
        let previewImage = files.appendingPathComponent("外文截图预览测试.png")
        let tinyRep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 8, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        try tinyRep.representation(using: .png, properties: [:])!.write(to: previewImage)
        let store = QuickToolsStore(defaults: defaults, workspace: workspace, cache: cache, loadApplications: { _ in apps })
        let panel = QuickToolsPanel()
        var settings = 0, requests: [QuickOperation] = []
        panel.execute = { operation, _ in requests.append(operation) }
        defer { panel.close(); store.stop() }
        func start() async throws -> QuickToolsWindow {
            let window = panel.prepare(store: store, screen: nil, settings: { settings += 1 }, failure: { fatalError($0) })
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.orderBack(nil)
            window.makeFirstResponder(window.input)
            try await wait { !store.catalogLoading }
            return window
        }
        func type(_ text: String) {
            guard let input = panel.window?.input else { fatalError("No search field") }
            input.stringValue = text
            input.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
            panel.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: input))
        }
        func key(_ code: UInt16, text: String = "", modifiers: NSEvent.ModifierFlags = [], repeatKey: Bool = false) {
            guard let window = panel.window else { fatalError("No window") }
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                       timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                       context: nil, characters: text, charactersIgnoringModifiers: text,
                                       isARepeat: repeatKey, keyCode: code)!
            window.sendEvent(event)
        }
        let window = try await start()
        let top = window.panelFrame.maxY
        check(!window.hasShadow, "禁用 WindowServer 矩形阴影，改用自定义圆角镂空阴影")
        check(panel.results.isEmpty && window.panelFrame.height == QuickToolsWindow.headerHeight && window.panelFrame.width == QuickToolsWindow.width,
              "空输入只显示加宽加大的 Alfred 风格输入框")
        try snapshot(window.panelSurface, name: "empty", appearance: .darkAqua)
        try checkTransparentCorners(window.contentView!, label: "空搜索窗深色")
        try snapshot(window.contentView!, name: "empty-shadow-dark", appearance: .darkAqua)
        try snapshot(window.panelSurface, name: "empty-light", appearance: .aqua)
        try checkTransparentCorners(window.contentView!, label: "空搜索窗浅色")
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView?.appearance = NSAppearance(named: .darkAqua)
        type("Co")
        check(panel.results.count >= 9 && panel.selected == 0, "默认首行（实际 \(panel.results.count) 项：\(panel.results.map(\.title))）")
        try await Task.sleep(for: .milliseconds(300))
        try snapshot(window.panelSurface, name: "launcher", appearance: .darkAqua)
        try checkTransparentCorners(window.contentView!, label: "结果窗深色")
        try snapshot(window.panelSurface, name: "launcher-light", appearance: .aqua)
        try checkTransparentCorners(window.contentView!, label: "结果窗浅色")
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView?.appearance = NSAppearance(named: .darkAqua)
        check(window.panelFrame.maxY == top, "结果增多时输入框位置不变")
        let lastRow = panel.results.count - 1
        for _ in 0..<lastRow { key(125) }
        check(panel.selected == lastRow && window.table.visibleRect.minY > 0, "方向键滚动到屏幕外结果")
        for _ in 0..<lastRow { key(126) }
        key(125)
        check(panel.selected == 1, "方向键选择下一行")
        key(126)
        check(panel.selected == 0, "方向键选择上一行")
        let second = panel.results[1].operation
        key(19, text: "2", modifiers: .command)
        try await wait { requests.count == 1 }
        check(requests[0] == second && panel.window == nil, "数字键立即选择")
        let quitWindow = try await start()
        type("quit")
        check(panel.results.first?.operation == .system(.quitAll), "UI 输入 quit 默认首项为 quitall")
        try await Task.sleep(for: .milliseconds(160))
        try snapshot(quitWindow.panelSurface, name: "quit-prefix", appearance: .darkAqua)
        key(125)
        key(48)
        check(quitWindow.input.stringValue == "quit ", "Tab 补全 quit 为应用筛选模式")
        type("hdjsq")
        check(panel.results.first?.title == "活动监视器", "UI 支持汉语拼音简拼匹配")
        try await Task.sleep(for: .milliseconds(160))
        try snapshot(quitWindow.panelSurface, name: "pinyin-search", appearance: .darkAqua)
        _ = try await start()
        type("Contacts")
        key(36)
        try await wait { requests.count == 2 }
        check(requests.last == .launch(apps[1].url), "应用回车")
        _ = try await start()
        type("quintbar")
        key(36)
        try await wait { requests.count == 3 }
        check(requests.last == .project(project), "项目回车")
        _ = try await start()
        type("quintbar")
        key(49)
        try await wait { requests.count == 4 }
        check(requests.last == .terminal(project), "项目空格")
        let fileWindow = try await start()
        guard let field = fileWindow.input.currentEditor() as? NSTextView else { fatalError("Missing file field") }
        key(42, text: "\\")
        check(field.string == "\\", "反斜杠直接进入文件搜索")
        field.insertText("xx", replacementRange: field.selectedRange())
        try await wait { !store.building && panel.results.count == 5 }
        key(49, text: " ")
        check(!fileWindow.previewing && field.string == "\\xx ", "有匹配结果时仍可插入空格")
        field.insertText("ppt", replacementRange: field.selectedRange())
        try await wait { panel.results.map(\.title) == slides }
        check(field.string == "\\xx ppt", "原生输入框保留完整查询")
        try await Task.sleep(for: .milliseconds(120))
        try snapshot(fileWindow.panelSurface, name: "file-search")
        type("\\使用")
        key(49, text: " ")
        check(!fileWindow.previewing && field.string == "\\使用 ", "快速输入时空格不会被排队预览")
        field.insertText("Quint txt", replacementRange: field.selectedRange())
        try await wait { panel.results.first?.operation == .reveal(document) }
        key(16, text: "y", modifiers: .command)
        check(fileWindow.previewing, "⌘Y 直接预览首行")
        key(16, text: "y", modifiers: .command)
        check(!fileWindow.previewing, "⌘Y 关闭预览")
        var prefs = store.preferences
        prefs.projectMode = .shared
        store.update(prefs)
        type("\\quintbar")
        try await wait { panel.results.first?.operation == .project(project) }
        key(49, text: " ")
        check(field.string == "\\quintbar " && panel.window != nil, "共享前缀时空格分词不会启动 iTerm")
        field.insertText("txt", replacementRange: field.selectedRange())
        try await wait { panel.results.map(\.operation) == [.reveal(document)] }
        prefs.projectMode = .direct
        store.update(prefs)
        type("\\not found")
        type("\\使用说明")
        try await wait { panel.results.first?.operation == .reveal(document) }
        key(125)
        key(49, text: " ")
        check(fileWindow.previewing && panel.window != nil, "方向键选中后空格显示 Quick Look")
        key(49)
        try await wait { !fileWindow.previewing && panel.results.count == 1 }
        var menuOpened = false
        panel.presentMenu = { menu, _, _ in
            check(menu.items.map(\.title) == ["打开", "快速预览", "在 Finder 中显示", "复制路径"], "右箭头提供文件操作菜单")
            menuOpened = true
            menu.performActionForItem(at: 1)
        }
        key(124)
        check(menuOpened, "关闭预览后右箭头仍能立即打开菜单")
        check(fileWindow.previewing, "菜单操作显示预览")
        key(53)
        check(!fileWindow.previewing && panel.window != nil, "Esc 从菜单预览返回搜索")
        type("\\外文截图预览测试")
        try await wait { panel.results.first?.operation == .reveal(previewImage) }
        key(16, text: "y", modifiers: .command)
        try await wait { fileWindow.previewing }
        var previewMenuTitles: [String] = []
        panel.presentMenu = { menu, _, _ in
            previewMenuTitles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
            if let translateIndex = menu.items.firstIndex(where: { $0.title == "翻译图片…" }) {
                menu.performActionForItem(at: translateIndex)
            }
        }
        let rightClickInPreview = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: NSPoint(x: fileWindow.frame.width / 2, y: QuickToolsWindow.shadowBottomInset + 120),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: fileWindow.windowNumber,
            context: nil,
            eventNumber: 9,
            clickCount: 1,
            pressure: 1
        )!
        fileWindow.sendEvent(rightClickInPreview)
        check(previewMenuTitles.first == "翻译图片…", "快速预览右键菜单置顶提供【翻译图片…】")
        check(previewMenuTitles.contains("关闭预览"), "快速预览右键菜单提供【关闭预览】")
        try await wait { requests.last == .builtinTool(.imageTranslation, [previewImage]) }
        let fileWindowAfterTranslate = try await start()
        type("\\说明")
        key(16, text: "y", modifiers: .command)
        try await wait { fileWindowAfterTranslate.previewing }
        key(49)
        type("\\使用 quint txt")
        key(36)
        try await wait { requests.count == 6 }
        check(requests.last == .reveal(document), "快速输入后回车仅定位当前文件")
        let commandWindow = try await start()
        type("restart")
        key(36, repeatKey: true)
        check(panel.confirmation == nil, "长按不会执行")
        key(36)
        check(panel.confirmation == .system(.restart), "显示二次确认")
        try snapshot(commandWindow.panelSurface, name: "confirmation", appearance: .darkAqua)
        key(36)
        check(requests.count == 6 && panel.confirmation != nil, "普通回车不能绕过确认")
        key(53)
        check(panel.confirmation == nil && panel.window != nil, "Esc 取消确认")
        key(36)
        key(36, modifiers: .command)
        try await wait { requests.count == 7 }
        check(requests.last == .system(.restart) && panel.window == nil, "确认后只交给模拟执行器一次")
        _ = try await start()
        key(43, text: ",", modifiers: .command)
        check(settings == 1 && panel.window == nil, "⌘, 打开设置")
        let inputWindow = try await start()
        guard let editor = inputWindow.input.currentEditor() as? NSTextView else { fatalError("Missing editor") }
        editor.insertText("quintbar", replacementRange: NSRange(location: 0, length: 0))
        check(panel.results.first?.operation == .project(project), "真实输入框编辑驱动搜索")
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: 0, length: 8))
        check(editor.hasMarkedText(), "模拟中文输入法组字")
        key(49, text: " ")
        check(panel.window != nil && requests.count == 7, "候选词期间空格不打开项目")
        editor.unmarkText()
        key(53)
        check(panel.window == nil, "Esc 退出")
        try await settingsSnapshots(store)
        print("PASS 原生搜索窗、键盘导航、数字键、文件预览、模拟执行与确认")
    }

    static func settingsSnapshots(_ store: QuickToolsStore) async throws {
        func findSegment(in view: NSView) -> NSSegmentedControl? {
            if let segment = view as? NSSegmentedControl { return segment }
            return view.subviews.compactMap { findSegment(in: $0) }.first
        }
        store.setFolders([])
        for width in [770.0, 532.0] {
            let rootView = VStack(alignment: .leading, spacing: 16) {
                QuickToolsSettingsView(store: store, show: {}) {
                    SettingsRow(title: "全局快捷键", caption: "在任意应用中呼出或收起搜索框", symbol: "keyboard") {
                        ShortcutRecorder(chord: .constant(nil)).frame(width: 170)
                    }
                }
            }.padding(18).frame(width: width).fixedSize(horizontal: false, vertical: true)
                .background(Color(nsColor: .windowBackgroundColor))
            let root = NSHostingView(rootView: rootView)
            let window = NSWindow(contentRect: NSRect(x: -9100, y: -9000, width: width, height: 620),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = root
            window.appearance = NSAppearance(named: width > 600 ? .aqua : .darkAqua)
            window.orderBack(nil)
            defer { window.orderOut(nil); window.close() }
            for tab in 0...1 {
                try await Task.sleep(for: .milliseconds(180))
                root.layoutSubtreeIfNeeded()
                window.setContentSize(root.fittingSize)
                try snapshot(root, name: "settings-\(Int(width))-\(tab)")
                if tab == 0 {
                    let picker = findSegment(in: root)!
                    picker.selectedSegment = 1
                    check(picker.sendAction(picker.action, to: picker.target), "切换系统指令页")
                }
            }
        }
    }
}
