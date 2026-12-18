import AppKit
import Combine
import SwiftUI

struct DisplaySettingsView: View {
    @ObservedObject var controller: DisplayModeController
    @State private var pending: PendingAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SettingsHero(
                symbol: "display",
                tint: FeatureTint.window,
                title: "显示器清晰放大",
                caption: "不降低分辨率：让 macOS 用 2× 像素渲染更大的界面。专门用于已实测的 MSI MD342CQP。"
            ) {
                Button("重新检测") { controller.refresh() }
                    .disabled(controller.isBusy)
            }

            if let error = controller.errorMessage {
                SettingsNotice(text: error, tone: .red, symbol: "exclamationmark.triangle.fill")
            }
            if let status = controller.statusMessage {
                SettingsNotice(text: status, tone: FeatureTint.window, symbol: "checkmark.circle.fill")
            }
            if controller.needsRestart {
                SettingsNotice(
                    text: "系统覆盖的改动需要重启 macOS 后才会被加载。重启后回到这里点击「清晰放大」。当前正在使用的显示模式不会立刻改变。",
                    tone: .orange,
                    symbol: "restart")
            }

            currentDisplays
            if let row = controller.displays.first(where: { $0.preset != nil }), let preset = row.preset {
                clearModeCard(row: row, preset: preset)
                overrideCard(row: row, preset: preset)
            } else {
                SettingsCard(title: "没有匹配的已适配显示器") {
                    Text("当前连接的显示器中没有 MSI MD342CQP（VID \(String(format: "0x%04X", DisplayHiDPIPreset.msiMD342CQP.vendorID)) / PID \(String(format: "0x%04X", DisplayHiDPIPreset.msiMD342CQP.productID))）。本页只展示当前状态，不会写入任何系统配置。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            explanation
        }
        .onAppear { controller.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in
            controller.refresh()
        }
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(
                get: { pending != nil },
                set: { if !$0 { pending = nil } }),
            titleVisibility: .visible,
            presenting: pending
        ) { action in
            Button(action.confirmTitle) { run(action) }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }

    // MARK: - Cards

    private var currentDisplays: some View {
        SettingsCard(title: "当前显示器", caption: "「界面」是窗口和字体使用的逻辑尺寸，「实际」是 macOS 渲染的像素尺寸。") {
            if controller.displays.isEmpty {
                Text("没有读取到显示器。")
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            } else {
                ForEach(Array(controller.displays.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { SettingsDivider() }
                    displayRow(row)
                }
            }
        }
    }

    private func displayRow(_ row: DisplayModeController.Row) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: row.isBuiltin ? "laptopcomputer" : "display")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(row.clearModeActive ? FeatureTint.window : .secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(row.name).font(.system(size: 13, weight: .medium))
                    badge(row.isHiDPI ? "HiDPI" : "LoDPI", active: row.isHiDPI)
                    if row.preset != nil { badge("已适配", active: true) }
                }
                Text(row.currentText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let preset = row.preset {
                    Text("清晰放大目标：界面 \(preset.resolutionText) · 按 \(preset.backingText) 渲染 · \(preset.refreshText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if row.clearModeActive {
                Label("清晰放大中", systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(FeatureTint.window)
                    .labelStyle(.titleAndIcon)
            } else if row.nativeModeActive {
                Text("原生模式").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }

    private func badge(_ text: String, active: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(active ? FeatureTint.window : .secondary)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background((active ? FeatureTint.window : Color.secondary).opacity(0.13), in: Capsule())
    }

    private func clearModeCard(row: DisplayModeController.Row, preset: DisplayHiDPIPreset) -> some View {
        SettingsCard(
            title: "\(preset.displayName) · 清晰放大",
            caption: "清晰放大只改变界面大小：字体和窗口先按 2× 像素渲染，再由显示器缩放到原生 3440×1440，因此不会像直接降分辨率那样发虚。"
        ) {
            SettingsRow(title: "清晰放大", caption: "推荐。界面比原生 3440×1440 大约 \(preset.enlargementPercent - 100)%，仍然清晰。", symbol: "sparkles") {
                HStack(spacing: 8) {
                    Text("\(preset.resolutionText)  HiDPI")
                        .font(.callout.weight(.medium).monospacedDigit())
                    Button(row.clearModeActive ? "正在使用" : "切换") {
                        controller.switchClearMode(true, displayID: row.id)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        (row.clearModeActive && row.refreshRate >= preset.refreshRate - 1) ||
                            !row.clearModeAvailable)
                }
            }
            SettingsDivider()
            SettingsRow(title: "原生模式", caption: "3440×1440，画面最锐利，但界面最小。", symbol: "1.circle") {
                HStack(spacing: 8) {
                    Text(preset.nativeText).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    Button("恢复原生") {
                        controller.switchClearMode(false, displayID: row.id)
                    }
                    .disabled(row.nativeModeActive || !row.nativeModeAvailable)
                }
            }
            SettingsDivider()
            HStack(spacing: 10) {
                Image(systemName: row.clearModeAvailable ? "checkmark.seal.fill" : "hourglass")
                    .foregroundStyle(row.clearModeAvailable ? FeatureTint.window : .orange)
                Text(row.clearModeAvailable
                    ? (row.clearModeActive ? "当前正在使用清晰放大：\(preset.resolutionText) HiDPI @ \(preset.refreshText)。" : "系统已经提供清晰放大模式，点「切换」即可立即生效，无需重启。")
                    : "系统目前没有提供 \(preset.resolutionText) HiDPI 模式。请先在下方安装或修复系统覆盖，然后重启 macOS。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    private func overrideCard(row: DisplayModeController.Row, preset: DisplayHiDPIPreset) -> some View {
        SettingsCard(title: "系统覆盖配置（一次性安装）", caption: "macOS 默认只给这块屏提供 1× 模式。显示覆盖文件让系统额外列出 2× 的 \(preset.resolutionText) 模式；安装和移除都需要管理员授权，而且要重启 macOS 才会生效。") {
            VStack(alignment: .leading, spacing: 10) {
                Label(overrideTitle(row.override, preset: preset), systemImage: overrideSymbol(row.override))
                    .font(.callout.weight(.medium))
                    .foregroundStyle(row.override == .managed ? FeatureTint.window : .primary)
                Text(overrideDetail(row.override, preset: preset))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if row.override == .managed {
                        Button("移除 QuintBar 覆盖并还原…") { pending = .restore(row.id) }
                            .disabled(controller.isBusy)
                        Button("还原原生模式") { controller.switchClearMode(false, displayID: row.id) }
                            .disabled(row.nativeModeActive || !row.nativeModeAvailable)
                    } else {
                        Button(row.override == .external ? "用 QuintBar 配置接管…" : "安装清晰放大覆盖…") {
                            pending = .install(row.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(controller.isBusy)
                    }
                    Spacer(minLength: 0)
                }
                Text("配置文件：\(preset.overrideURL.path)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.tertiary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }

    private var explanation: some View {
        SettingsCard(title: "它是怎么做到的") {
            SettingsStep(index: 1, title: "保持原生输出",
                         detail: "显示器继续按 3440×1440、120 Hz 输出，没有换成模糊的低分辨率档。")
            SettingsStep(index: 2, title: "2× 渲染后缩放",
                         detail: "界面按 2580×1080 排版，系统实际渲染 5160×2160，再缩到面板的 3440×1440。字变大了，边缘仍然来自高像素渲染。")
            SettingsStep(index: 3, title: "只对已实测型号生效",
                         detail: "当前仅为 MSI MD342CQP（VID 0x3669 / PID 0x30C5）写入覆盖配置。它会影响所有同型号显示器；其它显示器只展示、不会写入。")
            SettingsStep(index: 4, title: "与 BetterDisplay 的关系",
                         detail: "如果检测到其它来源的同一覆盖文件（例如 BetterDisplay），切换模式仍然可用，但安装 QuintBar 配置前会先备份，并提示你确认替换；不会静默覆盖。")
        }
    }

    private func overrideTitle(_ state: DisplayModeController.OverrideState, preset: DisplayHiDPIPreset) -> String {
        switch state {
        case .missing:
            return "尚未安装系统覆盖"
        case .managed:
            return "已安装 QuintBar 的系统覆盖"
        case .external:
            return "检测到其它来源的系统覆盖"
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
            return "安装后会把一个只包含必要模式的显示覆盖文件写到系统目录，并先备份原有文件。需要重启后才会出现清晰放大模式。"
        case .managed:
            return "系统覆盖与 QuintBar 写入的内容一致，这是系统提供 \(preset.resolutionText) HiDPI 的必需文件，请保留。"
        case .external:
            return "可能是 BetterDisplay 的平滑缩放（Flexible scaling）或其它工具生成的文件。其现有 HiDPI 模式可以继续用；若要让 QuintBar 全权管理，可接管并只保留已实测的一档。接管前请先退出或关闭 BetterDisplay 对此显示器的系统配置，避免两边互相覆盖。"
        }
    }

    // MARK: - Confirmed privileged actions

    private func run(_ action: PendingAction) {
        pending = nil
        switch action {
        case .install(let displayID):
            Task { @MainActor in await controller.installOverride(displayID: displayID) }
        case .restore(let displayID):
            Task { @MainActor in await controller.restoreOriginalOverride(displayID: displayID) }
        }
    }

    private enum PendingAction: Identifiable {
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
                return "接下来会请求管理员授权，写入 /Library/Displays/Contents/Resources/Overrides 下的显示覆盖文件。现有的同型号覆盖会先备份到 QuintBar 的应用数据目录。这个配置只包含界面 2580×1080 的 2× HiDPI 模式，会替换掉 BetterDisplay 等工具生成的其它中间档位。请先退出或关闭其它工具的显示器覆盖管理。重启 macOS 后生效。"
            case .restore:
                return "会把系统覆盖恢复为安装 QuintBar 之前的备份；如果当时没有旧文件，则删除 QuintBar 写入的覆盖。若当前正在使用清晰放大，会先切回 3440×1440 原生模式。需要管理员授权，完全生效需要重启 macOS。"
            }
        }
    }
}
