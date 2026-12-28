import Foundation

enum CrossScreenRole: String, Codable, CaseIterable, Identifiable, Sendable {
    case host
    case controlled

    var id: Self { self }

    var title: String {
        switch self {
        case .host: "主控端（键鼠所在 Mac）"
        case .controlled: "被控端（另一台 Mac）"
        }
    }
}

struct CrossScreenSettings: Codable, Equatable, Sendable {
    var enabled = false
    var role: CrossScreenRole = .host
    /// Optional manual Thunderbolt Bridge address override. Empty = automatic discovery on `bridge0`.
    var peerHost = ""
    var port: UInt16 = CrossScreenProtocolConstants.defaultPort
    var autoEnableAtLaunch = true

    init(enabled: Bool = false, role: CrossScreenRole = .host, peerHost: String = "",
         port: UInt16 = CrossScreenProtocolConstants.defaultPort, autoEnableAtLaunch: Bool = true) {
        self.enabled = enabled
        self.role = role
        self.peerHost = peerHost
        self.port = port
        self.autoEnableAtLaunch = autoEnableAtLaunch
    }

    private enum CodingKeys: String, CodingKey {
        case enabled, role, peerHost, port, autoEnableAtLaunch
        // Legacy v1 migration keys
        case mode, peerPort, listenPort, autoEnableLastMode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.role = (try? container.decode(CrossScreenRole.self, forKey: .role)) ?? .host
        if let enabled = try? container.decode(Bool.self, forKey: .enabled) {
            self.enabled = enabled
        } else if let legacyMode = try? container.decode(String.self, forKey: .mode) {
            self.enabled = legacyMode != "off"
        } else {
            self.enabled = false
        }
        // Migrate away from hardcoded old link-local address when upgrading to auto-discovery,
        // unless explicitly saved in v2 schema (`enabled` key present).
        if container.contains(.enabled) {
            self.peerHost = (try? container.decode(String.self, forKey: .peerHost)) ?? ""
        } else {
            self.peerHost = ""
        }
        if let port = try? container.decode(UInt16.self, forKey: .port) {
            self.port = port
        } else if let peerPort = try? container.decode(UInt16.self, forKey: .peerPort) {
            self.port = peerPort
        } else if let listenPort = try? container.decode(UInt16.self, forKey: .listenPort) {
            self.port = listenPort
        } else {
            self.port = CrossScreenProtocolConstants.defaultPort
        }
        if let auto = try? container.decode(Bool.self, forKey: .autoEnableAtLaunch) {
            self.autoEnableAtLaunch = auto
        } else if let legacyAuto = try? container.decode(Bool.self, forKey: .autoEnableLastMode) {
            self.autoEnableAtLaunch = legacyAuto || self.enabled
        } else {
            self.autoEnableAtLaunch = true
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(role, forKey: .role)
        try container.encode(peerHost, forKey: .peerHost)
        try container.encode(port, forKey: .port)
        try container.encode(autoEnableAtLaunch, forKey: .autoEnableAtLaunch)
    }
}

enum CrossScreenProtocolConstants {
    static let version: UInt32 = 2
    static let defaultPort: UInt16 = 52_443
    static let discoveryPort: UInt16 = 52_444
    static let magic = Data([0x51, 0x42, 0x43, 0x32]) // QBC2
    static let discoveryBeaconMagic = "QBCD2"
    static let discoveryProbeMagic = "QBCP2"
    static let maxFrameBytes = 64 * 1024
    static let defaultBLEPulseInterval: TimeInterval = 8
    static let defaultBLEPulseDuration: TimeInterval = 0.5
}

struct CrossScreenLocalInfo: Equatable, Sendable {
    var deviceID = ""
    var name = Host.current().localizedName ?? "这台 Mac"
    var model = CrossScreenLocalInfo.hardwareModel()
    var osVersion = ProcessInfo.processInfo.operatingSystemVersionString
    var role: CrossScreenRole = .host
    var addresses: [String] = []
    var screenOn = true
    var locked = false
    var clamshell = false

    static func hardwareModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "Mac" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return "Mac" }
        return String(cString: buffer)
    }
}

struct CrossScreenPeerStatus: Codable, Equatable, Sendable {
    var deviceID: String
    var name: String
    var model: String
    var osVersion: String
    var screenOn: Bool
    var locked: Bool
    var clamshell: Bool
    var universalControlEnabled: Bool
}

struct CrossScreenWakeResult: Codable, Equatable, Sendable {
    var acknowledged: Bool
    var returnCode: Int32
    var detail: String
    var timestamp: Double
}

struct CrossScreenGestureControl: Codable, Equatable, Sendable {
    var wantsGestures = false
    var previewActive = false
    var extraMask: UInt32 = 0
    var inputActive = false
    var localInputIdleSeconds: Double = 0
    var trackpadAvailable = false
}

struct CrossScreenGestureFrame: Codable, Equatable, Sendable {
    var device: Int
    var kind: Int
    var duration: Double
    var progress: Int
    var interval: Double
    var points: [Double] = []
}

enum CrossScreenGestureRouting {
    /// Converts controlled peer's input activity into host's own monotonic uptime clock domain.
    static func seedPeerInputUptime(
        hostNow: Double,
        hostLocalIdleSeconds: Double,
        control: CrossScreenGestureControl
    ) -> Double? {
        if control.inputActive || control.previewActive {
            return hostNow
        }
        let peerIdle = max(0, control.localInputIdleSeconds)
        let hostIdle = max(0, hostLocalIdleSeconds)
        if peerIdle + 0.35 < hostIdle {
            return hostNow - peerIdle
        }
        return nil
    }

    /// Decides whether a trackpad frame captured on the host Mac should be routed to the controlled Mac
    /// (because Universal Control cursor/focus is currently on the controlled Mac) instead of firing locally.
    static func shouldRouteToControlled(
        sessionConnected: Bool,
        peerStatus: CrossScreenPeerStatus?,
        peerControl: CrossScreenGestureControl?,
        peerInputAtHostUptime: Double?,
        hostNow: Double,
        hostLocalIdleSeconds: Double,
        hostLocalPreviewFocused: Bool
    ) -> Bool {
        guard sessionConnected,
              let control = peerControl,
              control.wantsGestures || control.previewActive else {
            return false
        }
        if let peerStatus, peerStatus.locked || !peerStatus.screenOn {
            return false
        }
        let hostIdle = max(0, hostLocalIdleSeconds)
        let hostLastInput = hostNow - hostIdle
        if hostLocalPreviewFocused && hostIdle < 1.0 {
            return false
        }
        if control.previewActive && hostIdle > 0.35 {
            return true
        }
        guard control.wantsGestures, let peerActiveAt = peerInputAtHostUptime else {
            return false
        }
        return hostIdle > 0.30 && peerActiveAt > hostLastInput + 0.05
    }
}

struct CrossScreenDiscoveredPeer: Equatable, Sendable {
    var deviceID: String
    var name: String
    var model: String
    var address: String
    var port: UInt16
    var lastSeenAt: Date
}

enum CrossScreenBluetoothAuthorization: String, Equatable, Sendable {
    case allowed, denied, restricted, notDetermined, unknown

    var text: String {
        switch self {
        case .allowed: "已授权"
        case .denied: "已拒绝"
        case .restricted: "受系统限制"
        case .notDetermined: "尚未授权"
        case .unknown: "无法读取"
        }
    }
}

struct CrossScreenBluetoothSnapshot: Equatable, Sendable {
    var authorization: CrossScreenBluetoothAuthorization = .unknown
    var poweredOn = false
    var scanning = false
    var advertising = false
    var lastPeerAdvertisement: Date?
    var lastPulseAt: Date?
    var pulseInterval: TimeInterval = CrossScreenProtocolConstants.defaultBLEPulseInterval
    var pulseDuration: TimeInterval = CrossScreenProtocolConstants.defaultBLEPulseDuration
    var stateText = "未启用"
}

struct CrossScreenTransportSnapshot: Equatable, Sendable {
    var localAddresses: [String] = []
    var peerAddress: String?
    var peerName: String?
    var listenPort: UInt16?
    var listening = false
    var connected = false
    var autoDiscovered = false
    var connectedSince: Date?
    var lastDisconnectReason: String?
}

enum CrossScreenSessionPhase: String, Equatable, Sendable {
    case off
    case paused
    case listening
    case discovering
    case connecting
    case connected
    case failed

    var text: String {
        switch self {
        case .off: "已关闭"
        case .paused: "已断开接力"
        case .listening: "雷雳待命"
        case .discovering: "正在发现雷雳对端"
        case .connecting: "正在连接雷雳对端"
        case .connected: "雷雳伴侣已连通"
        case .failed: "雷雳未就绪"
        }
    }
}

struct UniversalControlChecks: Equatable, Sendable {
    enum Check: String, Equatable, Sendable {
        case enabled, disabled, unknown

        var text: String {
            switch self {
            case .enabled: "已开启"
            case .disabled: "已关闭"
            case .unknown: "请在系统设置核对"
            }
        }
    }

    let mainSwitch: Check
    let edgePush: Check
    let autoReconnect: Check
    let handoff: Check

    var allClearlyEnabled: Bool {
        mainSwitch == .enabled && edgePush == .enabled && autoReconnect == .enabled && handoff == .enabled
    }

    var coreSwitchesEnabled: Bool {
        mainSwitch == .enabled && edgePush == .enabled && autoReconnect == .enabled
    }
}

struct CrossScreenMetricsSnapshot: Equatable, Sendable {
    var rttMilliseconds: Double = 0
    var reconnects: Int = 0
    var rejectedFrames: Int = 0
    var wakeSent: Int = 0
    var wakeReceived: Int = 0
    var connectedSeconds: Int = 0
}

struct CrossScreenDiagnosticRecord: Codable, Equatable, Sendable {
    let time: Date
    let category: String
    let code: String
    let number: Double?
}

struct CrossScreenSnapshot: Equatable, Sendable {
    var enabled = false
    var paused = false
    var role: CrossScreenRole = .host
    var phase: CrossScreenSessionPhase = .off
    var statusText = "已关闭"
    var local = CrossScreenLocalInfo()
    var peerStatus: CrossScreenPeerStatus?
    var bluetooth = CrossScreenBluetoothSnapshot()
    var transport = CrossScreenTransportSnapshot()
    var metrics = CrossScreenMetricsSnapshot()
    var universalControl: UniversalControlChecks?
    var errorText: String?
    var leaveDeskNotice: String?
    var needsUniversalControlReview = false
}

enum CrossScreenError: LocalizedError, Equatable, Sendable {
    case invalidAddress
    case notOnThunderboltBridge(String)
    case protocolVersionUnsupported
    case malformedHandshake
    case handshakeTimeout
    case authenticationFailed
    case cryptoUnavailable
    case replayRejected
    case frameTooLarge
    case transportClosed
    case socketFailure(Int32)
    case notConnected
    case storageFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidAddress: "对端地址无效，请留空使用自动发现或输入雷雳网桥链路本地地址。"
        case .notOnThunderboltBridge(let detail): "仅允许使用雷雳网桥：\(detail)"
        case .protocolVersionUnsupported: "两台 Mac 的设备互联协议版本不一致，请将两端 QuintBar 更新到同一版本。"
        case .malformedHandshake: "雷雳伴侣握手消息无效。"
        case .handshakeTimeout: "雷雳伴侣连接超时，请检查雷雳线与对端 QuintBar 状态。"
        case .authenticationFailed: "加密通道校验失败，连接已重置。"
        case .cryptoUnavailable: "系统加密组件不可用。"
        case .replayRejected: "检测到重复或乱序的控制帧，连接已重置。"
        case .frameTooLarge: "收到的控制帧超过大小限制。"
        case .transportClosed: "雷雳伴侣连接已断开。"
        case .socketFailure(let code): "雷雳网络连接失败（\(code)）。"
        case .notConnected: "尚未连接雷雳对端。"
        case .storageFailed(let detail): "本地标识存储异常：\(detail)"
        }
    }
}
