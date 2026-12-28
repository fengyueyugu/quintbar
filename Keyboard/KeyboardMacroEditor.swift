import SwiftUI
import UniformTypeIdentifiers

/// Editable drafts are deliberately not Codable. Editing an existing text
/// step starts with a reference and its mask, never the saved string.
struct KeyboardDraftStep: Identifiable {
    enum Kind { case shortcut, text, wait }
    var id = UUID()
    let kind: Kind
    var shortcut: ShortcutChord?
    var milliseconds = 250
    var text: String?

    init(_ kind: Kind) {
        self.kind = kind
        if kind == .text { text = "" }
    }

    init(_ step: KeyboardStep) {
        id = step.id
        switch step.action {
        case .shortcut(let chord):
            kind = .shortcut
            shortcut = chord
        case .text: kind = .text
        case .wait(let delay):
            kind = .wait
            milliseconds = delay
        }
    }

    func step() throws -> KeyboardStep {
        let action: KeyboardStep.Action
        switch kind {
        case .shortcut:
            guard let shortcut else { throw KeyboardIssue("请录入组合键，或移除空白步骤。") }
            action = .shortcut(shortcut)
        case .text:
            if let text { try KeyboardMacro.validateText(text) }
            action = .text
        case .wait:
            action = .wait(milliseconds)
        }
        return KeyboardStep(id: id, action: action)
    }
}

struct KeyboardMacroEditor: View {
    @ObservedObject var controller: KeyboardController
    let original: KeyboardMacro
    @State private var trigger: UInt16
    @State private var application: KeyboardMacro.Application?
    @State private var steps: [KeyboardDraftStep]
    @State private var errorMessage: String?
    @State private var recording = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    init(controller: KeyboardController, macro: KeyboardMacro, initial: KeyboardDraftStep.Kind = .shortcut) {
        self.controller = controller
        original = macro
        _trigger = State(initialValue: macro.trigger)
        _application = State(initialValue: macro.application)
        let replaceText = controller.needsText.contains(macro.id)
        let initialSteps = macro.steps.map { step in
            var draft = KeyboardDraftStep(step)
            if replaceText && step.action == .text { draft.text = "" }
            return draft
        }
        _steps = State(initialValue: initialSteps.isEmpty ? [KeyboardDraftStep(initial)] : initialSteps)
    }

    private var isNew: Bool { original.steps.isEmpty }
    private var containsText: Bool { steps.contains { $0.kind == .text } }
    private var hasSimple: Bool {
        controller.rules.mappings.contains { $0.enabled && $0.from == trigger &&
            ($0.scope == original.scope || $0.scope == .all || original.scope == .all) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isNew ? "新建复杂修改" : "编辑复杂修改").font(.title2.weight(.semibold))
                Spacer(minLength: 14)
                Label(controller.title(for: original.scope), systemImage: "keyboard")
                    .font(.callout).lineLimit(1).workbenchSecondaryText()
            }
            HStack(spacing: 12) {
                Text("单按").font(.body.weight(.medium))
                KeyboardKeyMenu(title: "触发键", code: $trigger, includeModifiers: false).frame(width: 136)
                Spacer(minLength: 0)
                Text("生效应用").font(.body.weight(.medium))
                Menu {
                    Button("所有应用") { application = nil }
                    Button("选择应用…") { pickApplication() }
                } label: {
                    HStack {
                        Text(verbatim: application?.name ?? "所有应用").lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }.padding(.horizontal, 10).frame(height: 31)
                        .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(width: 166)
                .accessibilityLabel("生效应用").accessibilityValue(application?.name ?? "所有应用")
            }
            if hasSimple || !KeyboardKeys.functions.contains(trigger) {
                Text(hasSimple ? "单按此键时，复杂修改优先于简单修改。" : "单按此键将不再输入原字符或执行原功能。")
                    .font(.callout).foregroundStyle(WorkbenchColors.attention(for: scheme))
            }
            VStack(spacing: 9) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 7) {
                            ForEach($steps) { $step in
                                row($step).id(step.id)
                            }
                            if steps.isEmpty {
                                Text("从下方选择要执行的操作").font(.callout).workbenchSecondaryText().padding(22)
                            }
                        }.padding(.horizontal, 1).padding(.vertical, 3)
                    }
                    .frame(minHeight: 72, idealHeight: min(190, max(72, CGFloat(steps.count) * 69)), maxHeight: 190)
                    .quintbarOnChange(of: steps.count) { old, new in
                        if new > old, let id = steps.last?.id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
                HStack(spacing: 8) {
                    addButton(.shortcut, "组合键")
                    addButton(.text, "输入文字")
                    addButton(.wait, "等待")
                    Spacer()
                    Text("\(steps.count) / \(KeyboardMacro.maxSteps) 步").font(.caption.monospacedDigit()).workbenchSecondaryText()
                }.disabled(steps.count >= KeyboardMacro.maxSteps || recording)
            }
            Label {
                Text(containsText
                    ? "文字加密保存在本机，保存后仅显示首尾字符。能读取本机文件和密钥的程序也能还原文字。锁屏和安全输入时暂停。"
                    : "在其他应用中生效。若 F1 调整亮度，请按 Fn + F1，或在系统设置中启用标准功能键。")
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: containsText ? "lock.shield" : "info.circle")
            }
            .font(.callout).workbenchSecondaryText()
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(WorkbenchColors.attention(for: scheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if controller.saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).workbenchSecondaryButton()
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction).workbenchActionButton(primary: true)
                    .disabled(steps.isEmpty || recording)
            }
        }
        .padding(22).frame(width: 536)
        .disabled(controller.saving)
        .interactiveDismissDisabled(controller.saving)
        .onAppear { controller.setEditing(true) }
        .onDisappear {
            for i in steps.indices { steps[i].text = nil }
            controller.setEditing(false)
        }
    }

    @ViewBuilder private func row(_ binding: Binding<KeyboardDraftStep>) -> some View {
        let step = binding.wrappedValue
        let index = steps.firstIndex { $0.id == step.id } ?? 0
        HStack(spacing: 10) {
            Text("\(index + 1)").font(.system(size: 12, weight: .semibold, design: .rounded))
                .frame(width: 23, height: 23).background(.primary.opacity(0.07), in: Circle())
                .accessibilityLabel("第 \(index + 1) 步")
            Group {
                switch step.kind {
                case .shortcut:
                    Text("组合键").frame(width: 56, alignment: .leading)
                    ShortcutRecorder(chord: binding.shortcut, onRecordingChange: { recording = $0 })
                        .frame(maxWidth: 228)
                case .text:
                    Text("输入文字").frame(width: 56, alignment: .leading)
                    KeyboardTextEntry(replacement: binding.text, savedMask: controller.masks[step.id],
                                      saved: original.textIDs.contains(step.id) && !controller.needsText.contains(original.id))
                case .wait:
                    Text("等待").frame(width: 56, alignment: .leading)
                    Stepper(value: binding.milliseconds, in: 50...5000, step: 50) {
                        Text("\(step.milliseconds) 毫秒").monospacedDigit()
                    }.frame(width: 130)
                }
            }
            Spacer(minLength: 1)
            HStack(spacing: 1) {
                KeyboardIconButton(symbol: "arrow.up", title: "上移第 \(index + 1) 步") { move(step.id, by: -1) }
                    .disabled(index == 0)
                KeyboardIconButton(symbol: "arrow.down", title: "下移第 \(index + 1) 步") { move(step.id, by: 1) }
                    .disabled(index + 1 >= steps.count)
                KeyboardIconButton(symbol: "trash", title: "删除第 \(index + 1) 步", destructive: true) {
                    steps.removeAll { $0.id == step.id }
                    errorMessage = nil
                }
            }.disabled(recording)
        }
        .padding(.horizontal, 10).padding(.vertical, 10).frame(minHeight: 55)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.88), in: RoundedRectangle(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(.primary.opacity(0.09)) }
    }

    private func addButton(_ kind: KeyboardDraftStep.Kind, _ title: String) -> some View {
        Button {
            steps.append(KeyboardDraftStep(kind))
            errorMessage = nil
        } label: { Label(title, systemImage: "plus") }
    }

    private func move(_ id: UUID, by delta: Int) {
        guard let current = steps.firstIndex(where: { $0.id == id }), steps.indices.contains(current + delta) else { return }
        steps.swapAt(current, current + delta)
    }

    private func pickApplication() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let id = Bundle(url: url)?.bundleIdentifier, !id.isEmpty, id != Bundle.main.bundleIdentifier else {
            errorMessage = "请选择 QuintBar 以外、具有有效标识符的应用。"
            return
        }
        application = KeyboardMacro.Application(bundleID: id, name: url.deletingPathExtension().lastPathComponent)
        errorMessage = nil
    }

    private func save() {
        errorMessage = nil
        do {
            var updated = original
            updated.trigger = trigger
            updated.application = application
            updated.steps = try steps.map { try $0.step() }
            try updated.validate()
            let drafts = Dictionary(uniqueKeysWithValues: steps.compactMap { step in step.text.map { (step.id, $0) } })
            Task {
                do {
                    try await controller.save(updated, drafts: drafts)
                    dismiss()
                } catch { errorMessage = error.localizedDescription }
            }
        } catch { errorMessage = error.localizedDescription }
    }
}

private struct KeyboardTextEntry: View {
    @Binding var replacement: String?
    let savedMask: String?
    let saved: Bool
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let replacement, replacement.isEmpty || focused {
                SecureField("输入单行文字", text: Binding(get: { self.replacement ?? "" }, set: { self.replacement = $0 }))
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .privacySensitive()
                    .onSubmit { focused = false }
                if saved {
                    Button("保留原文") { self.replacement = nil; focused = false }.controlSize(.small)
                }
            } else {
                Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: replacement.map(KeyboardMacro.mask) ?? savedMask ?? "已保存")
                    .font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    .privacySensitive().accessibilityLabel("已隐藏文字内容")
                Spacer(minLength: 2)
                Button("重新录入") {
                    replacement = ""
                    DispatchQueue.main.async { focused = true }
                }.controlSize(.small)
            }
        }.frame(maxWidth: 230, alignment: .leading)
    }
}
