import AppKit
import Foundation

/// Physical ANSI keycap descriptor modeled by hardware macOS virtual `keyCode`
/// so switching input methods (e.g. Pinyin / ABC) or Caps Lock never shifts bindings.
struct KeycapSpec: Identifiable, Equatable, Hashable, Sendable {
    let keyCode: UInt16
    let legend: String
    let widthWeight: Double
    let hasHomeBump: Bool

    var id: UInt16 { keyCode }

    init(_ keyCode: UInt16, _ legend: String, widthWeight: Double = 1.0, hasHomeBump: Bool = false) {
        self.keyCode = keyCode
        self.legend = legend
        self.widthWeight = widthWeight
        self.hasHomeBump = hasHomeBump
    }
}

struct KeycapRowSpec: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
    let leadingIndentWeight: Double
    let keys: [KeycapSpec]
}

enum KeycapLayout {
    static let ansiRows: [KeycapRowSpec] = [
        KeycapRowSpec(
            id: 0,
            title: "功能键行",
            leadingIndentWeight: 0.0,
            keys: [
                KeycapSpec(122, "F1"), KeycapSpec(120, "F2"), KeycapSpec(99, "F3"), KeycapSpec(118, "F4"),
                KeycapSpec(96, "F5"), KeycapSpec(97, "F6"), KeycapSpec(98, "F7"), KeycapSpec(100, "F8"),
                KeycapSpec(101, "F9"), KeycapSpec(109, "F10"), KeycapSpec(103, "F11"), KeycapSpec(111, "F12"),
            ]
        ),
        KeycapRowSpec(
            id: 1,
            title: "数字行",
            leadingIndentWeight: 0.0,
            keys: [
                KeycapSpec(50, "`"), KeycapSpec(18, "1"), KeycapSpec(19, "2"), KeycapSpec(20, "3"),
                KeycapSpec(21, "4"), KeycapSpec(23, "5"), KeycapSpec(22, "6"), KeycapSpec(26, "7"),
                KeycapSpec(28, "8"), KeycapSpec(25, "9"), KeycapSpec(29, "0"), KeycapSpec(27, "-"),
                KeycapSpec(24, "="),
            ]
        ),
        KeycapRowSpec(
            id: 2,
            title: "上排字母",
            leadingIndentWeight: 0.42,
            keys: [
                KeycapSpec(12, "Q"), KeycapSpec(13, "W"), KeycapSpec(14, "E"), KeycapSpec(15, "R"),
                KeycapSpec(17, "T"), KeycapSpec(16, "Y"), KeycapSpec(32, "U"), KeycapSpec(34, "I"),
                KeycapSpec(31, "O"), KeycapSpec(35, "P"), KeycapSpec(33, "["), KeycapSpec(30, "]"),
                KeycapSpec(42, "\\"),
            ]
        ),
        KeycapRowSpec(
            id: 3,
            title: "基准行",
            leadingIndentWeight: 0.76,
            keys: [
                KeycapSpec(0, "A"), KeycapSpec(1, "S"), KeycapSpec(2, "D"),
                KeycapSpec(3, "F", hasHomeBump: true), KeycapSpec(5, "G"), KeycapSpec(4, "H"),
                KeycapSpec(38, "J", hasHomeBump: true), KeycapSpec(40, "K"), KeycapSpec(37, "L"),
                KeycapSpec(41, ";"), KeycapSpec(39, "'"),
            ]
        ),
        KeycapRowSpec(
            id: 4,
            title: "下排字母",
            leadingIndentWeight: 1.18,
            keys: [
                KeycapSpec(6, "Z"), KeycapSpec(7, "X"), KeycapSpec(8, "C"), KeycapSpec(9, "V"),
                KeycapSpec(11, "B"), KeycapSpec(45, "N"), KeycapSpec(46, "M"), KeycapSpec(43, ","),
                KeycapSpec(47, "."), KeycapSpec(44, "/"),
            ]
        ),
    ]

    static let allKeys: [KeycapSpec] = ansiRows.flatMap(\.keys)
    static let byKeyCode: [UInt16: KeycapSpec] = Dictionary(uniqueKeysWithValues: allKeys.map { ($0.keyCode, $0) })
    static let allowedKeyCodes: Set<UInt16> = Set(allKeys.map(\.keyCode))
}

/// Built-in QuintBar high-frequency actions bindable directly to a physical keycap.
enum KeyLauncherBuiltinAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case captureArea
    case scrollCapture
    case recognizeText
    case translateArea
    case openImageTranslation
    case clipboardHistory
    case openShelf
    case quickTools
    case openPDFTools
    case openImageTools
    case openAppUninstaller
    case openDisplayAssistant
    case brightnessUp
    case brightnessDown
    case toggleNightShift

    var id: String { rawValue }

    var title: String {
        switch self {
        case .captureArea: return "框选截图"
        case .scrollCapture: return "滚动长截图"
        case .recognizeText: return "屏幕取字 (OCR)"
        case .translateArea: return "框选图片翻译"
        case .openImageTranslation: return "图片翻译工坊"
        case .clipboardHistory: return "剪贴板历史"
        case .openShelf: return "打开暂存架"
        case .quickTools: return "呼出快捷工具"
        case .openPDFTools: return "PDF 处理"
        case .openImageTools: return "图片压缩转换"
        case .openAppUninstaller: return "应用卸载"
        case .openDisplayAssistant: return "显示器与亮度"
        case .brightnessUp: return "当前屏幕亮度 +"
        case .brightnessDown: return "当前屏幕亮度 -"
        case .toggleNightShift: return "切换夜晚护眼"
        }
    }

    var shortKeycapLabel: String {
        switch self {
        case .captureArea: return "截图"
        case .scrollCapture: return "长截图"
        case .recognizeText: return "取字"
        case .translateArea: return "框选译"
        case .openImageTranslation: return "图翻译"
        case .clipboardHistory: return "剪贴板"
        case .openShelf: return "暂存架"
        case .quickTools: return "搜工具"
        case .openPDFTools: return "PDF"
        case .openImageTools: return "压图片"
        case .openAppUninstaller: return "卸载"
        case .openDisplayAssistant: return "显示器"
        case .brightnessUp: return "亮度+"
        case .brightnessDown: return "亮度-"
        case .toggleNightShift: return "夜览"
        }
    }

    var symbol: String {
        switch self {
        case .captureArea: return "camera.viewfinder"
        case .scrollCapture: return "rectangle.expand.vertical"
        case .recognizeText: return "text.viewfinder"
        case .translateArea, .openImageTranslation: return "character.bubble"
        case .clipboardHistory: return "doc.on.clipboard"
        case .openShelf: return "tray.full"
        case .quickTools: return "magnifyingglass"
        case .openPDFTools: return "doc.richtext"
        case .openImageTools: return "photo.on.rectangle.angled"
        case .openAppUninstaller: return "trash.square"
        case .openDisplayAssistant: return "display.2"
        case .brightnessUp: return "sun.max.fill"
        case .brightnessDown: return "sun.min.fill"
        case .toggleNightShift: return "moon.stars.fill"
        }
    }
}

enum KeyLauncherTarget: Codable, Equatable, Hashable, Sendable {
    case application(bundleID: String, fallbackPath: String, displayName: String)
    case builtin(KeyLauncherBuiltinAction)

    var displayTitle: String {
        switch self {
        case .application(_, _, let name): return name
        case .builtin(let action): return action.title
        }
    }

    var keycapShortTitle: String {
        switch self {
        case .application(_, _, let name):
            return name
        case .builtin(let action):
            return action.shortKeycapLabel
        }
    }

    var subtitle: String {
        switch self {
        case .application(let bundleID, let path, _):
            return bundleID.isEmpty ? path : bundleID
        case .builtin:
            return "QuintBar 内置动作"
        }
    }
}

/// Modifier chord preset for Mode 2 ("无需打开面板，直接按修饰键 + 键位触发").
enum KeyLauncherDirectModifier: String, Codable, CaseIterable, Identifiable, Sendable {
    case controlOption
    case option
    case control
    case controlShift
    case controlCommand

    var id: String { rawValue }

    var symbolPrefix: String {
        switch self {
        case .controlOption: return "⌃⌥"
        case .option: return "⌥"
        case .control: return "⌃"
        case .controlShift: return "⌃⇧"
        case .controlCommand: return "⌃⌘"
        }
    }

    var title: String {
        switch self {
        case .controlOption: return "⌃⌥ Control + Option（推荐，几乎零冲突）"
        case .option: return "⌥ Option + 键位"
        case .control: return "⌃ Control + 键位"
        case .controlShift: return "⌃⇧ Control + Shift + 键位"
        case .controlCommand: return "⌃⌘ Control + Command + 键位"
        }
    }

    var modifierFlags: NSEvent.ModifierFlags {
        switch self {
        case .controlOption: return [.control, .option]
        case .option: return [.option]
        case .control: return [.control]
        case .controlShift: return [.control, .shift]
        case .controlCommand: return [.control, .command]
        }
    }

    func chord(for keyCode: UInt16) -> ShortcutChord {
        ShortcutChord(keyCode: keyCode, modifiers: modifierFlags)
    }
}

struct KeyLauncherBinding: Codable, Identifiable, Equatable, Sendable {
    var keyCode: UInt16
    var target: KeyLauncherTarget
    var allowDirect: Bool

    var id: UInt16 { keyCode }

    init(keyCode: UInt16, target: KeyLauncherTarget, allowDirect: Bool = true) {
        self.keyCode = keyCode
        self.target = target
        self.allowDirect = allowDirect
    }
}

struct KeyLauncherConfiguration: Codable, Equatable, Sendable {
    var directTriggerEnabled: Bool = false
    var directModifier: KeyLauncherDirectModifier = .controlOption
    var dismissPanelOnUnboundKey: Bool = false
    var bindings: [KeyLauncherBinding] = []

    func normalized() -> KeyLauncherConfiguration {
        var copy = self
        var seen = Set<UInt16>()
        var clean: [KeyLauncherBinding] = []
        for item in copy.bindings where KeycapLayout.allowedKeyCodes.contains(item.keyCode) {
            if case .application(let bid, let path, _) = item.target,
               bid.trimmingCharacters(in: .whitespaces).isEmpty && path.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            } else if case .application(_, _, let name) = item.target, name.trimmingCharacters(in: .whitespaces).isEmpty {
                continue
            }
            if seen.insert(item.keyCode).inserted {
                clean.append(item)
            }
        }
        clean.sort { $0.keyCode < $1.keyCode }
        copy.bindings = clean
        return copy
    }
}

struct KeyLauncherAppCandidate: Identifiable, Equatable, Sendable {
    let bundleID: String
    let name: String
    let url: URL

    var id: String { bundleID.isEmpty ? url.path : bundleID + "|" + url.path }
}
