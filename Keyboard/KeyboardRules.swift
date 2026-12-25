import AppKit
import IOKit.hidsystem

/// macOS virtual key codes. Fn/Globe and Caps Lock have system-managed state and
/// are deliberately absent. A standard F1 event (including Fn-F1) is key 122.
enum KeyboardKeys {
    struct Modifier {
        let code: UInt16
        let name: String
        let flag: CGEventFlags
        let side: CGEventFlags

        init(_ code: UInt16, _ name: String, _ flag: CGEventFlags, _ bit: Int32) {
            self.code = code
            self.name = name
            self.flag = flag
            side = CGEventFlags(rawValue: UInt64(bit))
        }
    }

    static let modifiers = [
        Modifier(55, "左 Command", .maskCommand, NX_DEVICELCMDKEYMASK),
        Modifier(58, "左 Option", .maskAlternate, NX_DEVICELALTKEYMASK),
        Modifier(59, "左 Control", .maskControl, NX_DEVICELCTLKEYMASK),
        Modifier(56, "左 Shift", .maskShift, NX_DEVICELSHIFTKEYMASK),
        Modifier(54, "右 Command", .maskCommand, NX_DEVICERCMDKEYMASK),
        Modifier(61, "右 Option", .maskAlternate, NX_DEVICERALTKEYMASK),
        Modifier(62, "右 Control", .maskControl, NX_DEVICERCTLKEYMASK),
        Modifier(60, "右 Shift", .maskShift, NX_DEVICERSHIFTKEYMASK)
    ]
    static let byCode = Dictionary(uniqueKeysWithValues: modifiers.map { ($0.code, $0) })
    static let flags: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
    static let functions: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109,
                                      103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
    static let editing: [UInt16] = [53, 48, 49, 36, 51, 117, 114, 115, 119, 116, 121, 123, 124, 125, 126]
    static let typing: [UInt16] = [
        0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6,
        29, 18, 19, 20, 21, 23, 22, 26, 28, 25, 27, 24, 33, 30, 42, 41, 39, 43, 47, 44, 50
    ]
    static let keypad: [UInt16] = [82, 83, 84, 85, 86, 87, 88, 89, 91, 92, 65, 67, 69, 71, 75, 76, 78, 81]
    static let single = functions + editing + typing + keypad
    static let simple = modifiers.map(\.code) + single
    static let optionCommand: [(UInt16, UInt16)] = [(55, 58), (58, 55), (54, 61), (61, 54)]

    static func name(_ code: UInt16) -> String {
        if let modifier = byCode[code] { return modifier.name }
        switch code {
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 117: return "向前删除"
        default: return ShortcutChord(keyCode: code, modifiers: []).displayName
        }
    }
}

/// A device fingerprint is stable across connections. Live sender IDs never
/// enter the preferences. nil means all keyboards; `externalID` matches
/// non-built-in keyboards (local external, virtual, Universal Control, and
/// QuintBar CrossScreen input).
struct KeyboardScope: Codable, Hashable {
    static let externalID = "quintbar.scope.external"
    let deviceID: String?
    static let all = KeyboardScope(deviceID: nil)
    static let external = KeyboardScope(deviceID: externalID)

    var isAll: Bool { deviceID == nil }
    var isExternal: Bool { deviceID == Self.externalID }
    var isDevice: Bool { deviceID != nil && deviceID != Self.externalID }
}

struct KeyMapping: Codable, Identifiable, Equatable {
    var id = UUID()
    var scope: KeyboardScope
    var from: UInt16
    var to: UInt16
    var enabled = true
}

struct KeyboardStep: Codable, Identifiable, Equatable {
    enum Action: Codable, Equatable {
        case shortcut(ShortcutChord)
        // Step identifiers reference the rule’s local text record.
        case text
        case wait(Int)
    }

    var id = UUID()
    var action: Action
}

struct KeyboardMacro: Codable, Identifiable, Equatable {
    var id = UUID()
    var scope: KeyboardScope
    var trigger: UInt16
    var steps: [KeyboardStep]
    var enabled = true
    struct Application: Codable, Equatable {
        let bundleID: String
        let name: String
    }
    var application: Application?

    func matches(_ bundleID: String?) -> Bool {
        guard let application else { return true }
        return application.bundleID == bundleID
    }

    var textIDs: [UUID] { steps.filter { $0.action == .text }.map(\.id) }
    static let maxSteps = 16
    static let maxTextLength = 1024

    static func mask(_ value: String) -> String {
        guard value.count > 2, let first = value.first, let last = value.last else {
            return String(repeating: "*", count: value.count)
        }
        return String(first) + String(repeating: "*", count: min(value.count - 2, 8)) + String(last)
    }

    static func validateText(_ value: String) throws {
        guard !value.isEmpty else { throw KeyboardIssue("请录入文字，或移除空白步骤。") }
        guard value.utf16.count <= maxTextLength else { throw KeyboardIssue("单步文字过长，请缩短后再试。") }
        guard !value.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || CharacterSet.newlines.contains($0) }) else {
            throw KeyboardIssue("请使用单行文字。换行或 Tab 可另加一个按键步骤。")
        }
    }

    func validate() throws {
        if let application, application.bundleID.isEmpty { throw KeyboardIssue("请重新选择应用。") }
        guard KeyboardKeys.single.contains(trigger) else { throw KeyboardIssue("请选择一个单键作为触发键。") }
        guard (1...Self.maxSteps).contains(steps.count), Set(steps.map(\.id)).count == steps.count else {
            throw KeyboardIssue("每条规则可添加 1 至 \(Self.maxSteps) 步。")
        }
        var hasAction = false
        for step in steps {
            switch step.action {
            case .shortcut(let chord):
                guard chord.isUsable else { throw KeyboardIssue("请录入有效的按键或组合键。") }
                hasAction = true
            case .wait(let milliseconds):
                guard (50...5000).contains(milliseconds) else { throw KeyboardIssue("等待时间应为 50 至 5000 毫秒。") }
            case .text:
                hasAction = true
            }
        }
        if !hasAction { throw KeyboardIssue("请至少添加一个按键或文字步骤。") }
    }
}

struct KeyboardIssue: LocalizedError, Equatable {
    static let missingText = KeyboardIssue("请在「键盘管理 → 复杂修改」重新录入这条规则的文字。")
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct KeyboardRules: Codable, Equatable {
    var mappings: [KeyMapping] = []
    var macros: [KeyboardMacro] = []
    var deviceNames: [String: String] = [:]

    var active: Bool { mappings.contains(where: \.enabled) || macros.contains(where: \.enabled) }
    var deviceIDs: Set<String> { Set((mappings.map(\.scope) + macros.map(\.scope)).filter(\.isDevice).compactMap(\.deviceID)) }

    func validate() throws {
        guard Set(mappings.map(\.id)).count == mappings.count,
              Set(macros.map(\.id)).count == macros.count else { throw KeyboardIssue("键盘规则标识重复。") }
        var sources: [KeyboardScope: Set<UInt16>] = [:]
        for map in mappings {
            guard map.from != map.to else { throw KeyboardIssue("请选择两个不同的按键。") }
            guard KeyboardKeys.simple.contains(map.from), KeyboardKeys.simple.contains(map.to) else {
                throw KeyboardIssue("请选择支持的按键。")
            }
            guard sources[map.scope, default: []].insert(map.from).inserted else {
                throw KeyboardIssue("此按键已有简单修改，请编辑原映射或改用其他按键。")
            }
        }
        sources.removeAll()
        for macro in macros {
            try macro.validate()
            guard sources[macro.scope, default: []].insert(macro.trigger).inserted else {
                throw KeyboardIssue("此按键已有复杂修改，请编辑原规则或改用其他按键。")
            }
        }
    }

    mutating func swapOptionCommand(in scope: KeyboardScope) {
        for (from, to) in KeyboardKeys.optionCommand {
            if let index = mappings.firstIndex(where: { $0.scope == scope && $0.from == from }) {
                mappings[index].to = to
                mappings[index].enabled = true
            } else {
                mappings.append(KeyMapping(scope: scope, from: from, to: to))
            }
        }
    }
}
