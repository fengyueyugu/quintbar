import AppKit
import SwiftUI

private extension ToolPage {
    var summary: String {
        switch self {
        case .overview: ""
        case .settings: "快捷操作、启动选项、用户插件与可携带配置。"
        case .quickTools: "搜索应用、文件和项目，或直接执行系统指令。"
        case .keyLauncher: "在可视化物理键帽图上绑定常用应用与高频内置动作，支持呼出浮窗单键启动与修饰键免弹窗直达。"
        case .clipboard: "在本机加密保留最近复制的文本、图片与文件引用，跳过密码管理器，支持搜索与可选自动粘贴。"
        case .windowGather: "把应用汇聚到不同桌面，按布局平铺或在顶部浮动栏切换。"
        case .display: "按显示器硬件指纹独立记忆亮度、夜晚护眼、HiDPI 清晰缩放与刷新率，切换显示模式内置 15 秒超时自动回滚。"
        case .menuBar: "按显示器管理被遮挡的用户应用，自动过滤系统图标。"
        case .gestures: "为触控板手势绑定快捷键，按应用分别生效。"
        case .keyboard: "为不同键盘改键，或用一个按键执行多步操作。"
        case .shortcuts: "查询任意组合键的归属与冲突，或打开当前应用速查。"
        case .finder: "把文件操作放进 Finder 的上下文菜单。"
        case .pdfTools: "纯离线流式压缩 PDF、自动克隆书签目录并预检数字签名风险，支持合并、按页提取与旋转。"
        case .appUninstaller: "查看本机应用体积与最近使用时间，核对精确 Bundle ID 关联数据后安全移入废纸篓。"
        case .selection: "选择划词方向、工具栏外观和文本操作。"
        case .screenshots: "框选、标注与交付截图。"
        case .recording: "区域录制视频，结束后拖拽剪辑。"
        case .ocr: "框选屏幕区域，离线识别文字。"
        case .imageTranslation: "识别图片上的外文段落，通过 Apple 原生离线翻译或本机 oMLX 将中文覆盖回原图版面。"
        case .imageTools: "本机离线批量压缩图片与转换格式，默认剥离 GPS 并输出独立副本。"
        case .fans: "查看网络、CPU、内存、磁盘与温度，管理风扇转速。"
        case .power: "在出行休眠与服务器常驻间一键切换，体检阻止休眠应用并支持远程防偷窥黑屏与合盖常驻。"
        case .interconnect: "基于系统原生「通用控制」的 BLE 防断联保活、雷雳自动发现亮屏联动，以及主控端一键断开/恢复（无钥匙串弹窗）。"
        }
    }
}

struct ControlCenter: View {
    @ObservedObject var model: ToolModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionRail
    @AppStorage("plugins.sidebar.collapsed") private var pluginsCollapsed = false

    private let groups: [(String, [ToolPage])] = [
        ("捕获与识别", [.screenshots, .recording, .ocr, .imageTranslation, .imageTools]),
        ("输入", [.quickTools, .keyLauncher, .clipboard, .gestures, .keyboard, .shortcuts, .selection]),
        ("窗口与桌面", [.windowGather, .display, .menuBar]),
        ("文件与设备", [.interconnect, .finder, .pdfTools, .appUninstaller, .fans, .power])
    ]
    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        HStack(spacing: 12) {
            sidebar
            VStack(spacing: 10) {
                workspaceHeader
                workspaceContent
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 12).padding(.top, 5).padding(.bottom, 12)
        .background { WorkbenchBackdrop().ignoresSafeArea() }
        .tint(WorkbenchColors.controlTint(for: scheme))
        .environment(\.highlightedShortcut, model.highlightedShortcut)
        .sheet(isPresented: $model.showingPluginManager) { PluginManager(model: model) }
        .sheet(isPresented: $model.showingPermissions) { PermissionPanel(model: model) }
        .sheet(isPresented: $model.showingVersionHistory) { VersionUpdatePanel(updater: model.onlineUpdater, version: model.version) }
        .alert("QuintBar", isPresented: Binding(get: { model.feedback != nil }, set: { if !$0 { model.feedback = nil } })) {
            Button("好") { model.feedback = nil }
        } message: { Text(model.feedback ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: Brand.mark(size: 43)).accessibilityHidden(true)
                Text("QuintBar").font(.system(size: 22, weight: .semibold, design: .rounded))
            }.padding(.leading, 6).padding(.bottom, 10)
            ScrollViewReader { reader in
                ScrollView {
                    nav(.overview).id("builtin-overview")
                    if !model.plugins.enabled.isEmpty { pluginGroup }
                    ForEach(groups, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.0).font(.system(size: 11.5, weight: .semibold)).workbenchSecondaryText()
                                .padding(.leading, 12)
                            ForEach(group.1) { nav($0) }
                        }.padding(.top, 6)
                    }
                }.scrollIndicators(.automatic)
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
            Divider().padding(.vertical, 8)
            HStack(spacing: 2) {
                nav(.settings)
                WorkbenchVersionButton(version: model.version, updater: model.onlineUpdater) {
                    model.showingVersionHistory = true
                }
            }
            HStack(spacing: 8) {
                Text("外观").font(.callout)
                Spacer(minLength: 4)
                AppearancePicker().frame(width: 104)
            }
            .padding(.horizontal, 7).padding(.top, 10)
        }
        .padding(12).frame(width: 190)
        .modifier(WorkbenchSurface(radius: 24, tint: accent.opacity(0.06)))
    }

    private var pluginGroup: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Button {
                    pluginsCollapsed.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: pluginsCollapsed ? "chevron.right" : "chevron.down")
                            .font(.system(size: 9, weight: .semibold)).frame(width: 10)
                        Text("用户自定义").font(.system(size: 11.5, weight: .semibold))
                        Text(String(model.plugins.enabled.count)).font(.caption.monospacedDigit())
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).workbenchSecondaryText()
                .help(pluginsCollapsed ? "展开用户自定义" : "收起用户自定义")
                Button { model.showingPluginManager = true } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 22, height: 20)
                }
                .buttonStyle(.plain).workbenchSecondaryText()
                .accessibilityLabel("插件管理").help("管理全部插件")
            }.padding(.horizontal, 8)
            if !pluginsCollapsed {
                ForEach(model.plugins.sidebarItems(active: model.activePlugin)) { plugin in
                    navButton(.plugin(plugin.id), title: plugin.manifest.name, icon: plugin.symbol)
                }
            }
        }.padding(.top, 6)
    }

    private var workspaceHeader: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.activePlugin?.manifest.name ?? model.page.title)
                    .font(.system(size: 23, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                    .lineLimit(1)
                if let plugin = model.activePlugin {
                    Text("用户自定义 · " + plugin.id).font(.callout).workbenchSecondaryText().lineLimit(1)
                } else if model.page != .overview { Text(model.page.summary).font(.callout).workbenchSecondaryText() }
            }
            Spacer()
            if model.page == .keyboard {
                KeyboardEnableToggle(controller: model.keyboard)
            } else if (model.page == .gestures && QuintBarCapabilities.isGesturesBuilt) || model.page == .selection {
                let page = model.page
                Toggle("启用" + page.title, isOn: Binding(
                    get: { page == .gestures ? model.wantsGestures : model.wantsSelection },
                    set: { model.enable(page, $0) })).labelsHidden().toggleStyle(.switch)
            } else if model.page == .overview {
                Button {
                    model.refresh()
                    model.showingPermissions = true
                } label: {
                    HStack(spacing: 10) {
                        permissionStatus(model.permissionStatus.capture, granted: model.screenAllowed)
                        Divider().frame(height: 13)
                        permissionStatus(model.permissionStatus.accessibility, granted: model.trusted)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(.primary.opacity(0.045), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(WorkbenchPress())
                .help("权限与签名")
                .accessibilityLabel("权限与签名，" + model.permissionStatus.capture + "，" + model.permissionStatus.accessibility)
            }
            Button { model.showActions?() } label: {
                Label("快捷操作", systemImage: "command").font(.callout.weight(.medium))
            }
            .keyboardShortcut("k", modifiers: .command)
            .help("搜索和执行快捷操作（⌘K）")
        }.padding(.horizontal, 19).padding(.vertical, 9)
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
        let shape = RoundedRectangle(cornerRadius: 22)
        return Group {
            if let plugin = model.activePlugin {
                PluginPage(item: plugin, library: model.plugins).id(plugin.digest)
            } else if model.page == .shortcuts {
                VStack(alignment: .leading, spacing: 12) {
                    SettingsCard {
                        HStack(spacing: 0) {
                            ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "当前应用速查",
                                                 caption: "全局快捷键呼出前台应用的快捷键浮窗",
                                                 symbol: "command.square", command: .showFrontAppShortcuts)
                            Button { model.onShowFrontAppShortcuts?() } label: { Label("打开", systemImage: "arrow.up.forward.app") }
                                .controlSize(.small).padding(.trailing, 16)
                        }
                    }
                    ShortcutInspectorView(initialChord: model.querySeed, openLocalSettings: model.revealShortcut)
                        .id(model.querySeed)
                }
                .padding(17).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) { pageContents }
                            .frame(maxWidth: 850, alignment: .leading)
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
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.12)).allowsHitTesting(false) }
    }

    private func nav(_ page: ToolPage) -> some View {
        navButton(.builtin(page), title: page.title, icon: page.icon)
    }

    private func navButton(_ destination: WorkbenchRoute, title: String, icon: String) -> some View {
        let selected = model.route == destination
        return Button {
            if destination == .builtin(.shortcuts) { model.query(nil) } else { model.navigate(destination) }
        } label: {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 20)
                Text(title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
            }.padding(.leading, 11).padding(.trailing, 4)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 30)
                .background {
                    if selected {
                        Capsule().fill(accent.opacity(scheme == .dark ? 0.22 : 0.12))
                            .matchedGeometryEffect(id: "rail", in: selectionRail)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: model.route)
                .foregroundStyle(selected ? accent : .primary).contentShape(Rectangle())
        }.buttonStyle(WorkbenchPress()).help(title)
    }

    @ViewBuilder private var pageContents: some View {
        switch model.page {
        case .overview:
            WorkbenchHome(model: model)
        case .quickTools:
            QuickToolsSettingsView(store: model.quickTools, show: { _ = model.dispatch(.quickTools, source: .menu) }) {
                ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "全局快捷键",
                                     caption: "在任意应用中呼出或收起搜索框", symbol: "keyboard", command: .quickTools)
            }
        case .keyLauncher:
            KeyLauncherSettingsView(
                controller: model.keyLauncher,
                shortcutRow: AnyView(
                    ToolCommandHotKeyRow(
                        hotKeys: model.toolCommandHotKeys,
                        title: "呼出键位直达浮窗",
                        caption: "弹出居中物理键帽图，再按单键立即启动应用或执行内置动作（不向后台窗口泄漏字符）",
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
                        title: "打开剪贴板历史面板",
                        caption: "在任意应用中直接呼出或收起剪贴板历史浮窗",
                        symbol: "doc.on.clipboard",
                        command: .clipboardHistory
                    )
                )
            )
        case .settings:
            SettingsCard(title: "快捷操作", caption: "工作台中按 ⌘K 即可搜索。另设全局键，即可从其他应用直接呼出。") {
                SettingsRow(title: "全局快捷键", symbol: "command.square") {
                    HStack {
                        ShortcutRecorder(chord: Binding(get: { model.actionsKey }, set: model.setActionsKey)).frame(width: 170)
                        if model.actionsKey != nil { Button("清除") { model.setActionsKey(nil) }.controlSize(.small) }
                    }
                }.shortcutDestination("actions.shortcut")
                if let issue = model.actionKeyError { SettingsNotice(text: issue, tone: .orange) }
                SettingsDivider()
                SettingsRow(title: "晃动鼠标打开快捷菜单", caption: "松开鼠标按键，4 秒内连续往返 6 次，在指针旁选择截图、录屏等操作。",
                            symbol: "computermouse") {
                    Toggle("晃动鼠标打开快捷菜单", isOn: $model.pointerShakeMenuEnabled)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                SettingsDivider()
                ToolCommandHotKeyRow(hotKeys: model.toolCommandHotKeys, title: "打开暂存架",
                                     caption: "在任意应用中直接呼出或收起暂存架浮窗",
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
            MenuIconSettingsCard()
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
                            caption: "对当前鼠标指针所在的显示器提高约 6% 亮度",
                            symbol: "sun.max.fill",
                            command: .displayBrightnessUp
                        )
                        SettingsDivider()
                        ToolCommandHotKeyRow(
                            hotKeys: model.toolCommandHotKeys,
                            title: "当前屏幕亮度 -",
                            caption: "对当前鼠标指针所在的显示器降低约 6% 亮度",
                            symbol: "sun.min.fill",
                            command: .displayBrightnessDown
                        )
                        SettingsDivider()
                        ToolCommandHotKeyRow(
                            hotKeys: model.toolCommandHotKeys,
                            title: "切换夜晚护眼",
                            caption: "一键开启或关闭系统夜览（Night Shift）或暖色低蓝光护眼",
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
                                     caption: "在任意应用中打开或收起图标面板", symbol: "menubar.rectangle",
                                     command: .toggleMenuBar)
            }
        case .keyboard:
            if model.trusted && model.keyboard.enabled && model.hasDuplicateInstance {
                SettingsNotice(
                    text: "检测到有多个 QuintBar 同时运行，Option/Command 互换等改键可能被执行两次而相互抵消，请退出并删除多余副本。",
                    tone: .orange,
                    symbol: "exclamationmark.triangle.fill"
                )
            }
            KeyboardSettingsView(controller: model.keyboard, authorize: model.requestAccessibility)
        case .gestures:
            if QuintBarCapabilities.isGesturesBuilt {
                HStack {
                    Text(model.status(for: .gestures)).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button(action: model.showTest) { Label("测试手势", systemImage: "hand.tap") }
                }
                GestureBindingsView(adoption: $model.pendingGestureAdoption).padding(16)
                if let last = model.lastGestureAction {
                    LabeledContent("最近后台动作", value: last).font(.callout)
                }
                permission
            } else {
                QuintBarDisabledFeatureView(feature: .gestures)
            }
        case .finder:
            if QuintBarCapabilities.isFinderBuilt {
                if model.hasDuplicateInstance {
                    SettingsNotice(
                        text: "检测到有多个 QuintBar 同时运行，可能导致 Finder 扩展冲突或改键相互抵消，请只保留一个安装位置。",
                        tone: .orange,
                        symbol: "exclamationmark.triangle.fill"
                    )
                }
                if !model.finderEnabled {
                    SettingsCard {
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.title3)
                                .foregroundStyle(.orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Finder 右键扩展尚未启用").font(.callout.weight(.semibold))
                                Text("启用后，下方勾选的新建文件与右键操作才会在 Finder 右键菜单中生效。")
                                    .font(.caption).workbenchSecondaryText()
                            }
                            Spacer()
                            Button("一键启用扩展", action: model.enableFinderExtension)
                                .buttonStyle(.borderedProminent)
                            Button("系统扩展设置…", action: model.openFinderSettings)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                    }
                } else {
                    HStack {
                        LabeledContent("Finder 右键菜单", value: model.status(for: .finder))
                        Button("管理扩展", action: model.openFinderSettings)
                    }
                    HStack {
                        LabeledContent("Finder 工具栏按钮", value: model.finderToolbarPinned ? "已加入工具栏" : "未在工具栏中")
                        if !model.finderToolbarPinned {
                            Button("一键添加到工具栏") { model.addFinderToolbarButton(force: true) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                }
                if let msg = model.finderActivationMessage {
                    Text(msg).font(.caption).workbenchSecondaryText()
                }
                SettingsNotice(
                    text: "启用扩展后会自动将「QuintBar」按钮写入 Finder 工具栏配置并刷新 Finder（仅自动添加一次，若手动移出不会反复塞回）。如未来系统版本忽略自动写入，也可在 Finder 的「显示 → 自定义工具栏…」中拖入。",
                    tone: accent,
                    symbol: "menubar.arrow.up.rectangle"
                )
                Divider()
                FinderMenuSettingsView()
                FinderTransferHistoryView()
            } else {
                QuintBarDisabledFeatureView(feature: .finder)
            }
        case .selection: SelectionSettingsView(lastResult: model.lastSelectionResult).padding(16); permission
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
                        caption: "在任意应用或 Finder 预览上方框选外文图片，立即弹出原位译文对照浮窗",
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

    private var permission: some View {
        HStack(spacing:10) {
            Image(systemName: model.trusted ? "checkmark.shield" : "lock.shield").foregroundStyle(accent)
            Text(model.trusted ? "辅助功能已授权" : "辅助功能待授权").font(.callout)
            if model.page == .overview {
                Text("·").foregroundStyle(.tertiary)
                Text(model.screenAllowed ? "屏幕录制已授权" : "屏幕录制待授权").font(.callout)
            }
            Spacer()
            Button("查看权限") { model.refresh(); model.showingPermissions = true }
        }.padding(.horizontal,12).padding(.vertical,8)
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
                    .frame(width: 52, height: 32, alignment: .trailing)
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

private struct BuildCompatibilityCard: View {
    @Environment(\.colorScheme) private var scheme
    @State private var expanded = false

    var body: some View {
        SettingsCard(
            title: "系统兼容与构建能力",
            caption: "\(QuintBarCapabilities.runtimeOSLabel) · 编译基线 \(QuintBarCapabilities.compiledSDKLabel) · 最低运行 \(QuintBarCapabilities.minimumSystemLabel)"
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
                Text(expanded ? "收起兼容矩阵详情" : "查看各模块与系统 API 兼容状态")
                    .font(.callout)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }
}
