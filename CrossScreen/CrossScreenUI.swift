import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CrossScreenSettingsView: View {
    @ObservedObject var controller: CrossScreenLinkController
    @Environment(\.colorScheme) private var scheme
    @State private var manualHostText = ""
    @State private var showManualHost = false

    private var snapshot: CrossScreenSnapshot { controller.snapshot }
    private var settings: CrossScreenSettings { controller.settings }
    private var tint: Color { WorkbenchColors.accent(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            hero
            if let notice = snapshot.leaveDeskNotice, !notice.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsNotice(text: notice,
                                   tone: snapshot.needsUniversalControlReview ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme),
                                   symbol: snapshot.needsUniversalControlReview ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    if snapshot.needsUniversalControlReview {
                        HStack(spacing: 8) {
                            Button("打开显示器设置（核对通用控制）") { controller.openDisplaysSettings() }
                                .workbenchActionButton(primary: true).controlSize(.small)
                            Text("提示：无需关闭系统蓝牙，以免断开无线妙控板、键盘或耳机。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.leading, 4)
                    }
                }
            }
            if let error = snapshot.errorText, !error.isEmpty {
                SettingsNotice(text: error, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
            }
            roleAndDisplaysCard
            universalControlCard
            thunderboltCompanionCard
            bleAndDiagnosticsCard
        }
        .onAppear {
            controller.refreshStatus()
            manualHostText = controller.settings.peerHost
            showManualHost = !controller.settings.peerHost.isEmpty
        }
    }

    // MARK: - Hero

    private var hero: some View {
        SettingsHero(
            symbol: "rectangle.connected.to.line.below",
            tint: tint,
            title: "设备互联",
            caption: "基于系统通用控制，提供防断联保活、雷雳亮屏联动与一键断开。"
        ) {
            Toggle("启用设备互联", isOn: Binding(
                get: { snapshot.enabled },
                set: { controller.setEnabled($0) }
            ))
            .toggleStyle(.switch)

            if snapshot.enabled && snapshot.role == .host {
                if snapshot.paused {
                    Button("恢复连接") { controller.resume() }
                        .workbenchActionButton(primary: true)
                        .help("恢复通用控制并唤醒对端屏幕")
                } else {
                    Button("断开连接", role: .destructive) { controller.terminateInterconnect() }
                        .workbenchSecondaryButton()
                        .help("临时关闭通用控制，不影响系统蓝牙")
                }
            }
        } footer: {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(snapshot.phase.text + " · " + snapshot.statusText)
                    .font(.callout.weight(.medium))
                Spacer()
                Button("刷新") { controller.refreshStatus() }
                    .buttonStyle(.borderless).controlSize(.small)
            }
        }
    }

    private var statusColor: Color {
        switch snapshot.phase {
        case .connected: WorkbenchColors.success(for: scheme)
        case .listening, .discovering, .connecting: WorkbenchColors.action(for: scheme)
        case .paused: WorkbenchColors.attention(for: scheme)
        case .failed: .red
        case .off: .secondary
        }
    }

    // MARK: - Role & Native Multi-Display Arrangement

    private var roleAndDisplaysCard: some View {
        SettingsCard(
            title: "角色与屏幕排列",
            caption: "连接键盘和触控板的 Mac 选「主控端」，另一台选「被控端」。"
        ) {
            SettingsRow(title: "本机角色", symbol: "person.2") {
                Picker("本机角色", selection: Binding(
                    get: { snapshot.role },
                    set: { controller.setRole($0) }
                )) {
                    ForEach(CrossScreenRole.allCases) { role in
                        Text(role.title).tag(role)
                    }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 310)
            }
            SettingsDivider()
            SettingsRow(title: "登录后自动启用", caption: "重启或升级 QuintBar 后自动恢复监听与保活。", symbol: "power") {
                Toggle("登录后自动启用", isOn: Binding(
                    get: { settings.autoEnableAtLaunch },
                    set: { controller.setAutoEnableAtLaunch($0) }
                ))
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
            }
            SettingsDivider()
            SettingsRow(
                title: "在系统设置中编排 2~3 块屏幕位置",
                caption: "直接用系统自带的「显示器 → 排列」拖动主显示器、外接屏与笔记本内屏的左右/上下关系，保持原生丝滑过渡与完整触控板手势。",
                symbol: "display.2"
            ) {
                Button("打开系统显示器排列…") { controller.openDisplaysSettings() }
                    .workbenchSecondaryButton()
                    .controlSize(.small)
            }
        }
    }

    // MARK: - Native Universal Control Switches

    private var universalControlCard: some View {
        SettingsCard(
            title: "通用控制开关",
            caption: "检测系统通用控制状态，可一键开启并生效。"
        ) {
            if let checks = snapshot.universalControl {
                checkRow("允许指针和键盘在附近的 Mac 间移动", checks.mainSwitch)
                SettingsDivider()
                checkRow("拖过屏幕边缘来连接附近的 Mac", checks.edgePush)
                SettingsDivider()
                checkRow("自动重新连接附近的 Mac", checks.autoReconnect)
                SettingsDivider()
                checkRow("接力（Handoff）", checks.handoff)
            }
            SettingsDivider()
            HStack(spacing: 8) {
                if snapshot.universalControl?.coreSwitchesEnabled != true && !snapshot.paused {
                    Button("一键开启本机通用控制") { _ = controller.enableSystemUniversalControl() }
                        .workbenchActionButton(primary: true)
                }
                Button("通用控制高级设置…") { controller.openDisplaysSettings() }
                Button("Handoff 设置…") { controller.openHandoffSettings() }
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 10).controlSize(.small)
        }
    }

    private func checkRow(_ title: String, _ check: UniversalControlChecks.Check) -> some View {
        SettingsRow(title: title, symbol: "checklist") {
            Label(check.text, systemImage: check == .enabled ? "checkmark.circle.fill" :
                    (check == .disabled ? "xmark.circle.fill" : "questionmark.circle"))
                .font(.callout)
                .foregroundStyle(check == .enabled ? WorkbenchColors.success(for: scheme) : (check == .disabled ? WorkbenchColors.attention(for: scheme) : .secondary))
        }
    }

    // MARK: - Thunderbolt Companion & Wake Sync

    private var thunderboltCompanionCard: some View {
        SettingsCard(
            title: "雷雳亮屏联动",
            caption: "通过雷雳网线自动发现对端并同步唤醒屏幕，不接管键鼠。"
        ) {
            SettingsRow(
                title: "本机雷雳网桥",
                caption: snapshot.local.name + " · " + snapshot.local.model,
                symbol: "cable.connector"
            ) {
                let addrs = snapshot.transport.localAddresses.isEmpty ? snapshot.local.addresses : snapshot.transport.localAddresses
                Text(addrs.isEmpty ? "未检测到雷雳网桥地址" : addrs.joined(separator: "、"))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled).multilineTextAlignment(.trailing)
            }
            SettingsDivider()
            SettingsRow(
                title: "对端设备与屏幕状态",
                caption: peerCaption,
                symbol: "laptopcomputer"
            ) {
                HStack(spacing: 8) {
                    Text(peerStateLabel)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(snapshot.transport.connected ? WorkbenchColors.success(for: scheme) : .secondary)
                    if snapshot.enabled && !snapshot.paused {
                        Button("点亮对端屏幕") { controller.requestPeerWake() }
                            .controlSize(.small)
                            .disabled(snapshot.phase != .connected)
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "手动指定雷雳地址（可选）",
                caption: settings.peerHost.isEmpty ? "当前使用 bridge0 自动发现（推荐）" : "当前固定连接：\(settings.peerHost)",
                symbol: "network"
            ) {
                if snapshot.role == .host {
                    Button(showManualHost ? "收起" : "高级…") { showManualHost.toggle() }
                        .controlSize(.small)
                } else {
                    Text("监听端口 \(String(settings.port))")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
            if showManualHost && snapshot.role == .host {
                HStack(spacing: 8) {
                    TextField("留空自动发现，或填 169.254.x.x / fe80::…%bridge0", text: $manualHostText)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { controller.setPeerHostOverride(manualHostText) }
                    Button("应用") { controller.setPeerHostOverride(manualHostText) }
                        .controlSize(.small)
                    if !settings.peerHost.isEmpty {
                        Button("恢复自动发现") {
                            manualHostText = ""
                            controller.setPeerHostOverride("")
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 10)
            }
        }
    }

    private var peerCaption: String {
        guard snapshot.transport.connected else {
            return snapshot.enabled ? "插上雷雳线且对端开启设备互联后会自动连接" : "启用后自动在 bridge0 上发现对端"
        }
        let name = snapshot.peerStatus?.name ?? snapshot.transport.peerName ?? "对端 Mac"
        let rtt = String(format: "%.1f ms", snapshot.metrics.rttMilliseconds)
        if let peer = snapshot.peerStatus {
            let lid = peer.clamshell ? " · 合盖" : ""
            let uc = peer.universalControlEnabled ? " · 通用控制已开" : " · 通用控制未开"
            return "\(name)（\(peer.model)\(lid)\(uc)） · 有线往返 \(rtt)"
        }
        return "\(name) · 有线往返 \(rtt)"
    }

    private var peerStateLabel: String {
        guard snapshot.transport.connected else {
            return snapshot.paused ? "已手动断开" : "等待连接"
        }
        guard let peer = snapshot.peerStatus else { return "已连通" }
        if peer.locked { return "已点亮（待解锁）" }
        return peer.screenOn ? "已点亮解锁" : "屏幕已熄灭"
    }

    // MARK: - BLE Keep-Alive & Sanitized Diagnostics

    private var bleAndDiagnosticsCard: some View {
        SettingsCard(
            title: "BLE 近邻防断联保活与诊断",
            caption: "每 \(Int(snapshot.bluetooth.pulseInterval)) 秒广播 \(String(format: "%.1f", snapshot.bluetooth.pulseDuration)) 秒脉冲并持续扫描，防止系统通用控制出现 45 秒近邻误判断联。"
        ) {
            SettingsRow(title: "蓝牙保活状态", caption: snapshot.bluetooth.stateText, symbol: "dot.radiowaves.left.and.right") {
                HStack(spacing: 8) {
                    Text("权限：" + snapshot.bluetooth.authorization.text)
                        .font(.caption)
                        .foregroundStyle(snapshot.bluetooth.authorization == .allowed ? WorkbenchColors.success(for: scheme) : .secondary)
                    if snapshot.bluetooth.authorization == .denied {
                        Button("蓝牙设置…") { controller.openBluetoothSettings() }
                            .workbenchSecondaryButton()
                            .controlSize(.small)
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "运行指标与脱敏诊断",
                caption: "有线 RTT \(String(format: "%.1f ms", snapshot.metrics.rttMilliseconds)) · 亮屏联动 发送 \(snapshot.metrics.wakeSent) / 接收 \(snapshot.metrics.wakeReceived) · 重连 \(snapshot.metrics.reconnects)",
                symbol: "doc.text"
            ) {
                HStack(spacing: 8) {
                    Button("导出诊断…") { exportDiagnostics() }.controlSize(.small)
                    Button("清空") { controller.diagnostics.clear() }.controlSize(.small)
                }
            }
        }
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "导出设备互联脱敏诊断"
        panel.nameFieldStringValue = "QuintBar-设备互联诊断.txt"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? controller.diagnosticExportText().write(to: url, atomically: true, encoding: .utf8)
    }
}
