import SwiftUI

struct MenuBarSettingsView: View {
    @ObservedObject var preferences: MenuBarPreferences
    @Environment(\.colorScheme) private var scheme
    let trusted: Bool
    let authorize: () -> Void
    let preview: (MenuBarDisplay) -> Void

    private var entryDescription: String {
        switch preferences.nativeEntry {
        case .systemArrow:
            let takeoverOn = preferences.displays.contains { preferences.settings(for: $0.id).replacesSystemOverflow }
            if takeoverOn && preferences.systemOverflowInputActive {
                return "系统双箭头 « 已由 QuintBar 接管，已自动收起顶部备用按钮。"
            }
            return "检测到系统双箭头 «，当前未接管，已保留顶部备用按钮 «。"
        case .appIcon: return "菜单栏中的 QuintBar 图标可用，已自动收起顶部备用按钮。"
        case .missing: return "当前无法使用菜单栏入口，已显示顶部备用按钮 «。"
        case .unknown:
            if #available(macOS 27, *), preferences.showOverflowTab,
               [.unconfirmed, .obscured].contains(preferences.presence) {
                return trusted ? "正在确认系统双箭头是否可用。也可以从 Dock 打开「\(MenuBarLabels.feature)」。"
                    : "尚未授予辅助功能权限，已显示顶部备用按钮 «；授权后可自动接管系统双箭头。"
            }
            return preferences.presence.text
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Label("QuintBar 入口", systemImage: "menubar.rectangle").font(.headline)
                    Spacer()
                    if preferences.nativeEntry != .unknown || preferences.presence == .obscured || preferences.presence == .registered {
                        Button(MenuBarLabels.feature) {
                            if let display = preferences.displays.first(where: { $0.id == preferences.selectedDisplay })
                                ?? preferences.displays.first { preview(display) }
                        }
                        .workbenchSecondaryButton()
                        .controlSize(.small)
                    } else {
                        Button("恢复图标") { preferences.restoreEntry?() }
                            .workbenchSecondaryButton()
                            .controlSize(.small)
                    }
                    Button(MenuBarLabels.systemSettings) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .workbenchSecondaryButton()
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 10)
                Divider().padding(.leading, 16)
                toggleRow(
                    title: "在菜单栏的 QuintBar 图标内显示双箭头 «",
                    symbol: "chevron.left.2",
                    isOn: Binding(get: { preferences.showChevrons }, set: preferences.setChevrons)
                )
                Divider().padding(.leading, 16)
                toggleRow(
                    title: "仅在菜单栏入口不可用时显示顶部备用按钮 «",
                    symbol: "menubar.arrow.up.rectangle",
                    isOn: Binding(get: { preferences.showOverflowTab }, set: preferences.setOverflowTab)
                )
                Divider().padding(.leading, 16)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entryDescription).font(.callout).fixedSize(horizontal: false, vertical: true)
                    if preferences.showOverflowTab && (preferences.nativeEntry == .missing ||
                        (ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 27 && [.obscured, .unconfirmed].contains(preferences.presence))) {
                        Text("拖动顶部按钮可调整位置，左键展开图标，右键打开工具菜单。")
                            .font(.caption).workbenchSecondaryText()
                    }
                    if #available(macOS 26.0, *), preferences.presence == .hidden {
                        Text("系统设置 → 菜单栏 → 允许在菜单栏中显示，确认已开启 QuintBar。")
                            .font(.caption).workbenchSecondaryText()
                    }
                    Text("也可右键点击 Dock 中的 QuintBar，选择「\(MenuBarLabels.feature)」，或在下方设置全局快捷键。")
                        .font(.caption).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08))
            }
            .onAppear { preferences.refreshEntry?() }
            Text("显示器").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 9)], alignment: .leading, spacing: 9) {
                ForEach(preferences.displays) { display in
                    screenButton(display)
                }
            }
            if let display = preferences.displays.first(where: { $0.id == preferences.selectedDisplay }) {
                displaySettings(display)
            } else {
                Text("当前没有可配置的显示器。").foregroundStyle(.secondary)
            }
        }
    }

    private func toggleRow(title: String, symbol: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(title).font(.system(size: 13))
            Spacer(minLength: 12)
            Toggle(title, isOn: isOn)
                .labelsHidden().toggleStyle(.switch).controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: 40)
    }

    private func screenButton(_ display: MenuBarDisplay) -> some View {
        let selected = preferences.selectedDisplay == display.id
        return Button { preferences.selectedDisplay = display.id } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: display.rightOfNotch == nil ? "display" : "laptopcomputer")
                        .font(.system(size: 19, weight: .medium))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(WorkbenchColors.accent(for: scheme)) }
                }.accessibilityHidden(true)
                Text(display.name).font(.callout.weight(.semibold)).lineLimit(1)
                Text(display.sizeLabel).font(.caption.monospacedDigit()).workbenchSecondaryText()
                if let area = display.rightOfNotch {
                    Text("刘海右侧 \(Int(area.width.rounded())) 点 · \(preferences.settings(for: display.id).scope.title)")
                        .font(.caption).workbenchSecondaryText()
                } else {
                    Text(preferences.settings(for: display.id).scope.title).font(.caption).workbenchSecondaryText()
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .modifier(WorkbenchSurface(radius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).strokeBorder(WorkbenchColors.accent(for: scheme).opacity(selected ? 0.52 : 0))
                    .allowsHitTesting(false)
            }
        }
        .buttonStyle(WorkbenchPress())
        .accessibilityLabel(display.name)
        .accessibilityValue(selected ? "已选择" : "未选择")
    }

    private func displaySettings(_ display: MenuBarDisplay) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(display.name).font(.headline)
                Spacer()
                Button { preview(display) } label: { Label("在此屏幕预览", systemImage: "arrow.up.right.square") }
                    .workbenchGlassButton()
            }
            Picker("图标显示范围", selection: Binding(
                get: { preferences.settings(for: display.id).scope },
                set: { preferences.setScope($0, for: display.id) })) {
                    ForEach(MenuBarScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            Text("仅列出用户应用，不含系统图标。这块屏幕没有被遮挡的用户应用时，自动收起整个应用区。")
                .font(.caption).workbenchSecondaryText()
            if #available(macOS 27.0, *) {
                Divider()
                let title = "用 QuintBar 接管系统双箭头"
                HStack {
                    Text(title).accessibilityHidden(true)
                    Spacer()
                    Toggle(title, isOn: Binding(
                        get: { preferences.settings(for: display.id).replacesSystemOverflow },
                        set: { enabled in
                            var profile = preferences.settings(for: display.id)
                            profile.replacesSystemOverflow = enabled
                            preferences.update(profile, for: display.id)
                        }))
                        .toggleStyle(.switch).labelsHidden().accessibilityLabel(title)
                }
                Text("接管后点击 « 打开面板。在应用区可切换显示范围。按住 ⌥ 点击仍使用系统展开。")
                    .font(.caption).workbenchSecondaryText()
                if trusted && preferences.settings(for: display.id).replacesSystemOverflow && !preferences.systemOverflowInputActive {
                    Text("当前双箭头使用 macOS 展开。可用「在此屏幕预览」打开 QuintBar 面板。")
                        .font(.caption).workbenchSecondaryText()
                }
            }
            if !trusted {
                Button("授权辅助功能", action: authorize).workbenchGlassButton(prominent: true)
            }
        }
        .padding(16).modifier(WorkbenchSurface())
    }
}
