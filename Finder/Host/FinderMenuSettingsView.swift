import SwiftUI

struct FinderMenuSettingsView: View {
    @State private var disabled = FinderMenuPreferences.disabled
    @State private var layout = FinderMenuPreferences.layout
    @State private var defaultIconStyle = FinderMenuPreferences.defaultIconStyle
    @State private var commandIconStyles = FinderMenuPreferences.commandIconStyles
    @State private var message: String?
    private let columns = [GridItem(.adaptive(minimum: 185), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    HStack(spacing: 7) {
                        Image(nsImage: FinderMenuIcons.brandLogoImage(size: 16))
                            .renderingMode(.original)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("一级菜单显示方式").font(.callout.weight(.semibold))
                            Text(layout.caption).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 12)
                    Picker("显示方式", selection: Binding(
                        get: { layout },
                        set: { next in
                            if FinderMenuPreferences.saveLayout(next) {
                                layout = next
                                message = nil
                            } else {
                                message = "菜单显示方式暂未保存，请重试。"
                            }
                        }
                    )) {
                        ForEach(FinderMenuLayout.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 248)
                }
                .padding(12)
                .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 10) {
                    Text("点击每项左侧图标可单独切换样式；一键统一：").font(.caption).foregroundStyle(.secondary)
                    Button {
                        applyAllIconStyle(.brandColor)
                    } label: {
                        HStack(spacing: 5) {
                            Image(nsImage: FinderMenuIcons.brandLogoImage(size: 14))
                                .renderingMode(.original)
                            Text("全部用彩色 Logo")
                        }
                    }
                    .controlSize(.small)
                    Button {
                        applyAllIconStyle(.monochrome)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                            Text("全部用语义无色")
                        }
                    }
                    .controlSize(.small)
                    Spacer()
                }
            }
            group("新建文件类型", caption: "同时用于 Finder 右键菜单与工具栏「新建文件」子菜单。", commands: FinderCommand.allCases.filter { $0.template != nil })
            Divider()
            group("右键操作", commands: FinderCommand.allCases.filter(\.isContextMenuAction))
            Divider()
            group("工具栏显示开关", caption: "在 Finder 工具栏按钮的「显示开关」子菜单中使用，实时生效且不重启 Finder；扩展名开关会同步修改全局设置及选中项/当前目录第一层文件。", commands: FinderCommand.allCases.filter(\.isDisplayToggle))
            if let message { Text(message).foregroundStyle(.red).font(.caption) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("QuintBarFinderIconStyleDidChange"))) { _ in
            defaultIconStyle = FinderMenuPreferences.defaultIconStyle
            commandIconStyles = FinderMenuPreferences.commandIconStyles
        }
    }

    private func style(for key: String) -> FinderMenuIconStyle {
        commandIconStyles[key] ?? defaultIconStyle
    }

    private func applyAllIconStyle(_ target: FinderMenuIconStyle) {
        if FinderMenuPreferences.saveDefaultIconStyle(target, clearOverrides: true) {
            defaultIconStyle = target
            commandIconStyles = [:]
            UserDefaults.standard.set(target.rawValue, forKey: "menuIcons.surface.finder")
            message = nil
        } else {
            message = "图标样式暂未保存，请重试。"
        }
    }

    private func toggleItemIconStyle(key: String) {
        let current = style(for: key)
        let next: FinderMenuIconStyle = current == .brandColor ? .monochrome : .brandColor
        var updated = commandIconStyles
        if next == defaultIconStyle {
            updated.removeValue(forKey: key)
        } else {
            updated[key] = next
        }
        if FinderMenuPreferences.saveCommandIconStyles(updated) {
            commandIconStyles = updated
            message = nil
        } else {
            message = "单项图标样式暂未保存，请重试。"
        }
    }

    private func iconToggleButton(key: String, symbol: String, label: String) -> some View {
        let current = style(for: key)
        return Button {
            toggleItemIconStyle(key: key)
        } label: {
            Group {
                if current == .brandColor {
                    Image(nsImage: FinderMenuIcons.brandLogoImage(size: 15))
                        .renderingMode(.original)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                }
            }
            .frame(width: 22, height: 22)
            .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        }
        .buttonStyle(.plain)
        .help("\(label)图标：当前为\(current.title)，点击切换为\((current == .brandColor ? FinderMenuIconStyle.monochrome : .brandColor).title)")
        .accessibilityLabel("切换\(label)菜单图标样式")
    }

    private func group(_ title: String, caption: String? = nil, commands: [FinderCommand]) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let caption {
                    Text(caption).font(.caption).foregroundStyle(.secondary)
                }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(commands) { command in
                    HStack(spacing: 6) {
                        Toggle(isOn: Binding(
                            get: { !disabled.contains(command.rawValue) },
                            set: { visible in
                                var updated = disabled
                                if visible { updated.remove(command.rawValue) }
                                else { updated.insert(command.rawValue) }
                                if FinderMenuPreferences.save(updated) {
                                    disabled = updated
                                    message = nil
                                } else { message = "菜单选项暂未保存，请重试。" }
                            }
                        )) {
                            EmptyView()
                        }
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        iconToggleButton(key: command.rawValue, symbol: command.semanticSymbol, label: command.title)

                        Text(command.title)
                            .font(.callout)
                            .lineLimit(1)
                            .foregroundStyle(disabled.contains(command.rawValue) ? .secondary : .primary)
                            .onTapGesture {
                                var updated = disabled
                                if updated.contains(command.rawValue) { updated.remove(command.rawValue) }
                                else { updated.insert(command.rawValue) }
                                if FinderMenuPreferences.save(updated) {
                                    disabled = updated
                                    message = nil
                                } else { message = "菜单选项暂未保存，请重试。" }
                            }
                    }
                }
            }
        }
    }
}
