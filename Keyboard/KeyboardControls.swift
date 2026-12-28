import SwiftUI

struct KeyboardEnableToggle: View {
    @ObservedObject var controller: KeyboardController
    var body: some View {
        Toggle("启用键盘管理", isOn: Binding(get: { controller.enabled }, set: controller.setEnabled))
            .toggleStyle(.switch).labelsHidden()
            .disabled(controller.invalidConfiguration)
            .help(controller.enabled ? "暂停所有键盘规则" : "启用所有键盘规则")
    }
}

struct Keycap: View {
    let text: String
    var large = false
    var body: some View {
        Text(verbatim: text)
            .font(.system(size: large ? 17 : 13, weight: .semibold, design: .rounded))
            .lineLimit(1)
            .padding(.horizontal, large ? 12 : 9)
            .frame(minWidth: large ? 48 : 36, minHeight: large ? 38 : 26)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.19)) }
            .shadow(color: .black.opacity(0.13), radius: 0.4, y: 1.5)
    }
}

struct KeyboardKeyMenu: View {
    let title: String
    @Binding var code: UInt16
    var includeModifiers = true

    private func choices(_ codes: [UInt16]) -> some View {
        ForEach(codes, id: \.self) { key in
            Button { code = key } label: {
                if key == code { Label(KeyboardKeys.name(key), systemImage: "checkmark") }
                else { Text(verbatim: KeyboardKeys.name(key)) }
            }
        }
    }

    var body: some View {
        Menu {
            if includeModifiers {
                choices(KeyboardKeys.modifiers.map(\.code))
                Divider()
                Menu("功能键") { choices(KeyboardKeys.functions) }
            } else {
                choices(Array(KeyboardKeys.functions.prefix(12)))
                Menu("F13 – F20") { choices(Array(KeyboardKeys.functions.dropFirst(12))) }
            }
            Menu("编辑与导航") { choices(KeyboardKeys.editing) }
            Menu("字母") { choices(Array(KeyboardKeys.typing.prefix(26))) }
            Menu("数字与符号") { choices(Array(KeyboardKeys.typing.dropFirst(26))) }
            Menu("数字键盘") { choices(KeyboardKeys.keypad) }
        } label: {
            HStack(spacing: 7) {
                Text(verbatim: KeyboardKeys.name(code)).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).frame(height: 31)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .tint(Color(nsColor: .labelColor))
        .accessibilityLabel(title).accessibilityValue(KeyboardKeys.name(code))
    }
}

struct KeyboardIconButton: View {
    let symbol: String
    let title: String
    var destructive = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(role: destructive ? .destructive : nil, action: action) {
            Image(systemName: symbol).font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(destructive ? Color.red : .primary)
                .frame(width: 25, height: 26).contentShape(Rectangle())
        }.buttonStyle(WorkbenchPress()).opacity(isEnabled ? 1 : 0.3).accessibilityLabel(title).help(title)
    }
}

struct KeyboardMappingEditor: View {
    @ObservedObject var controller: KeyboardController
    @State var mapping: KeyMapping
    @State private var reverse = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 5) {
                Text("添加映射").font(.title2.weight(.semibold))
                Text(controller.title(for: mapping.scope)).lineLimit(1).workbenchSecondaryText()
            }
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("原按键").font(.callout.weight(.medium))
                    KeyboardKeyMenu(title: "原按键", code: $mapping.from)
                }
                Image(systemName: "arrow.right").frame(height: 31).workbenchSecondaryText()
                VStack(alignment: .leading, spacing: 6) {
                    Text("改为").font(.callout.weight(.medium))
                    KeyboardKeyMenu(title: "目标按键", code: $mapping.to)
                }
            }
            Toggle("同时添加反向映射，互换这两个键", isOn: $reverse)
            if let errorMessage { SettingsNotice(text: errorMessage, tone: WorkbenchColors.attention(for: scheme)) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).workbenchSecondaryButton()
                Button("添加") {
                    do {
                        try controller.save(mapping, reverse: reverse)
                        dismiss()
                    } catch { errorMessage = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).workbenchActionButton(primary: true)
            }
        }
        .padding(24).frame(width: 464)
        .onAppear { controller.setEditing(true) }
        .onDisappear { controller.setEditing(false) }
    }
}
