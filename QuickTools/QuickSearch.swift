import Foundation

struct QuickApplication: Equatable, Sendable {
    let name: String
    let url: URL
    let aliases: [String]
    let displayAliases: [String]

    init(name: String, url: URL, aliases: [String] = []) {
        self.name = name
        self.url = url
        let rawNames = [name, url.deletingPathExtension().lastPathComponent] + aliases
        let unique = Array(Set(rawNames.filter { !$0.isEmpty }))
        self.displayAliases = unique
        self.aliases = Array(Set(unique.map(QuickSearch.fold)))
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

struct QuickFrecencyEntry: Codable, Equatable, Sendable {
    var count: Int
    var lastUsed: Date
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
        case .clipboardHistory: return ["剪贴板历史", "剪切板", "剪贴板", "clipboard", "pasteboard"]
        case .keyLauncher: return ["键位直达", "键帽启动", "键位", "keylauncher", "keymap"]
        case .displayAssistant: return ["显示器与屏幕助手", "屏幕助手", "显示器", "屏幕亮度", "刷新率", "夜晚护眼", "夜览", "hidpi", "brightness"]
        case .imageTranslation: return ["图片翻译", "看图翻译", "截图翻译", "image translate", "ocr 翻译", "外文翻译"]
        case .imageTools: return ["图片压缩与格式转换", "图片处理", "压缩图片", "图片压缩", "格式转换", "compress", "convert", "webp", "heic"]
        case .pdfTools: return ["PDF 压缩与页面工坊", "PDF 处理", "压缩 PDF", "PDF 合并", "PDF 拆分", "pdf compress", "pdf split"]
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

    /// Privacy-safe key for lightweight local frecency ranking. Never stores file paths or query text.
    var frecencyKey: String? {
        switch self {
        case .launch(let url): "app:" + url.path
        case .project(let url): "project:" + url.lastPathComponent
        case .system(let command): "cmd:" + command.rawValue
        case .complete(let text):
            "complete:" + text.trimmingCharacters(in: .whitespaces)
        case .builtinTool(let tool, _): "tool:" + tool.rawValue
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
    var matchRanges: [Range<String.Index>] = []

    var category: String {
        switch operation {
        case .launch: "应用"
        case .project: "项目"
        case .reveal, .open, .preview, .copyPath: "文件"
        case .terminal: "终端"
        case .system, .running, .eject, .complete: "指令"
        case .builtinTool: "内置"
        case .settings: "设置"
        }
    }
}

enum QuickSearch {
    static let limit = 80

    static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                       locale: Locale(identifier: "en_US_POSIX")).precomposedStringWithCanonicalMapping
    }

    static func frecencyBonus(for key: String?, in frecency: [String: QuickFrecencyEntry], now: Date = Date()) -> Int {
        guard let key, let entry = frecency[key], entry.count > 0 else { return 0 }
        let ageDays = max(0, now.timeIntervalSince(entry.lastUsed) / 86_400)
        let recency = ageDays < 1 ? 3 : (ageDays < 7 ? 2 : (ageDays < 30 ? 1 : 0))
        let freq = entry.count >= 10 ? 2 : (entry.count >= 3 ? 1 : 0)
        return min(5, recency + freq)
    }

    static func results(_ query: QuickQuery, preferences: QuickPreferences,
                        applications: [QuickApplication] = [], projects: [URL] = [],
                        files: [URL] = [], fileHits: [QuickFileHit]? = nil,
                        running: [QuickRunningApp] = [], volumes: [QuickVolume] = [],
                        frecency: [String: QuickFrecencyEntry] = [:], now: Date = Date()) -> [QuickResult] {
        guard !query.empty else { return [] }
        let needle = fold(query.term)
        var matches: [(Int, TimeInterval, QuickResult)] = []

        if query.scope == .general {
            if let request = targetRequest(query, preferences: preferences) {
                return targets(request.command, filter: request.filter, settings: preferences, running: running, volumes: volumes)
            }

            // Applications
            for app in applications {
                let titleMatch = QuickPinyin.matchQuery(app.name, query: needle)
                var bestRank = titleMatch?.rank
                for alias in app.displayAliases where alias != app.name {
                    if let hit = QuickPinyin.matchQuery(alias, query: needle) {
                        bestRank = min(bestRank ?? Int.max, hit.rank)
                    }
                }
                guard let rank = bestRank else { continue }
                let op = QuickOperation.launch(app.url)
                let bonus = frecencyBonus(for: op.frecencyKey, in: frecency, now: now)
                // Keep exact matches cleanly ahead of boosted partial matches.
                let adjusted = rank == 0 ? 1 : max(2, rank + 2 - bonus)
                matches.append((adjusted, 0, QuickResult(title: app.name, subtitle: app.url.path, icon: "app",
                                                         iconURL: app.url, operation: op,
                                                         matchRanges: titleMatch?.ranges ?? [])))
            }

            // System commands with smart prefix hinting (e.g. `qu` / `qui` / `quit` ranks `quitall` first).
            let exactTargetCommand = QuickCommand.allCases.first {
                $0.requiresTarget && !preferences.disabled.contains($0) && fold(preferences.keyword($0)) == needle
            }
            for command in QuickCommand.allCases where !preferences.disabled.contains(command) {
                let keyword = preferences.keyword(command)
                let foldedKeyword = fold(keyword)
                let title = command.label.title
                let titleMatch = QuickPinyin.matchQuery(title, query: needle, allowAcronym: false, allowFuzzy: true)
                let keywordMatch = QuickPinyin.match(keyword, query: needle, allowAcronym: false, allowFuzzy: true)
                var bestRank = [titleMatch?.rank, keywordMatch?.rank].compactMap { $0 }.min()
                for alias in command.searchAliases {
                    if let aliasHit = QuickPinyin.matchQuery(alias, query: needle, allowAcronym: false, allowFuzzy: false) {
                        bestRank = min(bestRank ?? Int.max, aliasHit.rank)
                    }
                }
                guard let baseRank = bestRank else { continue }

                var score: Int
                if foldedKeyword == needle {
                    score = -2
                } else if needle.count >= 2 && foldedKeyword.hasPrefix(needle) {
                    // Surface system command hints prominently when typing the first few letters.
                    score = 0
                } else if baseRank == 0 {
                    score = -2
                } else {
                    score = baseRank + 3
                }

                // When typing a target-requiring command prefix (e.g. `qu`, `qui`, `quit` or `ej`, `eject`),
                // place its enabled direct bulk sibling (`quitall` / `ejectall`) first.
                if let sibling = command.bulkSibling, !preferences.disabled.contains(sibling) {
                    let siblingKeyword = fold(preferences.keyword(sibling))
                    if siblingKeyword.hasPrefix(needle) && foldedKeyword.hasPrefix(needle) {
                        score = max(score, -1)
                    }
                }
                if needle.count >= 2, foldedKeyword.hasPrefix(needle) {
                    for candidate in QuickCommand.allCases where candidate.bulkSibling == command && !preferences.disabled.contains(candidate) {
                        let baseKey = fold(preferences.keyword(candidate))
                        if baseKey.hasPrefix(needle) {
                            score = -3
                        }
                    }
                }

                let action: QuickOperation
                var hint = "系统指令"
                switch command {
                case .hide, .quit, .forceQuit, .eject:
                    action = .complete(keyword + " ")
                    hint = command == .eject ? "回车或 Tab 选择磁盘" : "回车或 Tab 选择运行中的应用"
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
                // Only apply frecency on non-bulk-priority ties so `quit` always keeps `quitall` first.
                let bonus = score <= -2 ? 0 : min(3, frecencyBonus(for: action.frecencyKey, in: frecency, now: now))
                let finalScore = score - (score > 0 ? bonus : 0)
                matches.append((finalScore, 0,
                                QuickResult(title: title, subtitle: keyword + " · " + hint + confirmation,
                                            icon: command.label.icon, operation: action,
                                            matchRanges: titleMatch?.ranges ?? [])))
            }

            // If user typed an exact target command without a trailing space (e.g. `quit` / `eject`),
            // keep the commands at the very top and list live target candidates ahead of fuzzy noise.
            if let exact = exactTargetCommand {
                let targetRows = targets(exact, filter: "", settings: preferences, running: running, volumes: volumes)
                for (offset, row) in targetRows.enumerated() {
                    matches.append((38 + offset, 0, row))
                }
            }

            // Built-in QuintBar tools (Chinese/pinyin initials match at >=2 chars; English synonym substrings at >=3 chars)
            let isNonASCII = !needle.allSatisfy(\.isASCII)
            let allowTools = isNonASCII || needle.count >= 2
            if allowTools {
                for tool in QuickBuiltinTool.allCases {
                    let titleMatch = QuickPinyin.matchQuery(tool.title, query: needle, allowAcronym: false, allowFuzzy: true)
                    var bestRank = titleMatch?.rank
                    if isNonASCII || needle.count >= 3 {
                        for term in tool.searchTerms where term != tool.title {
                            if let hit = QuickPinyin.matchQuery(term, query: needle, allowAcronym: true, allowFuzzy: true) {
                                bestRank = min(bestRank ?? Int.max, hit.rank)
                            }
                        }
                    }
                    guard let rank = bestRank else { continue }
                    let op = QuickOperation.builtinTool(tool, [])
                    let bonus = frecencyBonus(for: op.frecencyKey, in: frecency, now: now)
                    let adjusted = rank == 0 ? 0 : max(2, rank + 2 - bonus)
                    matches.append((adjusted, 0,
                                    QuickResult(title: tool.title, subtitle: tool.subtitle,
                                                icon: tool.icon, operation: op,
                                                matchRanges: titleMatch?.ranges ?? [])))
                }
            }
        }

        let fileQuery = query.fileQuery
        if query.scope == .projects || (query.scope == .shared && fileQuery?.typeName == nil) ||
            (query.scope == .general && preferences.projectMode == .direct) {
            for project in projects {
                let name = project.lastPathComponent
                guard let hit = QuickPinyin.matchQuery(name, query: needle) else { continue }
                let path = (project.path as NSString).abbreviatingWithTildeInPath
                let hint = query.scope == .shared ? "→ 用 iTerm 打开" : "空格在 iTerm 中打开"
                let op = QuickOperation.project(project)
                let bonus = frecencyBonus(for: op.frecencyKey, in: frecency, now: now)
                // Preserve exact project winning ties over an app with the same name.
                let adjusted = hit.rank == 0 ? 0 : max(2, hit.rank + 2 - bonus)
                matches.append((adjusted, 0,
                                QuickResult(title: name, subtitle: path + " · " + hint,
                                            icon: "folder.fill", iconURL: project, operation: op,
                                            matchRanges: hit.ranges)))
            }
        }

        if let fileQuery {
            let resolvedHits = fileHits ?? files.map { QuickFileHit(url: $0, modifiedAt: 0) }
            for hit in resolvedHits {
                let file = hit.url
                let name = file.lastPathComponent
                guard let matched = fileQuery.match(filename: name) else { continue }
                matches.append((matched.rank + 4, hit.modifiedAt,
                                QuickResult(title: name,
                                            subtitle: fileSubtitle(for: file, modifiedAt: hit.modifiedAt, now: now),
                                            icon: "doc", iconURL: file, operation: .reveal(file),
                                            matchRanges: matched.ranges)))
            }
            if preferences.folders.isEmpty {
                matches.append((99, 0, QuickResult(title: "设置文件搜索范围",
                                                   subtitle: "选择文件夹后，QuintBar 会在本机建立索引。",
                                                   icon: "folder.badge.plus", operation: .settings)))
            }
        }

        matches.sort {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            if $0.2.title.count != $1.2.title.count { return $0.2.title.count < $1.2.title.count }
            if $0.2.title != $1.2.title { return $0.2.title.localizedStandardCompare($1.2.title) == .orderedAscending }
            return $0.2.subtitle < $1.2.subtitle
        }
        return matches.prefix(limit).map(\.2)
    }

    /// Formats a clean Alfred-style file subtitle showing parent folder and optional relative modification date.
    static func fileSubtitle(for url: URL, modifiedAt: TimeInterval, now: Date = Date()) -> String {
        let folder = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        guard modifiedAt > 0 else { return folder }
        let date = Date(timeIntervalSince1970: modifiedAt)
        let age = now.timeIntervalSince(date)
        guard age >= 0 else { return folder }
        let stamp: String
        if age < 3_600 {
            stamp = "刚刚"
        } else if Calendar.current.isDate(date, inSameDayAs: now) {
            let formatter = DateFormatter()
            formatter.dateFormat = "今天 HH:mm"
            stamp = formatter.string(from: date)
        } else if age < 7 * 86_400 {
            let days = max(1, Int(age / 86_400))
            stamp = "\(days) 天前"
        } else {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            stamp = formatter.string(from: date)
        }
        return folder + " · " + stamp
    }

    /// Explicit target-selection mode triggers when the user has typed a trailing space or a filter word
    /// after a target-requiring command (e.g. `quit `, `quit sa`, `hide ex`, `eject usb`).
    static func targetRequest(_ query: QuickQuery, preferences: QuickPreferences) -> (command: QuickCommand, filter: String)? {
        guard query.scope == .general else { return nil }
        let words = fold(query.term).split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard let first = words.first else { return nil }
        let hasFilterOrSpace = words.count > 1 || query.hasTrailingSpace
        guard hasFilterOrSpace else { return nil }
        for command in QuickCommand.allCases where command.requiresTarget && !preferences.disabled.contains(command) {
            if first == fold(preferences.keyword(command)) || first == command.label.title {
                return (command, words.count > 1 ? String(words[1]).trimmingCharacters(in: .whitespaces) : "")
            }
        }
        return nil
    }

    static func needsRunningApps(_ query: QuickQuery, preferences: QuickPreferences) -> Bool {
        guard query.scope == .general else { return false }
        if let req = targetRequest(query, preferences: preferences) { return req.command != .eject }
        let needle = fold(query.term)
        return QuickCommand.allCases.contains {
            $0.requiresTarget && $0 != .eject && !preferences.disabled.contains($0) && fold(preferences.keyword($0)) == needle
        }
    }

    static func needsVolumes(_ query: QuickQuery, preferences: QuickPreferences) -> Bool {
        guard query.scope == .general else { return false }
        if let req = targetRequest(query, preferences: preferences) { return req.command == .eject }
        let needle = fold(query.term)
        return !preferences.disabled.contains(.eject) && fold(preferences.keyword(.eject)) == needle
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
            var rows: [(Int, QuickResult)] = []
            for volume in volumes where volume.matches(settings) {
                let hit = filter.isEmpty
                    ? QuickMatch(rank: 0, ranges: [])
                    : QuickPinyin.matchQuery(volume.name, query: filter, allowAcronym: true, allowFuzzy: false)
                guard let hit else { continue }
                rows.append((hit.rank, QuickResult(title: "推出 " + volume.name, subtitle: volume.url.path,
                                                   icon: command.label.icon, iconURL: volume.url,
                                                   operation: .eject(command, [volume]))))
            }
            return rows.sorted { $0.0 < $1.0 }.map(\.1)
        }
        var rows: [(Int, Int, QuickResult)] = []
        for (index, app) in eligibleApps(running, command: command).enumerated() {
            let bundleName = app.url.deletingPathExtension().lastPathComponent
            let hit: QuickMatch?
            if filter.isEmpty {
                hit = QuickMatch(rank: 0, ranges: [])
            } else {
                let nameHit = QuickPinyin.matchQuery(app.name, query: filter, allowAcronym: true, allowFuzzy: false)
                let bundleHit = QuickPinyin.matchQuery(bundleName, query: filter, allowAcronym: true, allowFuzzy: false)
                hit = (nameHit?.rank ?? Int.max) <= (bundleHit?.rank ?? Int.max) ? nameHit : bundleHit
            }
            guard let hit else { continue }
            rows.append((hit.rank, index, QuickResult(title: command.label.title + " · " + app.name,
                                                      subtitle: keyword + " · " + app.url.path,
                                                      icon: command.label.icon, iconURL: app.url,
                                                      operation: .running(command, [app]))))
        }
        return rows.sorted {
            if $0.0 != $1.0 { return $0.0 < $1.0 }
            return $0.1 < $1.1
        }.map(\.2)
    }
}
