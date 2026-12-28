import AppKit
import SwiftUI

private struct WorkbenchSection: Identifiable {
    let id: String
    let title: String
    let icon: String
    let pages: [ToolPage]

    static let all: [WorkbenchSection] = [
        .init(id: "capture", title: "截图与录屏", icon: "camera.viewfinder", pages: [.screenshots, .recording, .ocr]),
        .init(id: "media", title: "图片与 PDF", icon: "photo.on.rectangle.angled", pages: [.imageTools, .imageTranslation, .pdfTools]),
        .init(id: "launch", title: "效率启动", icon: "magnifyingglass.circle", pages: [.quickTools, .keyLauncher, .clipboard]),
        .init(id: "input", title: "输入与手势", icon: "keyboard", pages: [.keyboard, .gestures, .selection, .shortcuts]),
        .init(id: "workspace", title: "窗口与显示", icon: "macwindow.on.rectangle", pages: [.windowGather, .display, .menuBar]),
        .init(id: "files", title: "文件与应用", icon: "folder", pages: [.finder, .appUninstaller]),
        .init(id: "device", title: "设备与电源", icon: "cpu", pages: [.fans, .power, .interconnect])
    ]

    static func containing(_ page: ToolPage) -> WorkbenchSection? {
        all.first { $0.pages.contains(page) }
    }
}

private extension ToolPage {
    var shortTitle: String {
        switch self {
        case .screenshots: "截图"
        case .recording: "录屏"
        case .ocr: "取字"
        case .imageTools: "图片压缩"
        case .imageTranslation: "图片翻译"
        case .pdfTools: "PDF"
        case .quickTools: "快捷工具"
        case .keyLauncher: "键位直达"
        case .clipboard: "剪贴板"
        case .keyboard: "键盘"
        case .gestures: "手势"
        case .selection: "划词"
        case .shortcuts: "快捷键查询"
        case .windowGather: "窗口汇聚"
        case .display: "显示器"
        case .menuBar: "菜单栏"
        case .finder: "Finder"
        case .appUninstaller: "应用卸载"
        case .fans: "监控与风扇"
        case .power: "电源与休眠"
        case .interconnect: "设备互联"
        default: title
        }
    }

    var hasSettingsHero: Bool {
        switch self {
        case .screenshots, .recording, .ocr, .imageTools, .imageTranslation, .pdfTools,
             .clipboard, .keyLauncher, .display, .appUninstaller, .interconnect:
            true
        default:
            false
        }
    }

    var conciseSummary: String {
        switch self {
        case .overview: ""
        case .settings: "快捷键、启动项、插件与配置"
        case .quickTools: "搜索应用、文件与系统指令"
        case .keyLauncher: "按物理键位快速启动应用或动作"
        case .clipboard: "本机加密保存近期复制记录"
        case .windowGather: "跨桌面汇聚、平铺与工作区模板"
        case .display: "多屏亮度、夜览、缩放与刷新率"
        case .menuBar: "收纳并找回被遮挡的菜单栏应用"
        case .gestures: "为触控板多指手势绑定快捷键"
        case .keyboard: "按设备改键或编排多步按键"
        case .shortcuts: "查询组合键归属与冲突"
        case .finder: "定制 Finder 右键菜单与文件操作"
        case .pdfTools: "离线压缩、合并、提取与旋转 PDF"
        case .appUninstaller: "查看占用并安全移入废纸篓"
        case .selection: "划词动作与浮层样式"
        case .screenshots: "框选、标注与快速交付"
        case .recording: "区域录屏与快速裁剪"
        case .ocr: "框选屏幕区域离线识别文字"
        case .imageTranslation: "识别图片外文并原位回填译文"
        case .imageTools: "离线批量压缩图片与转换格式"
        case .fans: "系统负载、温度与风扇转速"
        case .power: "出行休眠与服务器常驻切换"
        case .interconnect: "配合通用控制保持连接与联动亮屏"
        }
    }
}

struct ControlCenter: View {
    @ObservedObject var model: ToolModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionRail
    @AppStorage("plugins.sidebar.collapsed") private var pluginsCollapsed = false

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var activeSection: WorkbenchSection? {
        guard model.activePlugin == nil else { return nil }
        return WorkbenchSection.containing(model.page)
    }

    var body: some View {
        HStack(spacing: 12) {
            sidebar
            VStack(spacing: 10) {
                workspaceHeader
                workspaceContent
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 12)
        .background { WorkbenchBackdrop().ignoresSafeArea() }
        .tint(WorkbenchColors.accent(for: scheme))
        .environment(\.highlightedShortcut, model.highlightedShortcut)
        .sheet(isPresented: $model.showingPluginManager) { PluginManager(model: model) }
        .sheet(isPresented: $model.showingPermissions) { PermissionPanel(model: model) }
        .sheet(isPresented: $model.showingVersionHistory) { VersionUpdatePanel(updater: model.onlineUpdater, version: model.version) }
        .alert("QuintBar", isPresented: Binding(get: { model.feedback != nil }, set: { if !$0 { model.feedback = nil } })) {
            Button("好") { model.feedback = nil }
        } message: { Text(model.feedback ?? "") }
        .background { navigationShortcuts }
    }

    private var navigationShortcuts: some View {
        ZStack {
            Button("") { model.navigate(.builtin(.overview)) }
                .keyboardShortcut("0", modifiers: .command)
            ForEach(Array(WorkbenchSection.all.enumerated()), id: \.element.id) { index, section in
                if let digit = String(index + 1).first {
                    Button("") {
                        if !section.pages.contains(model.page) || model.activePlugin != nil {
                            model.navigate(.builtin(section.pages[0]))
                        }
                    }
                    .keyboardShortcut(KeyEquivalent(digit), modifiers: .command)
                }
            }
            Button("") { model.navigate(.builtin(.settings)) }
                .keyboardShortcut(",", modifiers: .command)
            Button("") { stepSubTab(delta: -1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
            Button("") { stepSubTab(delta: 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
        }
        .labelsHidden()
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func stepSubTab(delta: Int) {
        guard let section = activeSection, section.pages.count > 1,
              let currentIndex = section.pages.firstIndex(of: model.page) else { return }
        let nextIndex = (currentIndex + delta + section.pages.count) % section.pages.count
        let target = section.pages[nextIndex]
        if target == .shortcuts { model.query(nil) } else { model.navigate(.builtin(target)) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Brand.mark(size: 36)).accessibilityHidden(true)
                Text("QuintBar").font(.system(size: 19, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)
            .padding(.bottom, 14)

            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        navButton(.builtin(.overview), title: "工作台", icon: "square.grid.2x2", isSelected: model.activePlugin == nil && model.page == .overview)
                            .id("builtin-overview")

                        ForEach(WorkbenchSection.all) { section in
                            let selected = model.activePlugin == nil && section.pages.contains(model.page)
                            navButton(.builtin(section.pages[0]), title: section.title, icon: section.icon, isSelected: selected, sectionID: section.id) {
                                if !selected {
                                    model.navigate(.builtin(section.pages[0]))
                                }
                            }
                        }

                        if !model.plugins.enabled.isEmpty {
                            Divider().padding(.vertical, 6).padding(.horizontal, 8)
                            pluginGroup
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .quintbarOnChange(of: model.plugins.enabled.map(\.id)) { old, new in
                    if new.contains(where: { !old.contains($0) }) { reader.scrollTo("builtin-overview") }
                }
                .quintbarOnChange(of: model.route) { _, route in
                    if case .plugin = route {
                        pluginsCollapsed = false
                        reader.scrollTo("builtin-overview")
                    }
                }
            }

            Spacer(minLength: 8)
            Divider().padding(.vertical, 8)
            HStack(spacing: 0) {
                navButton(.builtin(.settings), title: "通用设置", icon: "gearshape", isSelected: model.activePlugin == nil && model.page == .settings)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                WorkbenchVersionButton(version: model.version, updater: model.onlineUpdater) {
                    model.showingVersionHistory = true
                }
            }
            HStack(spacing: 8) {
                Text("外观").font(.callout).workbenchSecondaryText()
                Spacer(minLength: 4)
                AppearancePicker().frame(width: 102)
            }
            .padding(.horizontal, 8).padding(.top, 9)
        }
        .padding(12)
        .frame(width: 194)
        .modifier(WorkbenchSurface(radius: 22, tint: accent.opacity(0.05)))
    }

    private var pluginGroup: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button { pluginsCollapsed.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: pluginsCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                        Text("插件").font(.system(size: 11.5, weight: .semibold))
                        Text(String(model.plugins.enabled.count)).font(.caption.monospacedDigit())
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).workbenchSecondaryText()
                .help(pluginsCollapsed ? "展开插件" : "收起插件")
                Button { model.showingPluginManager = true } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 22, height: 20)
                }
                .buttonStyle(.plain).workbenchSecondaryText()
                .accessibilityLabel("插件管理").help("管理全部插件")
            }
            .padding(.horizontal, 8)
            if !pluginsCollapsed {
                ForEach(model.plugins.sidebarItems(active: model.activePlugin)) { plugin in
                    navButton(.plugin(plugin.id), title: plugin.manifest.name, icon: plugin.symbol, isSelected: model.route == .plugin(plugin.id))
                }
            }
        }
    }

    private var workspaceHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.activePlugin?.manifest.name ?? activeSection?.title ?? model.page.title)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                        .lineLimit(1)
                    if let plugin = model.activePlugin {
                        Text("自定义插件 · " + plugin.id).font(.callout).workbenchSecondaryText().lineLimit(1)
                    } else if model.page != .overview && (activeSection?.pages.count ?? 0) <= 1 && !model.page.hasSettingsHero {
                        Text(model.page.conciseSummary).font(.callout).workbenchSecondaryText().lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                headerTrailingControls
            }

            if let section = activeSection, section.pages.count > 1 {
                sectionTabBar(section)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, activeSection.map { $0.pages.count > 1 } == true ? 2 : 6)
    }

    @ViewBuilder
    private var headerTrailingControls: some View {
        if model.page == .keyboard && model.activePlugin == nil {
            HStack(spacing: 6) {
                Text(model.keyboard.enabled ? "已启用" : "已停用")
                    .font(.caption.weight(.medium))
                    .workbenchSecondaryText()
                KeyboardEnableToggle(controller: model.keyboard)
            }
        } else if model.activePlugin == nil && ((model.page == .gestures && QuintBarCapabilities.isGesturesBuilt) || model.page == .selection) {
            let page = model.page
            let enabled = page == .gestures ? model.wantsGestures : model.wantsSelection
            HStack(spacing: 6) {
                Text(enabled ? "已启用" : "已停用")
                    .font(.caption.weight(.medium))
                    .workbenchSecondaryText()
                Toggle("启用" + page.title, isOn: Binding(
                    get: { page == .gestures ? model.wantsGestures : model.wantsSelection },
                    set: { model.enable(page, $0) }
                ))
                .labelsHidden().toggleStyle(.switch)
            }
        } else if model.activePlugin == nil && model.page == .overview {
            Button {
                model.refresh()
                model.showingPermissions = true
            } label: {
                HStack(spacing: 10) {
                    permissionStatus(model.permissionStatus.capture, granted: model.screenAllowed)
                    Divider().frame(height: 12)
                    permissionStatus(model.permissionStatus.accessibility, granted: model.trusted)
                }
                .padding(.horizontal, 11).padding(.vertical, 5)
                .background(.primary.opacity(0.05), in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(WorkbenchPress())
            .help("权限与签名")
            .accessibilityLabel("权限与签名，" + model.permissionStatus.capture + "，" + model.permissionStatus.accessibility)
        }
        Button { model.showActions?() } label: {
            Label("快捷操作", systemImage: "command").font(.callout.weight(.medium))
        }
        .workbenchSecondaryButton()
        .controlSize(.small)
        .keyboardShortcut("k", modifiers: .command)
        .help("搜索操作（⌘K）")
    }

    private func sectionTabBar(_ section: WorkbenchSection) -> some View {
        HStack(spacing: 4) {
            ForEach(section.pages) { page in
                let selected = model.page == page
                Button {
                    if page == .shortcuts { model.query(nil) } else { model.navigate(.builtin(page)) }
                } label: {
                    Text(page.shortTitle)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .foregroundStyle(selected ? accent : Color.primary.opacity(0.76))
                        .background {
                            if selected {
                                Capsule().fill(accent.opacity(scheme == .dark ? 0.22 : 0.13))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 0)
        }
        .padding(3)
        .background(Color.primary.opacity(0.045), in: Capsule())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func permissionStatus(_ text: String, granted: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: granted ? "checkmark.circle.fill" : "lock.circle")
            Text(text).lineLimit(1)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(granted ? WorkbenchColors.success(for: scheme) : WorkbenchColors.attention(for: scheme))
        .fixedSize()
    }

    private var workspaceContent: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Group {
            if let plugin = model.activePlugin {
                PluginPage(item: plugin, library: model.plugins).id(plugin.digest)
            } else if model.page == .shortcuts {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsCard {
                        HStack(spacing: 0) {
                            ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "当前应用速查",
                                                 caption: "呼出前台应用的快捷键浮窗",
                                                 symbol: "command.square", command: .showFrontAppShortcuts)
                            Button { model.onShowFrontAppShortcuts?() } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                                .workbenchSecondaryButton()
                                .controlSize(.small)
                                .padding(.trailing, 16)
                        }
                    }
                    ShortcutInspectorView(initialChord: model.querySeed, openLocalSettings: model.revealShortcut)
                        .id(model.querySeed)
                }
                .padding(18).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) { pageContents }
                            .frame(maxWidth: 880, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 20).padding(.vertical, 18)
                    }
                    .task(id: model.highlightedShortcut) {
                        guard let key = model.highlightedShortcut else { return }
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        reader.scrollTo(key, anchor: .center)
                    }
                }.id(model.page)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { shape.fill(Color(nsColor: .windowBackgroundColor)) }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.10)).allowsHitTesting(false) }
    }

    private func navButton(
        _ destination: WorkbenchRoute,
        title: String,
        icon: String,
        isSelected: Bool,
        sectionID: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        Button {
            if let action {
                action()
            } else if destination == .builtin(.shortcuts) {
                model.query(nil)
            } else {
                model.navigate(destination)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13.5, weight: .medium)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: isSelected ? .semibold : .medium)).lineLimit(1)
                if let sectionID {
                    Spacer(minLength: 0)
                    sectionActivityDot(for: sectionID)
                }
            }
            .padding(.leading, 10).padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 32)
            .background {
                if isSelected {
                    Capsule().fill(accent.opacity(scheme == .dark ? 0.22 : 0.12))
                        .matchedGeometryEffect(id: "rail", in: selectionRail)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isSelected)
            .foregroundStyle(isSelected ? accent : .primary.opacity(0.88))
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkbenchPress())
        .help(title)
    }

    @ViewBuilder
    private func sectionActivityDot(for sectionID: String) -> some View {
        switch sectionID {
        case "launch":
            LaunchActivityDot(clipboard: model.clipboard)
        case "input":
            InputActivityDot(model: model, keyboard: model.keyboard)
        case "device":
            DeviceActivityDot(crossScreen: model.crossScreen, powerSleep: model.powerSleep)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var pageContents: some View {
        switch model.page {
        case .overview:
            WorkbenchHome(model: model)
        case .quickTools:
            QuickToolsSettingsView(store: model.quickTools, show: { _ = model.dispatch(.quickTools, source: .menu) }) {
                ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "全局快捷键",
                                     caption: "在任意应用中呼出搜索框", symbol: "keyboard", command: .quickTools)
            }
        case .keyLauncher:
            KeyLauncherSettingsView(
                controller: model.keyLauncher,
                shortcutRow: AnyView(
                    ToolCommandHotKeyRow(
                        hotKeys: model.toolCommandHotKeys,
                        title: "呼出键位直达",
                        caption: "弹出键帽图，再按单键启动应用或动作",
                        symbol: "square.grid.3x2",
                        command: .keyLauncher
                    )
                )
            )
        case .clipboard:
            ClipboardSettingsView(
                controller: model.clipboard,
                shortcutDisplay: model.toolCommandHotKeys.bindings.first { $0.command == .clipboardHistory }?.chord.displayName,
                shortcutRow: AnyView(
                    ToolCommandHotKeyRow(
                        hotKeys: model.toolCommandHotKeys,
                        title: "打开剪贴板历史",
                        caption: "在任意应用中呼出或收起历史浮窗",
                        symbol: "doc.on.clipboard",
                        command: .clipboardHistory
                    )
                )
            )
        case .settings:
            SettingsCard(title: "快捷操作", caption: "工作台内按 ⌘K 搜索；设置全局键后可从其他应用直接呼出。") {
                SettingsRow(title: "全局快捷键", symbol: "command.square") {
                    HStack(spacing: 6) {
                        if model.actionsKey != nil { Button("清除") { model.setActionsKey(nil) }.workbenchSecondaryButton().controlSize(.small) }
                        ShortcutRecorder(chord: Binding(get: { model.actionsKey }, set: model.setActionsKey))
                    }
                }.shortcutDestination("actions.shortcut")
                if let issue = model.actionKeyError { SettingsNotice(text: issue, tone: WorkbenchColors.attention(for: scheme)) }
                SettingsDivider()
                SettingsRow(title: "晃动鼠标打开快捷菜单", caption: "松开按键后 4 秒内往返晃动 6 次呼出菜单。",
                            symbol: "computermouse") {
                    Toggle("晃动鼠标打开快捷菜单", isOn: $model.pointerShakeMenuEnabled)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                SettingsDivider()
                ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "打开暂存架",
                                     caption: "在任意应用中呼出或收起暂存架",
                                     symbol: "tray.full", command: .openShelf)
            }
            SettingsCard {
                SettingsRow(title: "登录时启动", caption: model.loginStatus == .requiresApproval ? "等待系统批准" : nil,
                            symbol: "power") {
                    Toggle("登录时启动", isOn: Binding(
                        get: { [.enabled, .requiresApproval].contains(model.loginStatus) },
                        set: model.changeLogin))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
            }
            PluginSettings(model: model)
            WorkbenchPreferences()
            ConfigurationMigrationView(model: model)
            BuildCompatibilityCard()
        case .windowGather:
            WindowGatherView(controller: model.windowGather, trusted: model.trusted, authorize: model.requestAccessibility)
            WorkspaceHotKeysCard(hotKeys: model.toolCommandHotKeys, windowGather: model.windowGather)
        case .display:
            DisplaySettingsView(
                controller: model.displayModes,
                shortcutSection: AnyView(
                    VStack(spacing: 0) {
                        ToolCommandHotKeyRow(
                            hotKeys: model.toolCommandHotKeys,
                            title: "当前屏幕亮度 +",
                            caption: "提高指针所在显示器亮度",
                            symbol: "sun.max.fill",
                            command: .displayBrightnessUp
                        )
                        SettingsDivider()
                        ToolCommandHotKeyRow(
                            hotKeys: model.toolCommandHotKeys,
                            title: "当前屏幕亮度 -",
                            caption: "降低指针所在显示器亮度",
                            symbol: "sun.min.fill",
                            command: .displayBrightnessDown
                        )
                        SettingsDivider()
                        ToolCommandHotKeyRow(
                            hotKeys: model.toolCommandHotKeys,
                            title: "切换夜览",
                            caption: "开关系统夜览或暖色护眼",
                            symbol: "moon.stars.fill",
                            command: .toggleNightShift
                        )
                    }
                )
            )
        case .menuBar:
            MenuBarSettingsView(preferences: model.menuBarPreferences, trusted: model.trusted,
                                authorize: model.requestAccessibility, preview: { model.previewMenuBar?($0) })
            SettingsCard(title: "全局快捷键") {
                ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: MenuBarLabels.feature,
                                     caption: "在任意应用中展开或收起图标面板", symbol: "menubar.rectangle",
                                     command: .toggleMenuBar)
            }
        case .keyboard:
            if model.trusted && model.keyboard.enabled && model.hasDuplicateInstance {
                SettingsNotice(
                    text: "检测到多个 QuintBar 同时运行，改键可能被执行两次。请退出多余副本。",
                    tone: WorkbenchColors.attention(for: scheme),
                    symbol: "exclamationmark.triangle.fill"
                )
            }
            KeyboardSettingsView(controller: model.keyboard, authorize: model.requestAccessibility)
        case .gestures:
            if QuintBarCapabilities.isGesturesBuilt {
                let gestureStatus = model.status(for: .gestures)
                let gestureReady = gestureStatus.hasPrefix("已启用") || gestureStatus.hasPrefix("手势测试中")
                let gestureTone: Color = !model.wantsGestures ? .secondary
                    : (gestureReady ? WorkbenchColors.success(for: scheme) : WorkbenchColors.attention(for: scheme))
                SettingsCard {
                    SettingsRow(title: "触控板手势测试", caption: "实时检测多指轻点与滑动识别状态", symbol: "hand.tap") {
                        Button { model.showTest() } label: { Label("测试手势", systemImage: "hand.tap") }
                            .workbenchSecondaryButton()
                            .controlSize(.small)
                    }
                    SettingsDivider()
                    HStack(spacing: 8) {
                        Circle().fill(gestureTone).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text("识别状态").font(.callout.weight(.medium))
                        Text(gestureStatus).font(.callout).foregroundStyle(gestureReady || !model.wantsGestures ? Color.secondary : gestureTone)
                        Spacer()
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                SettingsCard {
                    VStack(alignment: .leading, spacing: 8) {
                        GestureBindingsView(adoption: $model.pendingGestureAdoption)
                        Text("TipTap（双指·左侧/右侧轻点）：一指按住触控板，另一指在其左侧或右侧轻点。通过通用控制跨机操作时，保持「设备互联」连通即可自动复用主控端触控板。")
                            .font(.caption)
                            .workbenchSecondaryText()
                    }
                    .padding(16)
                }
                if let last = model.lastGestureAction {
                    SettingsCard {
                        HStack(spacing: 10) {
                            Text("最近触发").font(.callout.weight(.medium)).workbenchSecondaryText()
                            Spacer(minLength: 8)
                            Text(last).font(.callout).lineLimit(2).multilineTextAlignment(.trailing)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
                permissionBar
            } else {
                QuintBarDisabledFeatureView(feature: .gestures)
            }
        case .finder:
            if QuintBarCapabilities.isFinderBuilt {
                if model.hasDuplicateInstance {
                    SettingsNotice(
                        text: "检测到多个 QuintBar 同时运行，可能引起扩展冲突，请只保留一份安装。",
                        tone: WorkbenchColors.attention(for: scheme),
                        symbol: "exclamationmark.triangle.fill"
                    )
                }
                SettingsCard(title: "Finder 集成") {
                    if !model.finderEnabled {
                        SettingsRow(title: "Finder 右键扩展尚未启用", caption: "启用后即可在右键菜单使用下列操作。", symbol: "exclamationmark.triangle.fill") {
                            HStack(spacing: 8) {
                                Button("启用", action: model.enableFinderExtension)
                                    .workbenchActionButton(primary: true)
                                    .controlSize(.small)
                                Button("扩展管理", action: model.openFinderSettings)
                                    .workbenchSecondaryButton()
                                    .controlSize(.small)
                            }
                        }
                    } else {
                        SettingsRow(title: "右键扩展", caption: model.status(for: .finder), symbol: "checkmark.circle.fill") {
                            Button("管理扩展", action: model.openFinderSettings)
                                .workbenchSecondaryButton()
                                .controlSize(.small)
                        }
                        SettingsDivider()
                        SettingsRow(title: "工具栏按钮", caption: model.finderToolbarPinned ? "已加入工具栏" : "尚未加入工具栏", symbol: "menubar.arrow.up.rectangle") {
                            if !model.finderToolbarPinned {
                                Button("添加到工具栏") { model.addFinderToolbarButton(force: true) }
                                    .workbenchSecondaryButton()
                                    .controlSize(.small)
                            }
                        }
                    }
                    if let msg = model.finderActivationMessage {
                        SettingsDivider()
                        Text(msg).font(.caption).workbenchSecondaryText()
                            .padding(.horizontal, 16).padding(.vertical, 8)
                    }
                }
                FinderMenuSettingsView()
                FinderTransferHistoryView()
            } else {
                QuintBarDisabledFeatureView(feature: .finder)
            }
        case .selection:
            SettingsCard {
                SelectionSettingsView(lastResult: model.lastSelectionResult).padding(16)
            }
            permissionBar
        case .screenshots:
            ScreenshotSettingsView(tool: model.screenshots, inspect: model.query, openShelf: { model.onOpenShelf?() },
                                   extraShortcuts: AnyView(
                                    VStack(spacing: 0) {
                                        ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "滚动长截图",
                                                             symbol: "rectangle.expand.vertical", command: .scrollCapture)
                                        SettingsDivider()
                                        ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "重复上次选区",
                                                             symbol: "arrow.counterclockwise", command: .repeatCapture)
                                    }))
        case .recording:
            RecordingSettingsView(tool: model.screenshots, inspect: model.query)
        case .ocr:
            OCRSettingsView(tool: model.screenshots, hotKeys: model.toolCommandHotKeys, inspect: model.query)
        case .imageTranslation:
            ImageTranslationView(
                controller: model.imageTranslation,
                shortcutRow: AnyView(
                    ToolCommandHotKeyRow(
                        hotKeys: model.toolCommandHotKeys,
                        title: "框选图片翻译",
                        caption: "在任意窗口上方框选外文图片并译为中文",
                        symbol: "character.bubble",
                        command: .translateImage
                    )
                )
            )
        case .imageTools:
            ImageToolsView(controller: model.imageTools)
        case .pdfTools:
            PDFToolsView(controller: model.pdfTools)
        case .appUninstaller:
            AppUninstallerView(controller: model.appUninstaller)
        case .fans:
            MonitorSettingsView(controls: model.monitorControls, menuBar: model.menuBarPreferences)
        case .power: PowerSleepView(controller: model.powerSleep)
        case .interconnect: CrossScreenSettingsView(controller: model.crossScreen)
        case .shortcuts: EmptyView()
        }
    }

    private var permissionBar: some View {
        HStack(spacing: 10) {
            Image(systemName: model.trusted ? "checkmark.shield" : "lock.shield").foregroundStyle(accent)
            Text(model.trusted ? "辅助功能已授权" : "辅助功能待授权").font(.callout)
            Spacer()
            Button("查看权限") { model.refresh(); model.showingPermissions = true }
                .workbenchSecondaryButton()
                .controlSize(.small)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

private struct WorkbenchVersionButton: View {
    let version: String
    @ObservedObject var updater: OnlineUpdateController
    let show: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let hasUpdate = updater.phase.hasNewVersion
        Button(action: show) {
            ZStack(alignment: .topTrailing) {
                Text("v" + version)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.85)
                    .workbenchSecondaryText()
                    .frame(width: 48, height: 32, alignment: .trailing)
                    .offset(y: hasUpdate ? 6 : 0)
                if hasUpdate {
                    Text("new")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(WorkbenchColors.accent(for: scheme), in: Capsule())
                }
            }
            .padding(.trailing, 7).padding(.leading, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkbenchPress())
        .help("版本与更新")
        .accessibilityLabel("版本与更新，v" + version)
        .accessibilityValue(hasUpdate ? "有新版本" : "")
    }
}

private struct LaunchActivityDot: View {
    @ObservedObject var clipboard: ClipboardController
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if clipboard.settings.enabled && !clipboard.isPaused {
            Circle().fill(WorkbenchColors.success(for: scheme)).frame(width: 5, height: 5).accessibilityHidden(true)
        }
    }
}

private struct InputActivityDot: View {
    @ObservedObject var model: ToolModel
    @ObservedObject var keyboard: KeyboardController
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if keyboard.running || model.wantsGestures || model.wantsSelection {
            Circle().fill(WorkbenchColors.success(for: scheme)).frame(width: 5, height: 5).accessibilityHidden(true)
        }
    }
}

private struct DeviceActivityDot: View {
    @ObservedObject var crossScreen: CrossScreenLinkController
    @ObservedObject var powerSleep: PowerSleepController
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if crossScreen.snapshot.enabled || powerSleep.mode == .serverAwake {
            Circle().fill(WorkbenchColors.success(for: scheme)).frame(width: 5, height: 5).accessibilityHidden(true)
        }
    }
}

private struct BuildCompatibilityCard: View {
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false

    var body: some View {
        SettingsCard(
            title: "诊断与运行环境",
            caption: "\(QuintBarCapabilities.runtimeOSLabel) · 最低支持 \(QuintBarCapabilities.minimumSystemLabel)"
        ) {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(QuintBarCapabilities.diagnosticRows.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { SettingsDivider() }
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item.active ? "checkmark.circle.fill" : "minus.circle")
                                .foregroundStyle(item.active ? WorkbenchColors.success(for: scheme) : .secondary)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(item.title).font(.callout.weight(.medium))
                                    Spacer()
                                    Text(item.status).font(.caption.monospacedDigit()).workbenchSecondaryText()
                                }
                                Text(item.detail).font(.caption).workbenchSecondaryText()
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
                .padding(.top, 4)
            } label: {
                Text(expanded ? "收起模块状态" : "查看模块兼容状态")
                    .font(.callout)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}
