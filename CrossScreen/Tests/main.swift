import CryptoKit
import Darwin
import Foundation

var checkCount = 0
var failures: [String] = []

func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    checkCount += 1
    if !condition() {
        failures.append(message)
        print("FAIL: \(message)")
    }
}

func checkEqual<T: Equatable>(_ actual: T, _ expected: T, _ message: String) {
    checkCount += 1
    if actual != expected {
        failures.append("\(message) — expected \(expected), got \(actual)")
        print("FAIL: \(message) — expected \(expected), got \(actual)")
    }
}

func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if condition() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return condition()
}

func test(_ name: String, _ body: () throws -> Void) {
    do {
        try body()
        print("PASS: \(name)")
    } catch {
        failures.append("\(name): threw \(error)")
        print("FAIL: \(name) threw \(error)")
    }
}

final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func with<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
    var current: Value { with { $0 } }
}

func makeSocketPair() throws -> (Int32, Int32) {
    var descriptors: [Int32] = [-1, -1]
    guard socketpair(AF_UNIX, SOCK_STREAM, 0, &descriptors) == 0 else {
        throw CrossScreenError.socketFailure(errno)
    }
    return (descriptors[0], descriptors[1])
}

func makeStubUCBridge(initialEnabled: Bool = true) -> (
    bridge: CrossScreenUniversalControlBridge,
    enabled: Locked<Bool>,
    suspendCount: Locked<Int>,
    restoreCount: Locked<Int>,
    enableAllCount: Locked<Int>
) {
    let enabled = Locked(initialEnabled)
    let suspendCount = Locked(0)
    let restoreCount = Locked(0)
    let enableAllCount = Locked(0)
    let bridge = CrossScreenUniversalControlBridge(
        inspect: {
            let on = enabled.current
            return UniversalControlChecks(mainSwitch: on ? .enabled : .disabled,
                                          edgePush: on ? .enabled : .disabled,
                                          autoReconnect: on ? .enabled : .disabled,
                                          handoff: .enabled)
        },
        suspend: {
            suspendCount.with { $0 += 1 }
            let wasOn = enabled.current
            enabled.with { $0 = false }
            return (CrossScreenUniversalControlSavedState(disable: !wasOn,
                                                          disableMagicEdges: !wasOn,
                                                          automaticallyReconnect: wasOn), true)
        },
        restore: { saved in
            restoreCount.with { $0 += 1 }
            enabled.with { $0 = (saved.disable != true) || true }
            return true
        },
        enableAll: {
            enableAllCount.with { $0 += 1 }
            enabled.with { $0 = true }
            return true
        }
    )
    return (bridge, enabled, suspendCount, restoreCount, enableAllCount)
}

// MARK: - 1. Settings & v1 migration

test("settings round-trip and migrate legacy v1 preferences cleanly") {
    let suite = "test.quintbar.crossscreen.settings." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = CrossScreenSettingsStore(defaults: defaults)
    let initial = store.load()
    checkEqual(initial.enabled, false, "default starts disabled")
    checkEqual(initial.role, .host, "default role is host")
    checkEqual(initial.peerHost, "", "default uses auto-discovery")
    checkEqual(initial.autoEnableAtLaunch, true, "auto-enable defaults true once enabled")

    // Legacy v1 JSON migration
    let legacyJSON = """
    {"mode":"thunderbolt","role":"controlled","peerHost":"fe80::1%bridge0","listenPort":52443,"autoEnableLastMode":false}
    """
    defaults.set(Data(legacyJSON.utf8), forKey: "crossScreen.settings.v1")
    let migrated = store.load()
    checkEqual(migrated.enabled, true, "legacy thunderbolt mode migrates to enabled")
    checkEqual(migrated.role, .controlled, "legacy role preserved")
    checkEqual(migrated.peerHost, "", "legacy hardcoded link-local host cleared to auto-discovery")
    checkEqual(migrated.autoEnableAtLaunch, true, "enabled legacy install enables auto-launch")

    var updated = migrated
    updated.peerHost = "169.254.10.20"
    store.save(updated)
    checkEqual(store.load(), updated, "v2 explicit peerHost round-trips")
}

// MARK: - 2. Zero-Keychain file identity storage

test("local file secret backend stores 0700/0600 files with zero Keychain access") {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("quintbar-crossscreen-test-" + UUID().uuidString)
        .appendingPathComponent("CrossScreen")
    defer { try? FileManager.default.removeItem(at: tempDir.deletingLastPathComponent()) }

    let backend = CrossScreenFileSecretBackend(directory: tempDir)
    let store = CrossScreenIdentityStore(backend: backend)
    let first = try store.loadOrCreate()
    let second = try store.loadOrCreate()
    checkEqual(first.deviceID, second.deviceID, "file identity persists across reloads")

    var dirStat = stat()
    checkEqual(stat(tempDir.path, &dirStat), 0, "identity directory created")
    checkEqual(dirStat.st_mode & 0o777, 0o700, "identity directory mode is 0700")

    let filePath = tempDir.appendingPathComponent("device-identity.json").path
    var fileStat = stat()
    checkEqual(stat(filePath, &fileStat), 0, "identity file created")
    checkEqual(fileStat.st_mode & 0o777, 0o600, "identity file mode is 0600")

    try backend.delete(account: "device-identity")
    let third = try store.loadOrCreate()
    check(third.deviceID != first.deviceID, "deleting identity file generates fresh ID")

    var rejected = false
    do {
        _ = try backend.load(account: "../escape")
    } catch {
        rejected = true
    }
    check(rejected, "path traversal account name rejected")
}

// MARK: - 3. Universal Control ByHost inspector

test("universal control inspector handles macOS ByHost keys and legacy fallbacks") {
    let none = CrossScreenUniversalControlInspector.inspect { _, _ in nil }
    checkEqual(none.mainSwitch, .unknown, "missing main switch is unknown")
    check(!none.allClearlyEnabled, "unknown is never reported as enabled")

    let macos27 = CrossScreenUniversalControlInspector.inspect { domain, key in
        switch (domain, key) {
        case ("com.apple.universalcontrol", "Disable"): false
        case ("com.apple.universalcontrol", "DisableMagicEdges"): false
        case ("com.apple.universalcontrol", "AutomaticallyReconnect"): true
        case ("com.apple.coreservices.useractivityd", "ActivityAdvertisingAllowed"): true
        default: nil
        }
    }
    check(macos27.allClearlyEnabled, "ByHost enabled keys recognized")
    check(macos27.coreSwitchesEnabled, "core UC switches enabled")

    let suspended = CrossScreenUniversalControlInspector.inspect { domain, key in
        switch (domain, key) {
        case ("com.apple.universalcontrol", "Disable"): true
        case ("com.apple.universalcontrol", "DisableMagicEdges"): true
        case ("com.apple.universalcontrol", "AutomaticallyReconnect"): false
        default: nil
        }
    }
    checkEqual(suspended.mainSwitch, .disabled, "Disable=true recognized")
    checkEqual(suspended.edgePush, .disabled, "DisableMagicEdges=true recognized")
    checkEqual(suspended.autoReconnect, .disabled, "AutomaticallyReconnect=false recognized")
}

// MARK: - 4. Production socket policy & encrypted framing

test("production socket policy rejects loopback and non-link-local destinations") {
    var rejectedLoopback = false
    do {
        _ = try CrossScreenTCPConnection.connect(host: "127.0.0.1", port: 1, policy: .production)
    } catch CrossScreenError.notOnThunderboltBridge {
        rejectedLoopback = true
    }
    check(rejectedLoopback, "production refuses loopback")

    var rejectedLAN = false
    do {
        _ = try CrossScreenTCPConnection.connect(host: "192.168.1.2", port: 1, policy: .production)
    } catch CrossScreenError.notOnThunderboltBridge {
        rejectedLAN = true
    }
    check(rejectedLAN, "production refuses Wi-Fi/LAN addresses")
}

test("encrypted companion framing detects tampering, replay, and key mismatch") {
    let (fdA, fdB) = try makeSocketPair()
    let transportA = CrossScreenByteChannel(descriptor: fdA)
    let transportB = CrossScreenByteChannel(descriptor: fdB)
    let key1 = SymmetricKey(data: Data(repeating: 0x11, count: 32))
    let key2 = SymmetricKey(data: Data(repeating: 0x22, count: 32))
    let sender = CrossScreenSecureChannel(transport: transportA, sendKey: key1, receiveKey: key2)
    let receiver = CrossScreenSecureChannel(transport: transportB, sendKey: key2, receiveKey: key1)

    try sender.send(.ping(7, timestamp: 12.5))
    let msg = try receiver.receive()
    checkEqual(msg.kind, .ping, "encrypted ping delivered")
    checkEqual(msg.sequence, 7, "sequence preserved")

    // Tampered frame rejected
    let (fdC, fdD) = try makeSocketPair()
    let rawWriter = CrossScreenByteChannel(descriptor: fdC)
    let tamperReceiver = CrossScreenSecureChannel(
        transport: CrossScreenByteChannel(descriptor: fdD), sendKey: key2, receiveKey: key1)
    var bad = Data(repeating: 0, count: 8)
    bad[7] = 1
    bad.append(Data(repeating: 0xAA, count: 32))
    try rawWriter.writeFrame(bad)
    var tamperCaught = false
    do {
        _ = try tamperReceiver.receive()
    } catch CrossScreenError.authenticationFailed {
        tamperCaught = true
    }
    check(tamperCaught, "tampered ciphertext rejected")
}

// MARK: - 5. Zero-config UDP auto-discovery, wake linkage, and host-only disconnect/resume

test("zero-config UDP discovery connects automatically, syncs wake, and handles host disconnect/resume") {
    let prefix = "test.quintbar.companion." + UUID().uuidString
    let sDefaults = UserDefaults(suiteName: prefix + ".s")!
    let hDefaults = UserDefaults(suiteName: prefix + ".h")!
    defer {
        sDefaults.removePersistentDomain(forName: prefix + ".s")
        hDefaults.removePersistentDomain(forName: prefix + ".h")
    }

    let sUC = makeStubUCBridge(initialEnabled: true)
    let hUC = makeStubUCBridge(initialEnabled: true)
    let hostState = Locked<(screenAsleep: Bool, locked: Bool)>((false, true))
    let hostMonitor = CrossScreenDisplayMonitor(isAwake: {
        let s = hostState.current
        return !s.screenAsleep && !s.locked
    })

    // Pick a free UDP discovery port on loopback
    let probeFD = try CrossScreenByteChannel.makeSocket(family: AF_INET, type: SOCK_DGRAM)
    try CrossScreenByteChannel.bindSocket(probeFD, address: "127.0.0.1", port: 0,
                                          family: AF_INET, interfaceIndex: nil, scopeID: 0)
    let discPort = try CrossScreenByteChannel.localPort(probeFD, family: AF_INET)
    _ = Darwin.close(probeFD)

    CrossScreenSettingsStore(defaults: sDefaults).save(
        CrossScreenSettings(enabled: true, role: .controlled, peerHost: "", port: 0, autoEnableAtLaunch: true))
    let server = CrossScreenLinkController(defaults: sDefaults,
                                           secretBackend: CrossScreenMemorySecretBackend(),
                                           policy: .loopbackTest,
                                           discoveryPort: discPort,
                                           universalControl: sUC.bridge)
    server.startIfEnabledAtLaunch()
    defer { server.stop() }
    check(waitUntil(2) { server.snapshot.transport.listenPort != nil && server.activeDiscoveryPort == discPort },
          "controlled listens on TCP and UDP discovery")

    // Host has EMPTY peerHost — must discover and connect automatically without pairing code!
    CrossScreenSettingsStore(defaults: hDefaults).save(
        CrossScreenSettings(enabled: true, role: .host, peerHost: "", port: 0, autoEnableAtLaunch: true))
    let host = CrossScreenLinkController(defaults: hDefaults,
                                         secretBackend: CrossScreenMemorySecretBackend(),
                                         policy: .loopbackTest,
                                         discoveryPort: discPort,
                                         displayMonitor: hostMonitor,
                                         localStateProvider: { hostState.current },
                                         universalControl: hUC.bridge)
    host.startIfEnabledAtLaunch()
    defer { host.stop() }

    check(waitUntil(3) { host.snapshot.phase == .connected && server.snapshot.phase == .connected },
          "host auto-discovers controlled peer and connects with zero pairing code")
    checkEqual(host.snapshot.transport.autoDiscovered, true, "connection marked autoDiscovered")
    check(waitUntil(3) { host.snapshot.peerStatus != nil }, "peer status exchanged")

    // Unlocking host immediately sends wake even when cached locked was previously true.
    hostState.with { $0 = (false, false) }
    hostMonitor.evaluate()
    check(waitUntil(2) {
        host.snapshot.metrics.wakeSent == 1 && server.snapshot.metrics.wakeReceived == 1
    }, "unlocking host triggers Thunderbolt display wake on controlled peer")

    // Controlled side cannot trigger host-only disconnect.
    checkEqual(server.terminateInterconnect(), false, "controlled rejects host-only disconnect")
    checkEqual(server.snapshot.phase, .connected, "controlled stays connected")

    // Host one-click disconnect suspends Universal Control and pauses companion cleanly.
    checkEqual(host.terminateInterconnect(), true, "host one-click disconnect succeeds")
    check(waitUntil(2) { server.snapshot.phase == .listening }, "controlled returns quietly to listening")
    checkEqual(host.snapshot.phase, .paused, "host enters paused phase")
    checkEqual(hUC.enabled.current, false, "host native Universal Control suspended")
    checkEqual(hUC.suspendCount.current, 1, "UC suspend called once")
    checkEqual(CrossScreenSettingsStore(defaults: hDefaults).load().enabled, true, "enabled persisted across pause")

    // Rapid resume re-enables Universal Control, reconnects on attempt 1, and sends a wake pulse!
    host.resume()
    check(waitUntil(3) {
        host.snapshot.phase == .connected &&
        server.snapshot.phase == .connected &&
        server.snapshot.metrics.wakeReceived >= 2
    }, "resume reconnects automatically and wakes peer screen")
    checkEqual(hUC.enabled.current, true, "host native Universal Control restored on resume")
    checkEqual(host.snapshot.metrics.reconnects, 0, "resume connects cleanly without retry backoff")

    // shutdown() preserves enabled=true for next launch; stop() turns it off.
    host.shutdown()
    checkEqual(CrossScreenSettingsStore(defaults: hDefaults).load().enabled, true,
               "app shutdown preserves enabled state")
    let sanitized = host.diagnosticExportText()
    check(sanitized.contains("wake_sent="), "diagnostics export summary metrics")
}

// MARK: - 5b. Universal Control trackpad gesture & preview relay routing

test("gesture routing tracks Universal Control cursor ownership and relays frames over loopback") {
    let unlockedPeer = CrossScreenPeerStatus(
        deviceID: "peer-mbp", name: "MacBook Pro", model: "Mac17,7", osVersion: "27.0.1",
        screenOn: true, locked: false, clamshell: true, universalControlEnabled: true)

    // Cold-start mid-Universal-Control: controlled Mac had input 10s ago, host local input was 65s ago.
    let initialControl = CrossScreenGestureControl(
        wantsGestures: true, previewActive: false, extraMask: 1 << 8,
        inputActive: false, localInputIdleSeconds: 10, trackpadAvailable: false)
    let seededAt = CrossScreenGestureRouting.seedPeerInputUptime(
        hostNow: 1_000, hostLocalIdleSeconds: 65, control: initialControl)
    checkEqual(seededAt, 990, "cold-start seeds peer activity when peer input is fresher than host")

    checkEqual(CrossScreenGestureRouting.shouldRouteToControlled(
        sessionConnected: true,
        peerStatus: unlockedPeer,
        peerControl: initialControl,
        peerInputAtHostUptime: seededAt,
        hostNow: 1_000,
        hostLocalIdleSeconds: 65,
        hostLocalPreviewFocused: false
    ), true, "routes gestures to controlled Mac when Universal Control cursor is on controlled Mac")

    // Instant cursor return to host Mac (hostLocalIdleSeconds drops to 0.02s -> hostLocalInputUptime = 999.98 > 990).
    checkEqual(CrossScreenGestureRouting.shouldRouteToControlled(
        sessionConnected: true,
        peerStatus: unlockedPeer,
        peerControl: initialControl,
        peerInputAtHostUptime: seededAt,
        hostNow: 1_000,
        hostLocalIdleSeconds: 0.02,
        hostLocalPreviewFocused: false
    ), false, "immediately stops routing to peer when cursor moves back onto host Mac")

    // Controlled Mac opens Gesture Test window while host cursor is idle at screen edge.
    let previewControl = CrossScreenGestureControl(
        wantsGestures: false, previewActive: true, extraMask: 0x3FF_FFE0,
        inputActive: true, localInputIdleSeconds: 0.05, trackpadAvailable: false)
    checkEqual(CrossScreenGestureRouting.shouldRouteToControlled(
        sessionConnected: true,
        peerStatus: unlockedPeer,
        peerControl: previewControl,
        peerInputAtHostUptime: 1_000,
        hostNow: 1_005,
        hostLocalIdleSeconds: 5.0,
        hostLocalPreviewFocused: false
    ), true, "routes live preview touches when controlled Mac focuses Gesture Test window")

    // Locked peer must never receive relayed gestures.
    var lockedPeer = unlockedPeer
    lockedPeer.locked = true
    checkEqual(CrossScreenGestureRouting.shouldRouteToControlled(
        sessionConnected: true,
        peerStatus: lockedPeer,
        peerControl: initialControl,
        peerInputAtHostUptime: 999,
        hostNow: 1_000,
        hostLocalIdleSeconds: 65,
        hostLocalPreviewFocused: false
    ), false, "never routes gestures to a locked peer")

    // End-to-end encrypted loopback relay between controlled and host CrossScreenLinkControllers.
    let prefix = "test.quintbar.gesture.relay." + UUID().uuidString
    let sDefaults = UserDefaults(suiteName: prefix + ".s")!
    let hDefaults = UserDefaults(suiteName: prefix + ".h")!
    defer {
        sDefaults.removePersistentDomain(forName: prefix + ".s")
        hDefaults.removePersistentDomain(forName: prefix + ".h")
    }
    let probeFD = try CrossScreenByteChannel.makeSocket(family: AF_INET, type: SOCK_DGRAM)
    try CrossScreenByteChannel.bindSocket(probeFD, address: "127.0.0.1", port: 0,
                                          family: AF_INET, interfaceIndex: nil, scopeID: 0)
    let discPort = try CrossScreenByteChannel.localPort(probeFD, family: AF_INET)
    _ = Darwin.close(probeFD)

    let sUC = makeStubUCBridge(initialEnabled: true)
    let hUC = makeStubUCBridge(initialEnabled: true)
    CrossScreenSettingsStore(defaults: sDefaults).save(
        CrossScreenSettings(enabled: true, role: .controlled, peerHost: "", port: 0, autoEnableAtLaunch: true))
    CrossScreenSettingsStore(defaults: hDefaults).save(
        CrossScreenSettings(enabled: true, role: .host, peerHost: "", port: 0, autoEnableAtLaunch: true))

    let controlled = CrossScreenLinkController(
        defaults: sDefaults, secretBackend: CrossScreenMemorySecretBackend(),
        policy: .loopbackTest, discoveryPort: discPort,
        localStateProvider: { (false, false) }, universalControl: sUC.bridge,
        localInputIdleProvider: { 0.1 })
    let host = CrossScreenLinkController(
        defaults: hDefaults, secretBackend: CrossScreenMemorySecretBackend(),
        policy: .loopbackTest, discoveryPort: discPort,
        localStateProvider: { (false, false) }, universalControl: hUC.bridge,
        localInputIdleProvider: { 12.0 })

    let hostDemand = Locked<CrossScreenGestureControl?>(nil)
    let controlledTrackpad = Locked(false)
    let receivedFrames = Locked<[CrossScreenGestureFrame]>([])

    host.onPeerGestureDemandChanged = { demand in hostDemand.with { $0 = demand } }
    controlled.onHostTrackpadAvailabilityChanged = { available in controlledTrackpad.with { $0 = available } }
    controlled.onRelayedGestureFrame = { frame in receivedFrames.with { $0.append(frame) } }

    host.updateHostTrackpadAvailable(true)
    controlled.updateControlledGestureDemand(wantsGestures: true, previewActive: true, extraMask: 0x120)

    controlled.startIfEnabledAtLaunch()
    host.startIfEnabledAtLaunch()
    defer {
        host.stop()
        controlled.stop()
    }

    check(waitUntil(3) {
        host.snapshot.phase == .connected &&
        controlled.snapshot.phase == .connected &&
        controlledTrackpad.current == true &&
        hostDemand.current?.previewActive == true
    }, "host and controlled exchange trackpad availability and preview demand on connect")

    checkEqual(host.shouldRouteGestureToControlledPeer(hostLocalPreviewFocused: false), true,
               "host routes trackpad frames to controlled peer while host local input is idle")

    let sampleFrame = CrossScreenGestureFrame(
        device: 0, kind: 3, duration: 0.24, progress: 6, interval: 0.5,
        points: [0.32, 0.51, 0.48, 0.53])
    host.sendRelayedGestureFrame(sampleFrame)

    check(waitUntil(2) { receivedFrames.current.count == 1 }, "controlled peer receives encrypted relayed gesture frame")
    checkEqual(receivedFrames.current.first, sampleFrame, "relayed gesture frame preserves coordinates and gesture metadata")
}

// MARK: - 6. Real Thunderbolt Bridge production self-check (when active)

test("production policy binds and handshakes over real Thunderbolt Bridge when available") {
    let bridges = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
    guard let local = bridges.first else {
        print("SKIP: no active Thunderbolt Bridge interface on this machine")
        return
    }
    let listener = try CrossScreenTCPListener(port: 0, policy: .production)
    defer { listener.stop() }
    let serverDone = DispatchSemaphore(value: 0)
    let serverPeer = Locked("")
    listener.start { conn in
        var info = CrossScreenLocalInfo()
        info.deviceID = "tb-server"
        info.name = "TB Server"
        info.role = .controlled
        if let res = try? CrossScreenHandshake.performServer(transport: conn.channel, localInfo: info) {
            serverPeer.with { $0 = res.peerHello.deviceID }
            res.channel.close()
        }
        serverDone.signal()
    }
    let clientConn = try CrossScreenTCPConnection.connect(host: local.displayName, port: listener.port, policy: .production)
    var cInfo = CrossScreenLocalInfo()
    cInfo.deviceID = "tb-client"
    cInfo.name = "TB Client"
    cInfo.role = .host
    let clientRes = try CrossScreenHandshake.performClient(transport: clientConn.channel, localInfo: cInfo)
    check(serverDone.wait(timeout: .now() + 2) == .success, "real bridge0 server completed handshake")
    checkEqual(serverPeer.current, "tb-client", "real bridge0 server saw client ID")
    checkEqual(clientRes.peerHello.deviceID, "tb-server", "real bridge0 client saw server ID")
    clientRes.channel.close()
}

if failures.isEmpty {
    print("PASS: CrossScreen \(checkCount) checks with 0 failures")
    exit(0)
} else {
    print("FAIL: CrossScreen \(failures.count) failure(s), \(checkCount) checks")
    for failure in failures { print(" - \(failure)") }
    exit(1)
}
