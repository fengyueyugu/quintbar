import SwiftUI

struct PermissionPanel: View {
    @ObservedObject var model: ToolModel
    @ObservedObject private var screenshots: ScreenshotTool

    init(model: ToolModel) {
        self.model = model
        self.screenshots = model.screenshots
    }
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("权限与签名").font(.title2.weight(.semibold))
                Spacer()
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction).workbenchGlassButton(prominent: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    row("辅助功能", detail: "手势、键盘改键与快捷输入、快捷工具锁屏、窗口控制、划词和展开其他应用的菜单栏图标", allowed: model.trusted,
                        alreadyAsked: model.accessPromptIssued, path: "辅助功能",
                        request: model.requestAccessibility, settings: model.openAccessibilitySettings)
                    Divider()
                    row("截图与录屏", detail: "框选截图、短录屏及从屏幕取字", allowed: model.screenAllowed,
                        alreadyAsked: screenshots.requestedScreenAccess, path: "屏幕与系统音频录制（或屏幕录制）",
                        request: { screenshots.requestScreenPermission(); model.refreshOnActivation() }, settings: screenshots.openScreenSettings)
                    if QuintBarCapabilities.isFinderBuilt {
                        Divider()
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 10) {
                                Label("Finder 右键扩展 · " + (model.finderEnabled ? "已启用" : "待启用"),
                                      systemImage: model.finderEnabled ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .font(.headline).foregroundStyle(model.finderEnabled ? Color.teal : Color.orange)
                                Spacer()
                                if !model.finderEnabled {
                                    Button("一键启用", action: model.enableFinderExtension)
                                        .workbenchGlassButton(prominent: true)
                                }
                                Button("扩展管理", action: model.openFinderSettings)
                                    .workbenchGlassButton()
                            }
                            Text("在 Finder 文件夹空白处或选中文件上提供新建文件、剪切移动、暂存架和终端打开等右键菜单。")
                                .font(.callout).workbenchSecondaryText()
                            if let msg = model.finderActivationMessage {
                                Text(msg).font(.caption).workbenchSecondaryText()
                            }
                        }
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 10) {
                            Label("系统通知 · " + model.notificationStatusText,
                                  systemImage: model.notificationAuthorized ? "checkmark.circle.fill" : "bell.badge")
                                .font(.headline).foregroundStyle(model.notificationAuthorized ? Color.teal : .primary)
                            Spacer()
                            if !model.notificationAuthorized && model.notificationStatusText == "按需申请" {
                                Button("授权通知", action: model.requestNotifications)
                                    .workbenchGlassButton(prominent: true)
                            }
                            Button("打开系统设置", action: model.openNotificationSettings)
                                .workbenchGlassButton()
                        }
                        Text("用于用户自定义插件的定时横幅与提示音提醒。")
                            .font(.callout).workbenchSecondaryText()
                    }
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        Text("当前运行副本").font(.headline)
                        Text(model.identity.path).textSelection(.enabled)
                        Text(model.identity.signer).workbenchSecondaryText().textSelection(.enabled)
                        if !model.identity.certificateFingerprint.isEmpty {
                            Text("证书 SHA-256 前缀  " + model.identity.certificateFingerprint)
                                .font(.system(.caption,design:.monospaced)).workbenchSecondaryText()
                        }
                        if !model.identity.shortHash.isEmpty {
                            Text("v" + model.version + "  ·  构建 " + model.identity.shortHash)
                                .font(.system(.caption, design: .monospaced)).workbenchSecondaryText()
                        }
                    }.padding(13).frame(maxWidth: .infinity, alignment: .leading).modifier(WorkbenchSurface(radius: 14))
                    if model.hasBundledSigningCertificate && !model.signingCertificateTrusted {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("未信任开发者证书").font(.subheadline.weight(.medium))
                                Text("信任后，后续版本更新将自动保留授权，无需重复授权。")
                                    .font(.caption).workbenchSecondaryText()
                            }
                            Spacer()
                            Button("信任开发者证书", action: model.trustBundledSigningCertificate)
                                .workbenchGlassButton(prominent: true)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).modifier(WorkbenchSurface(radius: 12))
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(maxHeight: 470)
            if let message = model.permissionResetMessage {
                Text(message).font(.caption).workbenchSecondaryText()
            }
            HStack {
                Button("一键清除授权", action: model.resetPermissions)
                    .workbenchGlassButton()
                    .help("清除系统记录的旧版本/临时签名授权脏数据，便于重新授权")
                Spacer()
                Button("重新检查") { model.refreshSigningCertificateTrust(force: true); model.refresh() }
                    .workbenchGlassButton()
            }
        }.padding(24).frame(width: 550)
            .background { WorkbenchBackdrop().ignoresSafeArea() }
            .onAppear { model.refresh() }
    }

    private func row(_ title: String, detail: String, allowed: Bool, alreadyAsked: Bool, path: String,
                     request: @escaping () -> Void, settings: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Label(title + (allowed ? " · 已授权" : " · 待授权"),
                      systemImage: allowed ? "checkmark.circle.fill" : "lock.circle")
                    .font(.headline).foregroundStyle(allowed ? Color.teal : .primary)
                Spacer()
                if !allowed {
                    Button(alreadyAsked ? "重新申请" : "申请" + title, action: request)
                        .workbenchGlassButton(prominent: true)
                        .accessibilityLabel((alreadyAsked ? "重新申请" : "申请") + title)
                }
                Button("打开系统设置", action: settings).workbenchGlassButton()
                    .accessibilityLabel("打开" + title + "系统设置")
            }
            Text(detail).font(.callout).workbenchSecondaryText()
            if !allowed {
                Text("如未出现弹窗，请到「系统设置 → 隐私与安全性 → \(path)」打开 QuintBar。返回后会自动检查。")
                    .font(.caption).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
                if model.identity.isAdHoc {
                    Text("此副本为临时签名。若升级后开关已开但未生效，请核对下方路径，仅移除这一项的旧副本，再点「重新申请」。")
                        .font(.caption).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
