import AppKit
import SwiftUI

struct MenuBarDisplay: Identifiable, Equatable {
    let id: String
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect
    let bounds: CGRect
    let barHeight: CGFloat
    let rightOfNotch: CGRect?

    var bar: CGRect { CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: barHeight + 3) }
    var statusArea: CGRect {
        CGRect(x: rightOfNotch?.minX ?? bounds.minX, y: bar.minY,
               width: bounds.maxX - (rightOfNotch?.minX ?? bounds.minX), height: bar.height)
    }
    var sizeLabel: String { "\(Int(frame.width)) × \(Int(frame.height)) 点" }

    func appKitPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: frame.minX + point.x - bounds.minX, y: frame.maxY - (point.y - bounds.minY))
    }
}

extension MenuBarDisplay {
    @MainActor init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = number.uint32Value
        let stableID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue()
        let topGap = screen.frame.maxY - screen.visibleFrame.maxY
        let barHeight = max(NSStatusBar.system.thickness, screen.safeAreaInsets.top, topGap <= 70 ? topGap : 0)
        self.init(id: stableID.map { CFUUIDCreateString(nil, $0) as String } ?? String(displayID),
                  name: screen.localizedName, frame: screen.frame, visibleFrame: screen.visibleFrame,
                  bounds: CGDisplayBounds(displayID), barHeight: barHeight,
                  rightOfNotch: screen.auxiliaryTopRightArea)
    }
}

// Keep the tool, its options and the link to macOS settings distinct.
enum MenuBarLabels {
    static let feature = "状态栏图标"
    static let options = "配置「\(feature)」"
    static let systemSettings = "打开系统菜单栏设置"
}

enum MenuBarScope: String, CaseIterable, Codable {
    case hidden, all

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = value == "visible" ? .hidden : Self(rawValue: value) ?? .hidden
    }

    var title: String {
        switch self {
        case .hidden: "仅被遮挡"
        case .all: "全部用户应用"
        }
    }
}

struct MenuBarDisplaySettings: Codable, Equatable {
    var scope = MenuBarScope.hidden
    var replacesSystemOverflow = true

    private enum CodingKeys: String, CodingKey {
        // Legacy "scope" covered system items too. Start the user-app list in
        // hidden mode once, then persist explicit selections per display.
        case scope = "userApplicationScope"
        case replacesSystemOverflow = "followsSystemOverflow"
    }

    init(scope: MenuBarScope = .hidden, replacesSystemOverflow: Bool = true) {
        self.scope = scope
        self.replacesSystemOverflow = replacesSystemOverflow
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        scope = try container.decodeIfPresent(MenuBarScope.self, forKey: .scope) ?? .hidden
        replacesSystemOverflow = try container.decodeIfPresent(Bool.self, forKey: .replacesSystemOverflow) ?? true
    }
}

enum NativeMenuBarEntry: Equatable {
    case systemArrow, appIcon, missing, unknown
}

enum StatusItemPresence: Equatable {
    case registered, hidden, unconfirmed, obscured

    var text: String {
        switch self {
        case .registered: "QuintBar 图标已注册。左键展开图标，右键打开工具菜单。"
        case .hidden: "QuintBar 图标已隐藏。需要时可恢复图标或在系统设置中允许显示。"
        case .unconfirmed: "系统未返回图标位置。可启用顶部备用按钮，或从 Dock 打开「\(MenuBarLabels.feature)」。"
        case .obscured: "菜单栏空间不足，QuintBar 图标已被挤出。可暂时减少常驻图标，等 QuintBar 出现后，按住 ⌘ 将它拖到靠近时钟的位置。"
        }
    }
}

@MainActor final class MenuBarPreferences: ObservableObject {
    private static let key = "menuBar.displaySettings"
    private let defaults: UserDefaults
    @Published private var settings: [String: MenuBarDisplaySettings]
    @Published private(set) var displays: [MenuBarDisplay] = []
    @Published private(set) var systemOverflowInputActive = false
    @Published var selectedDisplay: String?
    var onChange: (() -> Void)?
    var restoreEntry: (() -> Void)?
    var refreshEntry: (() -> Void)?
    var onGlyphChange: (() -> Void)?
    @Published private(set) var presence: StatusItemPresence = .unconfirmed
    @Published private(set) var nativeEntry: NativeMenuBarEntry = .unknown
    @Published private(set) var showChevrons: Bool
    @Published private(set) var showOverflowTab: Bool

    func setOverflowTab(_ enabled: Bool) {
        showOverflowTab = enabled
        defaults.set(enabled, forKey: "menuBar.showOverflowTab")
        refreshEntry?()
    }

    func tabPosition(on display: MenuBarDisplay) -> CGFloat {
        let saved = defaults.object(forKey: "menuBar.tabPosition." + display.id) as? Double
        return saved.map { CGFloat($0) } ?? 0.5
    }

    func saveTabPosition(_ position: CGFloat, on display: MenuBarDisplay) {
        defaults.set(Double(min(1, max(0, position))), forKey: "menuBar.tabPosition." + display.id)
    }

    static func defaultChevrons(systemMajor: Int) -> Bool { systemMajor < 27 }

    func setChevrons(_ enabled: Bool) {
        showChevrons = enabled
        defaults.set(enabled, forKey: "menuBar.showChevrons")
        onGlyphChange?()
    }

    func updatePresence(_ next: StatusItemPresence) {
        if presence != next { presence = next }
    }

    func updateNativeEntry(_ entry: NativeMenuBarEntry) {
        if nativeEntry != entry { nativeEntry = entry }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showOverflowTab = defaults.object(forKey: "menuBar.showOverflowTab") as? Bool ?? true
        showChevrons = defaults.object(forKey: "menuBar.showChevrons") as? Bool
            ?? Self.defaultChevrons(systemMajor: ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
        settings = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([String: MenuBarDisplaySettings].self, from: $0)
        } ?? [:]
        refreshDisplays()
    }

    func refreshDisplays() {
        displays = NSScreen.screens.compactMap(MenuBarDisplay.init(screen:))
        if !displays.contains(where: { $0.id == selectedDisplay }) { selectedDisplay = displays.first?.id }
        onChange?()
    }

    func settings(for id: String) -> MenuBarDisplaySettings { settings[id] ?? MenuBarDisplaySettings() }

    var wantsSystemOverflowTakeover: Bool {
        guard #available(macOS 27.0, *) else { return false }
        return displays.contains { settings(for: $0.id).replacesSystemOverflow }
    }

    func updateSystemOverflowInput(active: Bool) {
        if systemOverflowInputActive != active {
            systemOverflowInputActive = active
            refreshEntry?()
        }
    }

    func update(_ profile: MenuBarDisplaySettings, for id: String) {
        guard profile != settings(for: id) else { return }
        settings[id] = profile
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.key) }
        onChange?()
        refreshEntry?()
    }

    func setScope(_ scope: MenuBarScope, for id: String) {
        var profile = settings(for: id)
        profile.scope = scope
        update(profile, for: id)
    }
}
