import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsView: View {
    @ObservedObject var controller: ClipboardController
    var shortcutRow: AnyView? = nil

    @State private var showingClearConfirm = false
    @State private var customBundleID = ""
    private let tint = FeatureTint.input

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heroSection
            privacyNotice
            if let error = controller.errorMessage, !error.isEmpty {
                SettingsNotice(text: error, tone: .orange, symbol: "exclamationmark.triangle.fill")
            }
            if let shortcutRow {
                SettingsCard(title: "快捷呼出", caption: "在任意应用中呼出剪贴板历史浮动面板，支持键盘搜索、固定与回放。") {
                    shortcutRow
                }
            }
            retentionAndStorageCard
            pasteBehaviorCard
            excludedAppsCard
        }
        .alert("清空全部剪贴板历史？", isPresented: $showingClearConfirm) {
            Button("取消", role: .cancel) {}
            Button("立即清空", role: .destructive) {
                controller.clearAllHistory()
            }
        } message: {
            Text("将永久删除本机加密保存的全部剪贴板条目（含已固定项）并重置本地加密密钥，无法恢复。")
        }
    }

    private var heroSection: some View {
        SettingsHero(
            symbol: "doc.on.clipboard",
            tint: tint,
            title: "剪贴板历史",
            caption: "自动在本机加密保留最近复制的文本、图片与文件引用；跳过密码管理器保密内容，关闭后立即停止监听。"
        ) {
            Toggle("启用剪贴板历史", isOn: Binding(
                get: { controller.settings.enabled },
                set: { controller.setEnabled($0) }
            ))
            .toggleStyle(.switch)

            Button("打开历史面板") {
                controller.showPanel()
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)

            if controller.settings.enabled {
                Button(controller.isPaused ? "恢复记录" : "暂停记录") {
                    controller.togglePaused()
                }
            }

            if !controller.items.isEmpty {
                Button("清空历史…", role: .destructive) {
                    showingClearConfirm = true
                }
            }
        } footer: {
            let usedText = ByteCountFormatter.string(fromByteCount: Int64(controller.totalStoredBytes), countStyle: .file)
            let budgetMB = controller.settings.maxTotalBytes / (1024 * 1024)
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Text(statusSummaryText + " · 已保存 \(controller.items.count)/\(controller.settings.maxItems) 条（\(usedText) / \(budgetMB) MiB）")
                    .font(.callout)
                Spacer()
                if let msg = controller.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private var statusDotColor: Color {
        if !controller.settings.enabled { return .secondary }
        return controller.isPaused ? .orange : .green
    }

    private var statusSummaryText: String {
        if !controller.settings.enabled { return "未启用（零后台监听）" }
        return controller.isPaused ? "已暂停记录" : "正在加密记录"
    }

    private var privacyNotice: some View {
        SettingsNotice(
            text: "本机隐私保护：所有记录均以 AES-GCM 加密存放于当前账户 0700/0600 目录下（不访问钥匙串、不上云、不进入可携带配置导出），自动忽略 1Password、系统密码框（Secure Input）及保密/临时剪贴板项。",
            tone: tint,
            symbol: "lock.shield"
        )
    }

    private var retentionAndStorageCard: some View {
        SettingsCard(
            title: "容量上限与生命周期",
            caption: "超出条数或总容量预算时，自动按时间淘汰最旧的未固定记录；单条上限 16 MiB。"
        ) {
            SettingsRow(title: "最大保留条数", caption: "默认保留最近 100 条记录。", symbol: "number") {
                Picker("最大保留条数", selection: Binding(
                    get: { controller.settings.maxItems },
                    set: { controller.setMaxItems($0) }
                )) {
                    ForEach([25, 50, 100, 200, 500], id: \.self) { count in
                        Text("\(count) 条").tag(count)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            SettingsDivider()
            SettingsRow(title: "加密磁盘总预算", caption: "防止连续复制大图占满磁盘，默认 128 MiB。", symbol: "internaldrive") {
                let currentMB = max(16, controller.settings.maxTotalBytes / (1024 * 1024))
                Picker("加密磁盘总预算", selection: Binding(
                    get: { currentMB },
                    set: { controller.setMaxTotalMegabytes($0) }
                )) {
                    ForEach([32, 64, 128, 256], id: \.self) { mb in
                        Text("\(mb) MiB").tag(mb)
                    }
                }
                .labelsHidden()
                .frame(width: 110)
            }
            SettingsDivider()
            SettingsRow(
                title: "退出 QuintBar 时自动清空历史",
                caption: "关闭时跨重启加密保留；开启后每次退出应用都会销毁全部历史记录与密钥。",
                symbol: "trash.slash"
            ) {
                Toggle("退出 QuintBar 时自动清空历史", isOn: Binding(
                    get: { controller.settings.clearOnQuit },
                    set: { controller.setClearOnQuit($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
        }
    }

    private var pasteBehaviorCard: some View {
        SettingsCard(
            title: "回放与自动粘贴",
            caption: "在历史面板按回车始终先将内容写回系统剪贴板；开启自动粘贴后会进一步向前台应用发送 ⌘V。"
        ) {
            SettingsRow(
                title: "选中后自动粘贴到前台应用",
                caption: "需要辅助功能权限；遇到系统密码框（安全输入）时自动降级为仅写回剪贴板。",
                symbol: "arrow.turn.down.left"
            ) {
                Toggle("选中后自动粘贴到前台应用", isOn: Binding(
                    get: { controller.settings.autoPaste },
                    set: { controller.setAutoPaste($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            if controller.settings.autoPaste && !controller.accessibilityGranted {
                SettingsDivider()
                SettingsRow(
                    title: "辅助功能尚未授权",
                    caption: "当前选中历史记录仅会写回系统剪贴板，授权后即可直接粘贴。",
                    symbol: "hand.raised"
                ) {
                    Button("打开辅助功能设置…") {
                        controller.openAccessibilitySettings()
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var excludedAppsCard: some View {
        SettingsCard(
            title: "忽略的来源应用",
            caption: "当下列应用位于前台时，复制的内容不会被记录到剪贴板历史。"
        ) {
            ForEach(controller.settings.excludedBundleIDs, id: \.self) { bundleID in
                SettingsRow(title: bundleID, symbol: "eye.slash") {
                    Button {
                        controller.removeExcludedBundleID(bundleID)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .help("移除此排除项")
                    .accessibilityLabel("移除排除应用 " + bundleID)
                }
                SettingsDivider()
            }
            HStack(spacing: 8) {
                TextField("输入 Bundle ID（如 com.example.secret）", text: $customBundleID)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        controller.addExcludedBundleID(customBundleID)
                        customBundleID = ""
                    }
                Button("添加") {
                    controller.addExcludedBundleID(customBundleID)
                    customBundleID = ""
                }
                .controlSize(.small)
                .disabled(customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("选择应用…") {
                    chooseAppToExclude()
                }
                .controlSize(.small)

                Button("恢复默认") {
                    controller.resetExcludedBundleIDs()
                }
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func chooseAppToExclude() {
        let panel = NSOpenPanel()
        panel.title = "选择要忽略剪贴板记录的应用"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let bundleID = Bundle(url: url)?.bundleIdentifier {
                controller.addExcludedBundleID(bundleID)
            }
        }
    }
}
