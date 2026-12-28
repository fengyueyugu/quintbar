import AppKit
import SwiftUI

struct ScreenshotSettingsView: View {
    @ObservedObject var tool: ScreenshotTool
    @Environment(\.colorScheme) private var scheme
    var inspect: ((ShortcutChord?) -> Void)? = nil
    var openShelf: (() -> Void)? = nil
    /// Extra hotkey rows owned by the host (for example "重复上次截图"), rendered inside the shortcut card.
    var extraShortcuts: AnyView? = nil

    private var accent: Color { SettingsPalette.accent(for: scheme) }
    private var attention: Color { SettingsPalette.attention(for: scheme) }
    private var hasHistoryLinks: Bool {
        tool.lastRegion != nil || tool.recent != nil || tool.pinnedCount > 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if hasHistoryLinks {
                SettingsHero(symbol: "camera.viewfinder", tint: accent, title: "屏幕截图",
                             caption: "单击选中高亮范围，或拖动自由框选，支持标注、钉图与翻译。",
                             shortcut: tool.hotKey?.displayName) {
                    heroActions
                } footer: {
                    historyChips
                }
            } else {
                SettingsHero(symbol: "camera.viewfinder", tint: accent, title: "屏幕截图",
                             caption: "单击选中高亮范围，或拖动自由框选，支持标注、钉图与翻译。",
                             shortcut: tool.hotKey?.displayName) {
                    heroActions
                }
            }

            if tool.needsPermission {
                VStack(alignment: .leading, spacing: 8) {
                    SettingsNotice(text: "截图需要「屏幕录制」权限。", tone: attention, symbol: "lock.shield")
                    HStack(spacing: 8) {
                        Button("申请权限", action: tool.requestScreenPermission)
                            .buttonStyle(SettingsPrimaryButtonStyle()).controlSize(.small)
                        Button("系统设置", action: tool.openScreenSettings)
                            .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                    }
                }
            } else if !tool.status.isEmpty {
                SettingsNotice(text: tool.status)
            }

            SettingsCard(title: "快捷键", caption: "截取下拉菜单时，先展开菜单再按快捷键。") {
                SettingsRow(title: "开始截图", symbol: "camera.viewfinder") {
                    HStack(spacing: 6) {
                        if let chord = tool.hotKey, !tool.hotKeyIsActive {
                            Button("重试") { tool.setHotKey(chord) }
                                .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                        }
                        if tool.hotKey != nil {
                            Button("清除") { tool.setHotKey(nil) }
                                .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                        }
                        ShortcutRecorder(chord: Binding(get: { tool.hotKey }, set: { tool.setHotKey($0) }))
                    }
                }.shortcutDestination("capture.shortcut")
                if !tool.hotKeyError.isEmpty {
                    HStack(spacing: 10) {
                        Text(tool.hotKeyError).font(.caption).foregroundStyle(attention)
                        if let rejected = tool.rejectedShortcut {
                            if let inspect {
                                Button("查看占用 " + rejected.displayName) { inspect(rejected) }
                                    .buttonStyle(.plain)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(accent)
                            }
                            if tool.suggestFreeHotKey != nil {
                                Button("改用空闲键") { tool.useSuggestedFreeHotKey() }
                                    .buttonStyle(SettingsSecondaryButtonStyle())
                                    .controlSize(.mini)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
                if let extraShortcuts {
                    SettingsDivider()
                    extraShortcuts
                }
            }

            SettingsCard(title: "截取方式") {
                SettingsRow(title: "默认范围") {
                    Picker("默认范围", selection: $tool.mode) {
                        ForEach(CaptureMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                }
                SettingsDivider()
                if tool.mode.usesSelection {
                    SettingsRow(title: "完成后",
                                caption: tool.mode == .scroll ? "手动滚动自动拼接，再复制、翻译或保存。" : "进入标注，再选择复制、保存、钉图或翻译。") {
                        EmptyView()
                    }
                } else {
                    SettingsRow(title: "完成后") {
                        Picker("完成后", selection: $tool.clipboard) {
                            Text("保存文件").tag(false)
                            Text("复制到剪贴板").tag(true)
                        }
                        .labelsHidden().pickerStyle(.segmented).fixedSize()
                    }
                }
                SettingsDivider()
                SettingsRow(title: "保存位置", caption: (tool.directory.path as NSString).abbreviatingWithTildeInPath) {
                    HStack(spacing: 6) {
                        Button("打开") { tool.openDirectory() }
                            .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                        Button("更改…", action: tool.chooseFolder)
                            .buttonStyle(SettingsSecondaryButtonStyle()).controlSize(.small)
                    }
                }
                if tool.mode.usesSelection || !tool.clipboard {
                    SettingsDivider()
                    SettingsRow(title: "文件格式") {
                        Picker("文件格式", selection: $tool.format) {
                            ForEach(["png", "jpg", "tiff"], id: \.self) { Text($0.uppercased()).tag($0) }
                        }
                        .labelsHidden().pickerStyle(.segmented).fixedSize()
                    }
                }
                SettingsDivider()
                SettingsRow(title: "截图时隐藏 QuintBar 窗口",
                            caption: "关闭时可截取工作台和设置弹窗。") {
                    Toggle("截图时隐藏 QuintBar 窗口", isOn: $tool.hideWorkbench)
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                SettingsDivider()
                SettingsRow(title: "延时") {
                    Picker("延时", selection: $tool.delay) {
                        ForEach([0, 3, 5, 10], id: \.self) { Text($0 == 0 ? "立即" : "\($0) 秒").tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
            }

            if tool.recent != nil || tool.lastRegion != nil {
                SettingsCard(title: "当前会话") {
                    SettingsRow(title: "上次截图与选区", caption: "清除后不影响钉图、暂存架或已保存文件。", symbol: "photo") {
                        Button("清除", action: tool.clearRecent)
                            .buttonStyle(SettingsSecondaryButtonStyle())
                            .controlSize(.small)
                            .disabled(tool.busy)
                    }
                }
            }
            SettingsCard(title: "反馈") {
                SettingsRow(title: "截图后显示结果卡", caption: "可拖出缩略图，或继续钉图、取字、翻译与入架。") {
                    Toggle("", isOn: $tool.showsResultCard).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                SettingsDivider()
                SettingsRow(title: "播放快门声") {
                    Toggle("", isOn: $tool.sound).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                if tool.mode == .window {
                    SettingsDivider()
                    SettingsRow(title: "保留窗口阴影") {
                        Toggle("", isOn: $tool.shadow).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
                if tool.mode == .display {
                    SettingsDivider()
                    SettingsRow(title: "包含鼠标指针") {
                        Toggle("", isOn: $tool.cursor).labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var heroActions: some View {
        Button(action: tool.capture) {
            Label("开始截图", systemImage: "camera.viewfinder")
        }
        .buttonStyle(SettingsPrimaryButtonStyle())
        .disabled(tool.busy)

        Button(action: tool.captureScrollingArea) {
            Label("长截图", systemImage: "rectangle.expand.vertical")
        }
        .buttonStyle(SettingsSecondaryButtonStyle())
        .disabled(tool.busy)

        if let openShelf {
            Button(action: openShelf) {
                Label("暂存架", systemImage: "tray.full")
            }
            .buttonStyle(SettingsSecondaryButtonStyle())
        }

        if tool.busy {
            Button("取消", action: tool.cancel)
                .buttonStyle(SettingsSecondaryButtonStyle())
        }
    }

    private var historyChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.65)
            HStack(spacing: 8) {
                if tool.lastRegion != nil {
                    Button(action: tool.repeatArea) { Label("重复上次选区", systemImage: "arrow.counterclockwise") }
                        .disabled(tool.busy)
                }
                if tool.recent != nil {
                    Button(action: tool.showRecentResult) { Label("上次截图", systemImage: "photo") }
                        .disabled(tool.busy)
                    if tool.onTranslateImage != nil {
                        Button(action: tool.translateRecentResult) { Label("翻译上次截图", systemImage: "character.bubble") }
                            .disabled(tool.busy)
                    }
                }
                if tool.recent?.availableFile != nil {
                    Button(action: tool.showSavedCapture) { Label("在 Finder 中显示", systemImage: "folder") }
                        .disabled(tool.busy)
                }
                if tool.pinnedCount > 0 {
                    Button(action: { tool.closePins(asking: true) }) { Label("关闭 \(tool.pinnedCount) 张钉图", systemImage: "pin.slash") }
                }
                Spacer(minLength: 0)
            }
            .buttonStyle(SettingsSecondaryButtonStyle())
            .controlSize(.small)
        }
    }
}
