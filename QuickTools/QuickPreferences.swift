import Foundation

enum QuickCommand: String, CaseIterable, Codable, Sendable {
    case screenSaver = "screensaver"
    case trash
    case emptyTrash = "emptytrash"
    case logout, sleep
    case sleepDisplays = "sleepdisplays"
    case lock, restart, shutdown
    case hide, quit
    case forceQuit = "forcequit"
    case quitAll = "quitall"
    case volumeUp = "volup"
    case volumeDown = "voldown"
    case mute, eject
    case ejectAll = "ejectall"

    enum Group: String, CaseIterable {
        case session = "系统与会话"
        case application = "应用"
        case volume = "音量"
        case disk = "磁盘"
    }

    var group: Group {
        switch self {
        case .hide, .quit, .forceQuit, .quitAll: .application
        case .volumeUp, .volumeDown, .mute: .volume
        case .eject, .ejectAll: .disk
        default: .session
        }
    }

    var label: (title: String, icon: String) {
        switch self {
        case .screenSaver: ("启动屏幕保护程序", "sparkles.tv")
        case .trash: ("显示废纸篓", "trash")
        case .emptyTrash: ("清空废纸篓", "trash.fill")
        case .logout: ("注销", "rectangle.portrait.and.arrow.right")
        case .sleep: ("睡眠", "moon.fill")
        case .sleepDisplays: ("关闭显示器", "display")
        case .lock: ("锁定屏幕", "lock.fill")
        case .restart: ("重新启动", "arrow.clockwise")
        case .shutdown: ("关机", "power")
        case .hide: ("隐藏应用", "eye.slash")
        case .quit: ("退出应用", "xmark.app")
        case .forceQuit: ("强制退出应用", "exclamationmark.octagon")
        case .quitAll: ("退出全部应用", "rectangle.stack.badge.minus")
        case .volumeUp: ("调高音量", "speaker.wave.3.fill")
        case .volumeDown: ("调低音量", "speaker.wave.1.fill")
        case .mute: ("切换静音", "speaker.slash.fill")
        case .eject: ("推出磁盘", "eject")
        case .ejectAll: ("推出全部磁盘", "eject.fill")
        }
    }

    /// Natural Chinese synonyms only, so customizing/renaming English keywords stays exact.
    var searchAliases: [String] {
        switch self {
        case .screenSaver: ["屏保", "屏幕保护", "保护程序"]
        case .trash: ["废纸篓", "回收站", "垃圾桶", "打开废纸篓"]
        case .emptyTrash: ["清空废纸篓", "清理废纸篓", "清空回收站", "倒垃圾"]
        case .logout: ["注销", "退出登录", "登出"]
        case .sleep: ["睡眠", "休眠", "待机"]
        case .sleepDisplays: ["熄屏", "关屏", "关闭显示器", "黑屏", "显示器休眠"]
        case .lock: ["锁屏", "锁定屏幕", "锁定"]
        case .restart: ["重启", "重新启动"]
        case .shutdown: ["关机", "关闭电脑"]
        case .hide: ["隐藏", "隐藏应用"]
        case .quit: ["退出", "退出应用", "关闭应用"]
        case .forceQuit: ["强退", "强制退出", "强制关闭"]
        case .quitAll: ["退出全部", "全部退出", "退出所有", "关闭全部", "关闭所有", "一键退出"]
        case .volumeUp: ["调高音量", "增大音量", "音量加", "声音大"]
        case .volumeDown: ["调低音量", "减小音量", "音量减", "声音小"]
        case .mute: ["静音", "切换静音", "关闭声音", "取消静音"]
        case .eject: ["推出", "推出磁盘", "卸载磁盘", "弹出"]
        case .ejectAll: ["推出全部", "全部推出", "推出所有磁盘", "弹出全部"]
        }
    }

    var bulkSibling: QuickCommand? {
        switch self {
        case .quit: .quitAll
        case .eject: .ejectAll
        default: nil
        }
    }

    var requiresTarget: Bool { self == .hide || self == .quit || self == .forceQuit || self == .eject }

    var defaultConfirmation: Bool {
        switch self {
        case .emptyTrash, .logout, .restart, .shutdown, .forceQuit, .quitAll, .ejectAll: true
        default: false
        }
    }

    var warning: String {
        switch self {
        case .emptyTrash: "废纸篓中的项目将永久删除。"
        case .forceQuit: "应用将立即退出，未保存的更改可能会丢失。"
        case .quit, .quitAll, .logout, .restart, .shutdown: "请先保存正在编辑的文档。"
        case .eject, .ejectAll: "请先关闭磁盘上的文档，等待系统完成推出。"
        default: "此操作会更改当前系统状态。"
        }
    }
}

enum QuickProjectMode: String, CaseIterable, Codable, Sendable {
    case direct = "直接输入"
    case custom = "独立前缀"
    case shared = "与文件相同"
}

enum QuickEjectScope: String, CaseIterable, Codable, Sendable {
    case local = "本机挂载的卷"
    case removable = "可移动介质"
    case network = "网络卷"
    case all = "所有可推出的卷"
}

struct QuickPreferences: Codable, Equatable, Sendable {
    static let defaultExclusions = ["Macintosh HD", "MobileBackups", "com.apple.TimeMachine*", "[0-9]*-[0-9]*-[0-9]*-*.backup"]
    static let defaultFilePrefix = "\\"
    static var defaultHomeFolder: String {
        let path = FileManager.default.homeDirectoryForCurrentUser.path
        return QuickFileIndex.physicalPath(path) ?? path
    }
    static var defaultFolders: [String] { [defaultHomeFolder] }

    var filePrefix = Self.defaultFilePrefix
    var projectMode: QuickProjectMode = .direct
    var projectPrefix = "~"
    var folders: [String] = QuickPreferences.defaultFolders
    var disabled: Set<QuickCommand> = []
    var keywords: [String: String] = [:]
    var confirmations: [String: Bool] = [:]
    var ejectScope: QuickEjectScope = .local
    var exclusions = defaultExclusions

    func keyword(_ command: QuickCommand) -> String {
        keywords[command.rawValue] ?? command.rawValue
    }

    func confirms(_ command: QuickCommand) -> Bool {
        confirmations[command.rawValue] ?? command.defaultConfirmation
    }

    func validationIssue() -> String? {
        let prefixes = [filePrefix] + (projectMode == .custom ? [projectPrefix] : [])
        for prefix in prefixes {
            guard (1...8).contains(prefix.count), Self.isToken(prefix) else {
                return "前缀需要 1 至 8 个字符，不能含空格或换行。"
            }
        }
        var seen = Set<String>()
        for command in QuickCommand.allCases {
            let token = keyword(command)
            guard !token.isEmpty, token.count <= 32, Self.isToken(token) else {
                return "「\(command.label.title)」的关键词需要 1 至 32 个字符，不能含空格或换行。"
            }
            guard !prefixes.contains(where: { token.hasPrefix($0) }) else {
                return "「\(token)」以搜索前缀开头，请换用其他关键词或前缀。"
            }
            guard seen.insert(QuickSearch.fold(token)).inserted else { return "关键词「\(token)」与另一条指令重复。" }
        }
        return nil
    }

    private static func isToken(_ text: String) -> Bool {
        text.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.union(.controlCharacters)) == nil
    }
}

struct QuickQuery: Equatable, Sendable {
    enum Scope { case general, files, projects, shared }
    let scope: Scope
    let term: String
    let hasTrailingSpace: Bool

    init(_ text: String, preferences: QuickPreferences) {
        let trimmedLeading = text.drop { $0.isWhitespace || $0.isNewline }
        let trailingSpace = trimmedLeading.last.map { $0.isWhitespace || $0.isNewline } ?? false
        var input = String(trimmedLeading)
        let file = preferences.filePrefix
        if file == QuickPreferences.defaultFilePrefix, input.first == "＼" {
            input = file + input.dropFirst()
        }
        let project = preferences.projectMode == .shared ? file : preferences.projectPrefix
        let matchesFile = !file.isEmpty && input.hasPrefix(file)
        let matchesProject = preferences.projectMode != .direct && !project.isEmpty && input.hasPrefix(project)
        let length: Int
        if matchesFile && matchesProject && file == project {
            scope = .shared
            length = file.count
        } else if matchesProject && (!matchesFile || project.count > file.count) {
            scope = .projects
            length = project.count
        } else if matchesFile {
            scope = .files
            length = file.count
        } else {
            scope = .general
            length = 0
        }
        let remainder = input.dropFirst(length)
        term = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        hasTrailingSpace = !term.isEmpty && trailingSpace
    }

    var searchesFiles: Bool { scope == .files || scope == .shared }
    var fileQuery: QuickFileQuery? { searchesFiles ? QuickFileQuery(term) : nil }
    var empty: Bool { scope == .general && term.isEmpty }
    var hasFileTypeHint: Bool {
        guard scope == .general, !term.isEmpty else { return false }
        let parsed = QuickFileQuery(term)
        if parsed.typeName != nil { return true }
        let tokens = term.split(whereSeparator: \.isWhitespace)
        return tokens.contains { token in
            guard let dot = token.lastIndex(of: "."), dot != token.startIndex else { return false }
            let ext = token[token.index(after: dot)...]
            return !ext.isEmpty && ext.count <= 8 && ext.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }
}
