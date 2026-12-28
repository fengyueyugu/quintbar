import SwiftUI

struct KeyboardSettingsView: View {
    enum Tab: String, CaseIterable { case simple = "简单修改", complex = "复杂修改" }

    @ObservedObject var controller: KeyboardController
    let authorize: () -> Void
    @State private var scope: KeyboardScope = .all
    @State private var tab: Tab = .simple
    @State private var adding: KeyMapping?
    private struct EditorRequest: Identifiable {
        let macro: KeyboardMacro
        let initial: KeyboardDraftStep.Kind
        var id: UUID { macro.id }
    }
    @State private var editing: EditorRequest?
    @State private var deleting: KeyboardMacro?
    @State private var confirmSwap = false
    @State private var confirmRestore = false
    @State private var showingHelp = false
    @Environment(\.colorScheme) private var scheme

    private var accent: Color { WorkbenchColors.accent(for: scheme) }
    private var attention: Color { WorkbenchColors.attention(for: scheme) }
    private var mappings: [KeyMapping] { controller.rules.mappings.filter { $0.scope == scope } }
    private var macros: [KeyboardMacro] { controller.rules.macros.filter { $0.scope == scope } }
    private var swapped: Bool {
        KeyboardKeys.optionCommand.allSatisfy { from, to in
            mappings.contains { $0.enabled && $0.from == from && $0.to == to }
        }
    }
    private var scopeDevice: KeyboardDevice? { controller.devices.first { $0.scope == scope } }
    private var hasVirtual: Bool { controller.devices.contains(where: \.isVirtual) }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            deviceHeader
            if controller.invalidConfiguration {
                SettingsNotice(text: "已暂停键盘管理。无法读取已有规则，为避免覆盖，已保留原配置。", tone: attention)
            } else {
                notices
                toolbar
                if tab == .simple { simpleContent } else { complexContent }
            }
        }
        .disabled(controller.saving)
        .sheet(item: $adding) { KeyboardMappingEditor(controller: controller, mapping: $0) }
        .sheet(item: $editing) { request in
            KeyboardMacroEditor(controller: controller, macro: request.macro, initial: request.initial)
        }
        .alert("替换已有的修饰键映射？", isPresented: $confirmSwap) {
            Button("取消", role: .cancel) {}
            Button("互换", role: .destructive) { applySwap() }
        } message: { Text("仅替换当前范围中以左右 Option 或 Command 为原按键的映射。") }
        .alert("移除四条互换映射？", isPresented: $confirmRestore) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) { perform { try controller.removeSwap(in: scope) } }
        } message: { Text("保留其他规则。如有更高范围的通用映射，将继续生效。") }
        .alert("删除这条复杂修改？", isPresented: Binding(get: { deleting != nil },
            set: { if !$0 { deleting = nil } }), presenting: deleting) { macro in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    do { try await controller.remove(macro) }
                    catch { controller.issue = error.localizedDescription }
                }
            }
        } message: { macro in
            Text(macro.textIDs.isEmpty ? "删除后无法撤销。" : "同时删除这条规则的本机文字文件，删除后无法撤销。")
        }
        .task { await controller.locateMissingText() }
        .task(id: tab == .complex && !controller.testingText ? scope : nil) {
            if tab == .complex && !controller.testingText { await controller.loadMasks(in: scope) }
        }
    }

    private var deviceDetail: String {
        if let scopeDevice {
            return (controller.running && scope == controller.lastScope ? "最近使用 · " : "") + scopeDevice.detail
        }
        if scope.isExternal {
            if controller.running, let recent = controller.lastSource, controller.sourceMatches(recent, scope: .external) {
                return "最近使用 · " + controller.displaySourceDescription(recent)
            }
            return "外接、通用控制及雷雳跨屏键盘 · 不影响内建键盘"
        }
        if scope.isAll, controller.running, let recent = controller.lastSource {
            if case .device(let device) = recent {
                return "最近使用 · " + device.displayName + " · " + device.detail
            }
            return "最近使用 · " + controller.displaySourceDescription(recent)
        }
        if !scope.isAll { return "未连接 · 重新连接后自动生效" }
        let physical = controller.devices.filter { !$0.isVirtual }
        if let found = physical.first, physical.count == 1 {
            return found.name + " · " + found.detail
        }
        if physical.isEmpty { return hasVirtual ? "仅检测到虚拟键盘" : "未检测到键盘 · 可先配置通用规则" }
        return "已连接 \(physical.count) 台实体键盘"
    }

    private var status: String {
        if !controller.enabled { return "已关闭" }
        if !controller.trusted { return "待授权" }
        if !controller.rules.active { return "等待添加规则" }
        if controller.running && controller.testingText { return "试按中" }
        return controller.running ? "运行中" : "已暂停"
    }

    private var deviceHeader: some View {
        HStack(spacing: 11) {
            Image(systemName: "keyboard").font(.system(size: 21)).foregroundStyle(accent)
                .frame(width: 43, height: 43)
                .background(accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Menu {
                    scopeButton(.all, title: "所有键盘")
                    scopeButton(.external, title: "非内建键盘（外接与远端）")
                    if !controller.devices.isEmpty { Divider() }
                    ForEach(controller.devices) { device in
                        scopeButton(device.scope, title: device.displayName + "  ·  " + device.detail)
                    }
                    if !controller.offline.isEmpty { Divider() }
                    ForEach(controller.offline, id: \.self) { id in
                        scopeButton(id, title: controller.title(for: id) + "（未连接）")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: controller.title(for: scope)).font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }.contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).tint(accent)
                .accessibilityLabel("选择作用键盘").accessibilityValue(controller.title(for: scope))
                Text(verbatim: deviceDetail).font(.callout).workbenchSecondaryText().lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 3)
            if controller.enabled && !controller.trusted {
                Button("授权辅助功能", action: authorize).controlSize(.small).tint(accent)
            } else if controller.enabled && controller.rules.active && !controller.running {
                Button("重试") { controller.restart() }.controlSize(.small).tint(accent)
            }
            Label(status, systemImage: controller.running ? "checkmark.circle.fill" : "pause.circle")
                .font(.callout.weight(.medium)).fixedSize()
                .foregroundStyle(controller.running ? WorkbenchColors.success(for: scheme) : WorkbenchColors.secondaryText(for: scheme))
        }
    }

    private func scopeButton(_ value: KeyboardScope, title: String) -> some View {
        let count = controller.rules.mappings.filter { $0.scope == value }.count +
            controller.rules.macros.filter { $0.scope == value }.count
        let label = count == 0 ? title : title + "  ·  \(count) 条规则"
        return Button { scope = value } label: {
            if value == scope { Label(label, systemImage: "checkmark") }
            else { Text(verbatim: label) }
        }
    }

    @ViewBuilder private var notices: some View {
        if let pending = controller.rules.macros.first(where: { controller.needsText.contains($0.id) }) {
            HStack(spacing: 10) {
                Label("文字改为本机文件保存。请重新录入，原按键和步骤已保留。", systemImage: "text.badge.plus")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("重新录入 " + KeyboardKeys.name(pending.trigger)) {
                    scope = pending.scope
                    tab = .complex
                    editing = EditorRequest(macro: pending, initial: .text)
                }.controlSize(.small).fixedSize()
            }.padding(12).background(attention.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
        if controller.testingText {
            HStack(spacing: 12) {
                Label(controller.didSendSample
                    ? "已发送测试文字。试按仍开启，退出后恢复原规则。"
                    : "试按已开启。含文字的规则只输入测试样本，跳过原有步骤。", systemImage: "keyboard")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("退出试按") { controller.setTestingText(false) }
                    .controlSize(.small).fixedSize()
            }.padding(12).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
        if let issue = controller.issue {
            HStack(spacing: 8) {
                SettingsNotice(text: issue, tone: attention)
                KeyboardIconButton(symbol: "xmark", title: "关闭提示") { controller.issue = nil }
            }
        }
        if controller.enabled && controller.trusted && controller.rules.active && !controller.running && editing == nil && adding == nil {
            SettingsNotice(text: "键盘处理已暂停。请检查辅助功能权限后重试。", tone: attention)
        }
        if !controller.enabled && controller.rules.active {
            SettingsNotice(text: "规则已保存。打开右上角的开关后生效。", tone: accent, symbol: "power")
        }
        if let recent = controller.lastSource, controller.running {
            if !controller.sourceMatches(recent, scope: scope) {
                let name = controller.displaySourceDescription(recent)
                let target = scope.isExternal ? "「非内建键盘」" : "此键盘的专属"
                Label("最近的按键来自\(name)，不会使用\(target)规则。", systemImage: "keyboard")
                    .font(.callout).foregroundStyle(attention)
                    .help(controller.sourceDescription(recent))
            } else if scope.isExternal && recent == .noSender && controller.devices.contains(where: \.isBuiltIn) {
                Label("最近的按键未携带设备来源信息，当前按「非内建键盘」处理。若来自内建键盘，请改用具体设备范围。",
                      systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(attention).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("修改类型", selection: $tab) {
                ForEach(Tab.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
            }
            .labelsHidden().pickerStyle(.segmented).fixedSize()
            Button { showingHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.plain).workbenchSecondaryText().accessibilityLabel("规则生效顺序")
                .popover(isPresented: $showingHelp) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("规则生效顺序").font(.headline)
                        Text("单独按下触发键时，先查复杂修改，再查简单修改。同类规则按「指定设备 → 非内建键盘 → 所有键盘」查找；内建键盘会跳过「非内建键盘」。")
                        Text("直接录入快捷键时会应用当前键盘的简单修改。手动选择时按所选组合保存。")
                        Text("复杂修改仅在其他应用中执行。输出的按键不会触发下一条规则。安全输入开启时暂停。")
                        Text("系统保留的按键可能无法拦截。若 F1 控制亮度，可用 Fn + F1 或在系统设置中启用标准功能键。")
                    }.font(.callout).fixedSize(horizontal: false, vertical: true).padding(16).frame(width: 310)
                }
            Spacer()
            if tab == .simple {
                Button { addMapping() } label: { Label("添加映射", systemImage: "plus") }
                    .workbenchActionButton(primary: true)
            } else {
                Menu {
                    Button { addMacro(.shortcut) } label: { Label("执行组合键", systemImage: "command") }
                    Button { addMacro(.text) } label: { Label("输入文字", systemImage: "lock") }
                } label: { Label("新建规则", systemImage: "plus") }
                .menuStyle(.button).buttonStyle(.bordered).fixedSize()
            }
        }
    }

    @ViewBuilder private var simpleContent: some View {
        HStack(spacing: 13) {
            HStack(spacing: 7) {
                Keycap(text: "⌥", large: true)
                Image(systemName: "arrow.left.arrow.right").foregroundStyle(accent)
                Keycap(text: "⌘", large: true)
            }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("互换 Option 与 Command").font(.headline)
                Text("同时调整左右两侧，共四条映射。").font(.callout).workbenchSecondaryText()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if swapped {
                Button("取消互换") { confirmRestore = true }.tint(accent)
            } else {
                Button("一键互换") {
                    if mappings.contains(where: { map in KeyboardKeys.optionCommand.contains { $0.0 == map.from } }) {
                        confirmSwap = true
                    } else { applySwap() }
                }.tint(accent)
            }
        }
        .padding(15)
        .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(accent.opacity(0.15)) }
        if mappings.isEmpty {
            emptyHint("还没有简单修改", detail: "用「添加映射」选择原按键和目标按键，也可以直接互换这两个键。")
        } else {
            SettingsCard {
                HStack(spacing: 12) {
                    Text("原按键").frame(maxWidth: .infinity, alignment: .leading)
                    Color.clear.frame(width: 18, height: 1)
                    Text("改为").frame(maxWidth: .infinity, alignment: .leading)
                    Text("启用").frame(width: 35)
                    Color.clear.frame(width: 25, height: 1)
                }.font(.callout.weight(.medium)).workbenchSecondaryText()
                    .padding(.horizontal, 16).padding(.top, 11).padding(.bottom, 6)
                ForEach(mappings) { map in
                    SettingsDivider()
                    mappingRow(map)
                }
            }
        }
    }

    private func mappingRow(_ map: KeyMapping) -> some View {
        let name = KeyboardKeys.name(map.from)
        return HStack(spacing: 12) {
            KeyboardKeyMenu(title: "原按键", code: binding(map, \.from)).frame(maxWidth: .infinity)
            Image(systemName: "arrow.right").frame(width: 18).workbenchSecondaryText()
            KeyboardKeyMenu(title: "目标按键", code: binding(map, \.to)).frame(maxWidth: .infinity)
            Toggle("启用 \(name) 的映射", isOn: binding(map, \.enabled))
                .toggleStyle(.switch).labelsHidden().controlSize(.small).frame(width: 35)
            KeyboardIconButton(symbol: "trash", title: "删除 \(name) 的映射", destructive: true) {
                perform { try controller.remove(map) }
            }
        }.padding(.horizontal, 16).padding(.vertical, 7)
    }

    private func binding<Value>(_ map: KeyMapping, _ path: WritableKeyPath<KeyMapping, Value>) -> Binding<Value> {
        Binding(get: { map[keyPath: path] }, set: { value in
            var modified = map
            modified[keyPath: path] = value
            perform { try controller.save(modified) }
        })
    }

    private func applySwap() { perform { try controller.swapOptionCommand(in: scope) } }

    private func addMapping() {
        guard let from = KeyboardKeys.simple.first(where: { code in !mappings.contains { $0.from == code } }) else {
            controller.issue = "所有按键都已有映射，请编辑已有规则。"
            return
        }
        let to = KeyboardKeys.optionCommand.first { $0.0 == from }?.1 ?? (from == 53 ? 51 : 53)
        adding = KeyMapping(scope: scope, from: from, to: to)
    }

    private func emptyHint(_ title: String, detail: String) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.body.weight(.medium))
            Text(detail).font(.callout).workbenchSecondaryText().multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    @ViewBuilder private var complexContent: some View {
        if macros.isEmpty {
            SettingsCard(title: "选择第一步", caption: "用一个按键触发操作，可在编辑器里继续添加步骤。") {
                startRow(.shortcut, symbol: "command", title: "执行组合键", detail: "例如按 F1 全选，再复制。")
                SettingsDivider()
                startRow(.text, symbol: "lock", title: "输入文字", detail: "直接输入到光标处，保存后仅显示首尾字符。")
            }
        } else {
            SettingsCard {
                ForEach(macros) { macro in
                    if macro.id != macros.first?.id { SettingsDivider() }
                    macroRow(macro)
                }
            }
        }
        Label("在其他应用中单按触发，优先于简单修改。若 F1 调节亮度，请按 Fn + F1。", systemImage: "info.circle")
            .font(.callout).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
        if macros.contains(where: { !$0.textIDs.isEmpty }) {
            HStack(spacing: 12) {
                Label("文字逐字输入。锁屏和系统安全输入时暂停。", systemImage: "lock.shield")
                    .font(.callout).workbenchSecondaryText().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if !controller.testingText {
                    Button("试按文字") { controller.setTestingText(true) }
                        .help("用固定样本测试含文字的规则，不执行原来的步骤。退出试按后恢复。")
                        .disabled(!controller.running || !macros.contains { $0.enabled && !$0.textIDs.isEmpty })
                }
            }
        }
    }

    private func startRow(_ kind: KeyboardDraftStep.Kind, symbol: String, title: String, detail: String) -> some View {
        Button { addMacro(kind) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.title3.weight(.medium)).foregroundStyle(accent)
                    .frame(width: 36, height: 36).background(accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.body.weight(.medium))
                    Text(detail).font(.callout).workbenchSecondaryText()
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.contentShape(Rectangle()).padding(.horizontal, 16).padding(.vertical, 12)
        }.buttonStyle(WorkbenchPress())
    }

    private func addMacro(_ kind: KeyboardDraftStep.Kind) {
        guard let key = KeyboardKeys.single.first(where: { code in !macros.contains { $0.trigger == code } }) else {
            controller.issue = "所有单键都已有规则，请编辑已有规则。"
            return
        }
        editing = EditorRequest(macro: KeyboardMacro(scope: scope, trigger: key, steps: []), initial: kind)
    }

    private func macroRow(_ macro: KeyboardMacro) -> some View {
        let name = KeyboardKeys.name(macro.trigger)
        return HStack(spacing: 12) {
            Button { editing = EditorRequest(macro: macro, initial: .shortcut) } label: {
                HStack(spacing: 13) {
                    Keycap(text: name, large: true)
                    Image(systemName: "arrow.right").workbenchSecondaryText()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(summary(macro)).font(.body.weight(.medium)).lineLimit(2)
                            .privacySensitive(!macro.textIDs.isEmpty)
                        HStack(spacing: 6) {
                            Text("\(macro.steps.count) 步")
                            if let app = macro.application { Text("仅限 " + app.name).lineLimit(1) }
                            if controller.needsText.contains(macro.id) {
                                Label("需重新录入", systemImage: "pencil").foregroundStyle(attention)
                            } else if !macro.textIDs.isEmpty { Label("已脱敏", systemImage: "lock.fill") }
                        }.font(.caption).workbenchSecondaryText()
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "pencil").workbenchSecondaryText()
                }.contentShape(Rectangle()).padding(.vertical, 7)
            }.buttonStyle(WorkbenchPress()).help("编辑 \(name) 的规则")
            Toggle("启用 \(name) 的规则", isOn: Binding(get: { macro.enabled }, set: { enabled in
                perform { try controller.setEnabled(enabled, for: macro) }
            })).labelsHidden().toggleStyle(.switch).controlSize(.small)
            KeyboardIconButton(symbol: "trash", title: "删除 \(name) 的规则", destructive: true) { deleting = macro }
        }.padding(.horizontal, 16).padding(.vertical, 7)
    }

    private func summary(_ macro: KeyboardMacro) -> String {
        macro.steps.map { step in
            switch step.action {
            case .shortcut(let shortcut): return shortcut.displayName
            case .wait(let milliseconds): return "等待 \(milliseconds) 毫秒"
            case .text: return controller.needsText.contains(macro.id) ? "待录入文字" : "输入 " + (controller.masks[step.id] ?? "******")
            }
        }.joined(separator: "  →  ")
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() }
        catch { controller.issue = error.localizedDescription }
    }
}
