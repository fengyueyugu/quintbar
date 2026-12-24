import Foundation

enum FinderMenuIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case brandColor
    case monochrome

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brandColor: return "彩色品牌图标"
        case .monochrome: return "语义无色图标"
        }
    }

    var shortTitle: String {
        switch self {
        case .brandColor: return "彩色 Logo"
        case .monochrome: return "语义无色"
        }
    }
}

enum FinderMenuLayout: String, Codable, CaseIterable, Identifiable, Sendable {
    case merged
    case tiled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .merged: return "合并到 QuintBar"
        case .tiled: return "平铺为一级菜单"
        }
    }

    var caption: String {
        switch self {
        case .merged: return "所有操作收纳在带彩色图标的「QuintBar」一级菜单下"
        case .tiled: return "勾选的操作直接平铺显示在 Finder 一级右键菜单中"
        }
    }
}

enum FinderMenuPreferences {
    static let suite = "local.quintbar.findermenu"
    static let key = "disabledCommands"
    static let layoutKey = "menuLayout"
    static let defaultIconStyleKey = "defaultIconStyle"
    static let commandIconStylesKey = "commandIconStyles"

    static func refresh(suite: String = FinderMenuPreferences.suite) -> Set<String> {
        CFPreferencesAppSynchronize(suite as CFString)
        return read(suite)
    }

    static func refreshLayout(suite: String = FinderMenuPreferences.suite) -> FinderMenuLayout {
        CFPreferencesAppSynchronize(suite as CFString)
        return readLayout(suite)
    }

    static func refreshDefaultIconStyle(suite: String = FinderMenuPreferences.suite) -> FinderMenuIconStyle {
        CFPreferencesAppSynchronize(suite as CFString)
        return readDefaultIconStyle(suite)
    }

    static func refreshCommandIconStyles(suite: String = FinderMenuPreferences.suite) -> [String: FinderMenuIconStyle] {
        CFPreferencesAppSynchronize(suite as CFString)
        return readCommandIconStyles(suite)
    }

    static var disabled: Set<String> { read(suite) }
    static var layout: FinderMenuLayout { readLayout(suite) }
    static var defaultIconStyle: FinderMenuIconStyle { readDefaultIconStyle(suite) }
    static var commandIconStyles: [String: FinderMenuIconStyle] { readCommandIconStyles(suite) }

    private static var configurableCommands: Set<String> {
        Set(FinderCommand.allCases.filter(\.isConfigurable).map(\.rawValue))
    }

    private static func read(_ suite: String) -> Set<String> {
        let saved = CFPreferencesCopyAppValue(key as CFString, suite as CFString) as? [String]
        let known = configurableCommands
        return saved.map { Set($0).intersection(known) } ?? Set(FinderCommand.allCases.filter { $0.isConfigurable && !$0.defaultVisible }.map(\.rawValue))
    }

    private static func readLayout(_ suite: String) -> FinderMenuLayout {
        guard let raw = CFPreferencesCopyAppValue(layoutKey as CFString, suite as CFString) as? String,
              let mode = FinderMenuLayout(rawValue: raw) else {
            return .merged
        }
        return mode
    }

    private static func readDefaultIconStyle(_ suite: String) -> FinderMenuIconStyle {
        guard let raw = CFPreferencesCopyAppValue(defaultIconStyleKey as CFString, suite as CFString) as? String,
              let style = FinderMenuIconStyle(rawValue: raw) else {
            return .brandColor
        }
        return style
    }

    private static func readCommandIconStyles(_ suite: String) -> [String: FinderMenuIconStyle] {
        guard let raw = CFPreferencesCopyAppValue(commandIconStylesKey as CFString, suite as CFString) as? [String: String] else {
            return [:]
        }
        var parsed: [String: FinderMenuIconStyle] = [:]
        for (k, v) in raw {
            if let style = FinderMenuIconStyle(rawValue: v) {
                parsed[k] = style
            }
        }
        return parsed
    }

    static func isEnabled(_ command: FinderCommand) -> Bool { !disabled.contains(command.rawValue) }

    static func save(_ disabled: Set<String>) -> Bool {
        let known = configurableCommands
        CFPreferencesSetAppValue(key as CFString, disabled.intersection(known).sorted() as CFArray, suite as CFString)
        guard CFPreferencesAppSynchronize(suite as CFString) else { return false }
        return true
    }

    static func saveLayout(_ layout: FinderMenuLayout, suite: String = FinderMenuPreferences.suite) -> Bool {
        CFPreferencesSetAppValue(layoutKey as CFString, layout.rawValue as CFString, suite as CFString)
        guard CFPreferencesAppSynchronize(suite as CFString) else { return false }
        return true
    }

    static func saveDefaultIconStyle(
        _ style: FinderMenuIconStyle,
        clearOverrides: Bool = false,
        suite: String = FinderMenuPreferences.suite
    ) -> Bool {
        CFPreferencesSetAppValue(defaultIconStyleKey as CFString, style.rawValue as CFString, suite as CFString)
        if clearOverrides {
            CFPreferencesSetAppValue(commandIconStylesKey as CFString, nil, suite as CFString)
        }
        guard CFPreferencesAppSynchronize(suite as CFString) else { return false }
        return true
    }

    static func saveCommandIconStyles(
        _ styles: [String: FinderMenuIconStyle],
        suite: String = FinderMenuPreferences.suite
    ) -> Bool {
        if styles.isEmpty {
            CFPreferencesSetAppValue(commandIconStylesKey as CFString, nil, suite as CFString)
        } else {
            let encoded = Dictionary(uniqueKeysWithValues: styles.map { ($0.key, $0.value.rawValue) })
            CFPreferencesSetAppValue(commandIconStylesKey as CFString, encoded as CFDictionary, suite as CFString)
        }
        guard CFPreferencesAppSynchronize(suite as CFString) else { return false }
        return true
    }
}
