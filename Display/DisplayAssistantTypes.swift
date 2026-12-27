import CoreGraphics
import Foundation

/// Stable hardware identity of a display across hotplugs, reboot, and arrangement index shifts.
struct DisplayHardwareFingerprint: Codable, Hashable, Sendable {
    let isBuiltin: Bool
    let vendorID: UInt32
    let productID: UInt32
    let serialNumber: UInt32

    var storageKey: String {
        if isBuiltin {
            return String(format: "builtin-%04x-%04x", vendorID, productID)
        }
        if serialNumber != 0 {
            return String(format: "ext-%04x-%04x-%08x", vendorID, productID, serialNumber)
        }
        return String(format: "ext-%04x-%04x", vendorID, productID)
    }

    var shortHexLabel: String {
        String(format: "VID 0x%04X · PID 0x%04X", vendorID, productID)
    }
}

/// Brightness control backend selected for a display, never faking hardware backlight when falling back to Gamma.
enum DisplayBrightnessChannel: String, Codable, Equatable, Sendable {
    case nativeBacklight
    case hardwareDDC
    case softwareGamma

    var badgeTitle: String {
        switch self {
        case .nativeBacklight: return "原生背光"
        case .hardwareDDC: return "硬件 DDC/CI"
        case .softwareGamma: return "软件调暗"
        }
    }

    var symbolName: String {
        switch self {
        case .nativeBacklight: return "sun.max.fill"
        case .hardwareDDC: return "cable.connector"
        case .softwareGamma: return "circle.lefthalf.filled"
        }
    }

    var explanation: String {
        switch self {
        case .nativeBacklight:
            return "通过 macOS 原生背光接口直接调节物理屏幕亮度。"
        case .hardwareDDC:
            return "通过视频线 DDC/CI (VCP 0x10) 异步调节外接显示器物理背光。"
        case .softwareGamma:
            return "当前线缆或显示器 OSD 未响应 DDC/CI 硬件调光，已启用可逆 Gamma 软件调暗（退出或重置自动还原原色彩）。"
        }
    }

    var isHardwareBacklight: Bool {
        self == .nativeBacklight || self == .hardwareDDC
    }
}

/// Per-display user preferences persisted by `DisplayHardwareFingerprint.storageKey`.
struct DisplaySavedProfile: Codable, Equatable, Sendable {
    var softwareBrightness: Double = 1.0
    var ddcBrightness: Double? = nil
    var warmth: Double = 0.0

    func clamped() -> DisplaySavedProfile {
        var copy = self
        copy.softwareBrightness = min(1.0, max(0.0, copy.softwareBrightness))
        if let ddc = copy.ddcBrightness {
            copy.ddcBrightness = min(1.0, max(0.0, ddc))
        }
        copy.warmth = min(1.0, max(0.0, copy.warmth))
        return copy
    }
}

/// Pure, deterministic RGB Gamma transfer upper-bound curve for software dimming and per-display warmth.
/// Enforces a strict minimum gain floor (`0.22`) so dragging brightness to `0%` can never black out the desktop.
struct DisplayGammaFormula: Equatable, Sendable {
    static let minimumGainFloor: Double = 0.22

    let redMax: Float
    let greenMax: Float
    let blueMax: Float

    var isIdentity: Bool {
        abs(redMax - 1.0) < 0.002 && abs(greenMax - 1.0) < 0.002 && abs(blueMax - 1.0) < 0.002
    }

    static func compute(softwareBrightness: Double, warmth: Double) -> DisplayGammaFormula {
        let b = min(1.0, max(0.0, softwareBrightness))
        let w = min(1.0, max(0.0, warmth))
        let gain = minimumGainFloor + (1.0 - minimumGainFloor) * b
        let r = Float(min(1.0, max(minimumGainFloor, gain)))
        let g = Float(min(1.0, max(minimumGainFloor * 0.84, gain * (1.0 - 0.15 * w))))
        let bl = Float(min(1.0, max(minimumGainFloor * 0.62, gain * (1.0 - 0.38 * w))))
        return DisplayGammaFormula(redMax: r, greenMax: g, blueMax: bl)
    }
}

/// Active 15-second mode-change confirmation state; automatically reverts if unconfirmed before countdown expires.
struct DisplayPendingConfirmation: Equatable, Sendable {
    let displayID: CGDirectDisplayID
    let displayName: String
    let previousModeID: Int32
    let targetModeID: Int32
    let previousSummary: String
    let targetSummary: String
    var remainingSeconds: Int
}
