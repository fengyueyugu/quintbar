import AppKit
import Carbon
import Combine
import Foundation

protocol KeyLauncherHotKeyRegistrar {
    func register(chord: ShortcutChord, id: UInt32) -> OSStatus
    func unregister(id: UInt32)
}

/// Dedicated Carbon hotkey registrar for KeyLauncher direct-mode slots (signature `'KYLN'`),
/// keeping its slot IDs completely isolated from `CarbonToolCommandRegistrar` (`'XTKY'`).
final class CarbonKeyLauncherRegistrar: KeyLauncherHotKeyRegistrar {
    static let signature: OSType = 0x4B594C4E // KYLN
    private var handler: EventHandlerRef?
    private var refs: [UInt32: EventHotKeyRef] = [:]
    var onEvent: ((UInt32, Bool, TimeInterval) -> Void)?

    private func ensureHandler() -> OSStatus {
        guard handler == nil else { return noErr }
        var types = [UInt32(kEventHotKeyPressed), UInt32(kEventHotKeyReleased)].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0)
        }
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            let registrar = Unmanaged<CarbonKeyLauncherRegistrar>.fromOpaque(context).takeUnretainedValue()
            var hkID = EventHotKeyID()
            let err = GetEventParameter(
                event,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hkID
            )
            guard err == noErr, hkID.signature == CarbonKeyLauncherRegistrar.signature,
                  registrar.refs[hkID.id] != nil else {
                return OSStatus(eventNotHandledErr)
            }
            let isDown = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            registrar.onEvent?(hkID.id, isDown, GetEventTime(event))
            return noErr
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    func register(chord: ShortcutChord, id: UInt32) -> OSStatus {
        let status = ensureHandler()
        guard status == noErr else { return status }
        var flags: UInt32 = 0
        for (flag, value) in [
            (NSEvent.ModifierFlags.control, controlKey),
            (.option, optionKey),
            (.shift, shiftKey),
            (.command, cmdKey),
        ] where chord.modifiers.contains(flag) {
            flags |= UInt32(value)
        }
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            UInt32(chord.keyCode),
            flags,
            EventHotKeyID(signature: Self.signature, id: id),
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive),
            &ref
        )
        guard regStatus == noErr, let ref else { return regStatus }
        refs[id] = ref
        return noErr
    }

    func unregister(id: UInt32) {
        if let ref = refs.removeValue(forKey: id) {
            UnregisterEventHotKey(ref)
        }
    }

    deinit {
        for ref in refs.values {
            UnregisterEventHotKey(ref)
        }
        refs.removeAll()
        if let handler {
            RemoveEventHandler(handler)
        }
    }
}

@MainActor
final class KeyLauncherController: ObservableObject {
    @Published private(set) var configuration: KeyLauncherConfiguration
    @Published private(set) var conflictsByKeyCode: [UInt16: String] = [:]
    @Published private(set) var registeredDirectKeyCodes: Set<UInt16> = []
    @Published private(set) var installedApps: [KeyLauncherAppCandidate] = []
    @Published private(set) var isPanelVisible: Bool = false
    @Published var panelTransientNotice: String?
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    var onTriggerBuiltinAction: ((KeyLauncherBuiltinAction) -> Void)?
    var onOpenWorkbenchSettings: (() -> Void)?
    var reservedHotKeysProvider: () -> [(label: String, chord: ShortcutChord)] = { [] }

    private let store: KeyLauncherStore
    private let registrar: KeyLauncherHotKeyRegistrar
    private let appLauncher: @MainActor (URL) -> Bool
    private let appResolver: (KeyLauncherTarget) -> KeyLauncherTargetStatus
    private let routeRecording: (ShortcutChord, Bool, TimeInterval) -> Bool
    private let secureInputProvider: () -> Bool
    private let recordingShortcutProvider: () -> Bool

    private var slotByKeyCode: [UInt16: (slotID: UInt32, chord: ShortcutChord)] = [:]
    private var keyCodeBySlot: [UInt32: UInt16] = [:]
    private var heldSlots: Set<UInt32> = []
    private var nextSlotID: UInt32 = 1
    private var previousExternalApp: NSRunningApplication?
    private lazy var panelController = KeyLauncherPanelWindowController(controller: self)

    init(
        defaults: UserDefaults = .standard,
        registrar: KeyLauncherHotKeyRegistrar? = nil,
        appLauncher: (@MainActor (URL) -> Bool)? = nil,
        appResolver: ((KeyLauncherTarget) -> KeyLauncherTargetStatus)? = nil,
        routeRecording: @escaping (ShortcutChord, Bool, TimeInterval) -> Bool = {
            ShortcutRecorder.handleRegisteredHotKey($0, isDown: $1, timestamp: $2)
        },
        secureInputProvider: @escaping () -> Bool = { IsSecureEventInputEnabled() },
        recordingShortcutProvider: @escaping () -> Bool = { false }
    ) {
        let store = KeyLauncherStore(defaults: defaults)
        self.store = store
        self.configuration = store.load()
        let actualRegistrar = registrar ?? CarbonKeyLauncherRegistrar()
        self.registrar = actualRegistrar
        self.appLauncher = appLauncher ?? Self.liveOpenOrActivateApplication
        self.appResolver = appResolver ?? { KeyLauncherStore.resolveTarget($0) }
        self.routeRecording = routeRecording
        self.secureInputProvider = secureInputProvider
        self.recordingShortcutProvider = recordingShortcutProvider

        if let carbon = actualRegistrar as? CarbonKeyLauncherRegistrar {
            carbon.onEvent = { [weak self] slotID, isDown, timestamp in
                MainActor.assumeIsolated {
                    self?.handleDirectSlotEvent(slotID: slotID, isDown: isDown, timestamp: timestamp)
                }
            }
        }
    }

    func start() {
        syncDirectHotKeyRegistrations()
    }

    func reloadFromDefaults() {
        configuration = store.load()
        syncDirectHotKeyRegistrations()
    }

    func stop() {
        unregisterAllDirectHotKeys()
        hidePanel(restorePreviousApp: false)
    }

    func refreshInstalledAppsIfNeeded(force: Bool = false) {
        guard force || installedApps.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let discovered = KeyLauncherStore.discoverInstalledApplications()
            await MainActor.run { [weak self] in
                self?.installedApps = discovered
            }
        }
    }

    // MARK: - Binding & Configuration Mutations

    func binding(for keyCode: UInt16) -> KeyLauncherBinding? {
        configuration.bindings.first { $0.keyCode == keyCode }
    }

    func targetStatus(for binding: KeyLauncherBinding) -> KeyLauncherTargetStatus {
        appResolver(binding.target)
    }

    func setBinding(keyCode: UInt16, target: KeyLauncherTarget, allowDirect: Bool = true) {
        guard KeycapLayout.allowedKeyCodes.contains(keyCode) else { return }
        var next = configuration
        if let idx = next.bindings.firstIndex(where: { $0.keyCode == keyCode }) {
            next.bindings[idx] = KeyLauncherBinding(keyCode: keyCode, target: target, allowDirect: allowDirect)
        } else {
            next.bindings.append(KeyLauncherBinding(keyCode: keyCode, target: target, allowDirect: allowDirect))
        }
        applyConfiguration(next)
        if let keycap = KeycapLayout.byKeyCode[keyCode] {
            statusMessage = "已将键位「\(keycap.legend)」绑定为 \(target.displayTitle)。"
        }
        errorMessage = nil
    }

    func setAllowDirect(_ allow: Bool, for keyCode: UInt16) {
        var next = configuration
        guard let idx = next.bindings.firstIndex(where: { $0.keyCode == keyCode }) else { return }
        next.bindings[idx].allowDirect = allow
        applyConfiguration(next)
    }

    func removeBinding(for keyCode: UInt16) {
        var next = configuration
        next.bindings.removeAll { $0.keyCode == keyCode }
        applyConfiguration(next)
        if let keycap = KeycapLayout.byKeyCode[keyCode] {
            statusMessage = "已清除键位「\(keycap.legend)」的绑定。"
        }
    }

    func clearAllBindings() {
        var next = configuration
        next.bindings.removeAll()
        applyConfiguration(next)
        statusMessage = "已清空全部键位绑定。"
    }

    func setDirectTriggerEnabled(_ enabled: Bool) {
        var next = configuration
        next.directTriggerEnabled = enabled
        applyConfiguration(next)
    }

    func setDirectModifier(_ modifier: KeyLauncherDirectModifier) {
        var next = configuration
        next.directModifier = modifier
        applyConfiguration(next)
    }

    func setDismissPanelOnUnboundKey(_ dismiss: Bool) {
        var next = configuration
        next.dismissPanelOnUnboundKey = dismiss
        applyConfiguration(next)
    }

    func refreshConflictChecks() {
        syncDirectHotKeyRegistrations()
    }

    func activeDirectChordsForInspection() -> [(keyLegend: String, targetTitle: String, chord: ShortcutChord)] {
        guard configuration.directTriggerEnabled else { return [] }
        return configuration.bindings.compactMap { b in
            guard b.allowDirect, registeredDirectKeyCodes.contains(b.keyCode),
                  let spec = KeycapLayout.byKeyCode[b.keyCode] else { return nil }
            return (spec.legend, b.target.displayTitle, configuration.directModifier.chord(for: b.keyCode))
        }
    }

    func hasDirectConflict(with chord: ShortcutChord) -> String? {
        guard configuration.directTriggerEnabled else { return nil }
        for b in configuration.bindings where b.allowDirect && registeredDirectKeyCodes.contains(b.keyCode) {
            if configuration.directModifier.chord(for: b.keyCode) == chord {
                let keyName = KeycapLayout.byKeyCode[b.keyCode]?.legend ?? "\(b.keyCode)"
                return "键位直达（\(configuration.directModifier.symbolPrefix)\(keyName) → \(b.target.displayTitle)）"
            }
        }
        return nil
    }

    private func applyConfiguration(_ next: KeyLauncherConfiguration) {
        let clean = next.normalized()
        configuration = clean
        store.save(clean)
        syncDirectHotKeyRegistrations()
    }

    // MARK: - Differential Carbon Registration for Mode 2

    private func syncDirectHotKeyRegistrations() {
        let detected = KeyLauncherConflictChecker.detectDirectConflicts(
            configuration: configuration,
            reservedChords: reservedHotKeysProvider()
        )
        var finalConflicts = detected
        guard configuration.directTriggerEnabled else {
            unregisterAllDirectHotKeys()
            conflictsByKeyCode = [:]
            return
        }

        var desiredKeyCodes = Set<UInt16>()
        for binding in configuration.bindings where binding.allowDirect && finalConflicts[binding.keyCode] == nil {
            desiredKeyCodes.insert(binding.keyCode)
        }

        // 1. Unregister slots that were removed, disabled, conflicted, or whose modifier chord changed
        for (keyCode, existing) in slotByKeyCode {
            let nextChord = configuration.directModifier.chord(for: keyCode)
            if !desiredKeyCodes.contains(keyCode) || existing.chord != nextChord {
                registrar.unregister(id: existing.slotID)
                slotByKeyCode.removeValue(forKey: keyCode)
                keyCodeBySlot.removeValue(forKey: existing.slotID)
                heldSlots.remove(existing.slotID)
            }
        }

        // 2. Register only newly added or modifier-changed slots, preserving untouched Carbon slots
        var newlyRegistered = Set<UInt16>()
        for binding in configuration.bindings where binding.allowDirect {
            if finalConflicts[binding.keyCode] != nil {
                continue
            }
            if slotByKeyCode[binding.keyCode] != nil {
                newlyRegistered.insert(binding.keyCode)
                continue
            }
            let chord = configuration.directModifier.chord(for: binding.keyCode)
            let slotID = nextSlotID
            nextSlotID &+= 1
            let status = registrar.register(chord: chord, id: slotID)
            if status == noErr {
                slotByKeyCode[binding.keyCode] = (slotID, chord)
                keyCodeBySlot[slotID] = binding.keyCode
                newlyRegistered.insert(binding.keyCode)
            } else {
                finalConflicts[binding.keyCode] = "热键 \(chord.displayName) 已被系统或其他应用占用（状态码 \(status)）"
            }
        }
        registeredDirectKeyCodes = newlyRegistered
        conflictsByKeyCode = finalConflicts
    }

    private func unregisterAllDirectHotKeys() {
        for entry in slotByKeyCode.values {
            registrar.unregister(id: entry.slotID)
        }
        slotByKeyCode.removeAll()
        keyCodeBySlot.removeAll()
        heldSlots.removeAll()
        registeredDirectKeyCodes.removeAll()
    }

    func handleDirectSlotEvent(slotID: UInt32, isDown: Bool, timestamp: TimeInterval = 0) {
        guard let keyCode = keyCodeBySlot[slotID],
              let slotEntry = slotByKeyCode[keyCode] else {
            if !isDown { heldSlots.remove(slotID) }
            return
        }
        let consumed = routeRecording(slotEntry.chord, isDown, timestamp)
        if !isDown {
            heldSlots.remove(slotID)
            return
        }
        guard heldSlots.insert(slotID).inserted,
              !consumed,
              configuration.directTriggerEnabled,
              !recordingShortcutProvider(),
              !secureInputProvider(),
              let binding = binding(for: keyCode),
              binding.allowDirect else {
            return
        }
        if isPanelVisible {
            hidePanel(restorePreviousApp: false)
        }
        _ = executeBinding(binding, fromPanel: false)
    }

    // MARK: - Mode 1: Floating Keymap Panel Presentation & Single-Key Interception

    func togglePanel() {
        if isPanelVisible {
            hidePanel(restorePreviousApp: true)
        } else {
            showPanel()
        }
    }

    func showPanel() {
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousExternalApp = front
        }
        panelTransientNotice = nil
        panelController.presentCentered()
        isPanelVisible = true
    }

    func hidePanel(restorePreviousApp: Bool) {
        guard isPanelVisible else { return }
        panelController.dismiss()
        isPanelVisible = false
        panelTransientNotice = nil
        if restorePreviousApp,
           let prev = previousExternalApp,
           !prev.isTerminated {
            prev.activate()
        }
        previousExternalApp = nil
    }

    /// Consumes key events inside the floating KeyLauncher HUD so characters never leak into background apps.
    @discardableResult
    func handlePanelKeyDown(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        charactersIgnoringModifiers: String?,
        isRepeat: Bool
    ) -> Bool {
        let cleanMods = modifiers.intersection([.command, .control, .option, .shift])

        // Esc or Cmd+W closes the panel and restores previous focus
        if keyCode == 53 || (cleanMods == .command && charactersIgnoringModifiers?.lowercased() == "w") {
            hidePanel(restorePreviousApp: true)
            return true
        }

        // Ignore Command/Control/Option combinations unless they match the user's direct modifier chord
        if !cleanMods.subtracting([.shift]).isEmpty {
            if cleanMods == configuration.directModifier.modifierFlags,
               let hit = binding(for: keyCode) {
                if !isRepeat {
                    _ = executeBinding(hit, fromPanel: true)
                }
                return true
            }
            return false
        }

        guard KeycapLayout.allowedKeyCodes.contains(keyCode) else {
            return true
        }

        if isRepeat {
            // Long-pressing a bound key must never repeatedly launch or toggle!
            return true
        }

        guard let hit = binding(for: keyCode) else {
            if configuration.dismissPanelOnUnboundKey {
                hidePanel(restorePreviousApp: true)
            } else {
                let legend = KeycapLayout.byKeyCode[keyCode]?.legend ?? ""
                panelTransientNotice = "键位「\(legend)」尚未绑定应用或动作，可在工作台「键位直达」页点击键帽配置"
            }
            return true
        }

        _ = executeBinding(hit, fromPanel: true)
        return true
    }

    @discardableResult
    func executeBinding(_ binding: KeyLauncherBinding, fromPanel: Bool) -> Bool {
        switch appResolver(binding.target) {
        case .availableApplication(let url):
            if fromPanel {
                // Clear previousExternalApp before closing so we don't re-activate the old app over the newly launched app!
                previousExternalApp = nil
                hidePanel(restorePreviousApp: false)
            }
            let ok = appLauncher(url)
            if !ok {
                errorMessage = "无法打开应用：\(binding.target.displayTitle)"
            } else {
                errorMessage = nil
            }
            return ok

        case .missingApplication(_, let lastPath):
            let msg = "「\(binding.target.displayTitle)」已卸载或移动（\(lastPath)），请在工作台重新选择或清除绑定。"
            if fromPanel {
                panelTransientNotice = msg
            }
            errorMessage = msg
            return false

        case .builtinAction(let action):
            if fromPanel {
                // Actions like brightness / Night Shift / Clipboard paste benefit from restoring previous app focus first
                let restoreFocusFirst: Bool = {
                    switch action {
                    case .brightnessUp, .brightnessDown, .toggleNightShift, .clipboardHistory:
                        return true
                    default:
                        return false
                    }
                }()
                hidePanel(restorePreviousApp: restoreFocusFirst)
            }
            errorMessage = nil
            onTriggerBuiltinAction?(action)
            return true
        }
    }

    private static func liveOpenOrActivateApplication(_ url: URL) -> Bool {
        if let bundle = Bundle(url: url),
           let bundleID = bundle.bundleIdentifier,
           let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { !$0.isTerminated }) {
            if running.isHidden {
                running.unhide()
            }
            let activated = running.activate(options: [.activateAllWindows])
            if activated {
                // Still call NSWorkspace open if app has zero visible windows (e.g. Finder/Safari closed all windows)
                NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
                return true
            }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config, completionHandler: nil)
        return true
    }
}
