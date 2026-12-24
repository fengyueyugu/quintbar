import SwiftUI
import UniformTypeIdentifiers

struct FinderMenuSettingsView: View {
    @State private var disabled = FinderMenuPreferences.disabled
    @State private var layout = FinderMenuPreferences.layout
    @State private var defaultIconStyle = FinderMenuPreferences.defaultIconStyle
    @State private var commandIconStyles = FinderMenuPreferences.commandIconStyles
    @State private var actionPlacements = FinderMenuPreferences.actionPlacements
    @State private var actionOrder: [FinderCommand] = FinderMenuPreferences.resolvedActionOrder(FinderMenuPreferences.actionOrder)
    @State private var draggedCommand: FinderCommand?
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
                            if FinderMenuPreferences.saveLayout(next, clearOverrides: true) {
                                layout = next
                                actionPlacements = [:]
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
            contextActionsEditor
            Divider()
            group("工具栏显示开关", caption: "在 Finder 工具栏按钮的「显示开关」子菜单中使用，实时生效且不重启 Finder；扩展名开关会同步修改全局设置及选中项/当前目录第一层文件。", commands: FinderCommand.allCases.filter(\.isDisplayToggle))
            if let message { Text(message).foregroundStyle(.red).font(.caption) }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("QuintBarFinderIconStyleDidChange"))) { _ in
            defaultIconStyle = FinderMenuPreferences.defaultIconStyle
            commandIconStyles = FinderMenuPreferences.commandIconStyles
        }
    }

    private var defaultPlacement: FinderMenuPlacement {
        layout == .tiled ? .topLevel : .submenu
    }

    private func placement(for command: FinderCommand) -> FinderMenuPlacement {
        actionPlacements[command.rawValue] ?? defaultPlacement
    }

    private func setPlacement(_ next: FinderMenuPlacement, for command: FinderCommand) {
        var updated = actionPlacements
        if next == defaultPlacement {
            updated.removeValue(forKey: command.rawValue)
        } else {
            updated[command.rawValue] = next
        }
        if FinderMenuPreferences.saveActionPlacements(updated) {
            actionPlacements = updated
            message = nil
        } else {
            message = "菜单层级暂未保存，请重试。"
        }
    }

    private func toggleCommand(_ command: FinderCommand) {
        var updated = disabled
        if updated.contains(command.rawValue) { updated.remove(command.rawValue) }
        else { updated.insert(command.rawValue) }
        if FinderMenuPreferences.save(updated) {
            disabled = updated
            message = nil
        } else {
            message = "菜单选项暂未保存，请重试。"
        }
    }

    private var contextActionsEditor: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("右键操作").font(.headline)
                    Text("拖动左侧把手调整顺序，右侧可为每项单独选择放在「1级」菜单或「QuintBar」下「2级」菜单。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if actionOrder != FinderMenuPreferences.defaultActionOrder {
                    Button("恢复默认顺序") {
                        let defaults = FinderMenuPreferences.defaultActionOrder
                        if FinderMenuPreferences.saveActionOrder(defaults.map(\.rawValue)) {
                            withAnimation(.easeInOut(duration: 0.16)) { actionOrder = defaults }
                            message = nil
                        } else {
                            message = "菜单顺序暂未保存，请重试。"
                        }
                    }
                    .controlSize(.small)
                }
            }

            VStack(spacing: 0) {
                ForEach(Array(actionOrder.enumerated()), id: \.element.id) { index, command in
                    if index > 0 {
                        Divider().padding(.leading, 36)
                    }
                    contextActionRow(command)
                        .onDrag {
                            draggedCommand = command
                            return NSItemProvider(object: command.rawValue as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: FinderActionDropDelegate(
                                target: command,
                                items: $actionOrder,
                                dragged: $draggedCommand
                            ) { updated in
                                if FinderMenuPreferences.saveActionOrder(updated.map(\.rawValue)) {
                                    message = nil
                                } else {
                                    message = "菜单顺序暂未保存，请重试。"
                                }
                            }
                        )
                }
            }
            .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.primary.opacity(0.08))
            }
        }
    }

    private func contextActionRow(_ command: FinderCommand) -> some View {
        let isHidden = disabled.contains(command.rawValue)
        let isDragging = draggedCommand == command
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 18, height: 22)
                .help("拖动调整顺序")
                .accessibilityLabel("拖动调整\(command.title)顺序")

            Toggle(isOn: Binding(
                get: { !isHidden },
                set: { _ in toggleCommand(command) }
            )) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()

            iconToggleButton(key: command.rawValue, symbol: command.semanticSymbol, label: command.title)

            Text(command.title)
                .font(.callout)
                .lineLimit(1)
                .foregroundStyle(isHidden ? .secondary : .primary)
                .onTapGesture { toggleCommand(command) }

            Spacer(minLength: 10)

            Picker("\(command.title)层级", selection: Binding(
                get: { placement(for: command) },
                set: { setPlacement($0, for: command) }
            )) {
                ForEach(FinderMenuPlacement.allCases) { level in
                    Text(level.shortTitle).tag(level)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .controlSize(.small)
            .frame(width: 96)
            .help(placement(for: command).title)
            .accessibilityLabel("\(command.title)菜单层级")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(isDragging ? Color.accentColor.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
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
                            set: { _ in toggleCommand(command) }
                        )) { EmptyView() }
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        iconToggleButton(key: command.rawValue, symbol: command.semanticSymbol, label: command.title)

                        Text(command.title)
                            .font(.callout)
                            .lineLimit(1)
                            .foregroundStyle(disabled.contains(command.rawValue) ? .secondary : .primary)
                            .onTapGesture { toggleCommand(command) }
                    }
                }
            }
        }
    }
}

private struct FinderActionDropDelegate: DropDelegate {
    let target: FinderCommand
    @Binding var items: [FinderCommand]
    @Binding var dragged: FinderCommand?
    let onCommit: ([FinderCommand]) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target,
              let from = items.firstIndex(of: dragged),
              let to = items.firstIndex(of: target) else { return }
        withAnimation(.easeInOut(duration: 0.14)) {
            items.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        onCommit(items)
        return true
    }
}
