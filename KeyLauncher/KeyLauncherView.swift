import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
private enum KeyLauncherIconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 160
        return c
    }()

    static func icon(forAppPath path: String) -> NSImage {
        let key = path as NSString
        if let hit = cache.object(forKey: key) {
            return hit
        }
        let img = NSWorkspace.shared.icon(forFile: path)
        img.size = NSSize(width: 32, height: 32)
        cache.setObject(img, forKey: key)
        return img
    }
}

// MARK: - Floating HUD Launch Surface (`KeyLauncherFloatingHUDView`)

struct KeyLauncherFloatingHUDView: View {
    @ObservedObject var controller: KeyLauncherController
    var onOpenWorkbenchEditor: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        let outerShape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(spacing: 0) {
            headerStrip
            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(height: 1)

            PhysicalKeymapCanvasView(
                controller: controller,
                mode: .floatingLaunch,
                onSelectKeycap: { spec in
                    if let b = controller.binding(for: spec.keyCode) {
                        _ = controller.executeBinding(b, fromPanel: true)
                    } else {
                        controller.panelTransientNotice = "键位「\(spec.legend)」未绑定，请打开工作台「键位直达」点击键帽配置"
                    }
                }
            )
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(height: 1)
            footerStrip
        }
        .frame(width: 888, height: 452)
        .background {
            WorkbenchBackdrop()
        }
        .clipShape(outerShape)
        .overlay {
            outerShape
                .strokeBorder(.primary.opacity(scheme == .dark ? 0.16 : 0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var headerStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)

            Text("键位直达")
                .font(.system(size: 15.5, weight: .semibold))

            Text("按对应物理键或点击图标立即打开 · 已绑定 \(controller.configuration.bindings.count) 项")
                .font(.system(size: 12.5))
                .workbenchSecondaryText()

            Spacer()

            if controller.configuration.directTriggerEnabled {
                Text("后台直达：\(controller.configuration.directModifier.symbolPrefix) + 键位")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WorkbenchColors.success(for: scheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(WorkbenchColors.success(for: scheme).opacity(0.14), in: Capsule())
            }

            if let onOpenWorkbenchEditor {
                Button(action: onOpenWorkbenchEditor) {
                    Label("配置键位…", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11.5, weight: .medium))
                        .workbenchSecondaryText()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.primary.opacity(0.065), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("在工作台中编辑键位绑定")
            }

            Button {
                controller.hidePanel(restorePreviousApp: true)
            } label: {
                Text("Esc")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .workbenchSecondaryText()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("关闭面板（Esc）")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private var footerStrip: some View {
        HStack(spacing: 12) {
            if let notice = controller.panelTransientNotice, !notice.isEmpty {
                Image(systemName: "info.circle.fill")
                    .foregroundStyle(WorkbenchColors.attention(for: scheme))
                Text(notice)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(WorkbenchColors.attention(for: scheme))
                    .lineLimit(1)
            } else {
                Label("按键不向后台窗口输入字符 · 长按不重复触发", systemImage: "checkmark.shield")
                    .font(.system(size: 11.5))
                    .workbenchTertiaryText()
            }
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(scheme == .dark ? 0.03 : 0.02))
    }
}

// MARK: - Workbench Configuration & Visual Keycap Editor (`KeyLauncherSettingsView`)

struct KeyLauncherSettingsView: View {
    @ObservedObject var controller: KeyLauncherController
    var shortcutRow: AnyView? = nil

    @State private var editingKeycap: KeycapSpec?
    @State private var confirmingClearAll = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroSection

            if let error = controller.errorMessage, !error.isEmpty {
                SettingsNotice(text: error, tone: .red, symbol: "exclamationmark.triangle.fill")
            } else if let status = controller.statusMessage, !status.isEmpty {
                SettingsNotice(text: status, tone: WorkbenchColors.success(for: scheme), symbol: "checkmark.circle.fill")
            }

            if !controller.conflictsByKeyCode.isEmpty {
                let firstWarning = controller.conflictsByKeyCode.values.sorted().first ?? ""
                SettingsNotice(
                    text: "检测到 \(controller.conflictsByKeyCode.count) 个直达组合键冲突：\(firstWarning)",
                    tone: WorkbenchColors.attention(for: scheme),
                    symbol: "exclamationmark.shield.fill"
                )
            }

            keymapEditorCard
            triggerModeCard
        }
        .onAppear {
            controller.refreshInstalledAppsIfNeeded()
            controller.refreshConflictChecks()
        }
        .sheet(item: $editingKeycap) { spec in
            KeycapBindingEditorSheet(
                controller: controller,
                keycap: spec
            )
        }
        .confirmationDialog(
            "清空全部键位直达绑定？",
            isPresented: $confirmingClearAll,
            titleVisibility: .visible
        ) {
            Button("清空全部（\(controller.configuration.bindings.count) 项）", role: .destructive) {
                controller.clearAllBindings()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后所有键帽恢复为未绑定状态，不可撤销。")
        }
    }

    private var heroSection: some View {
        SettingsHero(
            symbol: "keyboard",
            tint: accent,
            title: "键位直达",
            caption: "点击下方任意物理键帽即可绑定常用应用或 QuintBar 高频动作；支持「呼出浮窗 → 单键秒开」与可选「修饰键 + 键位免弹窗直达」双模式。"
        ) {
            Button("弹出键帽浮窗预览") {
                controller.showPanel()
            }
            .workbenchGlassButton(prominent: true)
            .tint(controlTint)

            if !controller.configuration.bindings.isEmpty {
                Button("清空全部绑定…") {
                    confirmingClearAll = true
                }
                .workbenchSecondaryButton()
            }
        } footer: {
            HStack(spacing: 10) {
                Circle()
                    .fill(controller.configuration.bindings.isEmpty ? Color.secondary.opacity(0.5) : WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text("已绑定 \(controller.configuration.bindings.count) / \(KeycapLayout.allKeys.count) 个键位 · 按物理键位码存储，中英文输入法切换不影响触发")
                    .font(.system(size: 12.5, weight: .medium))
                    .workbenchSecondaryText()
                Spacer()
                if controller.configuration.directTriggerEnabled {
                    Text("免弹窗直达已启用（\(controller.configuration.directModifier.symbolPrefix) + 键位）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WorkbenchColors.success(for: scheme))
                }
            }
        }
    }

    private var keymapEditorCard: some View {
        SettingsCard(
            title: "物理键位映射图（点击任意键帽绑定或编辑）",
            caption: "已绑定键帽显示应用/动作图标与简称；右键已绑定键帽可直接测试启动或一键清除。"
        ) {
            PhysicalKeymapCanvasView(
                controller: controller,
                mode: .workbenchEdit,
                onSelectKeycap: { spec in
                    editingKeycap = spec
                }
            )
            .padding(14)
        }
    }

    private var triggerModeCard: some View {
        SettingsCard(
            title: "双模式触发与安全策略",
            caption: "锁屏、密码框安全输入（Secure Input）或录制快捷键期间，后台直达会自动暂停保护。"
        ) {
            if let shortcutRow {
                shortcutRow
                SettingsDivider()
            }

            SettingsRow(
                title: "启用「修饰键 + 键位」免弹窗直达",
                caption: "开启后无需先呼出键帽面板，在任意界面按住下方修饰键 + 已绑定键位即可秒切应用或执行动作。",
                symbol: "bolt.horizontal.circle"
            ) {
                Toggle(
                    "启用免弹窗直达",
                    isOn: Binding(
                        get: { controller.configuration.directTriggerEnabled },
                        set: { controller.setDirectTriggerEnabled($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            if controller.configuration.directTriggerEnabled {
                SettingsDivider()
                SettingsRow(
                    title: "直达修饰键组合",
                    caption: "推荐使用 ⌃⌥（Control + Option），几乎不与编辑器或系统默认快捷键重叠。",
                    symbol: "command"
                ) {
                    HStack(spacing: 5) {
                        ForEach(KeyLauncherDirectModifier.allCases) { mod in
                            let selected = controller.configuration.directModifier == mod
                            Button {
                                controller.setDirectModifier(mod)
                            } label: {
                                Text(mod.symbolPrefix)
                                    .font(.system(size: 12, weight: selected ? .semibold : .medium, design: .rounded))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundStyle(selected ? accent : .primary.opacity(0.8))
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 5)
                                    .background(
                                        Capsule()
                                            .fill(selected ? accent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(0.045))
                                    )
                                    .overlay {
                                        if selected {
                                            Capsule().strokeBorder(accent.opacity(0.35), lineWidth: 1)
                                        }
                                    }
                            }
                            .buttonStyle(WorkbenchPress())
                            .help(mod.title)
                        }
                    }
                }
            }

            SettingsDivider()
            SettingsRow(
                title: "浮窗内按下未绑定键时自动收起",
                caption: "关闭时按下未绑定键会在浮窗底栏给出轻提示，避免误触退出。",
                symbol: "escape"
            ) {
                Toggle(
                    "按下未绑定键收起",
                    isOn: Binding(
                        get: { controller.configuration.dismissPanelOnUnboundKey },
                        set: { controller.setDismissPanelOnUnboundKey($0) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }
}

// MARK: - Shared Physical ANSI Keymap Grid (`PhysicalKeymapCanvasView`)

enum KeymapSurfaceMode: Equatable {
    case workbenchEdit
    case floatingLaunch
}

struct PhysicalKeymapCanvasView: View {
    @ObservedObject var controller: KeyLauncherController
    let mode: KeymapSurfaceMode
    let onSelectKeycap: (KeycapSpec) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(KeycapLayout.ansiRows) { row in
                HStack(spacing: 6) {
                    if row.leadingIndentWeight > 0 {
                        Spacer()
                            .frame(width: CGFloat(row.leadingIndentWeight) * 44)
                    }
                    ForEach(row.keys) { spec in
                        let binding = controller.binding(for: spec.keyCode)
                        let status = binding.map { controller.targetStatus(for: $0) }
                        let conflict = controller.conflictsByKeyCode[spec.keyCode]
                        PhysicalKeycapCell(
                            spec: spec,
                            binding: binding,
                            status: status,
                            conflictMessage: conflict,
                            directPrefix: (controller.configuration.directTriggerEnabled && binding?.allowDirect == true && conflict == nil)
                                ? controller.configuration.directModifier.symbolPrefix
                                : nil,
                            mode: mode,
                            onTap: { onSelectKeycap(spec) },
                            onQuickTest: binding.map { b in { _ = controller.executeBinding(b, fromPanel: mode == .floatingLaunch) } },
                            onClear: binding != nil ? { controller.removeBinding(for: spec.keyCode) } : nil
                        )
                    }
                    if row.leadingIndentWeight > 0 {
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}

private struct PhysicalKeycapCell: View {
    let spec: KeycapSpec
    let binding: KeyLauncherBinding?
    let status: KeyLauncherTargetStatus?
    let conflictMessage: String?
    let directPrefix: String?
    let mode: KeymapSurfaceMode
    let onTap: () -> Void
    let onQuickTest: (() -> Void)?
    let onClear: (() -> Void)?

    @State private var hovered = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        let isBound = binding != nil
        let isMissing = status?.isMissing == true
        let hasWarning = isMissing || conflictMessage != nil
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        Button(action: onTap) {
            ZStack {
                VStack(spacing: 2) {
                    HStack(spacing: 2) {
                        Text(spec.legend)
                            .font(.system(size: 9.5, weight: .bold, design: .rounded))
                            .foregroundStyle(isBound ? accent : Color.primary.opacity(mode == .floatingLaunch ? 0.26 : 0.48))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if hasWarning {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(WorkbenchColors.attention(for: scheme))
                        } else if let directPrefix, mode == .workbenchEdit {
                            Text(directPrefix)
                                .font(.system(size: 7.5, weight: .semibold, design: .rounded))
                                .workbenchTertiaryText()
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)

                    centerVisual(isBound: isBound)

                    Spacer(minLength: 0)

                    bottomCaption(isBound: isBound, isMissing: isMissing)
                }
                .padding(.horizontal, 5)
                .padding(.top, 4)
                .padding(.bottom, 4)

                if spec.hasHomeBump {
                    VStack {
                        Spacer()
                        Capsule()
                            .fill(Color.primary.opacity(0.28))
                            .frame(width: 10, height: 1.6)
                            .padding(.bottom, 1.5)
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: spec.legend.hasPrefix("F") && spec.legend.count >= 2 ? 54 : 62)
            .background(backgroundFill(isBound: isBound))
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    borderStroke(isBound: isBound, hasWarning: hasWarning),
                    lineWidth: isBound ? 1.2 : 0.85
                )
            }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.22 : 0.06),
                radius: isBound ? 2 : 1,
                x: 0,
                y: 1
            )
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(tooltipText)
        .contextMenu {
            if mode == .workbenchEdit {
                Button(isBound ? "更改此键绑定…" : "绑定应用或动作…", action: onTap)
                if let onQuickTest {
                    Button("立即测试触发", action: onQuickTest)
                }
                if let onClear {
                    Divider()
                    Button("清除绑定", role: .destructive, action: onClear)
                }
            } else if let onQuickTest {
                Button("立即打开", action: onQuickTest)
            }
        }
    }

    @ViewBuilder
    private func centerVisual(isBound: Bool) -> some View {
        if let status {
            switch status {
            case .availableApplication(let url):
                Image(nsImage: KeyLauncherIconCache.icon(forAppPath: url.path))
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 22, height: 22)
            case .missingApplication:
                Image(systemName: "questionmark.app.dashed")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(WorkbenchColors.attention(for: scheme))
            case .builtinAction(let action):
                Image(systemName: action.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 22, height: 22)
            }
        } else if mode == .workbenchEdit {
            Text(hovered ? "+ 绑定" : "绑定")
                .font(.system(size: 9.5, weight: hovered ? .semibold : .regular))
                .foregroundStyle(hovered ? accent : Color.primary.opacity(0.24))
                .lineLimit(1)
        } else {
            Color.clear.frame(height: 18)
        }
    }

    @ViewBuilder
    private func bottomCaption(isBound: Bool, isMissing: Bool) -> some View {
        if let binding {
            Text(isMissing ? "缺失" : binding.target.keycapShortTitle)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(isMissing ? WorkbenchColors.attention(for: scheme) : Color.primary.opacity(0.88))
                .lineLimit(1)
                .truncationMode(.tail)
        } else {
            Color.clear.frame(height: 11)
        }
    }

    private func backgroundFill(isBound: Bool) -> Color {
        if isBound {
            if hovered {
                return accent.opacity(scheme == .dark ? 0.24 : 0.15)
            }
            return scheme == .dark ? Color.white.opacity(0.085) : Color.white.opacity(0.92)
        }
        if mode == .floatingLaunch {
            return Color.primary.opacity(scheme == .dark ? 0.025 : 0.02)
        }
        return hovered
            ? accent.opacity(scheme == .dark ? 0.10 : 0.06)
            : Color.primary.opacity(scheme == .dark ? 0.045 : 0.03)
    }

    private func borderStroke(isBound: Bool, hasWarning: Bool) -> Color {
        if hasWarning {
            return WorkbenchColors.attention(for: scheme).opacity(0.75)
        }
        if isBound {
            return hovered ? accent.opacity(0.75) : accent.opacity(scheme == .dark ? 0.36 : 0.28)
        }
        if hovered && mode == .workbenchEdit {
            return accent.opacity(0.45)
        }
        return Color.primary.opacity(mode == .floatingLaunch ? 0.06 : 0.11)
    }

    private var tooltipText: String {
        if let conflictMessage {
            return "\(spec.legend)：\(conflictMessage)"
        }
        if let binding {
            if status?.isMissing == true {
                return "\(spec.legend) → \(binding.target.displayTitle)（应用已移动或卸载，点击重新选择）"
            }
            if let directPrefix {
                return "\(spec.legend) → \(binding.target.displayTitle)（支持浮窗按 \(spec.legend) 或后台按 \(directPrefix)\(spec.legend)）"
            }
            return "\(spec.legend) → \(binding.target.displayTitle)"
        }
        return mode == .workbenchEdit ? "点击为键位「\(spec.legend)」绑定应用或动作" : "键位「\(spec.legend)」未绑定"
    }
}

// MARK: - Keycap Binding Picker Sheet (`KeycapBindingEditorSheet`)

private struct KeycapBindingEditorSheet: View {
    @ObservedObject var controller: KeyLauncherController
    let keycap: KeycapSpec

    private enum Tab: String, CaseIterable, Identifiable {
        case apps = "本机应用"
        case builtins = "QuintBar 动作"
        var id: Self { self }
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var tab: Tab = .apps
    @State private var searchText = ""
    @State private var allowDirect = true

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var currentBinding: KeyLauncherBinding? { controller.binding(for: keycap.keyCode) }

    private var filteredApps: [KeyLauncherAppCandidate] {
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return controller.installedApps }
        return controller.installedApps.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.bundleID.localizedCaseInsensitiveContains(trimmed)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(keycap.legend)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(accent)
                    .frame(width: 36, height: 36)
                    .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("配置键位「\(keycap.legend)」")
                        .font(.system(size: 15, weight: .semibold))
                    Text(currentBinding.map { "当前绑定：\($0.target.displayTitle)" } ?? "未绑定 · 选择应用或内置动作后立即生效")
                        .font(.system(size: 12))
                        .workbenchSecondaryText()
                }

                Spacer()

                if currentBinding != nil {
                    Button("清除绑定", role: .destructive) {
                        controller.removeBinding(for: keycap.keyCode)
                        dismiss()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                }

                Button("关闭") {
                    dismiss()
                }
                .controlSize(.small)
                .workbenchSecondaryButton()
            }

            HStack(spacing: 10) {
                Picker("目标类型", selection: $tab) {
                    ForEach(Tab.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)

                Spacer()

                Toggle("允许修饰键后台直达", isOn: $allowDirect)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12))
                    .onChange(of: allowDirect) { newValue in
                        if currentBinding != nil {
                            controller.setAllowDirect(newValue, for: keycap.keyCode)
                        }
                    }
            }

            if tab == .apps {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索已安装的应用名称或 Bundle ID…", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                    Button("手动选择 .app…") {
                        pickCustomApplication()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                }

                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredApps) { app in
                            let isCurrent: Bool = {
                                guard case .application(let bid, let path, _) = currentBinding?.target else { return false }
                                return (!bid.isEmpty && bid == app.bundleID) || path == app.url.path
                            }()
                            Button {
                                controller.setBinding(
                                    keyCode: keycap.keyCode,
                                    target: .application(
                                        bundleID: app.bundleID,
                                        fallbackPath: app.url.path,
                                        displayName: app.name
                                    ),
                                    allowDirect: allowDirect
                                )
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(nsImage: KeyLauncherIconCache.icon(forAppPath: app.url.path))
                                        .resizable()
                                        .frame(width: 26, height: 26)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(app.name)
                                            .font(.system(size: 13, weight: .medium))
                                            .foregroundStyle(.primary)
                                        Text(app.url.path)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .workbenchTertiaryText()
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                    Spacer()
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isCurrent ? accent.opacity(0.14) : Color.primary.opacity(0.03))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 290)
            } else {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(KeyLauncherBuiltinAction.allCases) { action in
                            let isCurrent = (currentBinding?.target == .builtin(action))
                            Button {
                                controller.setBinding(
                                    keyCode: keycap.keyCode,
                                    target: .builtin(action),
                                    allowDirect: allowDirect
                                )
                                dismiss()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: action.symbol)
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(accent)
                                        .frame(width: 28, height: 28)
                                        .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    Text(action.title)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    if isCurrent {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(accent)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(isCurrent ? accent.opacity(0.14) : Color.primary.opacity(0.03))
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(height: 326)
            }
        }
        .padding(18)
        .frame(width: 520)
        .onAppear {
            controller.refreshInstalledAppsIfNeeded()
            if let existing = currentBinding {
                allowDirect = existing.allowDirect
                if case .builtin = existing.target {
                    tab = .builtins
                }
            }
        }
    }

    private func pickCustomApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "绑定此应用"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let bundle = Bundle(url: url)
        let bid = bundle?.bundleIdentifier ?? ""
        let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? url.deletingPathExtension().lastPathComponent
        controller.setBinding(
            keyCode: keycap.keyCode,
            target: .application(bundleID: bid, fallbackPath: url.path, displayName: name),
            allowDirect: allowDirect
        )
        dismiss()
    }
}
