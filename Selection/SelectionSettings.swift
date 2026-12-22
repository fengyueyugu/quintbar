import SwiftUI

enum SelectionAction: Int, CaseIterable, Identifiable {
    // 2 and 3 were case conversions. Never reinterpret those preferences as edit commands.
    case copy = 0, cut = 4, search = 5, paste = 6, link = 7, dictionary = 1, terminal = 8
    var id: Self { self }
    var key: String { "selection.action.\(rawValue)" }

    var title: String {
        switch self {
        case .copy: "复制"
        case .cut: "剪切"
        case .search: "搜索"
        case .paste: "粘贴"
        case .link: "链接"
        case .dictionary: "词典"
        case .terminal: "终端"
        }
    }
    var symbol: String {
        switch self {
        case .copy: "doc.on.doc"
        case .cut: "scissors"
        case .search: "magnifyingglass"
        case .paste: "doc.on.clipboard"
        case .link: "link"
        case .dictionary: "book"
        case .terminal: "terminal"
        }
    }
    var detail: String {
        switch self {
        case .copy: "将选中文字复制到剪贴板"
        case .cut: "剪切可编辑的选中文字"
        case .search: "用所选搜索引擎查询选中文字"
        case .paste: "用剪贴板内容替换选区"
        case .link: "在默认浏览器打开选区中的第一个网页链接"
        case .dictionary: "用系统词典查询选中文字"
        case .terminal: "粘贴单行文字到新窗口，手动按回车执行"
        }
    }
}

enum SelectionSearchEngine: String, CaseIterable {
    case google = "Google", bing = "Bing", baidu = "百度"

    func url(for text: String) -> URL? {
        var parts = URLComponents()
        parts.scheme = "https"
        switch self {
        case .google: parts.host = "www.google.com"
        case .bing: parts.host = "www.bing.com"
        case .baidu: parts.host = "www.baidu.com"
        }
        parts.path = self == .baidu ? "/s" : "/search"
        parts.queryItems = [URLQueryItem(name: self == .baidu ? "wd" : "q", value: text)]
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }
}

private struct SelectionActionRow: View {
    let action: SelectionAction
    @AppStorage private var enabled: Bool
    @AppStorage("selection.searchEngine") private var engine = SelectionSearchEngine.google

    init(action: SelectionAction) {
        self.action = action
        _enabled = AppStorage(wrappedValue: true, action.key)
    }

    var body: some View {
        HStack(spacing: 10) {
            Toggle(action.title, isOn: $enabled).labelsHidden().toggleStyle(.checkbox).frame(width: 36)
            Image(systemName: action.symbol).foregroundStyle(.secondary).frame(width: 24)
            Text(action.title).frame(width: 44, alignment: .leading)
            Group {
                switch action {
                case .search:
                    Picker("搜索引擎", selection: $engine) {
                        ForEach(SelectionSearchEngine.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.labelsHidden().controlSize(.small)
                case .dictionary: Text("系统词典")
                case .terminal: Text("iTerm")
                case .link: Text("默认浏览器")
                case .copy: Text("⌘C")
                case .cut: Text("⌘X")
                case .paste: Text("⌘V")
                }
            }.frame(width: 100, alignment: .leading).foregroundStyle(.secondary)
            Text(action.detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(.horizontal, 10).padding(.vertical, 5).frame(minHeight: 34)
    }
}

private struct SelectionActionList: View {
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("启用").frame(width: 36)
                Text("图标").frame(width: 24)
                Text("名称").frame(width: 44, alignment: .leading)
                Text("执行动作").frame(width: 100, alignment: .leading)
                Text("描述").frame(maxWidth: .infinity, alignment: .leading)
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 7).background(.primary.opacity(0.05))
            ForEach(SelectionAction.allCases) { action in
                Divider()
                SelectionActionRow(action: action)
            }
        }
        .background(Color(nsColor: .textBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
    }
}

struct SelectionStyle: Equatable {
    let verification: Bool
    let compact: Bool
    let actions: [SelectionAction]
    init(_ prefs: UserDefaults = .standard, verification: Bool = false, copyOnly: Bool = false) {
        self.verification = verification
        compact = !verification && (prefs.object(forKey: "selection.iconsOnly") as? Bool ?? true)
        actions = verification ? [.copy] : SelectionAction.allCases.filter {
            (!copyOnly || $0 == .copy) && (prefs.object(forKey: $0.key) as? Bool ?? true)
        }
    }
}

struct SelectionSettingsView: View {
    var lastResult: String? = nil
    @AppStorage("selection.iconsOnly") var compact = true
    @AppStorage("selection.direction") var direction = "any"
    @AppStorage("selection.duration") var duration = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("划词操作").font(.headline)
            SelectionActionList()
            SelectionPracticeView()
            Picker("浮层外观", selection: $compact) {
                Text("图标和文字").tag(false); Text("仅图标").tag(true)
            }.pickerStyle(.segmented)
            Picker("触发方式", selection: $direction) {
                Text("任意选区").tag("any"); Text("向右划选").tag("right"); Text("向左划选").tag("left")
            }
            Picker("停留时间", selection: $duration) {
                ForEach([3, 5, 8, 12], id: \.self) { Text("\($0) 秒").tag($0) }
            }
            Divider()
            AppSelectionRulesView()
            Divider()
            if let lastResult {
                LabeledContent("最近划词结果", value: lastResult).font(.callout)
            }
            SelectionCompatibilityView()
        }
    }
}

/// Local, per-application controls. No text or document names enter this store.
final class SelectionRules: ObservableObject {
    static let shared = SelectionRules()
    static let changed = Notification.Name("QuintBar.SelectionRules.changed")
    private static let optionKey = "selection.optionApps"
    private static let pauseKey = "selection.pauseUntil"
    private let defaults: UserDefaults
    private let now: () -> Date
    @Published private(set) var optionApps: Set<String>
    @Published private(set) var deadlines: [String: Date]
    private var expiry: DispatchWorkItem?

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        self.optionApps = Set(defaults.stringArray(forKey: Self.optionKey) ?? [])
        let saved = defaults.dictionary(forKey: Self.pauseKey) as? [String: Date] ?? [:]
        self.deadlines = saved.filter { $0.value > now() }
        scheduleExpiry()
    }

    var apps: [String] { optionApps.union(deadlines.keys.filter { paused($0) }).sorted() }

    func paused(_ app: String) -> Bool { deadlines[app].map { $0 > now() } ?? false }

    func allows(_ app: String?, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard let app else { return true }
        return !paused(app) && (!optionApps.contains(app) || modifiers.contains(.option))
    }

    func pause(_ app: String) {
        deadlines[app] = now().addingTimeInterval(3600)
        save()
    }

    func update(_ app: String, option: Bool) {
        if option { optionApps.insert(app) } else { optionApps.remove(app) }
        save()
    }

    func reset(_ app: String) {
        deadlines[app] = nil
        optionApps.remove(app)
        save()
    }

    private func save() {
        deadlines = deadlines.filter { $0.value > now() }
        defaults.set(deadlines, forKey: Self.pauseKey)
        defaults.set(optionApps.sorted(), forKey: Self.optionKey)
        scheduleExpiry()
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        expiry = nil
        guard let deadline = deadlines.values.min() else { return }
        let item = DispatchWorkItem { [weak self] in self?.save() }
        expiry = item
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + max(0.1, deadline.timeIntervalSince(now())), execute: item)
    }
}

private struct AppSelectionRulesView: View {
    @ObservedObject private var rules = SelectionRules.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("按应用控制").font(.headline)
            Text("在划词浮层的“…”中可以暂停当前应用一小时，或仅在按住 ⌥ 时显示。")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(rules.apps, id: \.self) { app in
                HStack {
                    Text(app).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if rules.paused(app), let until = rules.deadlines[app] {
                        Text("暂停至 " + until.formatted(date: .omitted, time: .shortened))
                    } else { Text("仅按住 ⌥") }
                    Button("恢复默认") { rules.reset(app) }
                }.font(.callout)
            }
        }
    }
}
