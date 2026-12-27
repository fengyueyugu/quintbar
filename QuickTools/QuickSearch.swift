import Foundation

struct QuickApplication: Equatable, Sendable {
    let name: String
    let url: URL
    let aliases: [String]

    init(name: String, url: URL, aliases: [String] = []) {
        self.name = name
        self.url = url
        let names = [name, url.deletingPathExtension().lastPathComponent] + aliases
        self.aliases = Array(Set(names.filter { !$0.isEmpty }.map(QuickSearch.fold)))
    }
}

struct QuickRunningApp: Equatable, Sendable {
    let pid: pid_t
    let bundleID: String
    let launched: Date?
    let name: String
    let url: URL
    let hidden: Bool
}

struct QuickVolume: Equatable, Sendable {
    let url: URL
    let name: String
    let identifier: String
    let local: Bool
    let removable: Bool
    let internalDisk: Bool

    func matches(_ settings: QuickPreferences) -> Bool {
        guard !internalDisk, url.deletingLastPathComponent().path == "/Volumes",
              !settings.exclusions.contains(where: {
                  fnmatch($0, name, FNM_CASEFOLD) == 0 || fnmatch($0, url.lastPathComponent, FNM_CASEFOLD) == 0
              }) else { return false }
        switch settings.ejectScope {
        case .local: return local
        case .network: return !local
        case .removable: return local && removable
        case .all: return true
        }
    }
}

enum QuickBuiltinTool: String, CaseIterable, Equatable, Sendable {
    case clipboardHistory
    case keyLauncher
    case displayAssistant
    case imageTranslation
    case imageTools
    case pdfTools
    case appUninstaller

    var title: String {
        switch self {
        case .clipboardHistory: return "剪贴板历史"
        case .keyLauncher: return "键位直达"
        case .displayAssistant: return "显示器与屏幕助手"
        case .imageTranslation: return "图片翻译"
        case .imageTools: return "图片压缩与格式转换"
        case .pdfTools: return "PDF 压缩与页面工坊"
        case .appUninstaller: return "应用卸载"
        }
    }

    var subtitle: String {
        switch self {
        case .clipboardHistory: return "内置工具 · 搜索最近加密保存的复制记录"
        case .keyLauncher: return "内置工具 · 呼出物理键帽浮窗一键启动应用或动作"
        case .displayAssistant: return "内置工具 · 多显示器独立亮度、夜晚护眼、HiDPI 与刷新率"
        case .imageTranslation: return "内置工具 · 离线识别图片外文段落并原位覆盖译文"
        case .imageTools: return "内置工具 · 本机离线批量压缩图片、转换格式并移除 GPS"
        case .pdfTools: return "内置工具 · 本机离线分级压缩 PDF、合并拆分与旋转页面"
        case .appUninstaller: return "内置工具 · 查看应用体积与最近使用时间，安全移入废纸篓"
        }
    }

    var icon: String {
        switch self {
        case .clipboardHistory: return "doc.on.clipboard"
        case .keyLauncher: return "keyboard"
        case .displayAssistant: return "display.2"
        case .imageTranslation: return "character.bubble"
        case .imageTools: return "photo.on.rectangle.angled"
        case .pdfTools: return "doc.richtext"
        case .appUninstaller: return "trash.square"
        }
    }

    var searchTerms: [String] {
        switch self {
        case .clipboardHistory: return ["剪贴板历史", "剪切板", "clipboard", "pasteboard"]
        case .keyLauncher: return ["键位直达", "键帽启动", "keylauncher", "keymap"]
        case .displayAssistant: return ["显示器与屏幕助手", "屏幕助手", "屏幕亮度", "刷新率", "夜晚护眼", "夜览", "hidpi", "brightness"]
        case .imageTranslation: return ["图片翻译", "看图翻译", "image translate", "ocr 翻译", "外文翻译"]
        case .imageTools: return ["图片压缩与格式转换", "图片处理", "压缩图片", "格式转换", "compress", "convert", "webp", "heic"]
        case .pdfTools: return ["pdf 压缩与页面工坊", "pdf 处理", "压缩 pdf", "pdf 合并", "pdf 拆分", "pdf compress", "pdf split"]
        case .appUninstaller: return ["应用卸载", "卸载应用", "残留清理", "uninstall", "uninstaller"]
        }
    }
}

enum QuickOperation: Equatable, Sendable {
    case launch(URL), project(URL), reveal(URL), open(URL), preview(URL), terminal(URL), copyPath(URL)
    case system(QuickCommand), running(QuickCommand, [QuickRunningApp]), eject(QuickCommand, [QuickVolume])
    case builtinTool(QuickBuiltinTool, [URL])
    case complete(String), settings

    var command: QuickCommand? {
        switch self {
        case .system(let command), .running(let command, _), .eject(let command, _): command
        default: nil
        }
    }

    var space: QuickOperation? {
        switch self {
        case .project(let url): .terminal(url)
        case .reveal(let url): .preview(url)
        default: nil
        }
    }

    static let quickImageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tif", "tiff", "bmp", "gif"
    ]

    static func isSupportedImageFile(_ url: URL) -> Bool {
        quickImageExtensions.contains(url.pathExtension.lowercased())
    }

    static func isSupportedPDFFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "pdf"
    }

    var menu: [(title: String, icon: String, operation: QuickOperation)] {
        switch self {
        case .reveal(let url):
            var actions: [(title: String, icon: String, operation: QuickOperation)] = [
                ("打开", "arrow.up.forward.app", .open(url)),
                ("快速预览", "eye", .preview(url)),
                ("在 Finder 中显示", "folder", self),
                ("复制路径", "doc.on.doc", .copyPath(url))
            ]
            if Self.isSupportedImageFile(url) {
                actions.append(("翻译图片…", "character.bubble", .builtinTool(.imageTranslation, [url])))
                actions.append(("压缩与转换图片…", "photo.on.rectangle.angled", .builtinTool(.imageTools, [url])))
            } else if Self.isSupportedPDFFile(url) {
                actions.append(("压缩与处理 PDF…", "doc.richtext", .builtinTool(.pdfTools, [url])))
            }
            return actions
        case .project(let url):
            return [("在 Finder 中打开", "folder", self), ("在 iTerm 中打开", "terminal", .terminal(url)),
                    ("复制路径", "doc.on.doc", .copyPath(url))]
        case .launch(let url):
            return [("打开", "arrow.up.forward.app", self), ("在 Finder 中显示", "folder", .reveal(url)),
                    ("复制路径", "doc.on.doc", .copyPath(url))]
        default: return []
        }
    }
}

struct QuickResult: Equatable, Sendable {
    let title: String
    let subtitle: String
    let icon: String
    var iconURL: URL?
    let operation: QuickOperation
}

enum QuickSearch {
    static let limit = 80

    static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                       locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
    }

    // Lower scores rank first. An exact project wins a tie with its installed app.
    private static func score(_ name: String, _ term: String) -> Int? {
        if term.isEmpty { return 50 }
        if name == term { return 0 }
        if name.hasPrefix(term) { return 10 }
        if name.contains(term) { return 20 }
        if term.count >= 2 {
            let initials = name.split { !$0.isLetter && !$0.isNumber }.compactMap(\.first)
            if String(initials).hasPrefix(term) { return 30 }
        }
        return nil
    }

    static func results(_ query: QuickQuery, preferences: QuickPreferences,
                        applications: [QuickApplication] = [], projects: [URL] = [], files: [URL] = [],
                        running: [QuickRunningApp] = [], volumes: [QuickVolume] = []) -> [QuickResult] {
        guard !query.empty else { return [] }
        let needle = fold(query.term)
        var matches: [(Int, QuickResult)] = []
        if query.scope == .general {
            if let request = targetRequest(query, preferences: preferences) {
                return targets(request.command, filter: request.filter, settings: preferences, running: running, volumes: volumes)
            }
            for app in applications {
                guard let rank = app.aliases.compactMap({ score($0, needle) }).min() else { continue }
                matches.append((rank + 1, QuickResult(title: app.name, subtitle: app.url.path, icon: "app",
                                                       iconURL: app.url, operation: .launch(app.url))))
            }
            for command in QuickCommand.allCases where !preferences.disabled.contains(command) {
                let keyword = preferences.keyword(command)
                let title = command.label.title
                let rank = [fold(keyword), fold(title)].compactMap { score($0, needle) }.min()
                guard let rank else { continue }
                let action: QuickOperation
                var hint = "系统指令"
                switch command {
                case .hide, .quit, .forceQuit, .eject:
                    action = .complete(keyword + " ")
                    hint = command == .eject ? "选择要推出的磁盘" : "选择运行中的应用"
                case .quitAll:
                    action = .system(command)
                    hint = "保留 Finder 和 QuintBar"
                case .ejectAll:
                    action = .system(command)
                    hint = preferences.ejectScope.rawValue
                default:
                    action = .system(command)
                }
                let confirmation = !command.requiresTarget && preferences.confirms(command) ? " · 需确认" : ""
                matches.append((rank == 0 ? -1 : rank + 3,
                                QuickResult(title: title, subtitle: keyword + " · " + hint + confirmation,
                                            icon: command.label.icon, operation: action)))
            }
            if !needle.allSatisfy(\.isASCII) || needle.count >= 3 {
                for tool in QuickBuiltinTool.allCases {
                    let rank = tool.searchTerms.map(fold).compactMap { score($0, needle) }.min()
                    guard let rank else { continue }
                    matches.append((rank == 0 ? 0 : rank + 2,
                                    QuickResult(title: tool.title, subtitle: tool.subtitle,
                                                icon: tool.icon, operation: .builtinTool(tool, []))))
                }
            }
        }
        let fileQuery = query.fileQuery
        if query.scope == .projects || (query.scope == .shared && fileQuery?.typeName == nil) ||
            (query.scope == .general && preferences.projectMode == .direct) {
            for project in projects {
                let name = project.lastPathComponent
                guard let rank = score(fold(name), needle) else { continue }
                let path = (project.path as NSString).abbreviatingWithTildeInPath
                let hint = query.scope == .shared ? "→ 用 iTerm 打开" : "空格在 iTerm 中打开"
                matches.append((rank == 0 ? 0 : rank + 2,
                                QuickResult(title: name, subtitle: path + "  ·  " + hint,
                                            icon: "folder.fill", iconURL: project, operation: .project(project))))
            }
        }
        if let fileQuery {
            for file in files {
                let name = file.lastPathComponent
                guard let rank = fileQuery.rank(filename: name) else { continue }
                matches.append((rank + 4, QuickResult(title: name, subtitle: (file.path as NSString).abbreviatingWithTildeInPath,
                                                      icon: "doc", iconURL: file, operation: .reveal(file))))
            }
            if preferences.folders.isEmpty {
                matches.append((99, QuickResult(title: "设置文件搜索范围", subtitle: "选择文件夹后，QuintBar 会在本机建立索引。",
                                                icon: "folder.badge.plus", operation: .settings)))
            }
        }
        matches.sort {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if $0.1.title.count != $1.1.title.count { return $0.1.title.count < $1.1.title.count }
            if $0.1.title != $1.1.title { return $0.1.title.localizedStandardCompare($1.1.title) == .orderedAscending }
            return $0.1.subtitle < $1.1.subtitle
        }
        return matches.prefix(limit).map(\.1)
    }

    static func targetRequest(_ query: QuickQuery, preferences: QuickPreferences) -> (command: QuickCommand, filter: String)? {
        guard query.scope == .general else { return nil }
        let words = fold(query.term).split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = words.first else { return nil }
        for command in QuickCommand.allCases where command.requiresTarget && !preferences.disabled.contains(command) {
            if first == fold(preferences.keyword(command)) || first == command.label.title {
                return (command, words.count > 1 ? String(words[1]).trimmingCharacters(in: .whitespaces) : "")
            }
        }
        return nil
    }

    static func eligibleApps(_ apps: [QuickRunningApp], command: QuickCommand) -> [QuickRunningApp] {
        apps.filter { app in
            guard app.pid > 0, app.pid != getpid() else { return false }
            if command == .hide { return !app.hidden }
            return app.bundleID != "com.apple.finder"
        }
    }

    private static func targets(_ command: QuickCommand, filter: String, settings: QuickPreferences,
                                running: [QuickRunningApp], volumes: [QuickVolume]) -> [QuickResult] {
        let keyword = settings.keyword(command)
        if command == .eject {
            return volumes.filter { $0.matches(settings) && (filter.isEmpty || fold($0.name).contains(filter)) }.map {
                QuickResult(title: "推出 " + $0.name, subtitle: $0.url.path, icon: command.label.icon,
                            iconURL: $0.url, operation: .eject(command, [$0]))
            }
        }
        return eligibleApps(running, command: command).filter {
            filter.isEmpty || fold($0.name).contains(filter) || fold($0.url.deletingPathExtension().lastPathComponent).contains(filter)
        }.map {
            QuickResult(title: command.label.title + " · " + $0.name, subtitle: keyword + " · " + $0.url.path,
                        icon: command.label.icon, iconURL: $0.url, operation: .running(command, [$0]))
        }
    }
}
