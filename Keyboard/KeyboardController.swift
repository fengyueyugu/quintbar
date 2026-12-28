import AppKit
import Combine

enum KeyboardInputSource: Equatable {
    case device(KeyboardDevice)
    case unmatched(sender: UInt64)
    case noSender
    case crossScreen
}

@MainActor final class KeyboardController: ObservableObject {
    static let preferenceKey = "keyboard.rules.v1"
    static let enabledKey = "keyboard.enabled"
    private static let testKey = "keyboard.testText"

    @Published private(set) var rules = KeyboardRules()
    @Published private(set) var devices: [KeyboardDevice] = []
    @Published private(set) var enabled: Bool
    @Published private(set) var running = false
    @Published private(set) var testingText: Bool
    @Published private(set) var didSendSample = false
    @Published private(set) var trusted = false
    @Published private(set) var saving = false
    @Published private(set) var masks: [UUID: String] = [:]
    @Published private(set) var needsText = Set<UUID>()
    @Published private(set) var lastScope: KeyboardScope?
    @Published private(set) var lastSource: KeyboardInputSource?
    @Published private(set) var invalidConfiguration = false
    @Published var issue: String?
    var onPlaybackIssue: ((String) -> Void)?

    private let defaults: UserDefaults
    private let vault: KeyboardVault
    private let monitor = KeyboardDevices()
    private var tap: KeyboardEventTap?
    private var observations: Set<AnyCancellable> = []
    private var started = false
    private var sleeping = false
    private var editing = false

    init(defaults: UserDefaults = .standard, vault: KeyboardVault = KeyboardVault(), devices: [KeyboardDevice] = []) {
        self.defaults = defaults
        self.vault = vault
        self.devices = devices
        enabled = defaults.bool(forKey: Self.enabledKey)
        testingText = defaults.bool(forKey: Self.testKey)
        if let data = defaults.data(forKey: Self.preferenceKey) {
            do {
                let loaded = try JSONDecoder().decode(KeyboardRules.self, from: data)
                try loaded.validate()
                rules = loaded
            } catch {
                invalidConfiguration = true
                enabled = false
            }
        }
    }

    func start(trusted: Bool) {
        guard !started else { return }
        self.trusted = trusted
        monitor.onChange = { [weak self] devices in
            guard let self, self.devices != devices else { return }
            self.devices = devices
            self.lastScope = nil
            self.lastSource = nil
            self.restart()
        }
        monitor.start()
        NotificationCenter.default.publisher(for: ShortcutRecorder.recordingDidChange)
            .sink { [weak self] note in
                self?.recordingChanged(note.object as? ShortcutCaptureTap)
            }.store(in: &observations)
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspace.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] _ in
                guard let self else { return }
                self.sleeping = name == NSWorkspace.willSleepNotification || name == NSWorkspace.sessionDidResignActiveNotification
                self.restart()
            }.store(in: &observations)
        }
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.tap?.cancelPlayback() }.store(in: &observations)
        started = true
        restart()
    }

    func stop() {
        started = false
        restart()
        observations.removeAll()
        monitor.stop()
        masks.removeAll()
    }

    func setTrusted(_ value: Bool) {
        guard trusted != value else { return }
        trusted = value
        restart()
    }

    func setEditing(_ value: Bool) {
        guard editing != value else { return }
        editing = value
        restart()
    }

    func setEnabled(_ value: Bool) {
        guard !invalidConfiguration else { return }
        enabled = value
        if !value {
            lastScope = nil
            lastSource = nil
        }
        defaults.set(value, forKey: Self.enabledKey)
        issue = nil
        restart()
    }

    func setTestingText(_ value: Bool) {
        guard value != testingText else { return }
        // Never switch silently from test strings to personal text on restart.
        if value { defaults.set(true, forKey: Self.testKey) }
        else { defaults.removeObject(forKey: Self.testKey) }
        testingText = value
        didSendSample = false
        issue = nil
        restart()
    }

    private func recordingChanged(_ recorder: ShortcutCaptureTap?) {
        if let tap, !editing {
            // Preserve held modifiers, including their originating keyboard.
            tap.setRecorder(recorder)
        } else if editing || recorder == nil {
            // The macro editor normally pauses input. Its shortcut field still
            // needs the user's simple mappings for the duration of recording.
            restart(recording: recorder)
        }
    }

    func restart() { restart(recording: nil) }

    private func restart(recording: ShortcutCaptureTap?) {
        tap?.stop()
        tap = nil
        running = false
        guard started, enabled, trusted, !sleeping else { return }
        var activeRules = rules
        if editing || ShortcutRecorder.isRecording {
            guard recording != nil else { return }
            activeRules.macros.removeAll()
        }
        guard activeRules.active else { return }
        let next = KeyboardEventTap(rules: activeRules, devices: devices, vault: vault,
                                    testingText: testingText) { [weak self] tap, notice in
            guard let self, self.tap === tap else { return }
            switch notice {
            case .unavailable:
                self.tap = nil
                self.running = false
            case .didSendText:
                self.didSendSample = self.testingText
                self.issue = nil
            case .missingText(let id):
                self.didSendSample = false
                self.needsText.insert(id)
                for step in self.rules.macros.first(where: { $0.id == id })?.textIDs ?? [] {
                    self.masks[step] = nil
                }
            case .issue(let message):
                self.didSendSample = false
                self.issue = message
                self.onPlaybackIssue?(message)
            case .source(let sender, let isRemote):
                if isRemote {
                    self.lastSource = .crossScreen
                    self.lastScope = .external
                } else if let device = self.devices.first(where: { $0.senders.contains(sender) }) {
                    self.lastSource = .device(device)
                    self.lastScope = device.scope
                } else if sender == 0 {
                    self.lastSource = .noSender
                    self.lastScope = .external
                } else {
                    self.lastSource = .unmatched(sender: sender)
                    self.lastScope = .external
                }
            }
        }
        if next.start() {
            next.setRecorder(recording)
            tap = next
            running = true
        }
    }

    func title(for scope: KeyboardScope) -> String {
        if scope.isAll { return "所有键盘" }
        if scope.isExternal { return "非内建键盘（外接与远端）" }
        guard let id = scope.deviceID else { return "所有键盘" }
        return devices.first { $0.id == id }?.displayName ?? rules.deviceNames[id] ?? "未连接的键盘"
    }

    func sourceMatches(_ source: KeyboardInputSource, scope: KeyboardScope) -> Bool {
        if scope.isAll { return true }
        if scope.isExternal {
            if case .device(let device) = source { return !device.isBuiltIn }
            return true
        }
        if case .device(let device) = source { return device.scope == scope }
        return false
    }

    func sourceDescription(_ source: KeyboardInputSource) -> String {
        switch source {
        case .device(let device):
            return device.displayName
        case .unmatched(let sender):
            return "未识别的外部/远端来源（0x\(String(sender, radix: 16))）"
        case .noSender:
            return "无来源标识（sender 0）"
        case .crossScreen:
            return "雷雳跨屏"
        }
    }

    func displaySourceDescription(_ source: KeyboardInputSource) -> String {
        switch source {
        case .device(let device):
            return device.displayName
        case .unmatched:
            return "未识别的外部或远端键盘"
        case .noSender:
            return "无设备来源信息"
        case .crossScreen:
            return "雷雳跨屏"
        }
    }

    var offline: [KeyboardScope] {
        rules.deviceIDs.subtracting(devices.map(\.id)).sorted().map { KeyboardScope(deviceID: $0) }
    }

    func locateMissingText() async {
        let snapshot = rules.macros
        let missing = await vault.missingRecords(in: snapshot)
        guard !Task.isCancelled, snapshot == rules.macros, !saving else { return }
        needsText.formUnion(missing)
    }

    func loadMasks(in scope: KeyboardScope) async {
        var results: [UUID: String] = [:]
        var missing = Set<UUID>()
        let snapshot = rules.macros
        for macro in snapshot where macro.scope == scope && !macro.textIDs.isEmpty {
            guard !Task.isCancelled else { return }
            do { results.merge(try await vault.previews(for: macro)) { _, newer in newer } }
            catch { missing.insert(macro.id) }
        }
        guard !Task.isCancelled, snapshot == rules.macros, !saving else { return }
        masks = results
        needsText.subtract(snapshot.filter { $0.scope == scope }.map(\.id))
        needsText.formUnion(missing)
    }

    private func validate(_ next: inout KeyboardRules) throws -> Data {
        guard !saving, !invalidConfiguration else { throw KeyboardIssue("键盘设置暂时不可写。") }
        try next.validate()
        let ids = next.deviceIDs
        next.deviceNames = next.deviceNames.filter { ids.contains($0.key) }
        for device in devices where ids.contains(device.id) { next.deviceNames[device.id] = device.displayName }
        return try JSONEncoder().encode(next)
    }

    private func commit(_ next: KeyboardRules, encoded: Data) {
        defaults.set(encoded, forKey: Self.preferenceKey)
        rules = next
        issue = nil
        restart()
    }

    private func change(_ update: (inout KeyboardRules) -> Void) throws {
        var next = rules
        update(&next)
        let data = try validate(&next)
        commit(next, encoded: data)
    }

    func swapOptionCommand(in scope: KeyboardScope) throws {
        try change { $0.swapOptionCommand(in: scope) }
    }

    func removeSwap(in scope: KeyboardScope) throws {
        try change { rules in
            rules.mappings.removeAll { map in
                map.scope == scope && KeyboardKeys.optionCommand.contains { $0.0 == map.from && $0.1 == map.to }
            }
        }
    }

    func save(_ mapping: KeyMapping, reverse: Bool = false) throws {
        try change { next in
            if let i = next.mappings.firstIndex(where: { $0.id == mapping.id }) { next.mappings[i] = mapping }
            else { next.mappings.append(mapping) }
            if reverse {
                next.mappings.append(KeyMapping(scope: mapping.scope, from: mapping.to, to: mapping.from))
            }
        }
    }

    func remove(_ mapping: KeyMapping) throws {
        try change { $0.mappings.removeAll { $0.id == mapping.id } }
    }

    func setEnabled(_ enabled: Bool, for macro: KeyboardMacro) throws {
        try change { next in
            if let i = next.macros.firstIndex(where: { $0.id == macro.id }) { next.macros[i].enabled = enabled }
        }
    }

    func save(_ macro: KeyboardMacro, drafts: [UUID: String]) async throws {
        var next = rules
        let original = next.macros.first { $0.id == macro.id }
        if let i = next.macros.firstIndex(where: { $0.id == macro.id }) { next.macros[i] = macro }
        else { next.macros.append(macro) }
        let data = try validate(&next)
        saving = true
        defer { saving = false }
        let updated = try await vault.save(macro, replacing: original, drafts: drafts)
        needsText.remove(macro.id)
        for id in original?.textIDs ?? [] { masks[id] = nil }
        masks.merge(updated) { _, fresh in fresh }
        commit(next, encoded: data)
    }

    func remove(_ macro: KeyboardMacro) async throws {
        var next = rules
        guard let current = next.macros.first(where: { $0.id == macro.id }) else { return }
        next.macros.removeAll { $0.id == macro.id }
        let data = try validate(&next)
        saving = true
        defer { saving = false }
        tap?.cancelPlayback()
        try await vault.remove(current)
        needsText.remove(current.id)
        for id in current.textIDs { masks[id] = nil }
        commit(next, encoded: data)
    }
}
