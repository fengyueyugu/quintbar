import AppKit
import SwiftUI

struct QuickToolsSettingsView<Shortcut: View>: View {
    @ObservedObject var store: QuickToolsStore
    @Environment(\.colorScheme) private var scheme
    let show: () -> Void
    @ViewBuilder var shortcut: Shortcut
    @State private var commands = false
    @State private var issue: String?
    @State private var exclusion = ""

    private var preferences: QuickPreferences { store.preferences }

    var body: some View {
        SettingsCard {
            HStack(spacing: 12) {
                Image(nsImage: Brand.mark(size: 42)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("呼出搜索框").font(.headline)
                    Text("在工作台按 ⇧⌘K，或右键点击菜单栏图标，选择「快捷工具」。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("打开搜索框", action: show).workbenchActionButton(primary: true)
            }.padding(.horizontal, 14).padding(.vertical, 11)
            SettingsDivider()
            shortcut
        }
        Picker("快捷工具设置", selection: $commands) {
            Text("应用、文件与项目").tag(false)
            Text("系统指令").tag(true)
        }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 350)
        if let issue { SettingsNotice(text: issue, tone: WorkbenchColors.attention(for: scheme)) }
        if commands {
            commandSettings
        } else {
            searchSettings
        }
    }

    @ViewBuilder private var searchSettings: some View {
        SettingsCard(title: "应用与项目", caption: "支持中文全拼、简拼、混合拼音及系统指令前缀提示（如输入 quit 优先提示 quitall）。项目默认搜索 ~/workspace 下的一级目录。") {
            SettingsRow(title: "搜索项目", symbol: "folder") {
                Picker("项目搜索方式", selection: binding(\.projectMode)) {
                    ForEach(QuickProjectMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            if preferences.projectMode == .custom {
                SettingsDivider()
                prefixRow("项目前缀", path: \.projectPrefix)
            }
            SettingsDivider()
            let example = switch preferences.projectMode {
            case .direct: "quintbar"
            case .custom: preferences.projectPrefix + "quintbar"
            case .shared: preferences.filePrefix + "quintbar"
            }
            let shared = QuickQuery(example, preferences: preferences).scope == .shared
            SettingsRow(title: "例如  \(example)", caption: shared
                ? "回车打开项目目录，按 ↑↓ 选中项目后按空格在 iTerm 中打开。"
                : "回车在 Finder 中打开项目目录，空格在 iTerm 中打开。", symbol: "return") {
                EmptyView()
            }
        }
        SettingsCard(title: "文件搜索", caption: "用空格分隔关键词，支持拼音与类型词（如 \(preferences.filePrefix)预算 ppt）。回车在 Finder 中选中，空格或 ⌘Y 预览，→ 更多操作。") {
            prefixRow("文件前缀", path: \.filePrefix)
            SettingsDivider()
            SettingsRow(title: "搜索范围", caption: "默认搜索整个用户目录 ~，自动跳过 ~/Library、隐藏项、符号链接及 node_modules 等构建依赖目录。", symbol: "folder.badge.gearshape") {
                if preferences.folders != QuickPreferences.defaultFolders {
                    Button("恢复用户目录") {
                        store.setFolders(QuickPreferences.defaultFolders.map { URL(fileURLWithPath: $0) })
                    }
                }
                Button("添加文件夹…", action: pickFolders)
            }
            ForEach(preferences.folders, id: \.self) { path in
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill").foregroundStyle(.secondary)
                    Text((path as NSString).abbreviatingWithTildeInPath)
                        .lineLimit(1).truncationMode(.middle).help(path)
                    Spacer()
                    Button {
                        store.setFolders(preferences.folders.filter { $0 != path }.map { URL(fileURLWithPath: $0) })
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.plain).accessibilityLabel("移除 " + path)
                }.padding(.horizontal, 18).padding(.vertical, 5)
            }
            SettingsDivider()
            SettingsRow(title: indexTitle, caption: indexDetail, symbol: "externaldrive") {
                if store.building {
                    ProgressView().controlSize(.small)
                    Button("取消") { store.cancelBuild() }
                } else {
                    Button(store.summary == nil ? "建立索引" : "重建索引") { store.rebuild() }
                        .disabled(preferences.folders.isEmpty)
                }
            }
            if let error = store.indexIssue {
                SettingsNotice(text: error, tone: WorkbenchColors.attention(for: scheme)).padding(.horizontal, 12).padding(.bottom, 8)
            }
        }
    }

    private var indexTitle: String {
        if let count = store.indexedCount { return "正在建立索引 · \(count.formatted()) 项" }
        if let summary = store.summary { return "已索引 \(summary.count.formatted()) 项" }
        return "尚未建立索引"
    }

    private var indexDetail: String {
        if store.building { return store.summary == nil ? "完成后即可按文件名搜索。" : "可继续搜索上次已索引的结果。" }
        if let summary = store.summary {
            return "更新于 " + summary.date.formatted(date: .abbreviated, time: .shortened) + " · 在搜索框中按 ⌘R 刷新"
        }
        return preferences.folders.isEmpty ? "添加文件夹后自动建立本机索引。" : "点击「建立索引」即可开始搜索文件。"
    }

    private func prefixRow(_ name: String, path: WritableKeyPath<QuickPreferences, String>) -> some View {
        SettingsRow(title: name, caption: "例如 \\、~ 或 !", symbol: "text.cursor") {
            QuickTokenField(label: name, value: preferences[keyPath: path]) { text in
                change { $0[keyPath: path] = text }
            }.frame(width: 112)
        }
    }

    private func pickFolders() {
        let panel = NSOpenPanel()
        panel.title = "选择文件搜索范围"
        panel.prompt = "添加并建立索引"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK else { return }
        store.setFolders(preferences.folders.map { URL(fileURLWithPath: $0) } + panel.urls)
    }

    @ViewBuilder private var commandSettings: some View {
        HStack(spacing: 12) {
            Text("勾选要启用的指令，直接编辑关键词。开启「确认」后，再按 ⌘↩ 执行。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("恢复指令默认值") {
                change {
                    $0.keywords.removeAll()
                    $0.disabled.removeAll()
                    $0.confirmations.removeAll()
                }
            }.controlSize(.small)
        }
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 12) { commandGroup(.session); commandGroup(.application) }.frame(minWidth: 344)
                VStack(spacing: 12) { commandGroup(.volume); commandGroup(.disk); diskSettings }.frame(minWidth: 335)
            }
            VStack(spacing: 12) {
                ForEach(QuickCommand.Group.allCases, id: \.self) { commandGroup($0) }
                diskSettings
            }
        }
        Text("锁屏使用 ⌃⌘Q，需要辅助功能权限。废纸篓和会话指令首次执行时，系统可能询问是否允许自动化。")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func commandGroup(_ group: QuickCommand.Group) -> some View {
        SettingsCard(title: group.rawValue) {
            ForEach(QuickCommand.allCases.filter { $0.group == group }, id: \.self) { command in
                let label = command.label.title
                let enabled = !preferences.disabled.contains(command)
                HStack(spacing: 8) {
                    Toggle(label, isOn: Binding(get: { enabled }, set: { value in
                        change {
                            if value { $0.disabled.remove(command) } else { $0.disabled.insert(command) }
                        }
                    })).toggleStyle(.checkbox).font(.callout).lineLimit(1)
                    Spacer(minLength: 2)
                    QuickTokenField(label: label + "关键词", value: preferences.keyword(command)) { text in
                        change { $0.keywords[command.rawValue] = text }
                    }.frame(width: 112).disabled(!enabled)
                    Toggle("确认", isOn: Binding(get: { preferences.confirms(command) }, set: { value in
                        change { $0.confirmations[command.rawValue] = value }
                    })).toggleStyle(.checkbox).font(.caption).fixedSize().disabled(!enabled)
                        .accessibilityLabel(label + "前确认")
                }.padding(.horizontal, 13).frame(minHeight: 33)
            }
        }
    }

    private var diskSettings: some View {
        SettingsCard(title: "推出范围", caption: "跳过内置磁盘和排除列表中的卷。卷名支持 *、? 和 [0-9]。") {
            VStack(alignment: .leading, spacing: 9) {
                Picker("磁盘范围", selection: binding(\.ejectScope)) {
                    ForEach(QuickEjectScope.allCases, id: \.self) { scope in Text(scope.rawValue).tag(scope) }
                }.labelsHidden()
                ForEach(preferences.exclusions, id: \.self) { name in
                    HStack {
                        Text(name).lineLimit(1).truncationMode(.middle).help(name)
                        Spacer()
                        Button { change { $0.exclusions.removeAll { $0 == name } } } label: {
                            Image(systemName: "minus.circle")
                        }.buttonStyle(.plain).accessibilityLabel("移除排除项 " + name)
                    }.font(.callout)
                }
                HStack {
                    TextField("要排除的卷名", text: $exclusion).onSubmit(addExclusion)
                    Button(action: addExclusion) { Image(systemName: "plus") }
                        .accessibilityLabel("添加排除项").disabled(exclusion.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("重置") { change { $0.exclusions = QuickPreferences.defaultExclusions } }
                }.controlSize(.small)
            }.padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private func addExclusion() {
        let name = exclusion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if !preferences.exclusions.contains(name) { change { $0.exclusions.append(name) } }
        exclusion = ""
    }

    private func binding<T>(_ path: WritableKeyPath<QuickPreferences, T>) -> Binding<T> {
        Binding(get: { preferences[keyPath: path] }, set: { new in change { $0[keyPath: path] = new } })
    }

    private func change(_ apply: (inout QuickPreferences) -> Void) {
        var next = preferences
        apply(&next)
        issue = store.update(next)
    }
}

private struct QuickTokenField: View {
    let label: String
    let value: String
    let save: (String) -> Void
    @State private var draft: String?
    @FocusState private var editing: Bool

    var body: some View {
        TextField(label, text: Binding(get: { draft ?? value }, set: { draft = $0 }))
            .accessibilityLabel(label).textFieldStyle(.roundedBorder).focused($editing)
            .onSubmit(commit)
            .quintbarOnChange(of: editing) { _, editing in if !editing { commit() } }
    }

    private func commit() {
        guard let draft else { return }
        save(draft.trimmingCharacters(in: .whitespacesAndNewlines))
        self.draft = nil
    }
}
