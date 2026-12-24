import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation

enum FinderDisplaySettings {
    static let hiddenFilesDomain: CFString = "com.apple.finder" as CFString
    static let hiddenFilesKey: CFString = "AppleShowAllFiles" as CFString
    static let fileExtensionsDomain: CFString = kCFPreferencesAnyApplication
    static let fileExtensionsKey: CFString = "AppleShowAllExtensions" as CFString
    static let toolbarConfigKey: CFString = "NSToolbar Configuration Browser" as CFString
    static let toolbarItemIdentifiersKey = "TB Item Identifiers"
    static let toolbarDefaultIdentifiersKey = "TB Default Item Identifiers"
    static let toolbarSearchItemIdentifier = "com.apple.finder.SRCH"

    struct FinderProcess: Equatable {
        let pid: pid_t
        let launchDate: Date?
    }

    private struct HiddenState {
        let process: FinderProcess
        let visible: Bool
    }

    private static let stateLock = NSLock()
    private static var cachedHiddenState: HiddenState?

    static func resetHiddenStateCacheForTesting() {
        stateLock.withLock { cachedHiddenState = nil }
    }

    static func currentFinderProcess() -> FinderProcess? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            .first(where: { $0.processIdentifier > 0 && $0.bundleIdentifier == "com.apple.finder" }) else {
            return nil
        }
        return FinderProcess(pid: app.processIdentifier, launchDate: app.launchDate)
    }

    /// Toggles Finder hidden-file visibility live without restarting Finder:
    /// persists `AppleShowAllFiles` for future launches and sends `Cmd+Shift+.`
    /// directly to Finder's PID only when the effective live state changes.
    @discardableResult
    static func setHiddenFilesVisible(
        _ visible: Bool,
        domain: CFString = hiddenFilesDomain,
        finder: () -> FinderProcess? = currentFinderProcess,
        toggleLive: (pid_t) throws -> Void = postHiddenFilesShortcut
    ) throws -> Bool {
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let persisted = readBool(key: hiddenFilesKey, domain: domain) ?? false
        CFPreferencesSetValue(
            hiddenFilesKey,
            visible as CFBoolean,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw FinderError("无法保存 Finder 隐藏文件设置，请重试。")
        }
        guard let process = finder() else {
            stateLock.withLock { cachedHiddenState = nil }
            return persisted != visible
        }
        let effective = stateLock.withLock { () -> Bool in
            if let cached = cachedHiddenState, cached.process == process {
                return cached.visible
            }
            return persisted
        }
        guard effective != visible else {
            stateLock.withLock { cachedHiddenState = HiddenState(process: process, visible: visible) }
            return false
        }
        try toggleLive(process.pid)
        stateLock.withLock { cachedHiddenState = HiddenState(process: process, visible: visible) }
        return true
    }

    static let maxExtensionBatchItems = 5000

    /// Updates Finder's native `all name extensions showing` preference live
    /// without restarting Finder, and applies `.extensionHidden` to the given
    /// selected items or first-level files/packages of each folder (never `/`).
    @discardableResult
    static func setFileExtensionsVisible(
        _ visible: Bool,
        urls: [URL] = [],
        domain: CFString = fileExtensionsDomain,
        finder: () -> FinderProcess? = currentFinderProcess,
        applyLive: (Bool) throws -> Void = applyFileExtensionsViaAppleScript
    ) throws -> Bool {
        applyExtensionHidden(!visible, to: urls)
        if finder() != nil {
            try applyLive(visible)
            return true
        }
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        let current = readBool(key: fileExtensionsKey, domain: domain)
        CFPreferencesSetValue(
            fileExtensionsKey,
            visible as CFBoolean,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw FinderError("无法保存 Finder 扩展名设置，请重试。")
        }
        return current != visible
    }

    @discardableResult
    static func applyExtensionHidden(_ hidden: Bool, to urls: [URL]) -> Int {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isPackageKey, .isDirectoryKey, .isSymbolicLinkKey]
        var updated = 0

        func update(_ item: URL) {
            guard updated < maxExtensionBatchItems else { return }
            let name = item.lastPathComponent
            guard !name.hasPrefix("."), !item.pathExtension.isEmpty else { return }
            guard let values = try? item.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true,
                  values.isRegularFile == true || values.isPackage == true else { return }
            let current = ((try? fm.attributesOfItem(atPath: item.path))?[.extensionHidden] as? Bool) ?? false
            guard current != hidden else { return }
            if (try? fm.setAttributes([.extensionHidden: hidden], ofItemAtPath: item.path)) != nil {
                updated += 1
            }
        }

        for url in urls where url.isFileURL && url.path != "/" && !url.path.contains("\0") {
            guard updated < maxExtensionBatchItems else { break }
            guard let values = try? url.resourceValues(forKeys: keys),
                  values.isSymbolicLink != true else { continue }
            if values.isRegularFile == true || values.isPackage == true {
                update(url)
            } else if values.isDirectory == true {
                guard let children = try? fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]
                ) else { continue }
                for child in children {
                    guard updated < maxExtensionBatchItems else { break }
                    update(child)
                }
            }
        }
        return updated
    }

    static func postHiddenFilesShortcut(to pid: pid_t) throws {
        guard AXIsProcessTrusted() else {
            throw FinderError("需要辅助功能权限才能无闪烁切换隐藏文件，请在 QuintBar 的「权限与签名」中授权。")
        }
        // Posting directly to Finder's PID sets eventSourceUnixProcessID != 0,
        // so QuintBar's own Option<->Command swap tap leaves the shortcut untouched.
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 47, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 47, keyDown: false) else {
            throw FinderError("无法发送 Finder 隐藏文件快捷键。")
        }
        down.flags = [.maskCommand, .maskShift]
        up.flags = [.maskCommand, .maskShift]
        down.postToPid(pid)
        up.postToPid(pid)
    }

    static func applyFileExtensionsViaAppleScript(_ visible: Bool) throws {
        let source = visible
            ? "tell application \"Finder\" to set all name extensions showing of Finder preferences to true"
            : "tell application \"Finder\" to set all name extensions showing of Finder preferences to false"
        guard let script = NSAppleScript(source: source) else {
            throw FinderError("无法创建 Finder 扩展名切换脚本。")
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int
            if code == -1743 {
                throw FinderError("请在「系统设置 → 隐私与安全性 → 自动化」中允许 QuintBar 控制“访达”。")
            }
            let message = (errorInfo[NSAppleScript.errorMessage] as? String) ?? "未知错误"
            throw FinderError("切换文件扩展名显示失败：\(message)")
        }
    }

    static func isToolbarItemPresent(
        extensionID: String,
        domain: CFString = hiddenFilesDomain
    ) -> Bool {
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard let config = CFPreferencesCopyValue(
            toolbarConfigKey,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String: Any],
              let items = config[toolbarItemIdentifiersKey] as? [String] else {
            return false
        }
        return items.contains(extensionID)
    }

    /// Inserts the FinderSync extension's toolbar identifier immediately before Search
    /// while preserving all existing Finder toolbar preferences. Returns true only when modified.
    @discardableResult
    static func ensureToolbarItem(
        extensionID: String,
        domain: CFString = hiddenFilesDomain,
        relaunch: () throws -> Void = relaunchFinder
    ) throws -> Bool {
        guard !extensionID.isEmpty else { return false }
        CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard var config = CFPreferencesCopyValue(
            toolbarConfigKey,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) as? [String: Any] else {
            return false
        }
        guard var items = (config[toolbarItemIdentifiersKey] as? [String])
            ?? (config[toolbarDefaultIdentifiersKey] as? [String]) else {
            return false
        }
        guard !items.contains(extensionID) else { return false }
        if let searchIndex = items.firstIndex(of: toolbarSearchItemIdentifier) {
            items.insert(extensionID, at: searchIndex)
        } else {
            items.append(extensionID)
        }
        config[toolbarItemIdentifiersKey] = items
        CFPreferencesSetValue(
            toolbarConfigKey,
            config as CFDictionary,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        )
        guard CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw FinderError("无法写入 Finder 工具栏配置，请重试。")
        }
        try relaunch()
        return true
    }

    static func readBool(key: CFString, domain: CFString) -> Bool? {
        guard let raw = CFPreferencesCopyValue(
            key,
            domain,
            kCFPreferencesCurrentUser,
            kCFPreferencesAnyHost
        ) else { return nil }
        if CFGetTypeID(raw) == CFBooleanGetTypeID() {
            return CFBooleanGetValue(unsafeBitCast(raw, to: CFBoolean.self))
        }
        if let number = raw as? NSNumber {
            return number.boolValue
        }
        if let string = raw as? String {
            switch string.lowercased() {
            case "1", "true", "yes": return true
            case "0", "false", "no": return false
            default: return nil
            }
        }
        return nil
    }

    static func relaunchFinder() throws {
        let finders = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            .filter { $0.processIdentifier > 0 && $0.bundleIdentifier == "com.apple.finder" }
        guard !finders.isEmpty else { return }
        for finder in finders {
            if kill(finder.processIdentifier, SIGTERM) != 0 && errno != ESRCH {
                throw FinderError("设置已保存，但重启 Finder 失败，请手动重新打开 Finder。")
            }
        }
    }
}
