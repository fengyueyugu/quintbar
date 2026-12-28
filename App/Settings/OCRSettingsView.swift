import SwiftUI

struct OCRSettingsView: View {
    @ObservedObject var tool: ScreenshotTool
    @ObservedObject var hotKeys: ToolCommandHotKeys
    @Environment(\.colorScheme) private var scheme
    var inspect: ((ShortcutChord?) -> Void)? = nil

    private var boundChord: ShortcutChord? {
        hotKeys.bindings.first { $0.command == .recognizeRegion }?.chord
    }
    private var accent: Color { SettingsPalette.accent(for: scheme) }
    private var attention: Color { SettingsPalette.attention(for: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsHero(
                symbol: "text.viewfinder",
                tint: accent,
                title: "屏幕取字",
                caption: "框选屏幕区域，离线识别并编辑文字。",
                shortcut: boundChord?.displayName
            ) {
                Button(action: tool.captureTextArea) {
                    Label("框选识别", systemImage: "text.viewfinder")
                }
                .buttonStyle(SettingsPrimaryButtonStyle())
                .disabled(tool.busy)
                if let recent = tool.recent {
                    Button { tool.recognizeResult(recent) } label: {
                        Label("识别上次截图", systemImage: "doc.text.viewfinder")
                    }
                    .buttonStyle(SettingsSecondaryButtonStyle())
                    .disabled(tool.busy)
                }
                if tool.busy {
                    Button("取消", action: tool.cancel)
                        .buttonStyle(SettingsSecondaryButtonStyle())
                }
            }

            if tool.needsPermission {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsNotice(text: "取字需要「屏幕录制」权限。", tone: attention, symbol: "lock.shield")
                    HStack(spacing: 8) {
                        Button("申请权限", action: tool.requestScreenPermission)
                            .buttonStyle(SettingsPrimaryButtonStyle()).controlSize(.small)
                        Button("系统设置", action: tool.openScreenSettings)
                            .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            }

            SettingsCard(title: "快捷键", caption: "复制识别结果后自动回到原应用。") {
                ToolCommandHotKeyRow(hotKeys: hotKeys, title: "框选识别", symbol: "text.viewfinder",
                                     command: .recognizeRegion)
            }

            SettingsCard(title: "识别能力") {
                SettingsRow(title: "语言", symbol: "character.book.closed") {
                    Text("简体中文 · 英文混排").font(.callout).foregroundStyle(.secondary)
                }
                SettingsDivider()
                SettingsRow(title: "处理方式", symbol: "cpu") {
                    Text("本机离线识别").font(.callout).foregroundStyle(.secondary)
                }
                SettingsDivider()
                SettingsRow(title: "选区", symbol: "rectangle.dashed") {
                    Text("支持跨显示器框选").font(.callout).foregroundStyle(.secondary)
                }
            }

            SettingsCard(title: "流程") {
                SettingsStep(index: 1, title: "框选文字", detail: "松开后弹出可编辑的结果窗。")
                SettingsStep(index: 2, title: "校对修改", detail: "识别完成即可直接编辑。")
                SettingsStep(index: 3, title: "复制返回", detail: "按 ↩ 复制并返回原应用，Esc 关闭。")
            }
        }
    }
}
