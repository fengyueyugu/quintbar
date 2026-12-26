import AppKit

/// Only these fixed scripts can reach osascript. Keywords, paths, volume labels and queries are never source code.
extension QuickCommand {
    var script: String? {
        switch self {
        case .trash: "tell application id \"com.apple.finder\"\nactivate\nopen trash\nend tell"
        case .emptyTrash: "tell application id \"com.apple.finder\" to empty trash"
        case .logout: "tell application id \"com.apple.systemevents\" to log out"
        case .restart: "tell application id \"com.apple.systemevents\" to restart"
        case .shutdown: "tell application id \"com.apple.systemevents\" to shut down"
        case .volumeUp: """
            set v to (output volume of (get volume settings)) + 6
            if v > 100 then set v to 100
            set volume output volume v
            """
        case .volumeDown: """
            set v to (output volume of (get volume settings)) - 6
            if v < 0 then set v to 0
            set volume output volume v
            """
        case .mute: "set volume output muted (not (output muted of (get volume settings)))"
        default: nil
        }
    }
}

@MainActor enum QuickExecutor {
    static var onBuiltinTool: ((QuickBuiltinTool, [URL]) -> Void)?

    static func perform(_ operation: QuickOperation, preferences: QuickPreferences) async throws {
        if let command = operation.command, preferences.disabled.contains(command) {
            throw QuickToolError("这条指令已停用。")
        }
        let workspace = NSWorkspace.shared
        switch operation {
        case .launch(let url):
            try checkExists(url)
            _ = try await workspace.openApplication(at: url, configuration: .init())
        case .project(let url), .terminal(let url):
            var directory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else {
                throw QuickToolError("项目目录已移动或无法访问，请刷新后重试。")
            }
            let terminal = operation == .terminal(url)
            let bundleID = terminal ? "com.googlecode.iterm2" : "com.apple.finder"
            guard let app = workspace.urlForApplication(withBundleIdentifier: bundleID) else {
                throw QuickToolError(terminal ? "找不到 iTerm，请先安装 iTerm2。" : "找不到 Finder。")
            }
            _ = try await workspace.open([url], withApplicationAt: app, configuration: .init())
        case .reveal(let url):
            try checkExists(url)
            workspace.activateFileViewerSelecting([url])
        case .open(let url):
            try checkExists(url)
            _ = try await workspace.open(url, configuration: .init())
        case .copyPath(let url):
            try checkExists(url)
            let board = NSPasteboard.general
            board.clearContents()
            guard board.setString(url.path, forType: .string) else { throw QuickToolError("无法复制路径。") }
        case .system(let command):
            try await system(command)
        case .running(let command, let targets):
            try applicationCommand(command, targets: targets)
        case .eject(let command, let targets):
            guard (command == .eject && targets.count == 1) || command == .ejectAll else {
                throw QuickToolError("请选择要推出的卷。")
            }
            try await eject(targets, preferences: preferences)
        case .builtinTool(let tool, let urls):
            guard let onBuiltinTool else {
                throw QuickToolError("内置工具入口尚未就绪。")
            }
            onBuiltinTool(tool, urls)
        case .preview, .complete, .settings:
            throw QuickToolError("此操作需要在快捷工具中使用。")
        }
    }

    private static func checkExists(_ url: URL) throws {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else {
            throw QuickToolError("目标已移动或无法访问，请刷新后重试。")
        }
    }

    private static func system(_ command: QuickCommand) async throws {
        switch command {
        case .screenSaver:
            let engine = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            _ = try await NSWorkspace.shared.openApplication(at: engine, configuration: .init())
        case .lock:
            guard CGPreflightPostEventAccess(),
                  let keys = ShortcutChord(keyCode: 12, modifiers: [.control, .command]).makeKeyEvents() else {
                throw QuickToolError("锁屏需辅助功能权限。请在「权限与签名」中授权，或直接按 ⌃⌘Q。")
            }
            keys.down.post(tap: .cghidEventTap)
            keys.up.post(tap: .cghidEventTap)
        case .sleep, .sleepDisplays:
            try await run("/usr/bin/pmset", [command == .sleep ? "sleepnow" : "displaysleepnow"], command)
        case .trash, .emptyTrash, .logout, .restart, .shutdown, .volumeUp, .volumeDown, .mute:
            guard let script = command.script else { throw QuickToolError("指令不可用。") }
            try await run("/usr/bin/osascript", ["-e", script], command)
        case .quit, .hide, .forceQuit, .quitAll, .eject, .ejectAll:
            throw QuickToolError("请选择指令的操作对象。")
        }
    }

    private nonisolated static func run(_ path: String, _ arguments: [String], _ command: QuickCommand) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        let data = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus != 0 else { return }
        let message = String(decoding: data, as: UTF8.self)
        if message.contains("-1743") {
            throw QuickToolError("请在「系统设置 → 隐私与安全性 → 自动化」中允许 QuintBar 控制 Finder 或系统事件。")
        }
        throw QuickToolError("未能\(command.label.title)。" + String(message.prefix(140)))
    }

    private static func applicationCommand(_ command: QuickCommand, targets: [QuickRunningApp]) throws {
        guard !targets.isEmpty else { throw QuickToolError("没有可操作的应用。") }
        guard command == .quitAll || (command.requiresTarget && targets.count == 1),
              QuickSearch.eligibleApps(targets, command: command) == targets else {
            throw QuickToolError("这些应用无法执行该操作。")
        }
        var failed: [String] = []
        for target in targets {
            // Never retarget a recycled PID or a newly launched app after confirmation.
            guard let app = NSRunningApplication(processIdentifier: target.pid),
                  !app.isTerminated, app.activationPolicy == .regular,
                  app.bundleIdentifier == target.bundleID, app.bundleURL == target.url, app.launchDate == target.launched else {
                failed.append(target.name)
                continue
            }
            let accepted: Bool
            switch command {
            case .hide: accepted = app.hide()
            case .quit, .quitAll: accepted = app.terminate()
            case .forceQuit: accepted = app.forceTerminate()
            default: throw QuickToolError("应用指令不可用。")
            }
            if !accepted { failed.append(target.name) }
        }
        if !failed.isEmpty { throw QuickToolError("以下应用已变更或未响应请求：" + failed.joined(separator: "、")) }
    }

    private nonisolated static func eject(_ targets: [QuickVolume], preferences: QuickPreferences) async throws {
        guard !targets.isEmpty else { throw QuickToolError("当前范围内没有可推出的卷。") }
        var failed: [String] = []
        for target in targets {
            guard target.matches(preferences), QuickCatalog.volumes().contains(target) else {
                failed.append(target.name)
                continue
            }
            do { try NSWorkspace.shared.unmountAndEjectDevice(at: target.url) }
            catch { failed.append(target.name) }
        }
        if !failed.isEmpty { throw QuickToolError("以下卷已变更或未能推出，仍在使用时请勿拔出：" + failed.joined(separator: "、")) }
    }
}
