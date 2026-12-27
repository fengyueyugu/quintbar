import AppKit
import Combine
import SwiftUI

struct DisplaySettingsView: View {
    @ObservedObject var controller: DisplayModeController
    var shortcutSection: AnyView? = nil

    @State private var pendingOverride: PendingOverrideAction?
    @State private var resolutionScope: ResolutionFilterScope = .hiDPI
    @State private var showAllResolutions = false
    @State private var showAdvancedOverrideHelp = false
    @Environment(\.colorScheme) private var scheme

    private enum ResolutionFilterScope: String, CaseIterable, Identifiable {
        case hiDPI = "HiDPI 清晰缩放"
        case standard = "标准 1×"
        case all = "全部档位"
        var id: Self { self }
    }

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroSection

            if let pending = controller.pendingConfirmation {
                rollbackBanner(pending)
            }

            if let error = controller.errorMessage {
                SettingsNotice(text: error, tone: .red, symbol: "exclamationmark.triangle.fill")
            }
            if let status = controller.statusMessage {
                SettingsNotice(text: status, tone: WorkbenchColors.success(for: scheme), symbol: "checkmark.circle.fill")
            }
            if controller.needsRestart {
                SettingsNotice(
                    text: "系统覆盖文件的改动需要重启 macOS 后才会被加载；重启后即可一键切换到 2× 清晰放大模式。",
                    tone: WorkbenchColors.attention(for: scheme),
                    symbol: "restart"
                )
            }

            displaySelectorStrip

            if let row = controller.selectedDisplay {
                brightnessAndNightCard(for: row)
                resolutionAndRefreshCard(for: row)
                if let preset = row.preset {
                    verifiedHiDPIOverrideCard(row: row, preset: preset)
                }
            }

            if let shortcutSection {
                SettingsCard(
                    title: "屏幕亮度与护眼快捷键",
                    caption: "无需辅助功能权限也可在面板内调节；绑定快捷键后可直接对「当前鼠标指针所在的屏幕」调光或切换夜览。"
                ) {
                    shortcutSection
                }
            }
        }
        .onAppear {
            controller.refresh()
            syncFilterScopeToSelected()
        }
        .quintbarOnChange(of: controller.selectedDisplayID) { _, _ in
            showAllResolutions = false
            syncFilterScopeToSelected()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            controller.refresh()
        }
        .confirmationDialog(
            pendingOverride?.title ?? "",
            isPresented: Binding(
                get: { pendingOverride != nil },
                set: { if !$0 { pendingOverride = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingOverride
        ) { action in
            Button(action.confirmTitle) { runOverride(action) }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }

    private func syncFilterScopeToSelected() {
        guard let row = controller.selectedDisplay else { return }
        let hasHiDPI = row.resolutionGroups.contains(where: \.isHiDPI)
        if !hasHiDPI && resolutionScope == .hiDPI {
            resolutionScope = .standard
        } else if row.isHiDPI {
            resolutionScope = .hiDPI
        }
    }

    // MARK: - Hero

    private var heroSection: some View {
        SettingsHero(
            symbol: "display.2",
            tint: accent,
            title: "显示器与屏幕助手",
            caption: "按显示器硬件指纹独立记忆亮度、暖色护眼、HiDPI 清晰缩放与刷新率；切换显示模式内置 15 秒超时自动回滚保护。"
        ) {
            Button(controller.nightShift.isEnabled ? "关闭夜览" : "开启夜览") {
                _ = controller.toggleNightShift()
            }
            .workbenchSecondaryButton()

            Button("重新检测显示器") {
                controller.refresh()
            }
            .workbenchSecondaryButton()
            .disabled(controller.isBusy)
        } footer: {
            HStack(spacing: 10) {
                Circle()
                    .fill(controller.displays.isEmpty ? Color.secondary.opacity(0.5) : WorkbenchColors.success(for: scheme))
                    .frame(width: 7, height: 7)
                    .accessibilityHidden(true)
                Text(controller.displays.isEmpty
                     ? "未检测到活跃显示器"
                     : "已连接 \(controller.displays.count) 台显示器 · 状态栏菜单与扩展面板可直接快捷调光")
                    .font(.system(size: 12.5, weight: .medium))
                    .workbenchSecondaryText()
                Spacer()
                if let active = controller.selectedDisplay {
                    Text(active.fingerprint.shortHexLabel)
                        .font(.system(size: 11.5, design: .monospaced))
                        .workbenchTertiaryText()
                }
            }
        }
    }

    // MARK: - 15-Second Safe Rollback Banner

    private func rollbackBanner(_ pending: DisplayPendingConfirmation) -> some View {
        let warn = WorkbenchColors.attention(for: scheme)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(warn)

            VStack(alignment: .leading, spacing: 3) {
                Text("保留「\(pending.displayName)」的新显示模式吗？（\(pending.remainingSeconds) 秒后自动还原）")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("\(pending.previousSummary)  →  \(pending.targetSummary)")
                    .font(.system(size: 12).monospacedDigit())
                    .workbenchSecondaryText()
            }

            Spacer(minLength: 8)

            Button("立即还原") {
                controller.revertDisplayModeChange()
            }
            .workbenchSecondaryButton()
            .keyboardShortcut(.cancelAction)

            Button("保留设置") {
                controller.confirmDisplayModeChange()
            }
            .workbenchGlassButton(prominent: true)
            .tint(controlTint)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(shape.fill(warn.opacity(scheme == .dark ? 0.16 : 0.10)))
        .overlay {
            shape.strokeBorder(warn.opacity(0.42), lineWidth: 1.2)
        }
    }

    // MARK: - Multi-Display Selector Strip

    private var displaySelectorStrip: some View {
        SettingsCard(
            title: "选择要调节的显示器（\(controller.displays.count)）",
            caption: "按硬件标识（Vendor + Product + Serial）独立保存设置，拔插或切换主副屏后自动归位。"
        ) {
            if controller.displays.isEmpty {
                Text("当前没有读取到在线显示器。")
                    .font(.callout)
                    .workbenchSecondaryText()
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
            } else {
                HStack(spacing: 10) {
                    ForEach(controller.displays) { row in
                        displayCardButton(for: row)
                    }
                }
                .padding(12)
            }
        }
    }

    private func displayCardButton(for row: DisplayModeController.Row) -> some View {
        let isSelected = controller.selectedDisplay?.id == row.id
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            controller.selectedDisplayID = row.id
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Image(systemName: row.isBuiltin ? "laptopcomputer" : "display")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : .secondary)

                    Text(row.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if row.isMainDisplay {
                        miniBadge("主屏", tint: accent)
                    }
                }

                Text(row.compactText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .workbenchSecondaryText()
                    .lineLimit(1)

                HStack(spacing: 6) {
                    miniBadge(
                        row.isHiDPI ? "HiDPI" : "1×",
                        tint: row.isHiDPI ? WorkbenchColors.success(for: scheme) : .secondary
                    )
                    miniBadge(
                        row.isProbingDDC ? "探测 DDC…" : row.brightnessChannel.badgeTitle,
                        tint: row.brightnessChannel.isHardwareBacklight ? accent : WorkbenchColors.attention(for: scheme)
                    )
                    Spacer(minLength: 0)
                    Text("\(Int((row.brightness * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .workbenchTertiaryText()
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    isSelected
                        ? accent.opacity(scheme == .dark ? 0.16 : 0.09)
                        : Color.primary.opacity(scheme == .dark ? 0.04 : 0.025)
                )
            )
            .overlay {
                shape.strokeBorder(
                    isSelected ? accent.opacity(0.55) : Color.primary.opacity(0.10),
                    lineWidth: isSelected ? 1.4 : 1
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(WorkbenchPress())
    }

    // MARK: - Brightness & Night Warmth Card

    private func brightnessAndNightCard(for row: DisplayModeController.Row) -> some View {
        SettingsCard(
            title: "\(row.name) · 亮度与护眼",
            caption: row.brightnessChannel.explanation
        ) {
            SettingsRow(
                title: "屏幕亮度 · \(Int((row.brightness * 100).rounded()))%",
                caption: "当前通道：\(row.brightnessChannel.badgeTitle)" + (row.isProbingDDC ? "（正在后台检测 DDC/CI…）" : ""),
                symbol: row.brightnessChannel.symbolName
            ) {
                HStack(spacing: 8) {
                    ForEach([(0.25, "25%"), (0.50, "50%"), (0.75, "75%"), (1.0, "100%")], id: \.0) { presetVal, label in
                        pillButton(
                            label: label,
                            selected: abs(row.brightness - presetVal) < 0.03
                        ) {
                            controller.setBrightness(presetVal, for: row.id)
                        }
                    }
                    Slider(
                        value: Binding(
                            get: { row.brightness },
                            set: { controller.setBrightness($0, for: row.id) }
                        ),
                        in: 0.0...1.0
                    )
                    .frame(width: 156)
                }
            }

            if !row.isBuiltin && row.brightnessChannel == .softwareGamma {
                SettingsDivider()
                SettingsRow(
                    title: "外接硬件调光探测（DDC/CI）",
                    caption: "若已在显示器物理菜单中开启 DDC/CI 或更换了 USB-C / DP 线缆，可点击右侧重新探测物理背光。",
                    symbol: "cable.connector"
                ) {
                    HStack(spacing: 8) {
                        if row.brightness < 0.99 || row.warmth > 0.01 {
                            Button("还原原色与 100%") {
                                controller.resetSoftwareEffects(for: row.id)
                            }
                            .controlSize(.small)
                            .workbenchSecondaryButton()
                        }
                        Button(row.isProbingDDC ? "后台探测中…" : "重测 DDC/CI") {
                            controller.reprobeDDC(for: row.id)
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                        .disabled(row.isProbingDDC)
                    }
                }
            }

            SettingsDivider()
            SettingsRow(
                title: controller.nightShift.isSupported ? "系统「夜览」（Night Shift）" : "夜晚暖色护眼",
                caption: controller.nightShift.isSupported
                    ? "直接联动 macOS 原生夜览色温，作用于全部屏幕。"
                    : "当前系统未开放夜览接口，采用可逆暖色曲线。",
                symbol: "moon.stars.fill"
            ) {
                HStack(spacing: 12) {
                    if controller.nightShift.isSupported && controller.nightShift.isEnabled {
                        Text("色温")
                            .font(.caption)
                            .workbenchSecondaryText()
                        Slider(
                            value: Binding(
                                get: { controller.nightShift.strength },
                                set: { controller.setNightShiftStrength($0) }
                            ),
                            in: 0.0...1.0
                        )
                        .frame(width: 110)
                    }
                    Toggle(
                        "夜览",
                        isOn: Binding(
                            get: {
                                controller.nightShift.isSupported
                                    ? controller.nightShift.isEnabled
                                    : (row.warmth > 0.05)
                            },
                            set: { controller.setNightShiftEnabled($0) }
                        )
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            SettingsDivider()
            SettingsRow(
                title: "此屏幕独立暖色微调 · \(Int((row.warmth * 100).rounded()))%",
                caption: "单独为这块显示器叠加低蓝光暖色滤镜（0% 为关闭，不影响截图像素）。",
                symbol: "sun.haze"
            ) {
                HStack(spacing: 8) {
                    if row.warmth > 0.01 {
                        Button("归零") {
                            controller.setWarmth(0.0, for: row.id)
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                    }
                    Slider(
                        value: Binding(
                            get: { row.warmth },
                            set: { controller.setWarmth($0, for: row.id) }
                        ),
                        in: 0.0...1.0
                    )
                    .frame(width: 156)
                }
            }
        }
    }

    // MARK: - Universal Resolution & Refresh Rate Card

    private func resolutionAndRefreshCard(for row: DisplayModeController.Row) -> some View {
        let currentGroup = row.resolutionGroups.first {
            $0.width == row.width && $0.height == row.height && $0.isHiDPI == row.isHiDPI
        }
        let filteredGroups = row.resolutionGroups.filter { grp in
            switch resolutionScope {
            case .hiDPI: return grp.isHiDPI
            case .standard: return !grp.isHiDPI
            case .all: return true
            }
        }
        let displayedGroups = showAllResolutions ? filteredGroups : Array(filteredGroups.prefix(8))

        return SettingsCard(
            title: "\(row.name) · 分辨率与刷新率",
            caption: "当前：\(row.currentText)。切换后若屏幕黑屏或超出扫描范围，等待 15 秒将自动回滚原模式。"
        ) {
            if let currentGroup, currentGroup.refreshRates.count > 1 {
                SettingsRow(
                    title: "刷新率",
                    caption: "当前分辨率下显示器真实支持的刷新率档位。",
                    symbol: "gauge.with.needle"
                ) {
                    HStack(spacing: 6) {
                        ForEach(currentGroup.refreshRates, id: \.self) { hz in
                            let isCurrentHz = Int(hz.rounded()) == Int(row.refreshRate.rounded())
                            pillButton(
                                label: DisplayModeCatalog.formattedHz(hz),
                                selected: isCurrentHz
                            ) {
                                if !isCurrentHz {
                                    controller.applyRefreshRate(hz, for: row.id)
                                }
                            }
                        }
                    }
                }
                SettingsDivider()
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text("界面大小 / 逻辑分辨率")
                        .font(.system(size: 13, weight: .medium))

                    Spacer()

                    HStack(spacing: 4) {
                        ForEach(ResolutionFilterScope.allCases) { scope in
                            let count: Int = {
                                switch scope {
                                case .hiDPI: return row.resolutionGroups.filter(\.isHiDPI).count
                                case .standard: return row.resolutionGroups.filter { !$0.isHiDPI }.count
                                case .all: return row.resolutionGroups.count
                                }
                            }()
                            pillButton(
                                label: "\(scope.rawValue) (\(count))",
                                selected: resolutionScope == scope
                            ) {
                                resolutionScope = scope
                            }
                        }
                    }
                }

                if displayedGroups.isEmpty {
                    Text("当前分类下没有可用分辨率档位，可切换到「标准 1×」或「全部档位」查看。")
                        .font(.caption)
                        .workbenchSecondaryText()
                        .padding(.vertical, 6)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                            GridItem(.flexible(), spacing: 8),
                        ],
                        spacing: 8
                    ) {
                        ForEach(displayedGroups) { group in
                            resolutionTile(group, row: row)
                        }
                    }
                }

                if filteredGroups.count > 8 {
                    HStack {
                        Spacer()
                        Button(showAllResolutions ? "收起低频分辨率" : "展开全部 \(filteredGroups.count) 个档位") {
                            showAllResolutions.toggle()
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func resolutionTile(_ group: DisplayResolutionGroup, row: DisplayModeController.Row) -> some View {
        let active = (group.width == row.width && group.height == row.height && group.isHiDPI == row.isHiDPI)
        let maxHz = group.refreshRates.first ?? 0
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            if !active {
                controller.applyResolutionGroup(group, for: row.id)
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(group.resolutionLabel)
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(active ? accent : .primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if group.isHiDPI {
                        miniBadge("HiDPI", tint: WorkbenchColors.success(for: scheme))
                    } else if group.isNativePanelPixels {
                        miniBadge("原生", tint: .secondary)
                    }
                }

                HStack(spacing: 4) {
                    Text(group.backingLabel)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if maxHz > 0 {
                        Text("最高 \(Int(maxHz.rounded()))Hz")
                            .lineLimit(1)
                    }
                }
                .font(.system(size: 10.5).monospacedDigit())
                .workbenchTertiaryText()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                shape.fill(
                    active
                        ? accent.opacity(scheme == .dark ? 0.17 : 0.10)
                        : Color.primary.opacity(scheme == .dark ? 0.04 : 0.025)
                )
            )
            .overlay {
                shape.strokeBorder(
                    active ? accent.opacity(0.55) : Color.primary.opacity(0.09),
                    lineWidth: active ? 1.3 : 1
                )
            }
            .contentShape(shape)
        }
        .buttonStyle(WorkbenchPress())
    }

    // MARK: - Preserved Verified HiDPI Override Card (MSI MD342CQP etc.)

    private func verifiedHiDPIOverrideCard(row: DisplayModeController.Row, preset: DisplayHiDPIPreset) -> some View {
        SettingsCard(
            title: "\(preset.displayName) · 2× 清晰放大系统覆盖",
            caption: "macOS 默认只给这块带鱼屏提供 1× 模式；安装一次性系统覆盖后即可解锁 \(preset.resolutionText) HiDPI（\(preset.backingText) 渲染 @ \(preset.refreshText)）。"
        ) {
            SettingsRow(
                title: "一键切换清晰放大",
                caption: row.clearModeAvailable
                    ? "界面比原生 \(preset.nativeText) 大约 \(preset.enlargementPercent - 100)%，字体边缘保持 2× 高像素锐度。"
                    : "系统尚未加载 \(preset.resolutionText) HiDPI 模式，请先在下方安装系统覆盖并重启 macOS。",
                symbol: "sparkles"
            ) {
                HStack(spacing: 8) {
                    Button("恢复原生 \(preset.nativeText)") {
                        controller.switchClearMode(false, displayID: row.id)
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()
                    .disabled(row.nativeModeActive || !row.nativeModeAvailable)

                    Button(row.clearModeActive ? "清晰放大使用中" : "切换 \(preset.resolutionText) HiDPI") {
                        controller.switchClearMode(true, displayID: row.id)
                    }
                    .controlSize(.small)
                    .workbenchGlassButton(prominent: true)
                    .tint(controlTint)
                    .disabled((row.clearModeActive && row.refreshRate >= preset.refreshRate - 1) || !row.clearModeAvailable)
                }
            }

            SettingsDivider()
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Label(overrideTitle(row.override), systemImage: overrideSymbol(row.override))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(row.override == .managed ? WorkbenchColors.success(for: scheme) : .primary)
                    Spacer()
                    Button(showAdvancedOverrideHelp ? "收起原理说明" : "实现原理") {
                        showAdvancedOverrideHelp.toggle()
                    }
                    .controlSize(.mini)
                    .workbenchSecondaryButton()
                }

                Text(overrideDetail(row.override, preset: preset))
                    .font(.caption)
                    .workbenchSecondaryText()
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    if row.override == .managed {
                        Button("移除 QuintBar 覆盖并还原…") {
                            pendingOverride = .restore(row.id)
                        }
                        .controlSize(.small)
                        .workbenchSecondaryButton()
                        .disabled(controller.isBusy)
                    } else {
                        Button(row.override == .external ? "用 QuintBar 配置接管…" : "安装清晰放大系统覆盖…") {
                            pendingOverride = .install(row.id)
                        }
                        .controlSize(.small)
                        .workbenchGlassButton(prominent: true)
                        .tint(controlTint)
                        .disabled(controller.isBusy)
                    }
                    Spacer()
                    Text(preset.overrideURL.path)
                        .font(.caption2.monospaced())
                        .workbenchTertiaryText()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                if showAdvancedOverrideHelp {
                    Text("覆盖文件仅对 \(preset.displayName)（VID \(String(format: "0x%04X", preset.vendorID)) / PID \(String(format: "0x%04X", preset.productID))）生效；安装前自动备份原有配置，移除后完整还原。")
                        .font(.caption2)
                        .workbenchTertiaryText()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    // MARK: - Small Reusable Controls

    private func miniBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(tint.opacity(scheme == .dark ? 0.18 : 0.12), in: Capsule())
    }

    private func pillButton(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: selected ? .semibold : .medium, design: .rounded).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(selected ? accent : .primary.opacity(0.78))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(selected ? accent.opacity(scheme == .dark ? 0.18 : 0.11) : Color.primary.opacity(0.045))
                )
                .overlay {
                    if selected {
                        Capsule().strokeBorder(accent.opacity(0.34), lineWidth: 1)
                    }
                }
        }
        .buttonStyle(WorkbenchPress())
    }

    private func overrideTitle(_ state: DisplayModeController.OverrideState) -> String {
        switch state {
        case .missing: return "尚未安装系统覆盖"
        case .managed: return "已安装 QuintBar 系统覆盖"
        case .external: return "检测到其他工具写入的系统覆盖"
        }
    }

    private func overrideSymbol(_ state: DisplayModeController.OverrideState) -> String {
        switch state {
        case .missing: return "square.dashed"
        case .managed: return "checkmark.shield.fill"
        case .external: return "exclamationmark.shield"
        }
    }

    private func overrideDetail(_ state: DisplayModeController.OverrideState, preset: DisplayHiDPIPreset) -> String {
        switch state {
        case .missing:
            return "安装后将向系统显示覆盖目录写入 \(preset.resolutionText) 2× HiDPI 档位（自动备份既有文件），重启 macOS 后生效。"
        case .managed:
            return "系统覆盖与 QuintBar 校验一致，无需重复安装。"
        case .external:
            return "当前存在外部工具（如 BetterDisplay）生成的同型号覆盖文件；现有 HiDPI 档位可直接切换，也可选择由 QuintBar 备份后接管。"
        }
    }

    private func runOverride(_ action: PendingOverrideAction) {
        pendingOverride = nil
        switch action {
        case .install(let displayID):
            Task { @MainActor in await controller.installOverride(displayID: displayID) }
        case .restore(let displayID):
            Task { @MainActor in await controller.restoreOriginalOverride(displayID: displayID) }
        }
    }

    private enum PendingOverrideAction: Identifiable {
        case install(CGDirectDisplayID)
        case restore(CGDirectDisplayID)

        var id: String {
            switch self {
            case .install(let id): return "install-\(id)"
            case .restore(let id): return "restore-\(id)"
            }
        }

        var title: String {
            switch self {
            case .install: return "安装 QuintBar 的显示器清晰放大配置？"
            case .restore: return "移除 QuintBar 的显示覆盖并还原？"
            }
        }

        var confirmTitle: String {
            switch self {
            case .install: return "继续安装"
            case .restore: return "继续还原"
            }
        }

        var message: String {
            switch self {
            case .install:
                return "将请求管理员授权，把已验证的 2580×1080 2× HiDPI 显示覆盖写入 /Library/Displays/Contents/Resources/Overrides（既有同名文件会先备份到应用私有目录）。重启 macOS 后生效。"
            case .restore:
                return "将请求管理员授权，恢复安装前的备份或移除 QuintBar 写入的显示覆盖。完全生效需重启 macOS。"
            }
        }
    }
}

/// Compact menu-bar / status-panel quick brightness & Night Shift strip (zero extra persistent status bar icon).
struct DisplayMenuBarQuickStrip: View {
    @ObservedObject var controller: DisplayModeController
    var onOpenDisplaySettings: (() -> Void)? = nil
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = MenuBarPalette(scheme)
        let activeRow = controller.activeMouseDisplay ?? controller.selectedDisplay
        if let row = activeRow {
            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    Image(systemName: row.isBuiltin ? "laptopcomputer" : "display")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ink.aqua)
                    Text(row.name)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(row.brightnessChannel == .softwareGamma ? "软件调暗" : "亮度")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(ink.muted)
                    Spacer(minLength: 4)
                    Text("\(Int((row.brightness * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(ink.text)

                    Button {
                        _ = controller.toggleNightShift()
                    } label: {
                        let nightOn = controller.nightShift.isSupported ? controller.nightShift.isEnabled : (row.warmth > 0.05)
                        HStack(spacing: 3) {
                            Image(systemName: nightOn ? "moon.stars.fill" : "moon")
                                .font(.system(size: 11))
                            Text("夜览")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(nightOn ? ink.base : ink.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(nightOn ? ink.aqua : ink.text.opacity(0.09), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("切换夜晚护眼模式")

                    if let onOpenDisplaySettings {
                        Button(action: onOpenDisplaySettings) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(ink.muted)
                                .frame(width: 24, height: 22)
                                .background(ink.text.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .help("打开显示器与屏幕助手设置")
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "sun.min")
                        .font(.system(size: 11))
                        .foregroundStyle(ink.muted)
                    Slider(
                        value: Binding(
                            get: { row.brightness },
                            set: { controller.setBrightness($0, for: row.id) }
                        ),
                        in: 0.0...1.0
                    )
                    .controlSize(.small)
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(ink.aqua)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(height: 62)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(ink.text.opacity(0.055))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(ink.text.opacity(0.09), lineWidth: 0.7)
                    .allowsHitTesting(false)
            }
            .onAppear {
                if controller.displays.isEmpty {
                    controller.refresh()
                }
            }
        }
    }
}
