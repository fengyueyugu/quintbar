import AppKit

let regular = CGRect(x: 0, y: 0, width: 1920, height: 1080)
let regularVisible = CGRect(x: 0, y: 80, width: 1920, height: 970)
let centered = MenuBarExpansionLayout(screen: regular, visible: regularVisible, barHeight: 30, anchorX: 1200,
                                      itemCount: 8, hasNotice: false)
precondition(centered.frame.midX == 1200)
precondition(centered.frame.maxY == regularVisible.maxY - 7 && regularVisible.contains(centered.frame))
precondition(centered.columns > 1)

let notched = CGRect(x: 1920, y: -982, width: 1512, height: 982)
let notchedVisible = CGRect(x: 1920, y: -982, width: 1512, height: 950)
let crowded = MenuBarExpansionLayout(screen: notched, visible: notchedVisible, barHeight: 33, anchorX: 3415,
                                     itemCount: 47, hasNotice: false)
let moreItems = MenuBarExpansionLayout(screen: notched, visible: notchedVisible, barHeight: 33, anchorX: 3430,
                                       itemCount: 140, hasNotice: false)
precondition(crowded.frame.maxY == -40 && notchedVisible.contains(crowded.frame))
precondition(crowded.frame.maxX == notchedVisible.maxX - 10)
precondition(crowded.frame.size == moreItems.frame.size)

let small = CGRect(x: -380, y: 1030, width: 380, height: 300)
let smallVisible = CGRect(x: -380, y: 1060, width: 380, height: 270)
let permission = MenuBarExpansionLayout(screen: small, visible: smallVisible, barHeight: 31, anchorX: -380,
                                        itemCount: 0, hasNotice: true)
let smallGrid = MenuBarExpansionLayout(screen: small, visible: smallVisible, barHeight: 31, anchorX: -380,
                                       itemCount: 47, hasNotice: false)
precondition(permission.frame.minX == smallVisible.minX + 10)
precondition(smallVisible.contains(permission.frame) && smallVisible.contains(smallGrid.frame))
precondition(permission.columns < centered.columns && smallGrid.frame.minY == smallVisible.minY)
for height: CGFloat in [42, 496] {
    let combined = MenuBarExpansionLayout(screen: notched, visible: notchedVisible, barHeight: 33,
                                          anchorX: 3415, itemCount: 47, hasNotice: false, monitor: height)
    precondition(combined.frame.maxY == crowded.frame.maxY && combined.frame.width == crowded.frame.width)
    precondition(combined.frame.height == crowded.frame.height + height && combined.columns == crowded.columns)
    let compact = MenuBarExpansionLayout(screen: small, visible: smallVisible, barHeight: 31,
                                         anchorX: -380, itemCount: 47, hasNotice: true, monitor: height)
    precondition(smallVisible.contains(compact.frame) && compact.monitorHeight > 0)
    precondition(compact.frame.height - compact.monitorHeight >= 157)
}
print("Menu bar expansion placement, notch clearance, column count and scrolling bounds passed")

let external = MenuBarDisplay(id: "external", name: "外接屏", frame: regular, visibleFrame: regularVisible,
                              bounds: regular, barHeight: 22, rightOfNotch: nil)
let builtIn = MenuBarDisplay(id: "builtIn", name: "内置屏", frame: notched, visibleFrame: notchedVisible,
                             bounds: CGRect(x: 1920, y: 1080, width: 1512, height: 982), barHeight: 32,
                             rightOfNotch: CGRect(x: 2768.5, y: -32, width: 663.5, height: 32))
let wideFrame = CGRect(x: 1920, y: 0, width: 3440, height: 1440)
let wide = MenuBarDisplay(id: "wide", name: "宽屏", frame: wideFrame, visibleFrame: wideFrame,
                           bounds: CGRect(x: 1920, y: -360, width: 3440, height: 1440), barHeight: 22,
                           rightOfNotch: nil)
let displays = [external, builtIn, wide]
precondition(builtIn.appKitPoint(CGPoint(x: 2839, y: 1096)) == CGPoint(x: 2839, y: -16))

func icon(_ owner: pid_t, _ identifier: String?, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
          _ height: CGFloat = 30) -> MenuBarIconPosition {
    MenuBarIconPosition(owner: owner, identifier: identifier, frame: CGRect(x: x, y: y, width: width, height: height))
}

// A pair of side-by-side Studio Displays on macOS 26. The four leftmost
// overflow items have negative x coordinates and are outside both displays.
let adjacentFrame = CGRect(x: 1920, y: 0, width: 1920, height: 1080)
let adjacent = MenuBarDisplay(id: "right", name: "Right", frame: adjacentFrame, visibleFrame: adjacentFrame,
                              bounds: adjacentFrame, barHeight: 30, rightOfNotch: nil)
let pair = [external, adjacent]
for x in [-457, -345, -233, -121, -9, 103, 375] {
    let rect = CGRect(x: x, y: 0, width: 112, height: 30)
    precondition(MenuBarVisibility.matchesFallbackBar(rect, on: external, displays: pair))
    precondition(!MenuBarVisibility.matchesFallbackBar(rect, on: adjacent, displays: pair))
}
let secondaryFrame = CGRect(x: 2180, y: 0, width: 20, height: 30)
precondition(!MenuBarVisibility.matchesFallbackBar(secondaryFrame, on: external, displays: pair))
precondition(MenuBarVisibility.matchesFallbackBar(secondaryFrame, on: adjacent, displays: pair))
let leftFrame = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
let leftDisplay = MenuBarDisplay(id: "left", name: "Left", frame: leftFrame, visibleFrame: leftFrame,
                                 bounds: leftFrame, barHeight: 30, rightOfNotch: nil)
let onLeft = CGRect(x: -121, y: 0, width: 112, height: 30)
precondition(!MenuBarVisibility.matchesFallbackBar(onLeft, on: external, displays: [leftDisplay, external]))
precondition(MenuBarVisibility.matchesFallbackBar(onLeft, on: leftDisplay, displays: [leftDisplay, external]))
precondition(!MenuBarVisibility.matchesFallbackBar(onLeft.offsetBy(dx: 0, dy: 600), on: external, displays: pair))
print("Offscreen overflow on adjacent displays and negative-coordinate display isolation passed")

let items = [
    icon(10, "clock", 1850, 4, 48, 22),
    icon(20, "alpha", 1640, 5, 26, 24),
    icon(20, "beta", 1294, 5, 30, 24),
    icon(30, nil, 1020, 3, 31, 24),
    icon(40, nil, 720, 3, 30, 24),
    icon(50, nil, 780, 3, 30, 24)
]
let externalSlots = [
    icon(10, "clock", 1845, 0, 58), icon(20, "alpha", 1637, 0, 32), icon(20, "beta", 1291, 0, 36),
    icon(30, nil, 1015, 0, 42), icon(40, nil, 714, 0, 40), icon(50, nil, 775, 0, 40)
]
let notchSlots = [
    icon(10, "clock", 3357, 1080, 58, 33),
    icon(20, nil, 3149, 1080, 32, 33),
    icon(20, nil, 2795, 1080, 52, 33),
    icon(30, nil, 2809, 1080, 38, 33),
    icon(40, nil, 2705, 1080, 40, 33),
    icon(50, nil, 2900, 1080, 36, 33),
    icon(60, nil, 2907, 1080, 30, 33)
]
let wideSlots = externalSlots.map { slot in
    MenuBarIconPosition(owner: slot.owner, identifier: slot.identifier, frame: slot.frame?.offsetBy(dx: 3440, dy: -360))
}
let externalVisibility = MenuBarVisibility.assess(items: items, slots: externalSlots, overflow: nil,
    barFrame: CGRect(x: 0, y: 0, width: 1920, height: 30), on: external, displays: displays)
precondition(externalVisibility.visible == Set(items.indices) && externalVisibility.hidden.isEmpty)
let wideVisibility = MenuBarVisibility.assess(items: items, slots: wideSlots, overflow: nil,
    barFrame: CGRect(x: 1920, y: -360, width: 3440, height: 30), on: wide, displays: displays)
precondition(wideVisibility.visible == Set(items.indices) && wideVisibility.hidden.isEmpty)
let notchVisibility = MenuBarVisibility.assess(items: items, slots: notchSlots,
    overflow: CGRect(x: 2830, y: 1081, width: 17.5, height: 30),
    barFrame: CGRect(x: 1920, y: 1080, width: 1512, height: 33), on: builtIn, displays: displays)
precondition(notchVisibility.visible == [0, 1] && notchVisibility.hidden == [2, 3, 4])
let unknown = MenuBarVisibility.assess(items: [items[0]],
    slots: [icon(10, "different item", 1845, 0, 58)], overflow: nil,
    barFrame: CGRect(x: 0, y: 0, width: 1920, height: 30), on: external, displays: displays)
precondition(unknown.visible.isEmpty && unknown.hidden.isEmpty)
precondition(SystemMenuBarOverflow.action(for: "显示隐藏菜单栏项目") == .expand)
precondition(SystemMenuBarOverflow.action(for: "Hide Menu Bar Items") == .collapse)
precondition(SystemMenuBarOverflow.action(for: "更多") == nil)
precondition(SystemMenuBarOverflow.action(identifier: "menu-bar-overflow-indicator", label: nil) == .expand)
precondition(SystemMenuBarOverflow.action(identifier: "menu-bar-overflow-indicator-expanded", label: nil) == .collapse)
precondition(SystemMenuBarOverflow.action(identifier: nil, label: "显示隐藏菜单栏项目") == .expand)
precondition(SystemMenuBarOverflow.action(identifier: "menu-bar-other", label: "其他") == nil)

MainActor.assumeIsolated {
    let suite = "local.quintbar.menu-bar-tests.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(Data(#"{"legacy":{"scope":"visible","followsSystemOverflow":true},"optedOut":{"scope":"all","followsSystemOverflow":false},"onlyScope":{"scope":"hidden"}}"#.utf8),
                 forKey: "menuBar.displaySettings")
    let preferences = MenuBarPreferences(defaults: defaults)
    preferences.setScope(.hidden, for: builtIn.id)
    preferences.update(MenuBarDisplaySettings(scope: .all, replacesSystemOverflow: true), for: wide.id)
    let restored = MenuBarPreferences(defaults: defaults)
    precondition(MenuBarDisplaySettings().scope == .hidden)
    precondition(MenuBarDisplaySettings().replacesSystemOverflow == true)
    precondition(restored.settings(for: builtIn.id) == MenuBarDisplaySettings(scope: .hidden, replacesSystemOverflow: true))
    precondition(restored.settings(for: "legacy") == MenuBarDisplaySettings(scope: .hidden, replacesSystemOverflow: true))
    precondition(restored.settings(for: "optedOut") == MenuBarDisplaySettings(scope: .hidden, replacesSystemOverflow: false))
    precondition(restored.settings(for: "onlyScope") == MenuBarDisplaySettings(scope: .hidden, replacesSystemOverflow: true))
    precondition(restored.settings(for: wide.id) == MenuBarDisplaySettings(scope: .all, replacesSystemOverflow: true))
    precondition(restored.settings(for: external.id) == MenuBarDisplaySettings())

    var entryCheck = NativeEntryCheck()
    precondition(entryCheck.needsTab(takeoverActive: false, trusted: false) == true)
    precondition(entryCheck.needsTab(takeoverActive: false, trusted: true) == false)
    entryCheck.accept(.systemArrow)
    precondition(entryCheck.needsTab(takeoverActive: true, trusted: true) == false)
    precondition(entryCheck.needsTab(takeoverActive: false, trusted: true) == true)
    entryCheck.accept(.appIcon)
    precondition(entryCheck.needsTab(takeoverActive: false, trusted: true) == false)
    entryCheck.accept(.missing)
    precondition(entryCheck.confirmingAbsence == true)
    entryCheck.accept(.missing)
    precondition(entryCheck.needsTab(takeoverActive: true, trusted: true) == true)
}
print("Per-display hidden items, ambiguous slots, overflow geometry and settings migration passed")

for identifier in ["com.apple.controlcenter", "com.apple.Spotlight", "com.apple.SystemUIServer",
                   "com.apple.MenuBarAgent", "com.apple.menuextra.wifi", "com.apple.menuextra.battery"] {
    precondition(MenuBarApplicationFilter.isSystemIdentifier(identifier))
    precondition(!MenuBarApplicationFilter.accepts(bundleID: identifier,
        bundlePath: "/Applications/Sample.app", executablePath: nil))
}
precondition(!MenuBarApplicationFilter.accepts(bundleID: nil, bundlePath: "/System/Applications/Test.app", executablePath: nil))
precondition(!MenuBarApplicationFilter.accepts(bundleID: nil, bundlePath: nil, executablePath: nil))
precondition(MenuBarApplicationFilter.accepts(bundleID: "com.applepie.wifi", bundlePath: "/Applications/Wi-Fi.app", executablePath: nil))
precondition(MenuBarApplicationFilter.accepts(bundleID: "org.example.helper", bundlePath: nil,
    executablePath: "/Users/test/Applications/Sample.app/Contents/Helpers/Status"))
precondition(MenuBarApplicationFilter.accepts(bundleID: "org.example.app", bundlePath: "/System/Volumes/Data/Applications/Sample.app", executablePath: nil))
MainActor.assumeIsolated {
    let state = MenuBarPanelState()
    func testItem(_ id: Int, hidden: Bool) -> MenuBarPanelEntry {
        let item = MenuBarItem(element: AXUIElementCreateApplication(500), owner: 500, identifier: "test.\(id)",
                              title: "App \(id)", frame: nil, action: kAXPressAction)
        return MenuBarPanelEntry(id: id, item: item, hidden: hidden, app: nil, ordinal: nil)
    }
    let shown = testItem(5, hidden: false), covered = testItem(6, hidden: true)
    state.phase = .items([shown, covered])
    precondition(state.entries.map(\.id) == [6])
    state.scope = .all
    precondition(state.entries.map(\.id) == [5, 6])
    for scope in MenuBarScope.allCases {
        state.scope = scope
        state.phase = .items([shown])
        precondition(state.entries.isEmpty)
        state.phase = .items([])
        precondition(state.entries.isEmpty)
        for height: CGFloat in [42, 496] {
            let panel = MenuBarExpansionLayout(screen: regular, visible: regularVisible, barHeight: 30,
                anchorX: 1200, itemCount: state.entries.count, hasNotice: false, monitor: height)
            precondition(panel.frame.height == height && panel.monitorHeight == height)
        }
    }
}
print("System item exclusion, hidden-only migration, user app selection and empty section sizing passed")

// A single owner can publish partial, overlapping lists via both APIs.
func entry(_ pid: pid_t, _ id: String, _ proxy: pid_t) -> MenuBarItem {
    MenuBarItem(element: AXUIElementCreateApplication(proxy), owner: pid, identifier: id,
                title: id, frame: nil, action: kAXPressAction)
}
let merged = MenuBarItems.merge(direct: [entry(31, "first", 1001), entry(31, "second", 1002)],
                                hosted: [entry(31, "second", 1003), entry(31, "third", 1004)])
precondition(merged.compactMap(\.identifier) == ["first", "second", "third"])
precondition(merged[1].alternate != nil && merged[0].alternate == nil)
print("Menu host union and one-to-one deduplication passed")

var transformCalls = 0
let first = MenuBarItems.firstNonNil(in: [1]) { _ -> Int? in
    transformCalls += 1
    return transformCalls == 1 ? 42 : nil
}
precondition(first == 42 && transformCalls == 1)
precondition(MenuBarItems.firstNonNil(in: [1, 2, 3]) { $0 == 2 ? "two" : nil } == "two")
precondition(MenuBarItems.firstNonNil(in: [1, 2, 3]) { _ -> Int? in nil } == nil)
print("Menu bar single-evaluation AX lookup regression passed")

// Regression: CGEventTap hit check uses pure in-memory cached geometry without synchronous AX IPC.
let arrowRect = CGRect(x: 2830, y: 1081, width: 18, height: 30)
let cachedMap = [builtIn.id: arrowRect]
precondition(MenuBarOverflowMonitor.cachedOverflowHit(
    at: CGPoint(x: 2839, y: 1095), on: builtIn, cachedButtons: cachedMap) == arrowRect)
precondition(MenuBarOverflowMonitor.cachedOverflowHit(
    at: CGPoint(x: 3100, y: 1095), on: builtIn, cachedButtons: cachedMap) == nil)
precondition(MenuBarOverflowMonitor.cachedOverflowHit(
    at: CGPoint(x: 2839, y: 1095), on: external, cachedButtons: cachedMap) == nil)
print("Menu bar overflow pure-memory CGEventTap hit check passed")
