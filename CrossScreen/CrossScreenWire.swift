import CoreGraphics
import CryptoKit
import Foundation
import IOKit

struct CrossScreenHello: Codable, Equatable, Sendable {
    var version: UInt32 = CrossScreenProtocolConstants.version
    var deviceID: String
    var deviceName: String
    var model: String
    var osVersion: String
    var role: CrossScreenRole
    var ephemeralKey: Data
    var nonce: Data

    func validate() throws {
        guard version == CrossScreenProtocolConstants.version else {
            throw CrossScreenError.protocolVersionUnsupported
        }
        guard !deviceID.isEmpty, deviceID.count <= 80,
              deviceName.count <= 128, model.count <= 128, osVersion.count <= 128,
              ephemeralKey.count == 32, nonce.count >= 16 else {
            throw CrossScreenError.malformedHandshake
        }
    }
}

struct CrossScreenDiscoveryPacket: Codable, Equatable, Sendable {
    var magic: String
    var version: UInt32 = CrossScreenProtocolConstants.version
    var deviceID: String
    var name: String
    var model: String
    var role: CrossScreenRole
    var port: UInt16
}

struct CrossScreenWireMessage: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case ping
        case pong
        case peerStatus
        case wake
        case wakeResult
        case gestureControl
        case gestureFrame
    }

    var kind: Kind
    var version: UInt32 = CrossScreenProtocolConstants.version
    var sequence: UInt64?
    var timestamp: Double?
    var status: CrossScreenPeerStatus?
    var wake: CrossScreenWakeResult?
    var gestureControl: CrossScreenGestureControl?
    var gestureFrame: CrossScreenGestureFrame?

    static func ping(_ sequence: UInt64, timestamp: Double) -> Self {
        Self(kind: .ping, sequence: sequence, timestamp: timestamp)
    }

    static func pong(_ sequence: UInt64, timestamp: Double) -> Self {
        Self(kind: .pong, sequence: sequence, timestamp: timestamp)
    }

    static func peerStatus(_ status: CrossScreenPeerStatus) -> Self {
        Self(kind: .peerStatus, status: status)
    }

    static func wake(timestamp: Double) -> Self {
        Self(kind: .wake, timestamp: timestamp)
    }

    static func wakeResult(_ result: CrossScreenWakeResult) -> Self {
        Self(kind: .wakeResult, wake: result)
    }

    static func gestureControl(_ control: CrossScreenGestureControl) -> Self {
        Self(kind: .gestureControl, gestureControl: control)
    }

    static func gestureFrame(_ frame: CrossScreenGestureFrame) -> Self {
        Self(kind: .gestureFrame, gestureFrame: frame)
    }
}

/// Ephemeral X25519 + HKDF-SHA256 + ChaCha20-Poly1305 channel for the Thunderbolt
/// companion link. Carries status/heartbeat/wake and recognized trackpad gesture metadata
/// — never keyboard text, clipboard, or screen content.
final class CrossScreenSecureChannel {
    private let transport: CrossScreenByteChannel
    private let sendKey: SymmetricKey
    private let receiveKey: SymmetricKey
    private let stateLock = NSLock()
    private let sendLock = NSLock()
    private var sendSequence: UInt64 = 0
    private var receiveSequence: UInt64 = 0

    init(transport: CrossScreenByteChannel, sendKey: SymmetricKey, receiveKey: SymmetricKey) {
        self.transport = transport
        self.sendKey = sendKey
        self.receiveKey = receiveKey
    }

    func close() {
        transport.close()
    }

    func send(_ message: CrossScreenWireMessage) throws {
        let plaintext = try JSONEncoder().encode(message)
        guard plaintext.count <= CrossScreenProtocolConstants.maxFrameBytes - 64 else {
            throw CrossScreenError.frameTooLarge
        }
        sendLock.lock()
        defer { sendLock.unlock() }
        let sequence: UInt64 = stateLock.withLock {
            sendSequence &+= 1
            return sendSequence
        }
        let nonce = try Self.nonce(sequence)
        let aad = Self.additionalData(sequence: sequence)
        let sealed: ChaChaPoly.SealedBox
        do {
            sealed = try ChaChaPoly.seal(plaintext, using: sendKey, nonce: nonce, authenticating: aad)
        } catch {
            throw CrossScreenError.cryptoUnavailable
        }
        var seqBE = sequence.bigEndian
        var frame = withUnsafeBytes(of: &seqBE) { Data($0) }
        frame.append(sealed.combined)
        try transport.writeFrame(frame)
    }

    func receive() throws -> CrossScreenWireMessage {
        let body = try transport.readFrame()
        guard body.count > 8 else { throw CrossScreenError.malformedHandshake }
        let sequence = body.subdata(in: 0..<8).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.bigEndian
        let last = stateLock.withLock { receiveSequence }
        guard sequence == last &+ 1 else {
            stateLock.withLock { receiveSequence = max(receiveSequence, sequence) }
            throw CrossScreenError.replayRejected
        }
        let aad = Self.additionalData(sequence: sequence)
        let combined = body.subdata(in: 8..<body.count)
        let plaintext: Data
        do {
            let box = try ChaChaPoly.SealedBox(combined: combined)
            plaintext = try ChaChaPoly.open(box, using: receiveKey, authenticating: aad)
        } catch {
            throw CrossScreenError.authenticationFailed
        }
        let decoded: CrossScreenWireMessage
        do {
            decoded = try JSONDecoder().decode(CrossScreenWireMessage.self, from: plaintext)
        } catch {
            throw CrossScreenError.malformedHandshake
        }
        stateLock.withLock { receiveSequence = sequence }
        return decoded
    }

    private static func nonce(_ sequence: UInt64) throws -> ChaChaPoly.Nonce {
        var bytes = [UInt8](repeating: 0, count: 12)
        var be = sequence.bigEndian
        withUnsafeBytes(of: &be) { raw in
            for i in 0..<8 { bytes[4 + i] = raw[i] }
        }
        guard let nonce = try? ChaChaPoly.Nonce(data: Data(bytes)) else {
            throw CrossScreenError.cryptoUnavailable
        }
        return nonce
    }

    private static func additionalData(sequence: UInt64) -> Data {
        var be = sequence.bigEndian
        return CrossScreenProtocolConstants.magic + withUnsafeBytes(of: &be) { Data($0) }
    }
}

struct CrossScreenHandshakeResult {
    let channel: CrossScreenSecureChannel
    let peerHello: CrossScreenHello
}

enum CrossScreenHandshake {
    private static let timeout: TimeInterval = 5

    static func performClient(transport: CrossScreenByteChannel, localInfo: CrossScreenLocalInfo) throws -> CrossScreenHandshakeResult {
        let deadline = Date().addingTimeInterval(timeout)
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let clientHello = CrossScreenHello(
            deviceID: localInfo.deviceID, deviceName: localInfo.name, model: localInfo.model,
            osVersion: localInfo.osVersion, role: localInfo.role,
            ephemeralKey: ephemeral.publicKey.rawRepresentation, nonce: randomNonce())
        let clientData = try encodeSorted(clientHello)
        try transport.writeFrame(clientData)
        let serverData = try transport.readFrame(maxBytes: CrossScreenProtocolConstants.maxFrameBytes, deadline: deadline)
        let serverHello = try decodeHello(serverData)
        try serverHello.validate()
        guard serverHello.deviceID != localInfo.deviceID else {
            throw CrossScreenError.malformedHandshake
        }
        let keys = try deriveKeys(clientHelloData: clientData, serverHelloData: serverData,
                                  privateKey: ephemeral, peerPublic: serverHello.ephemeralKey, isClient: true)
        return .init(channel: CrossScreenSecureChannel(transport: transport, sendKey: keys.send, receiveKey: keys.receive),
                     peerHello: serverHello)
    }

    static func performServer(transport: CrossScreenByteChannel, localInfo: CrossScreenLocalInfo) throws -> CrossScreenHandshakeResult {
        let deadline = Date().addingTimeInterval(timeout)
        let clientData = try transport.readFrame(maxBytes: CrossScreenProtocolConstants.maxFrameBytes, deadline: deadline)
        let clientHello = try decodeHello(clientData)
        try clientHello.validate()
        guard clientHello.deviceID != localInfo.deviceID else {
            throw CrossScreenError.malformedHandshake
        }
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let serverHello = CrossScreenHello(
            deviceID: localInfo.deviceID, deviceName: localInfo.name, model: localInfo.model,
            osVersion: localInfo.osVersion, role: localInfo.role,
            ephemeralKey: ephemeral.publicKey.rawRepresentation, nonce: randomNonce())
        let serverData = try encodeSorted(serverHello)
        try transport.writeFrame(serverData)
        let keys = try deriveKeys(clientHelloData: clientData, serverHelloData: serverData,
                                  privateKey: ephemeral, peerPublic: clientHello.ephemeralKey, isClient: false)
        return .init(channel: CrossScreenSecureChannel(transport: transport, sendKey: keys.send, receiveKey: keys.receive),
                     peerHello: clientHello)
    }

    private static func encodeSorted(_ hello: CrossScreenHello) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(hello)
    }

    private static func decodeHello(_ data: Data) throws -> CrossScreenHello {
        do {
            return try JSONDecoder().decode(CrossScreenHello.self, from: data)
        } catch {
            throw CrossScreenError.malformedHandshake
        }
    }

    private static func deriveKeys(clientHelloData: Data, serverHelloData: Data,
                                   privateKey: Curve25519.KeyAgreement.PrivateKey,
                                   peerPublic: Data, isClient: Bool) throws -> (send: SymmetricKey, receive: SymmetricKey) {
        guard let pub = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerPublic),
              let shared = try? privateKey.sharedSecretFromKeyAgreement(with: pub) else {
            throw CrossScreenError.cryptoUnavailable
        }
        var salt = CrossScreenProtocolConstants.magic
        salt.append(clientHelloData)
        salt.append(serverHelloData)
        let ikm = SymmetricKey(data: shared.withUnsafeBytes { Data($0) })
        let c2s = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt,
                                         info: Data("quintbar-companion-v2 c2s".utf8), outputByteCount: 32)
        let s2c = HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt,
                                         info: Data("quintbar-companion-v2 s2c".utf8), outputByteCount: 32)
        return isClient ? (c2s, s2c) : (s2c, c2s)
    }

    private static func randomNonce() -> Data {
        var bytes = [UInt8](repeating: 0, count: 24)
        for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255) }
        return Data(bytes)
    }
}

enum CrossScreenRuntimeInspector {
    static func isLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        if session["CGSSessionScreenIsLocked"] as? Bool == true { return true }
        if let onConsole = session["kCGSSessionOnConsoleKey"] as? Bool, !onConsole { return true }
        if let loginDone = session["kCGSessionLoginDoneKey"] as? Bool, !loginDone { return true }
        return false
    }

    static func isScreenAsleep() -> Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
    }

    static func isClamshellClosed() -> Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard root != 0 else { return false }
        defer { IOObjectRelease(root) }
        return (IORegistryEntryCreateCFProperty(root, "AppleClamshellState" as CFString,
                                                kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) == true
    }

    static func peerStatus(from info: CrossScreenLocalInfo, universalControlEnabled: Bool) -> CrossScreenPeerStatus {
        CrossScreenPeerStatus(
            deviceID: info.deviceID, name: info.name, model: info.model, osVersion: info.osVersion,
            screenOn: !isScreenAsleep(), locked: isLocked(),
            clamshell: isClamshellClosed(), universalControlEnabled: universalControlEnabled
        )
    }

    /// Minimum seconds elapsed since any local WindowServer pointer/scroll/keyboard event on this Mac.
    /// When Universal Control redirects the host's trackpad to a controlled Mac, this counter stops
    /// resetting on the host while resetting continuously on the controlled Mac.
    static func minLocalInputIdleSeconds() -> Double {
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .rightMouseDown,
            .leftMouseDragged, .rightMouseDragged, .scrollWheel, .keyDown
        ]
        var best = Double.greatestFiniteMagnitude
        for type in types {
            let value = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: type)
            if value.isFinite && value >= 0 && value < best {
                best = value
            }
        }
        return best.isFinite ? best : 3_600
    }
}
