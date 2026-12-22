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
        case .quitAll: ("退出全部应用", "xmark.rectangle.stack")
        case .volumeUp: ("调高音量", "speaker.wave.3.fill")
        case .volumeDown: ("调低音量", "speaker.wave.1.fill")
        case .mute: ("切换静音", "speaker.slash.fill")
        case .eject: ("推出磁盘", "eject")
        case .ejectAll: ("推出全部磁盘", "eject.fill")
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
    var filePrefix = Self.defaultFilePrefix
    var projectMode: QuickProjectMode = .direct
    var projectPrefix = "~"
    var folders: [String] = []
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

    init(_ text: String, preferences: QuickPreferences) {
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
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
        term = String(input.dropFirst(length)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var searchesFiles: Bool { scope == .files || scope == .shared }
    var fileQuery: QuickFileQuery? { searchesFiles ? QuickFileQuery(term) : nil }
    var empty: Bool { scope == .general && term.isEmpty }
}
