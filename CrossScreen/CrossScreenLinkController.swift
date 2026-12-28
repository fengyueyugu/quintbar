import AppKit
import Combine
import Foundation

/// Lightweight companion controller for Apple Universal Control:
/// 1. Dual-end BLE pulse + continuous scan keep-alive (prevents 45s `Device Lost` drops);
/// 2. Zero-config Thunderbolt Bridge (`bridge0`) discovery + display wake linkage;
/// 3. Host-only one-click disconnect / reconnect of native macOS Universal Control;
/// 4. Local `0700`/`0600` file identity (zero Keychain prompts on reinstall/upgrade).
final class CrossScreenLinkController: NSObject, ObservableObject, @unchecked Sendable {
    @Published private(set) var snapshot = CrossScreenSnapshot()
    let diagnostics = CrossScreenDiagnostics()
    let metrics = CrossScreenMetrics()

    private let settingsStore: CrossScreenSettingsStore
    @Published private(set) var settings: CrossScreenSettings
    private let defaults: UserDefaults
    private let identityStore: CrossScreenIdentityStore
    private let policy: CrossScreenSocketPolicy
    private let discoveryPort: UInt16
    private var identity: CrossScreenIdentity?

    private let handlerQueue = DispatchQueue(label: "local.quintbar.crossscreen.coordinator",
                                             qos: .userInitiated, attributes: .concurrent)
    private let slotLock = NSLock()
    private var slotBusy = false
    private var pendingIncomingHandshakes = 0
    private var generation: UInt64 = 0

    private var session: CrossScreenSession?
    private var listener: CrossScreenTCPListener?
    private var discovery: CrossScreenThunderboltDiscovery?
    private(set) var activeDiscoveryPort: UInt16 = 0
    private var discoveredPeer: CrossScreenDiscoveredPeer?
    private var listenerRetryWorkItem: DispatchWorkItem?
    private var listenerRetryLogged = false
    private var reconnectWorkItem: DispatchWorkItem?
    private var reconnectAttempt = 0
    private var statusTimer: Timer?
    private var lastSentStatus: CrossScreenPeerStatus?
    private var paused = false

    private let ble: CrossScreenBLEKeepAlive
    private let displayMonitor: CrossScreenDisplayMonitor
    private let localStateProvider: () -> (screenAsleep: Bool, locked: Bool)
    private let localInputIdleProvider: () -> Double
    private let universalControl: CrossScreenUniversalControlBridge
    private let savedUniversalControlKey = "crossScreen.savedUniversalControl.v1"
    private let wakeTTL: TimeInterval = 60
    private var pendingWakeAt: Date?

    // Cross-screen trackpad gesture & live preview relay (host trackpad -> controlled Mac under Universal Control)
    var onPeerGestureDemandChanged: ((CrossScreenGestureControl?) -> Void)?
    var onHostTrackpadAvailabilityChanged: ((Bool) -> Void)?
    var onRelayedGestureFrame: ((CrossScreenGestureFrame) -> Void)?

    private let gestureSendQueue = DispatchQueue(label: "local.quintbar.crossscreen.gesture-send", qos: .userInteractive)
    private let previewFrameLock = NSLock()
    private var previewSendInFlight = false
    private var hostTrackpadAvailable = false
    private var controlledGestureDemand = CrossScreenGestureControl()
    private var peerGestureControl: CrossScreenGestureControl?
    private var peerInputAtHostUptime: Double?
    private var globalPointerMonitor: Any?
    private var localPointerMonitor: Any?
    private var lastControlledInputPingAt: Double = -Double.infinity

    init(defaults: UserDefaults = .standard,
         secretBackend: CrossScreenSecretBackend? = nil,
         policy: CrossScreenSocketPolicy = .production,
         discoveryPort: UInt16 = CrossScreenProtocolConstants.discoveryPort,
         displayMonitor: CrossScreenDisplayMonitor? = nil,
         localStateProvider: (() -> (screenAsleep: Bool, locked: Bool))? = nil,
         universalControl: CrossScreenUniversalControlBridge = .live,
         localInputIdleProvider: (() -> Double)? = nil) {
        self.identityStore = CrossScreenIdentityStore(backend: secretBackend ?? CrossScreenFileSecretBackend())
        self.settingsStore = CrossScreenSettingsStore(defaults: defaults)
        self.settings = settingsStore.load()
        self.defaults = defaults
        self.policy = policy
        self.discoveryPort = discoveryPort
        self.universalControl = universalControl
        self.localInputIdleProvider = localInputIdleProvider ?? {
            CrossScreenRuntimeInspector.minLocalInputIdleSeconds()
        }
        let stateProvider = localStateProvider ?? {
            (CrossScreenRuntimeInspector.isScreenAsleep(), CrossScreenRuntimeInspector.isLocked())
        }
        self.localStateProvider = stateProvider
        self.displayMonitor = displayMonitor ?? CrossScreenDisplayMonitor(isAwake: {
            let state = stateProvider()
            return !state.screenAsleep && !state.locked
        })
        self.ble = CrossScreenBLEKeepAlive()
        super.init()
        self.snapshot.enabled = false
        self.snapshot.role = settings.role
        self.snapshot.universalControl = universalControl.inspect()
        configureCallbacks()
    }

    private func configureCallbacks() {
        ble.onChange = { [weak self] bluetooth in
            self?.snapshot.bluetooth = bluetooth
        }
        displayMonitor.onBecameActive = { [weak self] in
            self?.sendWakeToPeer()
        }
    }

    func startIfEnabledAtLaunch() {
        guard settings.autoEnableAtLaunch, settings.enabled else {
            snapshot.enabled = false
            snapshot.phase = .off
            snapshot.statusText = "已关闭"
            snapshot.universalControl = universalControl.inspect()
            return
        }
        setEnabled(true)
    }

    func refreshStatus() {
        snapshot.bluetooth = ble.snapshotNow()
        snapshot.universalControl = universalControl.inspect()
        if let identity {
            snapshot.local = currentLocalInfo(identity: identity, role: settings.role)
        } else {
            snapshot.local.addresses = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true).map(\.displayName)
            let state = localStateProvider()
            snapshot.local.screenOn = !state.screenAsleep
            snapshot.local.locked = state.locked
            snapshot.local.clamshell = CrossScreenRuntimeInspector.isClamshellClosed()
        }
        snapshot.metrics = metrics.snapshot()
    }

    func setEnabled(_ enabled: Bool) {
        if enabled {
            if !settings.enabled {
                settings.enabled = true
                settingsStore.save(settings)
            }
            startCompanion()
        } else {
            stop()
        }
    }

    func setRole(_ role: CrossScreenRole) {
        guard settings.role != role else { return }
        settings.role = role
        settingsStore.save(settings)
        snapshot.role = role
        if snapshot.enabled {
            startCompanion()
        }
    }

    func setAutoEnableAtLaunch(_ autoEnable: Bool) {
        settings.autoEnableAtLaunch = autoEnable
        settingsStore.save(settings)
    }

    func setPeerHostOverride(_ rawHost: String, port: UInt16? = nil) {
        settings.peerHost = String(rawHost.trimmingCharacters(in: .whitespacesAndNewlines).prefix(128))
        if let port, port > 0 { settings.port = port }
        settingsStore.save(settings)
        if snapshot.enabled && !paused && settings.role == .host {
            generation &+= 1
            reconnectWorkItem?.cancel()
            reconnectWorkItem = nil
            session?.close()
            session = nil
            releaseSlot()
            reconnectAttempt = 0
            startHostDiscoveryAndConnect()
        }
    }

    @discardableResult
    func enableSystemUniversalControl() -> Bool {
        let ok = universalControl.enableAll()
        defaults.removeObject(forKey: savedUniversalControlKey)
        snapshot.universalControl = universalControl.inspect()
        snapshot.needsUniversalControlReview = !ok
        if ok {
            snapshot.errorText = nil
            diagnostics.log("universal_control", "enabled_all")
        } else {
            snapshot.errorText = "未能直接写入通用控制设置，请点击打开系统显示器设置开启。"
        }
        return ok
    }

    private func startCompanion() {
        restoreUniversalControlIfSaved()
        stopAllServices(keepEnabled: true)
        paused = false
        snapshot.enabled = true
        snapshot.paused = false
        snapshot.role = settings.role
        snapshot.errorText = nil
        snapshot.leaveDeskNotice = nil
        snapshot.needsUniversalControlReview = false
        snapshot.universalControl = universalControl.inspect()

        do {
            identity = try identityStore.loadOrCreate()
        } catch {
            snapshot.phase = .failed
            snapshot.statusText = "无法初始化本地标识"
            snapshot.errorText = error.localizedDescription
            return
        }
        guard let identity else { return }
        snapshot.local = currentLocalInfo(identity: identity, role: settings.role)

        // 1. Always run BLE keep-alive on both ends while enabled.
        if policy.requireThunderbolt {
            ble.start()
            snapshot.bluetooth = ble.snapshotNow()
            diagnostics.log("ble", "started")
        }

        // 2. Always monitor local wake/unlock so either end can wake the peer over Thunderbolt.
        displayMonitor.start()

        // 3. Start Thunderbolt Bridge companion (controlled listens + beacons; host auto-discovers + connects).
        if settings.role == .controlled {
            startControlledServices()
        } else {
            startHostDiscoveryAndConnect()
        }
    }

    func stop() {
        restoreUniversalControlIfSaved()
        settings.enabled = false
        settingsStore.save(settings)
        stopAllServices(keepEnabled: false)
        paused = false
        snapshot.enabled = false
        snapshot.paused = false
        snapshot.phase = .off
        snapshot.statusText = "已关闭"
        snapshot.leaveDeskNotice = nil
        snapshot.needsUniversalControlReview = false
    }

    /// Stops runtime services on app quit/upgrade without clearing `settings.enabled`.
    func shutdown() {
        stopAllServices(keepEnabled: false)
        snapshot.enabled = false
        snapshot.phase = .off
        snapshot.statusText = "已关闭"
    }

    /// Host-only one-click disconnect before taking the MacBook to another room.
    /// Suspends native macOS Universal Control via ByHost + Darwin notification,
    /// pauses BLE keep-alive, and closes the Thunderbolt companion session cleanly.
    @discardableResult
    func terminateInterconnect(universalControlChecks: UniversalControlChecks? = nil) -> Bool {
        guard snapshot.role == .host else {
            snapshot.errorText = "一键断开仅可在主控端操作。"
            return false
        }
        guard snapshot.enabled else { return false }
        snapshot.errorText = nil
        generation &+= 1
        paused = true
        snapshot.paused = true
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pendingWakeAt = nil
        statusTimer?.invalidate()
        statusTimer = nil
        discovery?.stop()
        discovery = nil
        session?.close()
        session = nil
        clearGestureRelaySessionState()
        releaseSlot()
        ble.stop()
        snapshot.transport.connected = false
        snapshot.transport.connectedSince = nil
        snapshot.phase = .paused
        metrics.disconnected()

        let checks: UniversalControlChecks
        let autoSuspended: Bool
        if let provided = universalControlChecks {
            checks = provided
            autoSuspended = false
        } else {
            if let suspended = universalControl.suspend() {
                if defaults.data(forKey: savedUniversalControlKey) == nil,
                   let data = try? JSONEncoder().encode(suspended.saved) {
                    defaults.set(data, forKey: savedUniversalControlKey)
                }
                autoSuspended = suspended.applied
                diagnostics.log("universal_control", suspended.applied ? "suspended" : "suspend_failed")
            } else {
                autoSuspended = true
            }
            checks = universalControl.inspect()
        }
        snapshot.universalControl = checks
        let stillEnabled = checks.mainSwitch != .disabled
        let needsReview = universalControlChecks != nil ? stillEnabled : (!autoSuspended || stillEnabled)
        snapshot.needsUniversalControlReview = needsReview
        if !needsReview {
            snapshot.statusText = "已断开系统通用控制与保活（点击「恢复连接」即刻恢复）"
            snapshot.leaveDeskNotice = "已关闭本机系统级「通用控制」并暂停 BLE 保活与雷雳伴侣（未改动系统蓝牙，无线妙控板/键盘/耳机不受影响）。可放心带走 MacBook 演示；回来点击「恢复连接」即可恢复。"
        } else {
            snapshot.statusText = "已暂停保活；请核对关闭系统通用控制"
            snapshot.leaveDeskNotice = "已暂停 QuintBar 保活与雷雳伴侣，但检测到系统通用控制可能仍开启。带走 MacBook 前请点击下方按钮前往显示器设置关闭。"
        }
        diagnostics.log("lifecycle", "host_disconnected_for_handoff")
        return true
    }

    /// Resumes from `terminateInterconnect()`: re-enables native Universal Control,
    /// restarts BLE keep-alive, reconnects Thunderbolt companion, and wakes peer screen.
    func resume() {
        guard snapshot.enabled, paused else { return }
        restoreUniversalControlIfSaved()
        // Ensure Universal Control is actively enabled when the user explicitly clicks Resume.
        if snapshot.universalControl?.mainSwitch != .enabled {
            _ = universalControl.enableAll()
            snapshot.universalControl = universalControl.inspect()
        }
        paused = false
        snapshot.paused = false
        snapshot.errorText = nil
        snapshot.leaveDeskNotice = nil
        snapshot.needsUniversalControlReview = false
        if policy.requireThunderbolt {
            ble.start()
            snapshot.bluetooth = ble.snapshotNow()
        }
        if snapshot.role == .controlled {
            startControlledServices()
        } else {
            generation &+= 1
            reconnectWorkItem?.cancel()
            reconnectWorkItem = nil
            releaseSlot()
            reconnectAttempt = 0
            // Queue a wake pulse so as soon as Thunderbolt reconnects (<1s), the peer screen wakes up.
            pendingWakeAt = Date()
            startHostDiscoveryAndConnect()
        }
        diagnostics.log("lifecycle", "resumed")
    }

    func requestPeerWake() {
        guard snapshot.enabled, snapshot.phase == .connected, let session else {
            snapshot.errorText = "需要先与对端建立雷雳伴侣连接才能发送亮屏请求。"
            return
        }
        snapshot.errorText = nil
        sendWakeNow(on: session)
    }

    func openDisplaysSettings() {
        CrossScreenSystemSettingsLinks.openDisplaysSettings()
    }

    func openHandoffSettings() {
        CrossScreenSystemSettingsLinks.openHandoffSettings()
    }

    func openBluetoothSettings() {
        CrossScreenSystemSettingsLinks.openBluetoothSettings()
    }

    func diagnosticExportText() -> String {
        var text = diagnostics.exportText()
        let m = metrics.snapshot()
        text += "\n# 汇总\n"
        text += "rtt_ms=\(String(format: "%.2f", m.rttMilliseconds))\n"
        text += "reconnects=\(m.reconnects)\n"
        text += "wake_sent=\(m.wakeSent)\n"
        text += "wake_received=\(m.wakeReceived)\n"
        text += "rejected_frames=\(m.rejectedFrames)\n"
        text += "connected_seconds=\(m.connectedSeconds)\n"
        return text
    }

    // MARK: - Controlled role (Thunderbolt listener + UDP responder)

    private func startControlledServices() {
        guard snapshot.enabled, snapshot.role == .controlled, !paused else { return }
        if listener != nil { return }
        do {
            let listener = try CrossScreenTCPListener(port: settings.port, policy: policy)
            self.listener = listener
            listenerRetryWorkItem?.cancel()
            listenerRetryWorkItem = nil
            listenerRetryLogged = false
            snapshot.transport = CrossScreenTransportSnapshot(
                localAddresses: listener.addresses, peerAddress: nil, peerName: nil,
                listenPort: listener.port, listening: true, connected: false,
                autoDiscovered: false, connectedSince: nil, lastDisconnectReason: nil)
            snapshot.local.addresses = listener.addresses
            snapshot.phase = .listening
            snapshot.statusText = "雷雳与 BLE 保活运行中，等待主控端自动连接"
            listener.onListenerFailed = { [weak self, weak listener] in
                DispatchQueue.main.async {
                    guard let self, let listener, self.listener === listener else { return }
                    self.listener?.stop()
                    self.listener = nil
                    self.discovery?.stop()
                    self.discovery = nil
                    self.scheduleListenerRetry()
                }
            }
            listener.start { [weak self] connection in
                self?.handleIncoming(connection)
            }
            let responder = CrossScreenThunderboltDiscovery(discoveryPort: discoveryPort, policy: policy)
            if let boundPort = try? responder.startResponder(localInfo: { [weak self] in
                guard let self, let id = self.identity else { return CrossScreenLocalInfo() }
                return self.currentLocalInfo(identity: id, role: .controlled)
            }, tcpPort: listener.port) {
                self.discovery = responder
                self.activeDiscoveryPort = boundPort
            }
            diagnostics.log("transport", "listening")
        } catch {
            snapshot.phase = .listening
            snapshot.statusText = "BLE 保活运行中（未检测到雷雳网桥连接，插线后自动启用亮屏伴侣）"
            if !listenerRetryLogged {
                listenerRetryLogged = true
                diagnostics.log("transport", "bridge_waiting")
            }
            scheduleListenerRetry()
        }
    }

    var activeDiscoveryResponderPort: UInt16? {
        discovery?.discoveryPort
    }

    private func scheduleListenerRetry() {
        guard snapshot.enabled, snapshot.role == .controlled, !paused else { return }
        listenerRetryWorkItem?.cancel()
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected,
                  self.snapshot.enabled, self.snapshot.role == .controlled,
                  !self.paused, self.listener == nil else { return }
            self.listenerRetryWorkItem = nil
            self.startControlledServices()
        }
        listenerRetryWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func handleIncoming(_ connection: CrossScreenTCPConnection) {
        slotLock.lock()
        guard pendingIncomingHandshakes < 2 else {
            slotLock.unlock()
            connection.close()
            return
        }
        pendingIncomingHandshakes += 1
        slotLock.unlock()
        guard let identity else {
            finishIncomingHandshake()
            connection.close()
            return
        }
        let expectedGeneration = generation
        let localInfo = currentLocalInfo(identity: identity, role: .controlled)
        handlerQueue.async { [weak self] in
            guard let self else { connection.close(); return }
            defer { self.finishIncomingHandshake() }
            do {
                let result = try CrossScreenHandshake.performServer(transport: connection.channel, localInfo: localInfo)
                let session = CrossScreenSession(handshake: result, localRole: .controlled,
                                                 metrics: self.metrics, diagnostics: self.diagnostics)
                DispatchQueue.main.async {
                    guard expectedGeneration == self.generation, self.snapshot.enabled, !self.paused else {
                        session.close()
                        return
                    }
                    if let existing = self.session {
                        existing.onClosed = nil
                        existing.close()
                        self.session = nil
                        self.statusTimer?.invalidate()
                        self.statusTimer = nil
                        self.metrics.disconnected()
                        self.diagnostics.log("transport", "replaced_stale_session")
                    }
                    self.reserveSlot()
                    self.installSession(session, peerAddress: connection.channel.peer, autoDiscovered: true)
                }
            } catch {
                connection.close()
                DispatchQueue.main.async {
                    self.diagnostics.log("transport", "incoming_rejected")
                }
            }
        }
    }

    private func finishIncomingHandshake() {
        slotLock.lock()
        pendingIncomingHandshakes = max(0, pendingIncomingHandshakes - 1)
        slotLock.unlock()
    }

    // MARK: - Host role (Auto-discovery + connection)

    private func startHostDiscoveryAndConnect() {
        guard snapshot.enabled, !paused, snapshot.role == .host, let identity else { return }
        discovery?.stop()
        discovery = nil
        if !settings.peerHost.isEmpty {
            connectHost(address: settings.peerHost, port: settings.port, autoDiscovered: false)
            return
        }
        snapshot.phase = .discovering
        let bridges = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true)
        snapshot.local.addresses = bridges.map(\.displayName)
        snapshot.statusText = (!policy.requireThunderbolt || !bridges.isEmpty)
            ? "BLE 保活运行中 · 正在雷雳网桥自动发现对端…"
            : "BLE 保活运行中（未检测到雷雳网桥，插上雷雳线后自动连接）"

        let seeker = CrossScreenThunderboltDiscovery(discoveryPort: discoveryPort, policy: policy)
        do {
            try seeker.startSeeker(localInfo: { [weak self] in
                self?.currentLocalInfo(identity: identity, role: .host) ?? CrossScreenLocalInfo()
            }, targetDiscoveryPort: discoveryPort, onDiscovered: { [weak self] peer in
                DispatchQueue.main.async {
                    self?.handleDiscoveredPeer(peer)
                }
            })
            self.discovery = seeker
        } catch {
            diagnostics.log("discovery", "seeker_failed")
            scheduleReconnect()
        }
        if let cached = discoveredPeer {
            connectHost(address: cached.address, port: cached.port, autoDiscovered: true)
        }
    }

    private func handleDiscoveredPeer(_ peer: CrossScreenDiscoveredPeer) {
        guard snapshot.enabled, !paused, snapshot.role == .host else { return }
        discoveredPeer = peer
        snapshot.transport.peerName = peer.name
        if snapshot.phase != .connected {
            connectHost(address: peer.address, port: peer.port, autoDiscovered: true)
        }
    }

    private func connectHost(address: String, port: UInt16, autoDiscovered: Bool) {
        guard !paused, snapshot.enabled, snapshot.role == .host, let identity else { return }
        guard reserveSlotIfFree() else { return }
        let expectedGeneration = generation
        let localInfo = currentLocalInfo(identity: identity, role: .host)
        snapshot.phase = .connecting
        snapshot.statusText = reconnectAttempt > 0
            ? "正在重连雷雳对端（第 \(reconnectAttempt) 次）…"
            : "正在连接 \(discoveredPeer?.name ?? address)…"
        handlerQueue.async { [weak self] in
            guard let self else { return }
            do {
                let connection = try CrossScreenTCPConnection.connect(host: address, port: port, policy: self.policy)
                do {
                    let result = try CrossScreenHandshake.performClient(transport: connection.channel, localInfo: localInfo)
                    let session = CrossScreenSession(handshake: result, localRole: .host,
                                                     metrics: self.metrics, diagnostics: self.diagnostics)
                    DispatchQueue.main.async {
                        guard expectedGeneration == self.generation, self.snapshot.enabled, !self.paused else {
                            session.close()
                            if expectedGeneration == self.generation { self.releaseSlot() }
                            return
                        }
                        self.installSession(session, peerAddress: address, autoDiscovered: autoDiscovered)
                    }
                } catch {
                    connection.close()
                    throw error
                }
            } catch {
                DispatchQueue.main.async {
                    guard expectedGeneration == self.generation else { return }
                    self.releaseSlot()
                    self.hostConnectionFailed(error)
                }
            }
        }
    }

    private func hostConnectionFailed(_ error: Error) {
        diagnostics.log("transport", "connect_failed")
        if case CrossScreenError.protocolVersionUnsupported = error {
            snapshot.phase = .failed
            snapshot.errorText = error.localizedDescription
            snapshot.statusText = "协议版本不一致"
            return
        }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard !paused, snapshot.enabled, snapshot.role == .host else { return }
        reconnectWorkItem?.cancel()
        reconnectAttempt += 1
        let delays: [TimeInterval] = [1, 2, 4, 8]
        let delay = delays[min(reconnectAttempt - 1, delays.count - 1)]
        metrics.recordReconnect()
        snapshot.phase = settings.peerHost.isEmpty && discoveredPeer == nil ? .discovering : .connecting
        snapshot.statusText = "BLE 保活运行中 · \(Int(delay)) 秒后重试雷雳伴侣连接"
        snapshot.metrics = metrics.snapshot()
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected, self.snapshot.enabled, !self.paused else { return }
            self.reconnectWorkItem = nil
            if !self.settings.peerHost.isEmpty {
                self.connectHost(address: self.settings.peerHost, port: self.settings.port, autoDiscovered: false)
            } else if let peer = self.discoveredPeer {
                if let id = self.identity {
                    self.discovery?.probeNow(localInfo: self.currentLocalInfo(identity: id, role: .host))
                }
                self.connectHost(address: peer.address, port: peer.port, autoDiscovered: true)
            } else {
                self.startHostDiscoveryAndConnect()
            }
        }
        reconnectWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: - Session lifecycle & wake sync

    private func installSession(_ session: CrossScreenSession, peerAddress: String, autoDiscovered: Bool) {
        self.session = session
        lastSentStatus = nil
        reconnectAttempt = 0
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        snapshot.phase = .connected
        snapshot.errorText = nil
        snapshot.paused = false
        snapshot.transport.connected = true
        snapshot.transport.autoDiscovered = autoDiscovered
        snapshot.transport.connectedSince = Date()
        snapshot.transport.peerAddress = peerAddress
        snapshot.transport.peerName = session.peerHello.deviceName
        snapshot.transport.lastDisconnectReason = nil
        if let identity {
            snapshot.local = currentLocalInfo(identity: identity, role: settings.role)
        }
        snapshot.local.addresses = listener?.addresses ?? snapshot.local.addresses
        snapshot.metrics = metrics.snapshot()
        updateConnectionStatusText()

        session.onMessage = { [weak self, weak session] message in
            self?.receive(message, from: session)
        }
        session.onClosed = { [weak self, weak session] error in
            DispatchQueue.main.async {
                self?.sessionDidClose(session, error: error)
            }
        }
        session.start()
        sendPeerStatus(force: true)
        syncInitialGestureControl(on: session)
        flushPendingWakeIfNeeded(on: session)
        startStatusTimer()
        diagnostics.log("transport", snapshot.role == .host ? "connected_as_host" : "connected_as_controlled")
    }

    private func receive(_ message: CrossScreenWireMessage, from session: CrossScreenSession?) {
        guard let session, session === self.session else { return }
        switch message.kind {
        case .peerStatus:
            guard let status = message.status else { return }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, self.session === session else { return }
                self.snapshot.peerStatus = status
                self.updateConnectionStatusText()
            }
        case .wake:
            metrics.recordWakeReceived()
            let result = CrossScreenWakeService.wakeForPeer()
            _ = try? session.send(.wakeResult(result))
            diagnostics.log("wake", result.acknowledged ? "wake_ack" : "wake_failed")
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, self.session === session else { return }
                self.snapshot.metrics = self.metrics.snapshot()
                if !result.acknowledged { self.snapshot.errorText = result.detail }
                self.sendPeerStatus(force: true)
            }
        case .wakeResult:
            guard let result = message.wake else { return }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, self.session === session else { return }
                self.snapshot.statusText = result.detail
                self.snapshot.errorText = result.acknowledged ? nil : result.detail
                self.diagnostics.log("wake", result.acknowledged ? "peer_wake_ok" : "peer_wake_failed")
            }
        case .gestureControl:
            guard let ctrl = message.gestureControl else { return }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, self.session === session else { return }
                self.handleIncomingGestureControl(ctrl)
            }
        case .gestureFrame:
            guard let frame = message.gestureFrame else { return }
            DispatchQueue.main.async { [weak self, weak session] in
                guard let self, self.session === session, self.snapshot.role == .controlled else { return }
                self.onRelayedGestureFrame?(frame)
            }
        default:
            break
        }
    }

    private func sessionDidClose(_ closed: CrossScreenSession?, error: Error?) {
        guard let closed, closed === session else { return }
        session = nil
        statusTimer?.invalidate()
        statusTimer = nil
        clearGestureRelaySessionState()
        metrics.disconnected()
        snapshot.transport.connected = false
        snapshot.transport.connectedSince = nil
        snapshot.peerStatus = nil
        releaseSlot()
        snapshot.metrics = metrics.snapshot()
        if snapshot.role == .controlled {
            snapshot.phase = snapshot.enabled ? .listening : .off
            snapshot.statusText = "主控端已断开，雷雳待命中"
            diagnostics.log("transport", "controlled_disconnected")
        } else {
            snapshot.transport.lastDisconnectReason = error?.localizedDescription
            diagnostics.log("transport", "host_disconnected")
            if snapshot.enabled && !paused {
                scheduleReconnect()
            }
        }
    }

    private func startStatusTimer() {
        statusTimer?.invalidate()
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            self?.statusTick()
        }
        timer.tolerance = 1.0
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    private func statusTick() {
        guard snapshot.enabled, !paused else { return }
        if let identity {
            snapshot.local = currentLocalInfo(identity: identity, role: settings.role)
        }
        snapshot.local.addresses = listener?.addresses ?? snapshot.local.addresses
        let ucStatus = universalControl.inspect()
        snapshot.universalControl = ucStatus
        snapshot.metrics = metrics.snapshot()
        displayMonitor.evaluate()
        if snapshot.phase == .connected {
            sendPeerStatus(force: false, cachedUCEnabled: ucStatus.mainSwitch == .enabled, cachedLocalInfo: snapshot.local)
            updateConnectionStatusText()
        }
    }

    private func sendPeerStatus(force: Bool, cachedUCEnabled: Bool? = nil, cachedLocalInfo: CrossScreenLocalInfo? = nil) {
        guard let session else { return }
        var info = cachedLocalInfo ?? snapshot.local
        if cachedLocalInfo == nil {
            let state = localStateProvider()
            info.screenOn = !state.screenAsleep
            info.locked = state.locked
            info.clamshell = CrossScreenRuntimeInspector.isClamshellClosed()
        }
        let ucEnabled = cachedUCEnabled ?? (universalControl.inspect().mainSwitch == .enabled)
        let status = CrossScreenPeerStatus(
            deviceID: info.deviceID, name: info.name, model: info.model, osVersion: info.osVersion,
            screenOn: info.screenOn, locked: info.locked, clamshell: info.clamshell,
            universalControlEnabled: ucEnabled)
        if !force && lastSentStatus == status { return }
        lastSentStatus = status
        _ = try? session.send(.peerStatus(status))
    }

    private func updateConnectionStatusText() {
        guard snapshot.phase == .connected else { return }
        let peerName = snapshot.peerStatus?.name ?? snapshot.transport.peerName ?? "对端"
        if let peer = snapshot.peerStatus {
            if !peer.universalControlEnabled {
                snapshot.statusText = "已连 \(peerName)（对端尚未开启系统通用控制）"
            } else if peer.locked {
                snapshot.statusText = "已连 \(peerName)（对端已点亮，等待解锁后即可通用控制）"
            } else if !peer.screenOn {
                snapshot.statusText = "已连 \(peerName)（对端息屏中，可点击「点亮对端屏幕」）"
            } else {
                snapshot.statusText = "雷雳亮屏联动与 BLE 保活已就绪 · 由系统通用控制跨屏"
            }
        } else {
            snapshot.statusText = "已连接 \(peerName)，正在同步状态…"
        }
    }

    private func currentLocalInfo(identity: CrossScreenIdentity, role: CrossScreenRole) -> CrossScreenLocalInfo {
        var info = CrossScreenLocalEnvironment.localInfo(identity: identity, role: role)
        let state = localStateProvider()
        info.screenOn = !state.screenAsleep
        info.locked = state.locked
        return info
    }

    private func sendWakeToPeer() {
        guard snapshot.enabled, !paused else { return }
        let state = localStateProvider()
        snapshot.local.screenOn = !state.screenAsleep
        snapshot.local.locked = state.locked
        guard !state.screenAsleep && !state.locked else { return }
        guard snapshot.phase == .connected, let session else {
            pendingWakeAt = Date()
            diagnostics.log("wake", "wake_queued")
            return
        }
        pendingWakeAt = nil
        sendWakeNow(on: session)
    }

    private func flushPendingWakeIfNeeded(on session: CrossScreenSession) {
        guard let queuedAt = pendingWakeAt else { return }
        pendingWakeAt = nil
        guard !paused, Date().timeIntervalSince(queuedAt) <= wakeTTL else { return }
        let state = localStateProvider()
        snapshot.local.screenOn = !state.screenAsleep
        snapshot.local.locked = state.locked
        guard !state.screenAsleep && !state.locked else { return }
        sendWakeNow(on: session)
    }

    private func sendWakeNow(on session: CrossScreenSession) {
        let now = ProcessInfo.processInfo.systemUptime
        _ = try? session.send(.wake(timestamp: now))
        metrics.recordWakeSent()
        snapshot.metrics = metrics.snapshot()
        diagnostics.log("wake", "wake_sent")
    }

    private func restoreUniversalControlIfSaved() {
        guard let data = defaults.data(forKey: savedUniversalControlKey),
              let saved = try? JSONDecoder().decode(CrossScreenUniversalControlSavedState.self, from: data) else {
            return
        }
        let ok = universalControl.restore(saved)
        defaults.removeObject(forKey: savedUniversalControlKey)
        snapshot.universalControl = universalControl.inspect()
        diagnostics.log("universal_control", ok ? "restored" : "restore_failed")
    }

    private func stopAllServices(keepEnabled: Bool) {
        generation &+= 1
        reconnectWorkItem?.cancel()
        reconnectWorkItem = nil
        pendingWakeAt = nil
        reconnectAttempt = 0
        statusTimer?.invalidate()
        statusTimer = nil
        displayMonitor.stop()
        ble.stop()
        discovery?.stop()
        discovery = nil
        activeDiscoveryPort = 0
        listener?.stop()
        listener = nil
        listenerRetryWorkItem?.cancel()
        listenerRetryWorkItem = nil
        listenerRetryLogged = false
        session?.close()
        session = nil
        clearGestureRelaySessionState()
        releaseSlot()
        metrics.disconnected()
        snapshot.transport = CrossScreenTransportSnapshot()
        snapshot.peerStatus = nil
        snapshot.metrics = metrics.snapshot()
        lastSentStatus = nil
        if !keepEnabled {
            snapshot.enabled = false
            snapshot.phase = .off
        }
    }

    private func reserveSlotIfFree() -> Bool {
        slotLock.lock()
        defer { slotLock.unlock() }
        if slotBusy { return false }
        slotBusy = true
        return true
    }

    private func reserveSlot() {
        slotLock.lock()
        slotBusy = true
        slotLock.unlock()
    }

    private func releaseSlot() {
        slotLock.lock()
        slotBusy = false
        slotLock.unlock()
    }

    // MARK: - Universal Control Trackpad Gesture & Preview Relay

    func updateHostTrackpadAvailable(_ available: Bool) {
        guard hostTrackpadAvailable != available else { return }
        hostTrackpadAvailable = available
        guard snapshot.enabled, !paused, snapshot.role == .host, snapshot.phase == .connected, let session else { return }
        let ctrl = CrossScreenGestureControl(trackpadAvailable: available)
        enqueueControlSend(ctrl, on: session)
    }

    func updateControlledGestureDemand(wantsGestures: Bool, previewActive: Bool, extraMask: UInt32) {
        let changed = controlledGestureDemand.wantsGestures != wantsGestures
            || controlledGestureDemand.previewActive != previewActive
            || controlledGestureDemand.extraMask != extraMask
        controlledGestureDemand.wantsGestures = wantsGestures
        controlledGestureDemand.previewActive = previewActive
        controlledGestureDemand.extraMask = extraMask
        guard changed || previewActive,
              snapshot.enabled, !paused, snapshot.role == .controlled, snapshot.phase == .connected,
              let session else { return }
        var payload = controlledGestureDemand
        payload.inputActive = previewActive
        payload.localInputIdleSeconds = localInputIdleProvider()
        enqueueControlSend(payload, on: session)
    }

    func shouldRouteGestureToControlledPeer(hostLocalPreviewFocused: Bool) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        return CrossScreenGestureRouting.shouldRouteToControlled(
            sessionConnected: snapshot.enabled && !paused && snapshot.role == .host && snapshot.phase == .connected && session != nil,
            peerStatus: snapshot.peerStatus,
            peerControl: peerGestureControl,
            peerInputAtHostUptime: peerInputAtHostUptime,
            hostNow: now,
            hostLocalIdleSeconds: localInputIdleProvider(),
            hostLocalPreviewFocused: hostLocalPreviewFocused
        )
    }

    func sendRelayedGestureFrame(_ frame: CrossScreenGestureFrame) {
        guard snapshot.enabled, !paused, snapshot.role == .host, snapshot.phase == .connected, let session else { return }
        let isPurePreview = frame.kind == 0
        if isPurePreview {
            previewFrameLock.lock()
            if previewSendInFlight {
                previewFrameLock.unlock()
                return
            }
            previewSendInFlight = true
            previewFrameLock.unlock()
        }
        var sanitized = frame
        if sanitized.points.count > 32 {
            sanitized.points = Array(sanitized.points.prefix(32))
        }
        gestureSendQueue.async { [weak self, weak session] in
            defer {
                if isPurePreview, let self {
                    self.previewFrameLock.lock()
                    self.previewSendInFlight = false
                    self.previewFrameLock.unlock()
                }
            }
            guard let session else { return }
            _ = try? session.send(.gestureFrame(sanitized))
        }
    }

    private func enqueueControlSend(_ control: CrossScreenGestureControl, on session: CrossScreenSession) {
        gestureSendQueue.async { [weak session] in
            _ = try? session?.send(.gestureControl(control))
        }
    }

    private func syncInitialGestureControl(on session: CrossScreenSession) {
        if snapshot.role == .controlled {
            startControlledPointerActivityMonitor()
            var payload = controlledGestureDemand
            payload.inputActive = payload.previewActive
            payload.localInputIdleSeconds = localInputIdleProvider()
            enqueueControlSend(payload, on: session)
        } else {
            stopControlledPointerActivityMonitor()
            let payload = CrossScreenGestureControl(trackpadAvailable: hostTrackpadAvailable)
            enqueueControlSend(payload, on: session)
        }
    }

    private func handleIncomingGestureControl(_ ctrl: CrossScreenGestureControl) {
        if snapshot.role == .host {
            let now = ProcessInfo.processInfo.systemUptime
            let previousDemand = peerGestureControl
            peerGestureControl = ctrl
            if let seeded = CrossScreenGestureRouting.seedPeerInputUptime(
                hostNow: now,
                hostLocalIdleSeconds: localInputIdleProvider(),
                control: ctrl
            ) {
                peerInputAtHostUptime = max(peerInputAtHostUptime ?? -Double.infinity, seeded)
            }
            if previousDemand?.wantsGestures != ctrl.wantsGestures
                || previousDemand?.previewActive != ctrl.previewActive
                || previousDemand?.extraMask != ctrl.extraMask {
                onPeerGestureDemandChanged?(ctrl)
            }
        } else {
            onHostTrackpadAvailabilityChanged?(ctrl.trackpadAvailable)
        }
    }

    private func startControlledPointerActivityMonitor() {
        stopControlledPointerActivityMonitor()
        lastControlledInputPingAt = -Double.infinity
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel]
        globalPointerMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.noteControlledPointerActivity()
        }
        localPointerMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.noteControlledPointerActivity()
            return event
        }
    }

    private func stopControlledPointerActivityMonitor() {
        if let globalPointerMonitor { NSEvent.removeMonitor(globalPointerMonitor) }
        if let localPointerMonitor { NSEvent.removeMonitor(localPointerMonitor) }
        globalPointerMonitor = nil
        localPointerMonitor = nil
    }

    private func noteControlledPointerActivity() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastControlledInputPingAt >= 0.85 else { return }
        guard snapshot.enabled, !paused, snapshot.role == .controlled, snapshot.phase == .connected,
              let session else { return }
        guard controlledGestureDemand.wantsGestures || controlledGestureDemand.previewActive else { return }
        lastControlledInputPingAt = now
        var payload = controlledGestureDemand
        payload.inputActive = true
        payload.localInputIdleSeconds = 0
        enqueueControlSend(payload, on: session)
    }

    private func clearGestureRelaySessionState() {
        stopControlledPointerActivityMonitor()
        let hadPeerDemand = peerGestureControl != nil
        peerGestureControl = nil
        peerInputAtHostUptime = nil
        if hadPeerDemand {
            onPeerGestureDemandChanged?(nil)
        }
        if snapshot.role == .controlled {
            onHostTrackpadAvailabilityChanged?(false)
        }
    }
}
