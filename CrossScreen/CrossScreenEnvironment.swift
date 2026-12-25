import AppKit
import CoreFoundation
import CoreGraphics
import Foundation
import IOKit.pwr_mgt

struct CrossScreenUniversalControlSavedState: Codable, Equatable, Sendable {
    var disable: Bool?
    var disableMagicEdges: Bool?
    var automaticallyReconnect: Bool?
}

struct CrossScreenUniversalControlBridge {
    var inspect: () -> UniversalControlChecks
    var suspend: () -> (saved: CrossScreenUniversalControlSavedState, applied: Bool)?
    var restore: (CrossScreenUniversalControlSavedState) -> Bool
    var enableAll: () -> Bool

    static let live = CrossScreenUniversalControlBridge(
        inspect: { CrossScreenUniversalControlInspector.inspect() },
        suspend: { CrossScreenUniversalControlController.suspend() },
        restore: { CrossScreenUniversalControlController.restore($0) },
        enableAll: { CrossScreenUniversalControlController.enableAll() }
    )
}

enum CrossScreenSystemSettingsLinks {
    static func openDisplaysSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openBluetoothSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openHandoffSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

enum CrossScreenUniversalControlInspector {
    static let domain = "com.apple.universalcontrol"

    static func readByHostValue(_ key: String, domain: String = Self.domain) -> Any? {
        CFPreferencesCopyValue(key as CFString, domain as CFString,
                               kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
            ?? CFPreferencesCopyAppValue(key as CFString, domain as CFString)
    }

    static func readBool(_ value: Any?) -> Bool? {
        if let boolean = value as? Bool { return boolean }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    static func inspect(read: ((String, String) -> Any?)? = nil) -> UniversalControlChecks {
        let lookup: (String, String) -> Any? = read ?? { domain, key in
            readByHostValue(key, domain: domain)
        }
        func toggle(_ domain: String, _ keys: [(key: String, inverted: Bool)]) -> UniversalControlChecks.Check {
            for item in keys {
                guard let boolean = readBool(lookup(domain, item.key)) else { continue }
                let enabled = item.inverted ? !boolean : boolean
                return enabled ? .enabled : .disabled
            }
            return .unknown
        }
        let main = toggle(domain, [("Disable", true)])
        let edge = toggle(domain, [("DisableMagicEdges", true), ("DisableEdge", true)])
        let reconnect = toggle(domain, [("AutomaticallyReconnect", false), ("DisableAutoConnect", true)])
        let handoff: UniversalControlChecks.Check
        if let value = readBool(lookup("com.apple.sharingd", "Handoff")) {
            handoff = value ? .enabled : .disabled
        } else if let value = readBool(lookup("com.apple.Sharing", "Handoff")) {
            handoff = value ? .enabled : .disabled
        } else if let value = readBool(lookup("com.apple.coreservices.useractivityd", "ActivityAdvertisingAllowed")) {
            handoff = value ? .enabled : .disabled
        } else {
            handoff = .unknown
        }
        return UniversalControlChecks(mainSwitch: main, edgePush: edge, autoReconnect: reconnect, handoff: handoff)
    }
}

enum CrossScreenUniversalControlController {
    private static let domain = CrossScreenUniversalControlInspector.domain as CFString
    /// Exact Darwin notification registered by `/System/Library/CoreServices/UniversalControl.app`.
    static let preferencesChangedNotification = "com.apple.universalcontrol.notifications.displays-preferences"

    private static func readRawByHostBool(_ key: String) -> Bool? {
        let value = CFPreferencesCopyValue(key as CFString, domain,
                                           kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        return CrossScreenUniversalControlInspector.readBool(value)
    }

    private static func writeByHostBool(_ key: String, value: Bool?) {
        CFPreferencesSetValue(key as CFString, value.map { $0 as CFBoolean }, domain,
                              kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    static func postPreferencesChanged() {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(
            center,
            CFNotificationName(preferencesChangedNotification as CFString),
            nil, nil, true
        )
    }

    static func suspend() -> (saved: CrossScreenUniversalControlSavedState, applied: Bool)? {
        let saved = CrossScreenUniversalControlSavedState(
            disable: readRawByHostBool("Disable"),
            disableMagicEdges: readRawByHostBool("DisableMagicEdges"),
            automaticallyReconnect: readRawByHostBool("AutomaticallyReconnect")
        )
        writeByHostBool("Disable", value: true)
        writeByHostBool("DisableMagicEdges", value: true)
        writeByHostBool("AutomaticallyReconnect", value: false)
        let synced = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        postPreferencesChanged()
        let applied = synced &&
            readRawByHostBool("Disable") == true &&
            readRawByHostBool("DisableMagicEdges") == true &&
            readRawByHostBool("AutomaticallyReconnect") == false
        return (saved, applied)
    }

    static func restore(_ saved: CrossScreenUniversalControlSavedState) -> Bool {
        // When resuming interconnect, ensure Universal Control is actually enabled
        // even if it had been off when `suspend()` was clicked.
        let targetDisable = (saved.disable == true) ? false : (saved.disable ?? false)
        let targetMagicEdges = (saved.disableMagicEdges == true) ? false : (saved.disableMagicEdges ?? false)
        let targetAutoReconnect = (saved.automaticallyReconnect == false) ? true : (saved.automaticallyReconnect ?? true)
        writeByHostBool("Disable", value: targetDisable)
        writeByHostBool("DisableMagicEdges", value: targetMagicEdges)
        writeByHostBool("AutomaticallyReconnect", value: targetAutoReconnect)
        let synced = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        postPreferencesChanged()
        return synced &&
            readRawByHostBool("Disable") == targetDisable &&
            readRawByHostBool("DisableMagicEdges") == targetMagicEdges &&
            readRawByHostBool("AutomaticallyReconnect") == targetAutoReconnect
    }

    static func enableAll() -> Bool {
        writeByHostBool("Disable", value: false)
        writeByHostBool("DisableMagicEdges", value: false)
        writeByHostBool("AutomaticallyReconnect", value: true)
        let synced = CFPreferencesSynchronize(domain, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
        postPreferencesChanged()
        return synced &&
            readRawByHostBool("Disable") == false &&
            readRawByHostBool("DisableMagicEdges") == false &&
            readRawByHostBool("AutomaticallyReconnect") == true
    }
}

enum CrossScreenWakeService {
    /// Requests a transient local user-activity display wake (`caffeinate -u -t 5` semantics).
    static func wakeForPeer() -> CrossScreenWakeResult {
        let before = CrossScreenRuntimeInspector.isScreenAsleep()
        var assertionID: IOPMAssertionID = 0
        let result = IOPMAssertionDeclareUserActivity("QuintBar 通用控制有线伴侣亮屏联动" as CFString,
                                                       kIOPMUserActiveLocal, &assertionID)
        if result == kIOReturnSuccess, assertionID != 0 {
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 5) {
                IOPMAssertionRelease(assertionID)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if result == kIOReturnSuccess {
            return CrossScreenWakeResult(acknowledged: true, returnCode: result,
                                         detail: before ? "已请求系统点亮屏幕（仅本次）" : "对端屏幕已处于点亮状态",
                                         timestamp: now)
        }
        return CrossScreenWakeResult(acknowledged: false, returnCode: result,
                                     detail: "系统未接受亮屏请求（\(result)）；若对端已系统睡眠或合盖无外接屏，请打开上盖或接外接屏",
                                     timestamp: now)
    }
}

final class CrossScreenDisplayMonitor {
    private let lock = NSLock()
    private let isAwake: () -> Bool
    private var lastAwake = true
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    var onBecameActive: (() -> Void)?

    init(isAwake: @escaping () -> Bool = {
        !CrossScreenRuntimeInspector.isScreenAsleep() && !CrossScreenRuntimeInspector.isLocked()
    }) {
        self.isAwake = isAwake
    }

    func start() {
        stop()
        let center = NSWorkspace.shared.notificationCenter
        let names: [NSNotification.Name] = [
            NSWorkspace.screensDidWakeNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.didWakeNotification, NSWorkspace.willSleepNotification
        ]
        for name in names {
            workspaceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.evaluate()
            })
        }
        let distributed = DistributedNotificationCenter.default()
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            distributedObservers.append(distributed.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                self?.evaluate()
            })
        }
        lock.lock()
        lastAwake = isAwake()
        lock.unlock()
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { center.removeObserver(observer) }
        workspaceObservers.removeAll()
        let distributed = DistributedNotificationCenter.default()
        for observer in distributedObservers { distributed.removeObserver(observer) }
        distributedObservers.removeAll()
    }

    func evaluate() {
        let awake = isAwake()
        lock.lock()
        let wasAwake = lastAwake
        lastAwake = awake
        lock.unlock()
        if awake && !wasAwake {
            DispatchQueue.main.async { [weak self] in self?.onBecameActive?() }
        }
    }
}

enum CrossScreenLocalEnvironment {
    static func localInfo(identity: CrossScreenIdentity, role: CrossScreenRole) -> CrossScreenLocalInfo {
        var info = CrossScreenLocalInfo()
        info.deviceID = identity.deviceID
        info.role = role
        info.addresses = CrossScreenThunderboltInterfaces.addresses(requireThunderbolt: true).map(\.displayName)
        info.screenOn = !CrossScreenRuntimeInspector.isScreenAsleep()
        info.locked = CrossScreenRuntimeInspector.isLocked()
        info.clamshell = CrossScreenRuntimeInspector.isClamshellClosed()
        return info
    }
}
