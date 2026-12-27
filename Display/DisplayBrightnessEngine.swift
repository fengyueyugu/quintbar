import CoreGraphics
import Darwin
import Foundation
import IOKit
import ObjectiveC.runtime

// MARK: - Native DisplayServices Backlight Bridge

struct DisplayServicesDriver: Sendable {
    var canChange: @Sendable (CGDirectDisplayID) -> Bool
    var getBrightness: @Sendable (CGDirectDisplayID) -> Double?
    var setBrightness: @Sendable (CGDirectDisplayID, Double) -> Bool

    static let live: DisplayServicesDriver = {
        final class HandleBox: @unchecked Sendable {
            typealias CanFn = @convention(c) (CGDirectDisplayID) -> Bool
            typealias GetFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
            typealias SetFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

            let canFn: CanFn?
            let getFn: GetFn?
            let setFn: SetFn?

            init() {
                let handle = dlopen(
                    "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
                    RTLD_LAZY
                )
                if let handle {
                    canFn = dlsym(handle, "DisplayServicesCanChangeBrightness")
                        .map { unsafeBitCast($0, to: CanFn.self) }
                    getFn = dlsym(handle, "DisplayServicesGetBrightness")
                        .map { unsafeBitCast($0, to: GetFn.self) }
                    setFn = dlsym(handle, "DisplayServicesSetBrightness")
                        .map { unsafeBitCast($0, to: SetFn.self) }
                } else {
                    canFn = nil
                    getFn = nil
                    setFn = nil
                }
            }
        }

        let box = HandleBox()
        return DisplayServicesDriver(
            canChange: { displayID in
                if let canFn = box.canFn {
                    return canFn(displayID)
                }
                guard let getFn = box.getFn else { return false }
                var probe: Float = -1
                return getFn(displayID, &probe) == 0 && probe >= 0 && probe <= 1
            },
            getBrightness: { displayID in
                guard let getFn = box.getFn else { return nil }
                var value: Float = -1
                guard getFn(displayID, &value) == 0, value.isFinite else { return nil }
                return min(1.0, max(0.0, Double(value)))
            },
            setBrightness: { displayID, level in
                guard let setFn = box.setFn else { return false }
                let clamped = Float(min(1.0, max(0.0, level)))
                return setFn(displayID, clamped) == 0
            }
        )
    }()
}

// MARK: - Background-Isolated Apple Silicon IOAVService DDC/CI Actor

struct DisplayDDCProbeResult: Equatable, Sendable {
    let supported: Bool
    let normalizedBrightness: Double?
    let maximumRawValue: Int
}

protocol DisplayDDCTransport: Sendable {
    func probeLuminance(for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> DisplayDDCProbeResult
    func writeLuminance(_ normalized: Double, for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> Bool
    func invalidateCache(for storageKey: String?) async
}

/// Strictly isolates Apple Silicon `IOAVServiceReadI2C` / `IOAVServiceWriteI2C` off the main thread.
/// If a monitor or HDMI adapter NACKs/times out I2C (`0xe0114103`, ~6s), the main run loop never stalls
/// and the negative result is cached until display topology changes or the user explicitly requests re-probing.
actor DisplayDDCActor: DisplayDDCTransport {
    private typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias ReadI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias WriteI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private struct PendingLuminanceWrite: Sendable {
        let normalized: Double
        let fingerprint: DisplayHardwareFingerprint
        let externalIndex: Int
    }

    private let createFn: CreateWithServiceFn?
    private let readFn: ReadI2CFn?
    private let writeFn: WriteI2CFn?
    private var cache: [String: DisplayDDCProbeResult] = [:]
    private var lastWriteTimestamp: [String: UInt64] = [:]
    private var pendingWrites: [String: PendingLuminanceWrite] = [:]
    private var activeDrainers: Set<String> = []

    init() {
        let handle = dlopen(
            "/System/Library/PrivateFrameworks/IOMobileFramebuffer.framework/IOMobileFramebuffer",
            RTLD_LAZY
        ) ?? dlopen(nil, RTLD_LAZY)
        if let handle {
            createFn = dlsym(handle, "IOAVServiceCreateWithService")
                .map { unsafeBitCast($0, to: CreateWithServiceFn.self) }
            readFn = dlsym(handle, "IOAVServiceReadI2C")
                .map { unsafeBitCast($0, to: ReadI2CFn.self) }
            writeFn = dlsym(handle, "IOAVServiceWriteI2C")
                .map { unsafeBitCast($0, to: WriteI2CFn.self) }
        } else {
            createFn = nil
            readFn = nil
            writeFn = nil
        }
    }

    func invalidateCache(for storageKey: String?) {
        if let storageKey {
            cache.removeValue(forKey: storageKey)
            pendingWrites.removeValue(forKey: storageKey)
        } else {
            cache.removeAll()
            pendingWrites.removeAll()
        }
    }

    func probeLuminance(for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> DisplayDDCProbeResult {
        if fingerprint.isBuiltin {
            return DisplayDDCProbeResult(supported: false, normalizedBrightness: nil, maximumRawValue: 100)
        }
        if let hit = cache[fingerprint.storageKey] {
            return hit
        }
        guard let createFn, let readFn, let writeFn,
              let avService = copyMatchingExternalAVService(
                fingerprint: fingerprint,
                externalIndex: externalIndex,
                createFn: createFn
              ) else {
            let unsupported = DisplayDDCProbeResult(supported: false, normalizedBrightness: nil, maximumRawValue: 100)
            cache[fingerprint.storageKey] = unsupported
            return unsupported
        }

        // VESA DDC/CI Get VCP Feature (0x01) for Luminance (0x10)
        var request = Self.buildGetVCPPacket(vcpCode: 0x10)
        let writeRC = request.withUnsafeMutableBytes { ptr in
            writeFn(avService, 0x37, 0x51, ptr.baseAddress!, UInt32(ptr.count))
        }
        guard writeRC == KERN_SUCCESS else {
            let unsupported = DisplayDDCProbeResult(supported: false, normalizedBrightness: nil, maximumRawValue: 100)
            cache[fingerprint.storageKey] = unsupported
            return unsupported
        }

        try? await Task.sleep(nanoseconds: 45_000_000)

        var response = [UInt8](repeating: 0, count: 12)
        let readRC = response.withUnsafeMutableBytes { ptr in
            readFn(avService, 0x37, 0x00, ptr.baseAddress!, UInt32(ptr.count))
        }
        guard readRC == KERN_SUCCESS,
              let parsed = Self.parseGetVCPResponse(response, expectedVCP: 0x10) else {
            let unsupported = DisplayDDCProbeResult(supported: false, normalizedBrightness: nil, maximumRawValue: 100)
            cache[fingerprint.storageKey] = unsupported
            return unsupported
        }

        let normalized = min(1.0, max(0.0, Double(parsed.current) / Double(max(1, parsed.maximum))))
        let ok = DisplayDDCProbeResult(supported: true, normalizedBrightness: normalized, maximumRawValue: parsed.maximum)
        cache[fingerprint.storageKey] = ok
        return ok
    }

    func writeLuminance(_ normalized: Double, for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> Bool {
        guard !Task.isCancelled, !fingerprint.isBuiltin, let createFn, let writeFn else { return false }
        let key = fingerprint.storageKey
        let clamped = min(1.0, max(0.0, normalized))
        pendingWrites[key] = PendingLuminanceWrite(
            normalized: clamped,
            fingerprint: fingerprint,
            externalIndex: externalIndex
        )

        // Single-drainer latest-value coalescing per display: eliminates actor-reentrancy races
        // and prevents high-frequency 60-120Hz slider drags from violating VESA 55ms I2C spacing.
        guard activeDrainers.insert(key).inserted else {
            return true
        }
        defer { activeDrainers.remove(key) }

        var lastSucceeded = false
        while let current = pendingWrites.removeValue(forKey: key) {
            guard !Task.isCancelled else { return lastSucceeded }

            let now = DispatchTime.now().uptimeNanoseconds
            if let prev = lastWriteTimestamp[key], now > prev, (now - prev) < 55_000_000 {
                let waitNs = 55_000_000 - (now - prev)
                do {
                    try await Task.sleep(nanoseconds: waitNs)
                } catch {
                    return lastSucceeded
                }
            }
            guard !Task.isCancelled else { return lastSucceeded }

            // Re-coalesce if a newer slider value arrived during the 55ms VESA sleep window
            let target = pendingWrites.removeValue(forKey: key) ?? current
            let maxRaw = max(1, cache[key]?.maximumRawValue ?? 100)
            let rawValue = UInt16((target.normalized * Double(maxRaw)).rounded())

            guard let avService = copyMatchingExternalAVService(
                fingerprint: target.fingerprint,
                externalIndex: target.externalIndex,
                createFn: createFn
            ) else {
                return false
            }

            var packet = Self.buildSetVCPPacket(vcpCode: 0x10, value: rawValue)
            let rc = packet.withUnsafeMutableBytes { ptr in
                writeFn(avService, 0x37, 0x51, ptr.baseAddress!, UInt32(ptr.count))
            }
            lastWriteTimestamp[key] = DispatchTime.now().uptimeNanoseconds
            if rc == KERN_SUCCESS {
                cache[key] = DisplayDDCProbeResult(
                    supported: true,
                    normalizedBrightness: target.normalized,
                    maximumRawValue: maxRaw
                )
                lastSucceeded = true
            } else {
                lastSucceeded = false
            }
        }
        return lastSucceeded
    }

    // Pure DDC/CI packet helpers (exposed internal for deterministic unit testing)
    nonisolated static func buildGetVCPPacket(vcpCode: UInt8) -> [UInt8] {
        let b0: UInt8 = 0x82
        let b1: UInt8 = 0x01
        let checksum: UInt8 = 0x6E ^ 0x51 ^ b0 ^ b1 ^ vcpCode
        return [b0, b1, vcpCode, checksum]
    }

    nonisolated static func buildSetVCPPacket(vcpCode: UInt8, value: UInt16) -> [UInt8] {
        let b0: UInt8 = 0x84
        let b1: UInt8 = 0x03
        let hi = UInt8((value >> 8) & 0xFF)
        let lo = UInt8(value & 0xFF)
        let checksum: UInt8 = 0x6E ^ 0x51 ^ b0 ^ b1 ^ vcpCode ^ hi ^ lo
        return [b0, b1, vcpCode, hi, lo, checksum]
    }

    nonisolated static func parseGetVCPResponse(
        _ bytes: [UInt8],
        expectedVCP: UInt8
    ) -> (current: Int, maximum: Int)? {
        guard bytes.count >= 11 else { return nil }
        // Reply format: [sourceAddr (0x6E), length (0x88), 0x02 (VCP reply), resultCode (0x00), vcpCode, type, maxHi, maxLo, curHi, curLo, checksum]
        let length = Int(bytes[1] & 0x7F)
        guard length == 8,
              bytes[2] == 0x02,
              bytes[3] == 0x00,
              bytes[4] == expectedVCP else {
            return nil
        }
        // Validate XOR checksum: initial 0x50 (host virtual address) XOR bytes[0..9] == bytes[10]
        var xorAcc: UInt8 = 0x50
        for i in 0..<10 {
            xorAcc ^= bytes[i]
        }
        // Some monitors omit or use 0x6E seed in reply checksum; accept either standard 0x50 or 0x00 seed when VCP fields are valid
        var altAcc: UInt8 = 0x00
        for i in 0..<10 {
            altAcc ^= bytes[i]
        }
        guard bytes[10] == xorAcc || bytes[10] == altAcc else {
            return nil
        }
        let maxVal = (Int(bytes[6]) << 8) | Int(bytes[7])
        let curVal = (Int(bytes[8]) << 8) | Int(bytes[9])
        guard maxVal > 0, maxVal <= 65535, curVal >= 0, curVal <= maxVal else {
            return nil
        }
        return (curVal, maxVal)
    }

    private func copyMatchingExternalAVService(
        fingerprint: DisplayHardwareFingerprint,
        externalIndex: Int,
        createFn: CreateWithServiceFn
    ) -> CFTypeRef? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("DCPAVServiceProxy"),
            &iterator
        ) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var externalServices: [io_service_t] = []
        defer { externalServices.forEach { IOObjectRelease($0) } }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            var props: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(entry, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = props?.takeRetainedValue() as? [String: Any],
               (dict["Location"] as? String) == "External" {
                if Self.ancestryMatches(entry: entry, productID: fingerprint.productID, serialNumber: fingerprint.serialNumber),
                   let av = createFn(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                    IOObjectRelease(entry)
                    return av
                }
                externalServices.append(entry)
            } else {
                IOObjectRelease(entry)
            }
            entry = IOIteratorNext(iterator)
        }

        guard !externalServices.isEmpty else { return nil }
        let chosenIndex = externalServices.indices.contains(externalIndex) ? externalIndex : 0
        return createFn(kCFAllocatorDefault, externalServices[chosenIndex])?.takeRetainedValue()
    }

    private static func ancestryMatches(entry: io_registry_entry_t, productID: UInt32, serialNumber: UInt32) -> Bool {
        var current = entry
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }

        for _ in 0..<7 {
            var parent: io_registry_entry_t = 0
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS, parent != 0 else {
                break
            }
            IOObjectRelease(current)
            current = parent

            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(current, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let displayAttrs = dict["DisplayAttributes"] as? [String: Any],
                  let productAttrs = displayAttrs["ProductAttributes"] as? [String: Any],
                  let pid = productAttrs["ProductID"] as? Int else {
                continue
            }
            if pid == Int(productID) {
                if serialNumber != 0, let sn = productAttrs["SerialNumber"] as? Int, sn != 0 {
                    return sn == Int(serialNumber)
                }
                return true
            }
        }
        return false
    }
}

// MARK: - Software Gamma Transfer Driver

struct DisplayGammaDriver: Sendable {
    var applyFormula: @Sendable (CGDirectDisplayID, DisplayGammaFormula) -> Bool
    var restoreAll: @Sendable () -> Void

    static let live = DisplayGammaDriver(
        applyFormula: { displayID, formula in
            CGSetDisplayTransferByFormula(
                displayID,
                0, formula.redMax, 1.0,
                0, formula.greenMax, 1.0,
                0, formula.blueMax, 1.0
            ) == .success
        },
        restoreAll: {
            CGDisplayRestoreColorSyncSettings()
        }
    )
}

// MARK: - System Night Shift Bridge (CoreBrightness CBBlueLightClient with Runtime Type-Encoding Guard)

struct SystemNightShiftState: Equatable, Sendable {
    var isSupported: Bool
    var isEnabled: Bool
    var strength: Double // 0.0 ... 1.0
}

struct SystemNightShiftDriver: Sendable {
    var readState: @Sendable () -> SystemNightShiftState
    var setEnabled: @Sendable (Bool) -> Bool
    var setStrength: @Sendable (Double) -> Bool

    static let statusBufferCapacity = 512

    /// Validates that `getBlueLightStatus:` takes a pointer to a struct starting with `{?=BBBi`
    /// AND uses Objective-C `NSGetSizeAndAlignment` to guarantee the full struct fits within `bufferCapacity`.
    static func validateStatusTypeEncoding(_ encoding: String, bufferCapacity: Int = statusBufferCapacity) -> Bool {
        guard let ptrRange = encoding.range(of: "^{?=BBBi") else { return false }
        let structStart = encoding.index(after: ptrRange.lowerBound)
        let structEncoding = String(encoding[structStart...])
        var actualSize: Int = 0
        var actualAlign: Int = 0
        return structEncoding.withCString { cStr in
            _ = NSGetSizeAndAlignment(cStr, &actualSize, &actualAlign)
            return actualSize >= 2 && actualSize <= bufferCapacity
        }
    }

    static func validateStrengthGetterEncoding(_ encoding: String) -> Bool {
        encoding.contains("^f")
    }

    static func validateSetEnabledEncoding(_ encoding: String) -> Bool {
        encoding.contains(":8B") || encoding.contains(":8c")
    }

    static func validateSetStrengthEncoding(_ encoding: String) -> Bool {
        encoding.contains(":8f") && (encoding.contains("B20") || encoding.contains("c20"))
    }

    static let live: SystemNightShiftDriver = {
        final class Bridge: @unchecked Sendable {
            private let lock = NSLock()
            private let clientClass: NSObject.Type?

            init() {
                _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
                clientClass = NSClassFromString("CBBlueLightClient") as? NSObject.Type
            }

            func readState() -> SystemNightShiftState {
                lock.lock()
                defer { lock.unlock() }
                guard let cls = clientClass else {
                    return SystemNightShiftState(isSupported: false, isEnabled: false, strength: 0.5)
                }
                let supportedSel = NSSelectorFromString("supportsBlueLightReduction")
                if cls.responds(to: supportedSel) {
                    typealias ClassBoolFn = @convention(c) (AnyClass, Selector) -> ObjCBool
                    if let m = class_getClassMethod(cls, supportedSel),
                       let enc = method_getTypeEncoding(m).map({ String(cString: $0) }),
                       (enc.hasPrefix("B") || enc.hasPrefix("c")) {
                        let fn = unsafeBitCast(method_getImplementation(m), to: ClassBoolFn.self)
                        if !fn(cls, supportedSel).boolValue {
                            return SystemNightShiftState(isSupported: false, isEnabled: false, strength: 0.5)
                        }
                    }
                }

                let obj = cls.init()
                let statusSel = NSSelectorFromString("getBlueLightStatus:")
                let strengthSel = NSSelectorFromString("getStrength:")
                guard let statusMethod = class_getInstanceMethod(cls, statusSel),
                      let encPtr = method_getTypeEncoding(statusMethod) else {
                    return SystemNightShiftState(isSupported: false, isEnabled: false, strength: 0.5)
                }
                let encoding = String(cString: encPtr)
                guard SystemNightShiftDriver.validateStatusTypeEncoding(
                    encoding,
                    bufferCapacity: SystemNightShiftDriver.statusBufferCapacity
                ) else {
                    return SystemNightShiftState(isSupported: false, isEnabled: false, strength: 0.5)
                }
                typealias GetStatusFn = @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer) -> ObjCBool
                let statusFn = unsafeBitCast(method_getImplementation(statusMethod), to: GetStatusFn.self)
                var buffer = [UInt8](repeating: 0, count: SystemNightShiftDriver.statusBufferCapacity)
                let ok = buffer.withUnsafeMutableBytes { ptr in
                    statusFn(obj, statusSel, ptr.baseAddress!)
                }
                guard ok.boolValue else {
                    return SystemNightShiftState(isSupported: false, isEnabled: false, strength: 0.5)
                }
                let enabled = buffer[1] != 0

                var strengthValue: Float = 0.5
                if let strengthMethod = class_getInstanceMethod(cls, strengthSel),
                   let strEncPtr = method_getTypeEncoding(strengthMethod),
                   SystemNightShiftDriver.validateStrengthGetterEncoding(String(cString: strEncPtr)) {
                    typealias GetStrengthFn = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<Float>) -> ObjCBool
                    let strengthFn = unsafeBitCast(method_getImplementation(strengthMethod), to: GetStrengthFn.self)
                    _ = strengthFn(obj, strengthSel, &strengthValue)
                }
                return SystemNightShiftState(
                    isSupported: true,
                    isEnabled: enabled,
                    strength: min(1.0, max(0.0, Double(strengthValue)))
                )
            }

            func setEnabled(_ enabled: Bool) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard let cls = clientClass else { return false }
                let sel = NSSelectorFromString("setEnabled:")
                guard let method = class_getInstanceMethod(cls, sel),
                      let encPtr = method_getTypeEncoding(method),
                      SystemNightShiftDriver.validateSetEnabledEncoding(String(cString: encPtr)) else {
                    return false
                }
                let obj = cls.init()
                typealias SetEnabledFn = @convention(c) (AnyObject, Selector, ObjCBool) -> ObjCBool
                let fn = unsafeBitCast(method_getImplementation(method), to: SetEnabledFn.self)
                return fn(obj, sel, ObjCBool(enabled)).boolValue
            }

            func setStrength(_ strength: Double) -> Bool {
                lock.lock()
                defer { lock.unlock() }
                guard let cls = clientClass else { return false }
                let sel = NSSelectorFromString("setStrength:commit:")
                guard let method = class_getInstanceMethod(cls, sel),
                      let encPtr = method_getTypeEncoding(method),
                      SystemNightShiftDriver.validateSetStrengthEncoding(String(cString: encPtr)) else {
                    return false
                }
                let obj = cls.init()
                typealias SetStrengthFn = @convention(c) (AnyObject, Selector, Float, ObjCBool) -> ObjCBool
                let fn = unsafeBitCast(method_getImplementation(method), to: SetStrengthFn.self)
                return fn(obj, sel, Float(min(1.0, max(0.0, strength))), ObjCBool(true)).boolValue
            }
        }

        let bridge = Bridge()
        return SystemNightShiftDriver(
            readState: { bridge.readState() },
            setEnabled: { bridge.setEnabled($0) },
            setStrength: { bridge.setStrength($0) }
        )
    }()
}
