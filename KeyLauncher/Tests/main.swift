import AppKit
import Carbon
import Foundation
import SwiftUI

private func check(_ condition: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
    if !condition() {
        fputs("FAIL KeyLauncher L\(line): \(message)\n", stderr)
        exit(1)
    }
}

private final class MockHotKeyRegistrar: KeyLauncherHotKeyRegistrar {
    var activeSlots: [UInt32: ShortcutChord] = [:]
    var failChords: Set<ShortcutChord> = []

    func register(chord: ShortcutChord, id: UInt32) -> OSStatus {
        if failChords.contains(chord) {
            return OSStatus(eventHotKeyExistsErr)
        }
        activeSlots[id] = chord
        return noErr
    }

    func unregister(id: UInt32) {
        activeSlots.removeValue(forKey: id)
    }
}

@main
@MainActor
struct KeyLauncherTestsCLI {
    static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)

        testPhysicalKeycapTopology()
        testStorePersistenceAndMissingAppFallback()
        testDualModeTriggerSecurityAndConflictAvoidance()
        testOffscreenViewMounting()
        print("KeyLauncher R04 tests passed: 59-key physical topology, persistence, missing-app detection, conflict avoidance, single-key non-repeat HUD dispatch, secure-input pause and offscreen UI rendering.")
    }

    private static func testPhysicalKeycapTopology() {
        check(KeycapLayout.ansiRows.count == 5, "5 ANSI physical rows")
        check(KeycapLayout.allKeys.count == 59, "59 distinct bindable physical keys")
        check(KeycapLayout.byKeyCode.count == 59, "zero duplicate keyCodes in layout")
        // Verify Esc (53), Return (36), Tab (48), Space (49), Delete (51) are never bindable
        for reservedCode: UInt16 in [53, 36, 48, 49, 51] {
            check(!KeycapLayout.allowedKeyCodes.contains(reservedCode), "reserved navigation key \(reservedCode) excluded")
        }
        check(KeycapLayout.byKeyCode[3]?.hasHomeBump == true && KeycapLayout.byKeyCode[38]?.hasHomeBump == true,
              "F and J carry physical home-row tactile indicators")
    }

    private static func testStorePersistenceAndMissingAppFallback() {
        let suite = "local.quintbar.tests.keylauncher.store." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = KeyLauncherStore(defaults: defaults)
        check(store.load().bindings.isEmpty, "empty initial store")

        var config = KeyLauncherConfiguration(
            directTriggerEnabled: true,
            directModifier: .controlOption,
            dismissPanelOnUnboundKey: false,
            bindings: [
                KeyLauncherBinding(keyCode: 17, target: .application(bundleID: "com.apple.Terminal", fallbackPath: "/System/Applications/Utilities/Terminal.app", displayName: "终端")),
                KeyLauncherBinding(keyCode: 17, target: .builtin(.captureArea)), // duplicate keyCode should be deduplicated
                KeyLauncherBinding(keyCode: 53, target: .builtin(.quickTools)),  // Esc should be filtered out
                KeyLauncherBinding(keyCode: 8, target: .builtin(.clipboardHistory)),
            ]
        )
        config = config.normalized()
        check(config.bindings.map(\.keyCode) == [8, 17], "invalid Esc and duplicate keyCode normalized cleanly")

        store.save(config)
        let reloaded = store.load()
        check(reloaded == config, "round-trip JSON persistence matches")

        // Missing app resolution
        let missingTarget = KeyLauncherTarget.application(
            bundleID: "com.nonexistent.removedapp",
            fallbackPath: "/Applications/RemovedApp_404.app",
            displayName: "RemovedApp"
        )
        let status = KeyLauncherStore.resolveTarget(
            missingTarget,
            workspaceURLForBundleID: { _ in nil },
            fileExistsAtPath: { _ in false }
        )
        check(status.isMissing, "uninstalled application resolves as missing without crashing")

        let fallbackHit = KeyLauncherStore.resolveTarget(
            missingTarget,
            workspaceURLForBundleID: { _ in nil },
            fileExistsAtPath: { $0 == "/Applications/RemovedApp_404.app" }
        )
        check(!fallbackHit.isMissing, "fallback path resolves when bundleID lookup misses")
    }

    private static func testDualModeTriggerSecurityAndConflictAvoidance() {
        let suite = "local.quintbar.tests.keylauncher.ctrl." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let registrar = MockHotKeyRegistrar()
        var launchedURLs: [URL] = []
        var triggeredBuiltins: [KeyLauncherBuiltinAction] = []
        var secureInput = false
        var recordingShortcut = false
        var routedChords: [ShortcutChord] = []

        let controller = KeyLauncherController(
            defaults: defaults,
            registrar: registrar,
            appLauncher: { url in launchedURLs.append(url); return true },
            appResolver: { target in
                switch target {
                case .builtin(let action):
                    return .builtinAction(action)
                case .application(let bid, let path, _):
                    if bid == "com.missing.app" {
                        return .missingApplication(bundleID: bid, lastPath: path)
                    }
                    return .availableApplication(URL(fileURLWithPath: path))
                }
            },
            routeRecording: { chord, isDown, _ in
                if recordingShortcut && isDown {
                    routedChords.append(chord)
                    return true
                }
                return false
            },
            secureInputProvider: { secureInput },
            recordingShortcutProvider: { recordingShortcut }
        )
        controller.onTriggerBuiltinAction = { triggeredBuiltins.append($0) }

        // Reserve Ctrl+Option+A (keyCode 0) as conflicting with Global Screenshot
        controller.reservedHotKeysProvider = {
            [("全局截图", ShortcutChord(keyCode: 0, modifiers: [.control, .option]))]
        }

        // Bind A (0 -> conflict), T (17 -> Terminal), S (1 -> Builtin Screenshot), M (46 -> Missing App)
        controller.setBinding(keyCode: 0, target: .application(bundleID: "com.apple.Finder", fallbackPath: "/System/Library/CoreServices/Finder.app", displayName: "访达"))
        controller.setBinding(keyCode: 17, target: .application(bundleID: "com.apple.Terminal", fallbackPath: "/System/Applications/Utilities/Terminal.app", displayName: "终端"))
        controller.setBinding(keyCode: 1, target: .builtin(.captureArea))
        controller.setBinding(keyCode: 46, target: .application(bundleID: "com.missing.app", fallbackPath: "/Applications/Missing.app", displayName: "缺失应用"))

        check(registrar.activeSlots.isEmpty, "direct mode off by default -> zero Carbon global hotkeys registered")

        // Enable direct mode (Ctrl+Option)
        controller.setDirectTriggerEnabled(true)
        check(controller.conflictsByKeyCode[0] != nil, "keyCode 0 conflict with Global Screenshot detected")
        check(!controller.registeredDirectKeyCodes.contains(0), "conflicting keyCode 0 skipped safely")
        check(controller.registeredDirectKeyCodes == Set([1, 17, 46]), "non-conflicting bindings registered")
        check(registrar.activeSlots.count == 3, "exactly 3 Carbon slots active")

        // Find slot ID for T (keyCode 17)
        let tChord = ShortcutChord(keyCode: 17, modifiers: [.control, .option])
        let tSlot = registrar.activeSlots.first(where: { $0.value == tChord })!.key

        // Direct trigger press + held repeat guard
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: true)
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: true) // duplicate down while held must not double-fire
        check(launchedURLs.count == 1 && launchedURLs.last?.lastPathComponent == "Terminal.app",
              "direct hotkey launches app once while held")
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: false)

        // Secure Input pauses direct trigger
        secureInput = true
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: true)
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: false)
        check(launchedURLs.count == 1, "Secure Input blocks background direct trigger")
        secureInput = false

        // Audit regression #4: Shortcut recording forwards exclusive Carbon hotkey to ShortcutRecorder AND blocks launch
        recordingShortcut = true
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: true, timestamp: 12.5)
        controller.handleDirectSlotEvent(slotID: tSlot, isDown: false, timestamp: 12.6)
        check(launchedURLs.count == 1 && routedChords == [tChord],
              "ShortcutRecorder receives exclusive Carbon chord without launching target app")
        recordingShortcut = false

        // Audit regression #7: Unrelated setting mutation preserves existing Carbon slots without churn
        let slotsBeforeToggle = registrar.activeSlots
        controller.setDismissPanelOnUnboundKey(true)
        check(registrar.activeSlots == slotsBeforeToggle,
              "Differential registration keeps existing Carbon slot IDs intact on unrelated config changes")
        controller.setDismissPanelOnUnboundKey(false)
        check(registrar.activeSlots == slotsBeforeToggle,
              "Restoring dismissPanelOnUnboundKey keeps existing Carbon slot IDs intact")

        // Mode 1: Floating panel single-key interception (even for keyCode 0 which conflicted in Mode 2!)
        let consumedRepeat = controller.handlePanelKeyDown(keyCode: 0, modifiers: [], charactersIgnoringModifiers: "a", isRepeat: true)
        check(consumedRepeat && launchedURLs.count == 1, "key repeat in floating HUD is consumed without launching")

        let consumedSingle = controller.handlePanelKeyDown(keyCode: 0, modifiers: [], charactersIgnoringModifiers: "a", isRepeat: false)
        check(consumedSingle && launchedURLs.count == 2 && launchedURLs.last?.lastPathComponent == "Finder.app",
              "single key A in floating HUD launches Finder with zero modifier conflict")

        let consumedBuiltin = controller.handlePanelKeyDown(keyCode: 1, modifiers: [], charactersIgnoringModifiers: "s", isRepeat: false)
        check(consumedBuiltin && triggeredBuiltins == [.captureArea], "single key S in floating HUD triggers builtin action")

        // Unbound key Z (6) is consumed (no character leak!) and sets transient notice
        let consumedUnbound = controller.handlePanelKeyDown(keyCode: 6, modifiers: [], charactersIgnoringModifiers: "z", isRepeat: false)
        check(consumedUnbound && controller.panelTransientNotice != nil, "unbound key consumed without leaking to background")

        // Missing app key M (46) surfaces helpful error without launching wrong app
        _ = controller.handlePanelKeyDown(keyCode: 46, modifiers: [], charactersIgnoringModifiers: "m", isRepeat: false)
        check(launchedURLs.count == 2 && controller.errorMessage?.contains("已卸载或移动") == true,
              "missing app reports clear recovery message")

        // Disabling direct mode unregisters 100% of Carbon hotkeys
        controller.setDirectTriggerEnabled(false)
        check(registrar.activeSlots.isEmpty && controller.registeredDirectKeyCodes.isEmpty,
              "disabling direct trigger leaves zero lingering global hotkeys")
    }

    private static func testOffscreenViewMounting() {
        let suite = "local.quintbar.tests.keylauncher.ui." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let controller = KeyLauncherController(defaults: defaults, registrar: MockHotKeyRegistrar())
        controller.setBinding(keyCode: 17, target: .builtin(.captureArea))

        let hudHost = NSHostingView(rootView: KeyLauncherFloatingHUDView(controller: controller))
        hudHost.frame = NSRect(x: 0, y: 0, width: 888, height: 452)
        hudHost.layoutSubtreeIfNeeded()
        check(hudHost.bounds.width == 888, "Floating HUD view mounts cleanly")

        let settingsHost = NSHostingView(rootView: KeyLauncherSettingsView(controller: controller))
        settingsHost.frame = NSRect(x: 0, y: 0, width: 820, height: 680)
        settingsHost.layoutSubtreeIfNeeded()
        check(settingsHost.fittingSize.height > 200, "Workbench settings view mounts cleanly")
    }
}
