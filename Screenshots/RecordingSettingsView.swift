import SwiftUI

/// Settings page for region video recording. Lives in the capture module; depends only on SwiftUI primitives.
struct RecordingSettingsView: View {
    @ObservedObject var tool: ScreenshotTool
    @AppStorage("recording.menuIndicator") private var showIndicator = true
    @ObservedObject private var recorder: ShortRecordingController
    @Environment(\.colorScheme) private var scheme
    var inspect: ((ShortcutChord?) -> Void)? = nil

    private var accent: Color { SettingsPalette.accent(for: scheme) }
    private var attention: Color { SettingsPalette.attention(for: scheme) }

    init(tool: ScreenshotTool, inspect: ((ShortcutChord?) -> Void)? = nil) {
        self.tool = tool
        self.inspect = inspect
        _recorder = ObservedObject(wrappedValue: tool.shortRecording)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsHero(
                symbol: recorder.state.actionIcon,
                tint: recorder.state == .recording ? FeatureTint.recording : accent,
                title: "录制视频",
                caption: "框选单屏区域录制视频，结束后可裁剪并保存。",
                shortcut: tool.recordingHotKey?.displayName
            ) {
                Button(action: tool.startShortRecording) {
                    Label(recorder.state == .recording
                        ? String(format: "停止录制 · %.0f 秒", recorder.elapsedSeconds)
                        : recorder.state.actionTitle, systemImage: recorder.state.actionIcon)
                        .monospacedDigit()
                }
                .buttonStyle(SettingsPrimaryButtonStyle(
                    fillOverride: recorder.state == .recording ? FeatureTint.recording : nil,
                    inkOverride: recorder.state == .recording ? .white : nil
                ))
                .disabled(recorder.state == .finalizing || (tool.busy && recorder.state == .idle))
            }

            if tool.needsPermission {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsNotice(text: "录制视频需要「屏幕录制」权限。", tone: attention, symbol: "lock.shield")
                    HStack(spacing: 8) {
                        Button("申请权限", action: tool.requestScreenPermission)
                            .buttonStyle(SettingsPrimaryButtonStyle()).controlSize(.small)
                        Button("系统设置", action: tool.openScreenSettings)
                            .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            } else if let message = recorder.statusMessage, !message.isEmpty {
                SettingsNotice(text: message)
            }

            SettingsCard(title: "快捷键", caption: "按一次开始框选，再按一次停止。") {
                SettingsRow(title: "开始 / 停止录制", symbol: "record.circle") {
                    HStack(spacing: 6) {
                        if let chord = tool.recordingHotKey, !tool.recordingHotKeyIsActive {
                            Button("重试") { tool.setRecordingHotKey(chord) }
                                .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                        }
                        if tool.recordingHotKey != nil {
                            Button("清除") { tool.setRecordingHotKey(nil) }
                                .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                        }
                        ShortcutRecorder(chord: Binding(get: { tool.recordingHotKey }, set: { tool.setRecordingHotKey($0) }))
                    }
                }.shortcutDestination("recording.shortcut")
                if !tool.recordingHotKeyError.isEmpty {
                    HStack(spacing: 8) {
                        Text(tool.recordingHotKeyError).font(.caption).foregroundStyle(attention)
                        if let rejected = tool.rejectedRecordingShortcut, let inspect {
                            Button("查看占用 " + rejected.displayName) { inspect(rejected) }
                                .buttonStyle(.plain)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(accent)
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }

            SettingsCard {
                SettingsRow(title: "录制时显示菜单栏红点", caption: "仅在实际采集画面时显示。", symbol: "menubar.rectangle") {
                    Toggle("录制指示", isOn: $showIndicator).labelsHidden().toggleStyle(.switch).controlSize(.small)
                        .quintbarOnChange(of: showIndicator) { _, _ in tool.onRecordingState?(recorder.state) }
                }
            }

            SettingsCard(title: "规格") {
                spec("选区", "单块显示器内的任意矩形区域", "rectangle.dashed")
                SettingsDivider()
                spec("画质", "H.264 · 最高 1920 × 1080 · 30 fps", "sparkles.tv")
                SettingsDivider()
                spec("时长", "最长 60 秒，到时自动停止", "timer")
                SettingsDivider()
                spec("声音", "不录制音频", "speaker.slash")
                SettingsDivider()
                spec("隐私", "红框与 QuintBar 自身窗口不入镜", "eye.slash")
            }

            SettingsCard(title: "流程") {
                SettingsStep(index: 1, title: "框选区域", detail: "拖出范围，松开即开始录制。")
                SettingsStep(index: 2, title: "正常操作", detail: "红框持续提示录制范围。")
                SettingsStep(index: 3, title: "剪辑并保存", detail: "拖动起止手柄预览并导出 MP4。")
            }
        }
    }

    private func spec(_ title: String, _ value: String, _ symbol: String) -> some View {
        SettingsRow(title: title, symbol: symbol) {
            Text(value).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
