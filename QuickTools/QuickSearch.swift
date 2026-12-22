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

enum QuickOperation: Equatable, Sendable {
    case launch(URL), project(URL), reveal(URL), open(URL), preview(URL), terminal(URL), copyPath(URL)
    case system(QuickCommand), running(QuickCommand, [QuickRunningApp]), eject(QuickCommand, [QuickVolume])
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

    var menu: [(title: String, icon: String, operation: QuickOperation)] {
        switch self {
        case .reveal(let url):
            return [("打开", "arrow.up.forward.app", .open(url)), ("快速预览", "eye", .preview(url)),
                    ("在 Finder 中显示", "folder", self), ("复制路径", "doc.on.doc", .copyPath(url))]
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
