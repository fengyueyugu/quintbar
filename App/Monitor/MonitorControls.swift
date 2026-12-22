import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum MonitorShortcut: String, CaseIterable, Identifiable {
    case settings = "系统设置", information = "系统信息", disk = "磁盘工具", home = "个人文件夹", activity = "活动监视器"
    var id: Self { self }
    var defaultURL: URL {
        switch self {
        case .settings: return URL(fileURLWithPath: "/System/Applications/System Settings.app")
        case .information: return URL(fileURLWithPath: "/System/Applications/Utilities/System Information.app")
        case .disk: return URL(fileURLWithPath: "/System/Applications/Utilities/Disk Utility.app")
        case .home: return FileManager.default.homeDirectoryForCurrentUser
        case .activity: return URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")
        }
    }
}

enum MonitorAction: String, CaseIterable, Identifiable {
    case economy = "省电模式", lid = "合盖不眠", lock = "锁屏", awake = "保持亮屏", saver = "进入屏保", dock = "隐藏程序坞"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .economy: return "bolt.fill"
        case .lid: return "cup.and.saucer.fill"
        case .lock: return "lock.fill"
        case .awake: return "sun.max.fill"
        case .saver: return "play.display"
        case .dock: return "dock.rectangle"
        }
    }
}

struct MonitorPowerProfile {
    let key: String
    let value: Int
    let ac: Bool
    var scope: String { ac ? "-c" : "-b" }
    var label: String { ac ? "接通电源时" : "使用电池时" }

    init?(_ report: String, ac: Bool) {
        let rows = report.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
        guard let row = rows.first(where: { $0.count == 2 && ["powermode", "lowpowermode"].contains(String($0[0])) }),
              let mode = Int(row[1]), (0...2).contains(mode) else { return nil }
        self.ac = ac
        value = mode
        key = String(row[0])
    }

    func command(restoreHigh: Bool) -> String {
        let next = value == 1 ? (restoreHigh && key == "powermode" ? 2 : 0) : 1
        return "/usr/bin/pmset \(scope) \(key) \(next)"
    }
}

@MainActor final class MonitorControls: ObservableObject {
    let power: PowerSleepController
    let quick: QuickToolsStore
    var dismiss: () -> Void = {}
    var settings: () -> Void = {}
    var feedback: (String) -> Void = { _ in }
    @Published var fansOpen = false
    @Published private(set) var custom: [String: String]
    @Published private(set) var hiddenDock = false
    @Published private(set) var lowPower = false
    @Published private(set) var busy: MonitorAction?
    private let defaults: UserDefaults
    private static let key = "monitor.shortcuts"
    private var icons: [URL: NSImage] = [:]

    init(power: PowerSleepController, quick: QuickToolsStore, defaults: UserDefaults = .standard) {
        self.power = power
        self.quick = quick
        self.defaults = defaults
        custom = defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func url(_ item: MonitorShortcut) -> URL {
        custom[item.rawValue].map { URL(fileURLWithPath: $0) } ?? item.defaultURL
    }

    func title(_ item: MonitorShortcut) -> String {
        custom[item.rawValue] == nil ? item.rawValue : url(item).deletingPathExtension().lastPathComponent
    }

    func icon(_ item: MonitorShortcut) -> NSImage {
        let path = url(item)
        if let icon = icons[path] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path.path)
        icons[path] = icon
        return icon
    }

    func assign(_ item: MonitorShortcut, url: URL?) {
        if let url {
            var directory: ObjCBool = false
            guard url.isFileURL, FileManager.default.fileExists(atPath: url.path, isDirectory: &directory),
                  directory.boolValue else { feedback("请选择应用或文件夹。"); return }
        }
        icons.removeAll()
        custom[item.rawValue] = url?.path
        defaults.set(custom, forKey: Self.key)
    }

    func choose(_ item: MonitorShortcut) {
        dismiss()
        QuintBarAppKitCompat.activateApp()
        let panel = NSOpenPanel()
        panel.title = "替换「\(title(item))」"
        panel.prompt = "选用"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.applicationBundle, .folder]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url { assign(item, url: url) }
    }

    func open(_ url: URL) {
        dismiss()
        if !NSWorkspace.shared.open(url) { feedback("无法打开「\(url.lastPathComponent)」，请检查位置。") }
    }

    func refresh() {
        hiddenDock = (CFPreferencesCopyAppValue("autohide" as CFString, "com.apple.dock" as CFString) as? Bool) ?? false
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    }

    func execute(_ action: MonitorAction) {
        guard busy == nil else { return }
        busy = action
        dismiss()
        Task {
            defer { busy = nil }
            do {
                switch action {
                case .lock, .saver:
                    try await QuickExecutor.perform(.system(action == .lock ? .lock : .screenSaver), preferences: quick.preferences)
                case .awake:
                    power.toggleMonitorDisplay()
                    feedback(power.statusIsWarning ? power.statusBanner ?? "请查看电源设置" :
                        (power.keepingDisplayOn ? "已保持亮屏，退出 QuintBar 后恢复。" : "已允许显示器自动熄灭。"))
                case .lid:
                    if !power.clamshell.isActive {
                        let source = PowerSourceSnapshot.current()
                        guard source.hasBattery && source.sourceKnown else { feedback("合盖不眠仅适用于可识别电池的 Mac 笔记本。"); return }
                        guard source.isOnACPower || !power.unplugSafetyFallback else { feedback("请接通电源再开启合盖不眠。"); return }
                        guard confirm("开启合盖不眠？", "需要管理员授权。合盖后 Mac 将继续运行，请保持通风，装包前关闭此项。", "开启") else { return }
                    }
                    await power.toggleMonitorClamshell()
                    feedback(power.statusBanner ?? "请查看电源与休眠设置。")
                case .economy: try await toggleLowPower()
                case .dock:
                    let script = """
                        tell application "System Events"
                            tell dock preferences
                                set autohide to not (get autohide)
                                return autohide
                            end tell
                        end tell
                        """
                    let result = try await Self.script(script)
                    hiddenDock = result == "true"
                    feedback(hiddenDock ? "程序坞已设为自动隐藏。" : "已关闭程序坞自动隐藏。")
                }
            } catch { feedback(error.localizedDescription) }
        }
    }

    private func toggleLowPower() async throws {
        let source = PowerSourceSnapshot.current()
        let data = await Task.detached { MonitorProbe.read("/usr/bin/pmset", ["-g"]) }.value
        guard source.sourceKnown, let data,
              let profile = MonitorPowerProfile(String(decoding: data, as: UTF8.self), ac: source.isOnACPower) else {
            throw QuickToolError("无法确认此 Mac 的电源模式，请检查系统设置。")
        }
        let key = "monitor.restoreHigh." + profile.scope
        let restoreHigh = defaults.bool(forKey: key)
        let mode = profile.value != 1 ? "低电量" : (restoreHigh && profile.key == "powermode" ? "高能耗" : "自动")
        guard confirm("切换到\(mode)模式？", "仅更改\(profile.label)的系统电源设置。需要管理员授权，退出应用后仍会保留。", "切换") else { return }
        let now = PowerSourceSnapshot.current()
        guard now.sourceKnown, source.isOnACPower == now.isOnACPower else { throw QuickToolError("供电方式已变化，请重试。") }
        try await Self.privileged(profile.command(restoreHigh: restoreHigh))
        defaults.set(profile.value == 2, forKey: key)
        refresh()
        feedback("\(profile.label)已设为\(mode)模式。")
    }

    func releaseCache() {
        dismiss()
        guard confirm("释放文件缓存？", "这会用系统 purge 清理可回收的文件缓存，需要管理员授权。不会释放应用正在使用的内存，后续读取可能暂时变慢。", "释放缓存") else { return }
        Task {
            do {
                try await Self.privileged("/usr/sbin/purge")
                feedback("系统已完成文件缓存清理。")
            } catch { feedback(error.localizedDescription) }
        }
    }

    func quit(_ row: MonitorProcess) {
        guard row.id.started > 0, MonitorProcessReader.identity(row.id.pid) == row.id,
              let app = QuickCatalog.runningApplications().first(where: { $0.pid == row.id.pid }) else {
            feedback("进程已经变更，请重新查看排行。"); return
        }
        dismiss()
        guard confirm("退出「\(app.name)」？", "将请求应用正常退出，请留意未保存的文稿。", "退出应用") else { return }
        Task {
            guard MonitorProcessReader.identity(row.id.pid) == row.id else { feedback("进程已退出或重新启动。"); return }
            do { try await QuickExecutor.perform(.running(.quit, [app]), preferences: quick.preferences) }
            catch { feedback(error.localizedDescription) }
        }
    }

    private func confirm(_ title: String, _ detail: String, _ button: String) -> Bool {
        QuintBarAppKitCompat.activateApp()
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: button)
        return alert.runModal() == .alertSecondButtonReturn
    }

    // Only fixed system commands and validated power-profile values are passed here.
    private static func privileged(_ command: String) async throws {
        _ = try await script("do shell script \"\(command)\" with administrator privileges")
    }

    private nonisolated static func script(_ source: String) async throws -> String {
        let task = Process(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", source]
        task.standardOutput = output
        task.standardError = output
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let result = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard task.terminationStatus == 0 else {
            if result.contains("-1743") { throw QuickToolError("请在系统设置的「隐私与安全性 → 自动化」允许控制系统事件。") }
            if result.contains("-128") { throw QuickToolError("已取消授权。") }
            throw QuickToolError("系统未完成操作。\(result.prefix(100))")
        }
        return result
    }
}
