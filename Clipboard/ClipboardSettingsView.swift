import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ClipboardSettingsView: View {
    @ObservedObject var controller: ClipboardController
    var shortcutDisplay: String? = nil
    var shortcutRow: AnyView? = nil

    @State private var showingClearConfirm = false
    @State private var customBundleID = ""
    @State private var showingCustomBundleInput = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var controlTint: Color { WorkbenchColors.controlTint(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            heroSection
            if let error = controller.errorMessage, !error.isEmpty {
                SettingsNotice(text: error, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle.fill")
            }
            if let shortcutRow {
                SettingsCard(title: "全局呼出与粘贴行为") {
                    shortcutRow
                    SettingsDivider()
                    autoPasteRow
                    if controller.settings.autoPaste && !controller.accessibilityGranted {
                        SettingsDivider()
                        accessibilityGuideRow
                    }
                }
            } else {
                SettingsCard(title: "回放与自动粘贴") {
                    autoPasteRow
                    if controller.settings.autoPaste && !controller.accessibilityGranted {
                        SettingsDivider()
                        accessibilityGuideRow
                    }
                }
            }
            retentionAndStorageCard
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

    // MARK: - Hero with Visual Storage Meter

    private var heroSection: some View {
        SettingsHero(
            symbol: "doc.on.clipboard",
            tint: accent,
            title: "剪贴板历史",
            caption: "所有记录以 AES-GCM 加密存放于本机 0700/0600 目录（零钥匙串弹窗、不上云、不进入可携带配置），自动跳过密码管理器与安全输入。",
            shortcut: shortcutDisplay
        ) {
            Toggle("启用剪贴板历史", isOn: Binding(
                get: { controller.settings.enabled },
                set: { controller.setEnabled($0) }
            ))
            .toggleStyle(.switch)

            Button("打开历史面板") {
                controller.showPanel()
            }
            .workbenchGlassButton(prominent: true)
            .tint(controlTint)

            if controller.settings.enabled {
                Button(controller.isPaused ? "恢复记录" : "暂停记录") {
                    controller.togglePaused()
                }
                .workbenchSecondaryButton()
            }

            if !controller.items.isEmpty {
                Button("清空…", role: .destructive) {
                    showingClearConfirm = true
                }
                .workbenchSecondaryButton()
            }
        } footer: {
            storageFooterMeter
        }
    }

    private var storageFooterMeter: some View {
        let usedBytes = controller.totalStoredBytes
        let maxBytes = max(1, controller.settings.maxTotalBytes)
        let byteRatio = min(1.0, Double(usedBytes) / Double(maxBytes))
        let countRatio = min(1.0, Double(controller.items.count) / Double(max(1, controller.settings.maxItems)))
        let fillRatio = max(byteRatio, countRatio)
        let usedText = ByteCountFormatter.string(fromByteCount: Int64(usedBytes), countStyle: .file)
        let budgetMB = controller.settings.maxTotalBytes / (1024 * 1024)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 7.5, height: 7.5)
                    .accessibilityHidden(true)
                Text(statusSummaryText)
                    .font(.system(size: 12.5, weight: .semibold))
                Text("·")
                    .workbenchTertiaryText()
                Text("\(controller.items.count) / \(controller.settings.maxItems) 条")
                    .font(.system(size: 12.5).monospacedDigit())
                    .workbenchSecondaryText()
                Text("·")
                    .workbenchTertiaryText()
                Text("\(usedText) / \(budgetMB) MiB")
                    .font(.system(size: 12.5).monospacedDigit())
                    .workbenchSecondaryText()
                Spacer()
                if let msg = controller.statusMessage, !msg.isEmpty {
                    Text(msg)
                        .font(.caption)
                        .workbenchTertiaryText()
                        .lineLimit(1)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(scheme == .dark ? 0.10 : 0.07))
                    Capsule()
                        .fill(accent.opacity(controller.settings.enabled ? 0.85 : 0.35))
                        .frame(width: max(fillRatio > 0 ? 6 : 0, geo.size.width * fillRatio))
                }
            }
            .frame(height: 4)
        }
    }

    private var statusDotColor: Color {
        if !controller.settings.enabled { return .secondary }
        return controller.isPaused ? WorkbenchColors.attention(for: scheme) : WorkbenchColors.success(for: scheme)
    }

    private var statusSummaryText: String {
        if !controller.settings.enabled { return "未启用（零后台监听）" }
        return controller.isPaused ? "已暂停记录" : "正在加密记录"
    }

    // MARK: - Auto-Paste Rows

    private var autoPasteRow: some View {
        SettingsRow(
            title: "选中后自动粘贴到前台应用",
            caption: "回车写回剪贴板后自动向原前台窗口发送 ⌘V；遇密码框（安全输入）自动降级为仅复制。",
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
    }

    private var accessibilityGuideRow: some View {
        SettingsRow(
            title: "辅助功能尚未授权",
            caption: "当前选中历史记录仅会写回系统剪贴板，授权后即可直接粘贴。",
            symbol: "hand.raised"
        ) {
            Button("打开辅助功能设置…") {
                controller.openAccessibilitySettings()
            }
            .controlSize(.small)
            .workbenchSecondaryButton()
        }
    }

    // MARK: - Retention & Lifecycle

    private var retentionAndStorageCard: some View {
        SettingsCard(
            title: "容量预算与生命周期",
            caption: "超出上限时按时间自动淘汰最旧的未固定记录；单条上限 16 MiB。"
        ) {
            SettingsRow(title: "最大保留条数", symbol: "list.number") {
                HStack(spacing: 5) {
                    ForEach([25, 50, 100, 200, 500], id: \.self) { count in
                        pillChoice(
                            label: "\(count)",
                            selected: controller.settings.maxItems == count
                        ) {
                            controller.setMaxItems(count)
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(title: "加密磁盘总预算", symbol: "internaldrive") {
                let currentMB = max(16, controller.settings.maxTotalBytes / (1024 * 1024))
                HStack(spacing: 5) {
                    ForEach([32, 64, 128, 256], id: \.self) { mb in
                        pillChoice(
                            label: "\(mb)M",
                            selected: currentMB == mb
                        ) {
                            controller.setMaxTotalMegabytes(mb)
                        }
                    }
                }
            }
            SettingsDivider()
            SettingsRow(
                title: "退出 QuintBar 时自动清空历史",
                caption: "关闭时跨重启加密保留；开启后每次退出应用都会销毁全部历史密文与本地密钥。",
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

    private func pillChoice(label: String, selected: Bool, action: @escaping () -> Void) -> some View {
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

    // MARK: - Excluded Applications (Iconified Chips)

    private var excludedAppsCard: some View {
        SettingsCard(
            title: "隐私忽略应用（\(controller.settings.excludedBundleIDs.count)）",
            caption: "当下列密码管理器或敏感应用位于前台时，复制的内容绝不记入历史。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                    ForEach(controller.settings.excludedBundleIDs, id: \.self) { bundleID in
                        ExcludedAppChip(bundleID: bundleID) {
                            controller.removeExcludedBundleID(bundleID)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("从应用程序选择…") {
                        chooseAppToExclude()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()

                    Button(showingCustomBundleInput ? "收起手动输入" : "手动输入 Bundle ID…") {
                        showingCustomBundleInput.toggle()
                    }
                    .controlSize(.small)
                    .workbenchSecondaryButton()

                    Spacer()

                    Button("恢复默认清单") {
                        controller.resetExcludedBundleIDs()
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderless)
                    .workbenchSecondaryText()
                }

                if showingCustomBundleInput {
                    HStack(spacing: 8) {
                        TextField("输入 Bundle ID（如 com.example.vault）", text: $customBundleID)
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
                        .workbenchGlassButton(prominent: true)
                        .tint(controlTint)
                        .disabled(customBundleID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)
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

private struct ExcludedAppChip: View {
    let bundleID: String
    let onRemove: () -> Void
    @Environment(\.colorScheme) private var scheme

    private static let friendlyNames: [String: String] = [
        "com.agilebits.onepassword7": "1Password 7",
        "com.1password.1password": "1Password",
        "com.bitwarden.desktop": "Bitwarden",
        "com.apple.keychainaccess": "钥匙串访问",
        "com.apple.passwords": "Apple 密码",
        "com.lastpass.lastpass": "LastPass",
        "org.keepassxc.keepassxc": "KeePassXC"
    ]

    private var resolvedApp: (name: String, icon: NSImage?) {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let rawName = FileManager.default.displayName(atPath: appURL.path)
            let clean = rawName.hasSuffix(".app") ? String(rawName.dropLast(4)) : rawName
            return (clean, NSWorkspace.shared.icon(forFile: appURL.path))
        }
        let fallback = Self.friendlyNames[bundleID.lowercased()]
            ?? bundleID.split(separator: ".").last.map(String.init)
            ?? bundleID
        return (fallback, nil)
    }

    var body: some View {
        let info = resolvedApp
        HStack(spacing: 8) {
            if let icon = info.icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "lock.app.dashed")
                    .font(.system(size: 13, weight: .medium))
                    .workbenchSecondaryText()
                    .frame(width: 20, height: 20)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(info.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(bundleID)
                    .font(.system(size: 10, design: .monospaced))
                    .workbenchTertiaryText()
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 4)

            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .workbenchTertiaryText()
                    .frame(width: 18, height: 18)
                    .background(Color.primary.opacity(0.05), in: Circle())
            }
            .buttonStyle(.plain)
            .help("移除此忽略应用")
            .accessibilityLabel("移除排除应用 " + info.name)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(.primary.opacity(0.09), lineWidth: 0.75)
        }
    }
}
