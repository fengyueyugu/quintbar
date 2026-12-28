import SwiftUI

struct PermissionPanel: View {
    @ObservedObject var model: ToolModel
    @ObservedObject private var screenshots: ScreenshotTool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    init(model: ToolModel) {
        self.model = model
        self.screenshots = model.screenshots
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("权限与签名").font(.title2.weight(.semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .workbenchActionButton(primary: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    permissionRow(
                        "辅助功能",
                        detail: "用于手势、键盘改键、窗口控制、划词与菜单栏展开。",
                        allowed: model.trusted,
                        alreadyAsked: model.accessPromptIssued,
                        path: "辅助功能",
                        request: model.requestAccessibility,
                        settings: model.openAccessibilitySettings
                    )
                    Divider()
                    permissionRow(
                        "截图与录屏",
                        detail: "用于区域截图、短录屏与屏幕取字。",
                        allowed: model.screenAllowed,
                        alreadyAsked: screenshots.requestedScreenAccess,
                        path: "屏幕与系统音频录制",
                        request: { screenshots.requestScreenPermission(); model.refreshOnActivation() },
                        settings: screenshots.openScreenSettings
                    )
                    if QuintBarCapabilities.isFinderBuilt {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 10) {
                                Label(
                                    "Finder 扩展 · " + (model.finderEnabled ? "已启用" : "待启用"),
                                    systemImage: model.finderEnabled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                                )
                                .font(.headline)
                                .foregroundStyle(model.finderEnabled ? WorkbenchColors.success(for: scheme) : WorkbenchColors.attention(for: scheme))
                                Spacer()
                                if !model.finderEnabled {
                                    Button("启用", action: model.enableFinderExtension)
                                        .workbenchActionButton(primary: true)
                                }
                                Button("管理扩展", action: model.openFinderSettings)
                                    .workbenchSecondaryButton()
                            }
                            Text("在 Finder 右键菜单提供新建文件、移动、暂存架和打开终端。")
                                .font(.callout).workbenchSecondaryText()
                            if let msg = model.finderActivationMessage {
                                Text(msg).font(.caption).workbenchSecondaryText()
                            }
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Label(
                                "系统通知 · " + model.notificationStatusText,
                                systemImage: model.notificationAuthorized ? "checkmark.circle.fill" : "bell.badge"
                            )
                            .font(.headline)
                            .foregroundStyle(model.notificationAuthorized ? WorkbenchColors.success(for: scheme) : .primary)
                            Spacer()
                            if !model.notificationAuthorized && model.notificationStatusText == "按需申请" {
                                Button("授权", action: model.requestNotifications)
                                    .workbenchActionButton(primary: true)
                            }
                            Button("系统设置", action: model.openNotificationSettings)
                                .workbenchSecondaryButton()
                        }
                        Text("用于插件的定时横幅与声音提醒。")
                            .font(.callout).workbenchSecondaryText()
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 5) {
                        Text("运行副本").font(.headline)
                        Text(model.identity.path).font(.callout).textSelection(.enabled)
                        Text(model.identity.signer).font(.caption).workbenchSecondaryText().textSelection(.enabled)
                        if !model.identity.shortHash.isEmpty || !model.identity.certificateFingerprint.isEmpty {
                            Text("v\(model.version)" + (model.identity.shortHash.isEmpty ? "" : " · \(model.identity.shortHash)") + (model.identity.certificateFingerprint.isEmpty ? "" : " · \(model.identity.certificateFingerprint)"))
                                .font(.system(.caption, design: .monospaced))
                                .workbenchTertiaryText()
                        }
                    }
                    .padding(13)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .modifier(WorkbenchSurface(radius: 12))
                }
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 460)
            if let message = model.permissionResetMessage {
                Text(message).font(.caption).workbenchSecondaryText()
            }
            HStack {
                Button("重置授权", action: model.resetPermissions)
                    .workbenchSecondaryButton()
                    .help("清除旧签名授权记录以便重新授权")
                Spacer()
                Button("重新检查") { model.refresh() }
                    .workbenchSecondaryButton()
            }
        }
        .padding(22)
        .frame(width: 540)
        .background { WorkbenchBackdrop().ignoresSafeArea() }
        .onAppear { model.refresh() }
    }

    private func permissionRow(
        _ title: String,
        detail: String,
        allowed: Bool,
        alreadyAsked: Bool,
        path: String,
        request: @escaping () -> Void,
        settings: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Label(title + (allowed ? " · 已授权" : " · 待授权"),
                      systemImage: allowed ? "checkmark.circle.fill" : "lock.circle")
                    .font(.headline)
                    .foregroundStyle(allowed ? WorkbenchColors.success(for: scheme) : .primary)
                Spacer()
                if !allowed {
                    Button(alreadyAsked ? "重新申请" : "申请", action: request)
                        .workbenchActionButton(primary: true)
                        .accessibilityLabel((alreadyAsked ? "重新申请" : "申请") + title)
                }
                Button("系统设置", action: settings)
                    .workbenchSecondaryButton()
                    .accessibilityLabel("打开" + title + "系统设置")
            }
            Text(detail).font(.callout).workbenchSecondaryText()
            if !allowed {
                Text("若未弹窗，请在「系统设置 → 隐私与安全性 → \(path)」中打开 QuintBar。")
                    .font(.caption).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
                if model.identity.isAdHoc {
                    Text("当前为临时签名；更新后若权限未生效，可移除旧条目再重新申请。")
                        .font(.caption).workbenchTertiaryText().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
