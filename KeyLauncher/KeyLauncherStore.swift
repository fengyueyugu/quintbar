import AppKit
import Foundation

enum KeyLauncherTargetStatus: Equatable, Sendable {
    case availableApplication(URL)
    case missingApplication(bundleID: String, lastPath: String)
    case builtinAction(KeyLauncherBuiltinAction)

    var isMissing: Bool {
        if case .missingApplication = self { return true }
        return false
    }
}

struct KeyLauncherStore {
    static let preferenceKey = "keyLauncher.config.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> KeyLauncherConfiguration {
        guard let data = defaults.data(forKey: Self.preferenceKey),
              let decoded = try? JSONDecoder().decode(KeyLauncherConfiguration.self, from: data) else {
            return KeyLauncherConfiguration()
        }
        return decoded.normalized()
    }

    func save(_ configuration: KeyLauncherConfiguration) {
        let clean = configuration.normalized()
        if clean.bindings.isEmpty && !clean.directTriggerEnabled && clean.directModifier == .controlOption {
            defaults.removeObject(forKey: Self.preferenceKey)
            return
        }
        if let data = try? JSONEncoder().encode(clean) {
            defaults.set(data, forKey: Self.preferenceKey)
        }
    }

    static func resolveTarget(
        _ target: KeyLauncherTarget,
        workspaceURLForBundleID: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) },
        fileExistsAtPath: (String) -> Bool = { path in
            var isDir: ObjCBool = false
            return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
        }
    ) -> KeyLauncherTargetStatus {
        switch target {
        case .builtin(let action):
            return .builtinAction(action)
        case .application(let bundleID, let fallbackPath, _):
            if !bundleID.isEmpty, let resolved = workspaceURLForBundleID(bundleID) {
                return .availableApplication(resolved)
            }
            if !fallbackPath.isEmpty, fileExistsAtPath(fallbackPath) {
                return .availableApplication(URL(fileURLWithPath: fallbackPath))
            }
            return .missingApplication(bundleID: bundleID, lastPath: fallbackPath)
        }
    }

    static func discoverInstalledApplications() -> [KeyLauncherAppCandidate] {
        let fm = FileManager.default
        let homeApps = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent("Applications", isDirectory: true)
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true),
            homeApps,
        ]

        var seenKeys = Set<String>()
        var candidates: [KeyLauncherAppCandidate] = []

        func inspectBundle(_ url: URL) {
            guard url.pathExtension.lowercased() == "app" else { return }
            let std = url.standardizedFileURL
            let bundle = Bundle(url: std)
            let bid = bundle?.bundleIdentifier ?? ""
            let dedupKey = bid.isEmpty ? std.path : bid
            guard seenKeys.insert(dedupKey).inserted else { return }

            let displayName: String = {
                if let loc = (try? std.resourceValues(forKeys: [.localizedNameKey]))?.localizedName,
                   !loc.isEmpty {
                    return loc.hasSuffix(".app") ? String(loc.dropLast(4)) : loc
                }
                if let name = bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, !name.isEmpty {
                    return name
                }
                if let name = bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String, !name.isEmpty {
                    return name
                }
                return std.deletingPathExtension().lastPathComponent
            }()

            candidates.append(KeyLauncherAppCandidate(bundleID: bid, name: displayName, url: std))
        }

        for root in roots {
            if root.pathExtension.lowercased() == "app" {
                if fm.fileExists(atPath: root.path) {
                    inspectBundle(root)
                }
                continue
            }
            guard let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .localizedNameKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for item in children {
                if item.pathExtension.lowercased() == "app" {
                    inspectBundle(item)
                } else if (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                          let sub = try? fm.contentsOfDirectory(
                            at: item,
                            includingPropertiesForKeys: [.localizedNameKey],
                            options: [.skipsHiddenFiles]
                          ) {
                    for nested in sub where nested.pathExtension.lowercased() == "app" {
                        inspectBundle(nested)
                    }
                }
            }
        }

        candidates.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return candidates
    }
}

enum KeyLauncherConflictChecker {
    private static let systemReserved: [(ShortcutChord, String)] = [
        (ShortcutChord(keyCode: 12, modifiers: [.control, .command]), "系统立即锁定屏幕 (⌃⌘Q)"),
        (ShortcutChord(keyCode: 3, modifiers: [.control, .command]), "系统进入/退出全屏 (⌃⌘F)"),
        (ShortcutChord(keyCode: 49, modifiers: [.control]), "系统切换输入法 (⌃Space)"),
        (ShortcutChord(keyCode: 49, modifiers: [.control, .option]), "系统切换下一输入法 (⌃⌥Space)"),
    ]

    /// Evaluates conflicts for direct-mode `(directModifier + keyCode)` bindings against QuintBar's
    /// own registered global shortcuts and well-known macOS system combinations.
    static func detectDirectConflicts(
        configuration: KeyLauncherConfiguration,
        reservedChords: [(label: String, chord: ShortcutChord)]
    ) -> [UInt16: String] {
        guard configuration.directTriggerEnabled else { return [:] }
        var conflicts: [UInt16: String] = [:]
        for binding in configuration.bindings where binding.allowDirect {
            let chord = configuration.directModifier.chord(for: binding.keyCode)
            if let hit = reservedChords.first(where: { $0.chord == chord }) {
                conflicts[binding.keyCode] = "与 QuintBar「\(hit.label)」快捷键 (\(chord.displayName)) 冲突，此键后台直达已自动避让"
                continue
            }
            if let sys = systemReserved.first(where: { $0.0 == chord }) {
                conflicts[binding.keyCode] = "与 \(sys.1) 冲突，建议更换直达修饰键或关闭此键直达"
            }
        }
        return conflicts
    }
}
