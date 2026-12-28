import SwiftUI
import UniformTypeIdentifiers

struct FinderMenuSettingsView: View {
    @State private var disabled = FinderMenuPreferences.disabled
    @State private var layout = FinderMenuPreferences.layout
    @State private var actionPlacements = FinderMenuPreferences.actionPlacements
    @State private var actionOrder: [FinderCommand] = FinderMenuPreferences.resolvedActionOrder(FinderMenuPreferences.actionOrder)
    @State private var draggedCommand: FinderCommand?
    @State private var message: String?
    @Environment(\.colorScheme) private var scheme
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsRow(title: "一级菜单显示方式", caption: layout.caption) {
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
            }

            groupCard(
                "新建文件类型",
                caption: "同时用于 Finder 右键菜单与工具栏「新建文件」子菜单。",
                commands: FinderCommand.allCases.filter { $0.template != nil }
            )

            contextActionsEditor

            groupCard(
                "工具栏显示开关",
                caption: "在 Finder 工具栏按钮的「显示开关」子菜单中使用，实时生效。",
                commands: FinderCommand.allCases.filter(\.isDisplayToggle)
            )

            if let message {
                SettingsNotice(text: message, tone: WorkbenchColors.attention(for: scheme), symbol: "exclamationmark.triangle")
            }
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
        SettingsCard(
            title: "右键操作",
            caption: "拖动调整顺序，右侧可单独选择显示在「1级」菜单或「QuintBar」子菜单。"
        ) {
            if actionOrder != FinderMenuPreferences.defaultActionOrder {
                HStack {
                    Spacer()
                    Button("恢复默认顺序") {
                        let defaults = FinderMenuPreferences.defaultActionOrder
                        if FinderMenuPreferences.saveActionOrder(defaults.map(\.rawValue)) {
                            withAnimation(.easeInOut(duration: 0.16)) { actionOrder = defaults }
                            message = nil
                        } else {
                            message = "菜单顺序暂未保存，请重试。"
                        }
                    }
                    .workbenchSecondaryButton()
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }

            VStack(spacing: 0) {
                ForEach(Array(actionOrder.enumerated()), id: \.element.id) { index, command in
                    if index > 0 {
                        SettingsDivider()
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
        }
    }

    private func contextActionRow(_ command: FinderCommand) -> some View {
        let isHidden = disabled.contains(command.rawValue)
        let isDragging = draggedCommand == command
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.tertiary)
                .frame(width: 16, height: 22)
                .help("拖动调整顺序")
                .accessibilityLabel("拖动调整\(command.title)顺序")

            Toggle(isOn: Binding(
                get: { !isHidden },
                set: { _ in toggleCommand(command) }
            )) { EmptyView() }
            .toggleStyle(.checkbox)
            .labelsHidden()

            semanticIconBadge(symbol: command.semanticSymbol, muted: isHidden)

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
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(isDragging ? WorkbenchColors.accent(for: scheme).opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
    }

    private func semanticIconBadge(symbol: String, muted: Bool) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(muted ? Color.secondary.opacity(0.6) : Color.primary.opacity(0.86))
            .frame(width: 24, height: 24)
            .background(Color.primary.opacity(scheme == .dark ? 0.065 : 0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.12 : 0.08), lineWidth: 0.65)
            }
            .accessibilityHidden(true)
    }

    private func groupCard(_ title: String, caption: String? = nil, commands: [FinderCommand]) -> some View {
        SettingsCard(title: title, caption: caption) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                ForEach(commands) { command in
                    let isHidden = disabled.contains(command.rawValue)
                    HStack(spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { !isHidden },
                            set: { _ in toggleCommand(command) }
                        )) { EmptyView() }
                        .toggleStyle(.checkbox)
                        .labelsHidden()

                        semanticIconBadge(symbol: command.semanticSymbol, muted: isHidden)

                        Text(command.title)
                            .font(.callout)
                            .lineLimit(1)
                            .foregroundStyle(isHidden ? .secondary : .primary)
                            .onTapGesture { toggleCommand(command) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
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
