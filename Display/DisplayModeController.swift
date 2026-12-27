import AppKit
import Combine
import CoreGraphics
import Foundation

enum DisplayModeSwitchError: LocalizedError, Equatable, Sendable {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

@MainActor
final class DisplayModeController: ObservableObject {
    nonisolated static let profilesDefaultsKey = "displayAssistant.profiles.v1"
    nonisolated static let defaultConfirmationSeconds = 15

    struct Row: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let fingerprint: DisplayHardwareFingerprint
        let name: String
        let vendorID: UInt32
        let productID: UInt32
        let serialNumber: UInt32
        let width: Int
        let height: Int
        let pixelWidth: Int
        let pixelHeight: Int
        let refreshRate: Double
        let isBuiltin: Bool
        let isMainDisplay: Bool
        let frame: CGRect
        let brightnessChannel: DisplayBrightnessChannel
        let brightness: Double
        let warmth: Double
        let isProbingDDC: Bool
        let resolutionGroups: [DisplayResolutionGroup]
        let preset: DisplayHiDPIPreset?
        let clearModeAvailable: Bool
        let nativeModeAvailable: Bool
        let clearModeActive: Bool
        let nativeModeActive: Bool
        let override: OverrideState

        var isHiDPI: Bool { pixelWidth > width && pixelHeight > height }
        var currentText: String {
            let hz = refreshRate > 0 ? " · \(Int(refreshRate.rounded())) Hz" : ""
            return "界面 \(width) × \(height) · 渲染 \(pixelWidth) × \(pixelHeight)\(hz)"
        }
        var compactText: String {
            let hz = refreshRate > 0 ? " · \(Int(refreshRate.rounded()))Hz" : ""
            return "\(width)×\(height)\(isHiDPI ? " HiDPI" : "")\(hz)"
        }
    }

    enum OverrideState: Equatable {
        case missing
        case managed
        case external
    }

    struct DisplaySnapshot: Sendable {
        let id: CGDirectDisplayID
        let name: String
        let vendorID: UInt32
        let productID: UInt32
        let serialNumber: UInt32
        let isBuiltin: Bool
        let isMainDisplay: Bool
        let frame: CGRect
        let currentMode: DisplayModeMetrics
        let availableModes: [DisplayModeMetrics]
    }

    @Published private(set) var displays: [Row] = []
    @Published var selectedDisplayID: CGDirectDisplayID?
    @Published private(set) var nightShift: SystemNightShiftState = .init(isSupported: false, isEnabled: false, strength: 0.5)
    @Published private(set) var pendingConfirmation: DisplayPendingConfirmation?
    @Published private(set) var isBusy = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var needsRestart = false

    private let fileManager: FileManager
    private let defaults: UserDefaults
    private let overrideRoot: URL
    private let backupRoot: URL
    private let displayServices: DisplayServicesDriver
    private let ddcTransport: any DisplayDDCTransport
    private let gammaDriver: DisplayGammaDriver
    private let nightShiftDriver: SystemNightShiftDriver
    private let snapshotProvider: @MainActor () -> [DisplaySnapshot]
    private let modeApplier: @MainActor (CGDirectDisplayID, Int32, Bool) -> Result<Void, DisplayModeSwitchError>
    private let mouseLocationProvider: @MainActor () -> CGPoint
    private let confirmationSeconds: Int
    private let confirmationTickNanoseconds: UInt64

    private var savedProfiles: [String: DisplaySavedProfile] = [:]
    private var ddcStates: [String: DisplayDDCProbeResult] = [:]
    private var probingDDCKeys: Set<String> = []
    private var activeGammaDisplayIDs: Set<CGDirectDisplayID> = []
    private var confirmationTask: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    init(
        fileManager: FileManager = .default,
        defaults: UserDefaults = .standard,
        overrideRoot: URL = URL(fileURLWithPath: DisplayHiDPIPreset.overrideRootPath, isDirectory: true),
        backupRoot: URL? = nil,
        displayServices: DisplayServicesDriver = .live,
        ddcTransport: (any DisplayDDCTransport)? = nil,
        gammaDriver: DisplayGammaDriver = .live,
        nightShiftDriver: SystemNightShiftDriver = .live,
        snapshotProvider: (@MainActor () -> [DisplaySnapshot])? = nil,
        modeApplier: (@MainActor (CGDirectDisplayID, Int32, Bool) -> Result<Void, DisplayModeSwitchError>)? = nil,
        mouseLocationProvider: (@MainActor () -> CGPoint)? = nil,
        confirmationSeconds: Int = DisplayModeController.defaultConfirmationSeconds,
        confirmationTickNanoseconds: UInt64 = 1_000_000_000
    ) {
        self.fileManager = fileManager
        self.defaults = defaults
        self.overrideRoot = overrideRoot
        self.backupRoot = backupRoot ?? URL.applicationSupportDirectory
            .appendingPathComponent("QuintBar", isDirectory: true)
            .appendingPathComponent("DisplayOverrides", isDirectory: true)
            .appendingPathComponent("Backup", isDirectory: true)
        self.displayServices = displayServices
        self.ddcTransport = ddcTransport ?? DisplayDDCActor()
        self.gammaDriver = gammaDriver
        self.nightShiftDriver = nightShiftDriver
        self.snapshotProvider = snapshotProvider ?? Self.liveSnapshots
        self.modeApplier = modeApplier ?? Self.liveApplyMode
        self.mouseLocationProvider = mouseLocationProvider ?? { NSEvent.mouseLocation }
        self.confirmationSeconds = max(1, confirmationSeconds)
        self.confirmationTickNanoseconds = confirmationTickNanoseconds

        if let raw = defaults.data(forKey: Self.profilesDefaultsKey),
           let decoded = try? JSONDecoder().decode([String: DisplaySavedProfile].self, from: raw) {
            self.savedProfiles = decoded.mapValues { $0.clamped() }
        }

        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.restoreAllSoftwareGamma()
            }
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    var selectedDisplay: Row? {
        if let selectedDisplayID, let match = displays.first(where: { $0.id == selectedDisplayID }) {
            return match
        }
        return displays.first
    }

    var activeMouseDisplay: Row? {
        let point = mouseLocationProvider()
        if let match = displays.first(where: { $0.frame.contains(point) }) {
            return match
        }
        return displays.first(where: \.isMainDisplay) ?? displays.first
    }

    var summaryStatus: String {
        if let pending = pendingConfirmation {
            return "待确认显示模式（\(pending.remainingSeconds)s）"
        }
        if displays.count > 1 {
            return "\(displays.count) 台显示器已连接"
        }
        if let row = displays.first {
            return row.compactText
        }
        return "多屏亮度、清晰缩放与刷新率"
    }

    // MARK: - Refreshing Topology & Background DDC Capability Discovery

    func refresh() {
        nightShift = nightShiftDriver.readState()
        // Sort snapshots canonically up-front so externalOrdinal is 100% consistent across refresh/reprobe/write
        let snapshots = snapshotProvider().sorted {
            if $0.isMainDisplay != $1.isMainDisplay { return $0.isMainDisplay }
            if $0.isBuiltin != $1.isBuiltin { return !$0.isBuiltin }
            let leftName = $0.name
            let rightName = $1.name
            if leftName != rightName { return leftName.localizedStandardCompare(rightName) == .orderedAscending }
            return $0.id < $1.id
        }

        // Evict cached DDC negative/positive state for displays that were unplugged so swapping cables re-probes cleanly
        let onlineKeys = Set(snapshots.map {
            DisplayHardwareFingerprint(
                isBuiltin: $0.isBuiltin,
                vendorID: $0.vendorID,
                productID: $0.productID,
                serialNumber: $0.serialNumber
            ).storageKey
        })
        let disconnectedKeys = Set(ddcStates.keys).subtracting(onlineKeys)
        if !disconnectedKeys.isEmpty {
            for goneKey in disconnectedKeys {
                ddcStates.removeValue(forKey: goneKey)
            }
            Task { [ddcTransport] in
                for goneKey in disconnectedKeys {
                    await ddcTransport.invalidateCache(for: goneKey)
                }
            }
        }

        var rows: [Row] = []
        var externalOrdinal = 0
        var pendingDDCProbes: [(DisplayHardwareFingerprint, Int)] = []
        var desiredGammaFormulas: [(CGDirectDisplayID, DisplayGammaFormula)] = []

        for snap in snapshots {
            let fp = DisplayHardwareFingerprint(
                isBuiltin: snap.isBuiltin,
                vendorID: snap.vendorID,
                productID: snap.productID,
                serialNumber: snap.serialNumber
            )
            let extIdx: Int
            if snap.isBuiltin {
                extIdx = -1
            } else {
                extIdx = externalOrdinal
                externalOrdinal += 1
            }

            let profile = savedProfiles[fp.storageKey] ?? DisplaySavedProfile()
            let nativeSupported = displayServices.canChange(snap.id)
            let ddcCached = ddcStates[fp.storageKey]

            let channel: DisplayBrightnessChannel
            let resolvedBrightness: Double
            var isProbing = false

            if nativeSupported {
                channel = .nativeBacklight
                resolvedBrightness = displayServices.getBrightness(snap.id) ?? 0.75
            } else if let ddcCached {
                if ddcCached.supported {
                    channel = .hardwareDDC
                    resolvedBrightness = profile.ddcBrightness ?? ddcCached.normalizedBrightness ?? 0.75
                } else {
                    channel = .softwareGamma
                    resolvedBrightness = profile.softwareBrightness
                }
            } else if !snap.isBuiltin {
                channel = .softwareGamma
                resolvedBrightness = profile.softwareBrightness
                if !probingDDCKeys.contains(fp.storageKey) {
                    isProbing = true
                    pendingDDCProbes.append((fp, extIdx))
                } else {
                    isProbing = true
                }
            } else {
                channel = .softwareGamma
                resolvedBrightness = profile.softwareBrightness
            }

            let effectiveSoftBri = channel == .softwareGamma ? resolvedBrightness : 1.0
            let formula = DisplayGammaFormula.compute(softwareBrightness: effectiveSoftBri, warmth: profile.warmth)
            if !formula.isIdentity {
                desiredGammaFormulas.append((snap.id, formula))
            }

            let preset = DisplayHiDPIPreset.match(vendorID: snap.vendorID, productID: snap.productID)
            let clearMode = preset.flatMap { DisplayModePolicy.clearMode(in: snap.availableModes, for: $0) }
            let nativeMode = preset.flatMap { DisplayModePolicy.nativeMode(in: snap.availableModes, for: $0) }
            let isClear = preset.map {
                snap.currentMode.width == $0.logicalWidth && snap.currentMode.height == $0.logicalHeight &&
                    snap.currentMode.pixelWidth == $0.backingWidth && snap.currentMode.pixelHeight == $0.backingHeight
            } ?? false
            let isNative = preset.map {
                snap.currentMode.width == $0.panelWidth && snap.currentMode.height == $0.panelHeight &&
                    snap.currentMode.pixelWidth == $0.panelWidth && snap.currentMode.pixelHeight == $0.panelHeight
            } ?? false

            let groups = DisplayModeCatalog.buildGroups(
                from: snap.availableModes,
                currentWidth: snap.currentMode.width,
                currentHeight: snap.currentMode.height,
                nativePixelWidth: preset?.panelWidth,
                nativePixelHeight: preset?.panelHeight
            )

            rows.append(Row(
                id: snap.id,
                fingerprint: fp,
                name: snap.name,
                vendorID: snap.vendorID,
                productID: snap.productID,
                serialNumber: snap.serialNumber,
                width: snap.currentMode.width,
                height: snap.currentMode.height,
                pixelWidth: snap.currentMode.pixelWidth,
                pixelHeight: snap.currentMode.pixelHeight,
                refreshRate: snap.currentMode.refreshRate,
                isBuiltin: snap.isBuiltin,
                isMainDisplay: snap.isMainDisplay,
                frame: snap.frame,
                brightnessChannel: channel,
                brightness: resolvedBrightness,
                warmth: profile.warmth,
                isProbingDDC: isProbing,
                resolutionGroups: groups,
                preset: preset,
                clearModeAvailable: clearMode != nil,
                nativeModeAvailable: nativeMode != nil,
                clearModeActive: isClear,
                nativeModeActive: isNative && nativeMode != nil,
                override: preset.map(overrideState(for:)) ?? .missing
            ))
        }

        // If any display previously using software Gamma just upgraded to hardware DDC, reset to 100%, or unplugged,
        // restore ColorSync transfer tables first so stale software dimming never double-stacks onto hardware backlight!
        let desiredGammaIDs = Set(desiredGammaFormulas.map(\.0))
        if !activeGammaDisplayIDs.subtracting(desiredGammaIDs).isEmpty {
            gammaDriver.restoreAll()
            activeGammaDisplayIDs.removeAll()
        }
        for (dispID, formula) in desiredGammaFormulas {
            if gammaDriver.applyFormula(dispID, formula) {
                activeGammaDisplayIDs.insert(dispID)
            }
        }

        displays = rows

        if let sel = selectedDisplayID, rows.contains(where: { $0.id == sel }) {
            // Keep user selection
        } else {
            selectedDisplayID = rows.first?.id
        }

        for (fp, extIdx) in pendingDDCProbes {
            scheduleBackgroundDDCProbe(fingerprint: fp, externalIndex: extIdx)
        }
    }

    func reprobeDDC(for displayID: CGDirectDisplayID) {
        guard let row = displays.first(where: { $0.id == displayID }), !row.isBuiltin else { return }
        let key = row.fingerprint.storageKey
        ddcStates.removeValue(forKey: key)
        let externalRows = displays.filter { !$0.isBuiltin }
        let extIdx = externalRows.firstIndex(where: { $0.id == displayID }) ?? 0
        Task { [ddcTransport] in
            await ddcTransport.invalidateCache(for: key)
            await MainActor.run { [weak self] in
                self?.scheduleBackgroundDDCProbe(fingerprint: row.fingerprint, externalIndex: extIdx, manual: true)
            }
        }
    }

    private func scheduleBackgroundDDCProbe(
        fingerprint: DisplayHardwareFingerprint,
        externalIndex: Int,
        manual: Bool = false
    ) {
        let key = fingerprint.storageKey
        guard probingDDCKeys.insert(key).inserted else { return }
        refreshRowProbingFlag(key: key, probing: true)

        Task { [weak self, ddcTransport] in
            let result = await ddcTransport.probeLuminance(for: fingerprint, externalIndex: externalIndex)
            await MainActor.run {
                guard let self else { return }
                self.probingDDCKeys.remove(key)
                self.ddcStates[key] = result
                if manual {
                    self.statusMessage = result.supported
                        ? "已连通外接显示器 DDC/CI 硬件背光控制。"
                        : "该显示器或当前线缆未响应 DDC/CI，已保持软件调暗模式。"
                }
                self.refresh()
            }
        }
    }

    private func refreshRowProbingFlag(key: String, probing: Bool) {
        guard let idx = displays.firstIndex(where: { $0.fingerprint.storageKey == key }) else { return }
        let old = displays[idx]
        displays[idx] = Row(
            id: old.id, fingerprint: old.fingerprint, name: old.name,
            vendorID: old.vendorID, productID: old.productID, serialNumber: old.serialNumber,
            width: old.width, height: old.height, pixelWidth: old.pixelWidth, pixelHeight: old.pixelHeight,
            refreshRate: old.refreshRate, isBuiltin: old.isBuiltin, isMainDisplay: old.isMainDisplay,
            frame: old.frame, brightnessChannel: old.brightnessChannel, brightness: old.brightness,
            warmth: old.warmth, isProbingDDC: probing, resolutionGroups: old.resolutionGroups,
            preset: old.preset, clearModeAvailable: old.clearModeAvailable, nativeModeAvailable: old.nativeModeAvailable,
            clearModeActive: old.clearModeActive, nativeModeActive: old.nativeModeActive, override: old.override
        )
    }

    // MARK: - Brightness, Per-Display Warmth & Night Shift

    func setBrightness(_ value: Double, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let clamped = min(1.0, max(0.0, value))
        let row = displays[idx]
        let key = row.fingerprint.storageKey
        var profile = savedProfiles[key] ?? DisplaySavedProfile()

        switch row.brightnessChannel {
        case .nativeBacklight:
            _ = displayServices.setBrightness(displayID, clamped)
        case .hardwareDDC:
            profile.ddcBrightness = clamped
            savedProfiles[key] = profile.clamped()
            persistProfiles()
            // Restore software Gamma if any was previously active before DDC succeeded
            applyGammaOrRestoreIfNeeded(displayID: displayID, softwareBrightness: 1.0, warmth: profile.warmth)
            let externalRows = displays.filter { !$0.isBuiltin }
            let extIdx = externalRows.firstIndex(where: { $0.id == displayID }) ?? 0
            let fp = row.fingerprint
            Task { [ddcTransport] in
                _ = await ddcTransport.writeLuminance(clamped, for: fp, externalIndex: extIdx)
            }
        case .softwareGamma:
            profile.softwareBrightness = clamped
            savedProfiles[key] = profile.clamped()
            persistProfiles()
            applyGammaOrRestoreIfNeeded(displayID: displayID, softwareBrightness: clamped, warmth: profile.warmth)
        }

        updateRowValues(at: idx, brightness: clamped, warmth: row.warmth)
    }

    func setWarmth(_ value: Double, for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let clamped = min(1.0, max(0.0, value))
        let row = displays[idx]
        let key = row.fingerprint.storageKey
        var profile = savedProfiles[key] ?? DisplaySavedProfile()
        profile.warmth = clamped
        savedProfiles[key] = profile.clamped()
        persistProfiles()

        let softBri = row.brightnessChannel == .softwareGamma ? row.brightness : 1.0
        applyGammaOrRestoreIfNeeded(displayID: displayID, softwareBrightness: softBri, warmth: clamped)
        updateRowValues(at: idx, brightness: row.brightness, warmth: clamped)
    }

    func resetSoftwareEffects(for displayID: CGDirectDisplayID) {
        guard let idx = displays.firstIndex(where: { $0.id == displayID }) else { return }
        let row = displays[idx]
        let key = row.fingerprint.storageKey
        var profile = savedProfiles[key] ?? DisplaySavedProfile()
        profile.softwareBrightness = 1.0
        profile.warmth = 0.0
        savedProfiles[key] = profile
        persistProfiles()
        restoreAllSoftwareGamma()
        // Re-apply remaining displays' non-identity formulas if any
        refresh()
    }

    @discardableResult
    func stepBrightnessOnMouseDisplay(by delta: Double) -> String? {
        if displays.isEmpty { refresh() }
        guard let target = activeMouseDisplay else { return nil }
        let next = min(1.0, max(0.0, target.brightness + delta))
        setBrightness(next, for: target.id)
        return "\(target.name) 亮度 \(Int((next * 100).rounded()))%"
    }

    func setNightShiftEnabled(_ enabled: Bool) {
        if nightShift.isSupported {
            if nightShiftDriver.setEnabled(enabled) {
                nightShift = nightShiftDriver.readState()
                nightShift.isEnabled = enabled
                return
            }
        }
        // Fallback if system Night Shift is unsupported: toggle 45% software warmth on all displays
        let targetWarmth = enabled ? 0.45 : 0.0
        for row in displays {
            setWarmth(targetWarmth, for: row.id)
        }
    }

    @discardableResult
    func toggleNightShift() -> Bool {
        nightShift = nightShiftDriver.readState()
        if nightShift.isSupported {
            let next = !nightShift.isEnabled
            setNightShiftEnabled(next)
            return next
        }
        let anyWarm = displays.contains(where: { $0.warmth > 0.05 })
        setNightShiftEnabled(!anyWarm)
        return !anyWarm
    }

    func setNightShiftStrength(_ strength: Double) {
        let clamped = min(1.0, max(0.0, strength))
        if nightShift.isSupported, nightShiftDriver.setStrength(clamped) {
            nightShift.strength = clamped
        }
    }

    func restoreAllSoftwareGamma() {
        guard !activeGammaDisplayIDs.isEmpty else { return }
        activeGammaDisplayIDs.removeAll()
        gammaDriver.restoreAll()
    }

    private func applyGammaOrRestoreIfNeeded(
        displayID: CGDirectDisplayID,
        softwareBrightness: Double,
        warmth: Double
    ) {
        let formula = DisplayGammaFormula.compute(softwareBrightness: softwareBrightness, warmth: warmth)
        if formula.isIdentity {
            if activeGammaDisplayIDs.remove(displayID) != nil {
                gammaDriver.restoreAll()
                // Re-apply any other display that still has non-identity software adjustments
                for other in displays where other.id != displayID {
                    let otherSoft = other.brightnessChannel == .softwareGamma ? other.brightness : 1.0
                    let otherFormula = DisplayGammaFormula.compute(softwareBrightness: otherSoft, warmth: other.warmth)
                    if !otherFormula.isIdentity {
                        if gammaDriver.applyFormula(other.id, otherFormula) {
                            activeGammaDisplayIDs.insert(other.id)
                        }
                    }
                }
            }
        } else if gammaDriver.applyFormula(displayID, formula) {
            activeGammaDisplayIDs.insert(displayID)
        }
    }

    private func updateRowValues(at idx: Int, brightness: Double, warmth: Double) {
        let old = displays[idx]
        displays[idx] = Row(
            id: old.id, fingerprint: old.fingerprint, name: old.name,
            vendorID: old.vendorID, productID: old.productID, serialNumber: old.serialNumber,
            width: old.width, height: old.height, pixelWidth: old.pixelWidth, pixelHeight: old.pixelHeight,
            refreshRate: old.refreshRate, isBuiltin: old.isBuiltin, isMainDisplay: old.isMainDisplay,
            frame: old.frame, brightnessChannel: old.brightnessChannel, brightness: brightness,
            warmth: warmth, isProbingDDC: old.isProbingDDC, resolutionGroups: old.resolutionGroups,
            preset: old.preset, clearModeAvailable: old.clearModeAvailable, nativeModeAvailable: old.nativeModeAvailable,
            clearModeActive: old.clearModeActive, nativeModeActive: old.nativeModeActive, override: old.override
        )
    }

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(savedProfiles) {
            defaults.set(data, forKey: Self.profilesDefaultsKey)
        }
    }

    // MARK: - Universal Resolution & Refresh Rate Switching with 15-Second Safe Auto-Rollback

    func applyResolutionGroup(
        _ group: DisplayResolutionGroup,
        refreshRate: Double? = nil,
        for displayID: CGDirectDisplayID
    ) {
        errorMessage = nil
        statusMessage = nil
        guard let row = displays.first(where: { $0.id == displayID }) else {
            errorMessage = "未找到目标显示器。"
            return
        }
        let targetRate = refreshRate ?? row.refreshRate
        guard let targetMode = group.bestMode(preferredRefreshRate: targetRate) else {
            errorMessage = "该分辨率当前没有可用的刷新率模式。"
            return
        }
        applyTargetMode(targetMode, on: row)
    }

    func applyRefreshRate(_ refreshRate: Double, for displayID: CGDirectDisplayID) {
        errorMessage = nil
        statusMessage = nil
        guard let row = displays.first(where: { $0.id == displayID }),
              let currentGroup = row.resolutionGroups.first(where: {
                  $0.width == row.width && $0.height == row.height && $0.isHiDPI == row.isHiDPI
              }),
              let targetMode = currentGroup.bestMode(preferredRefreshRate: refreshRate) else {
            errorMessage = "当前分辨率下未找到所选刷新率模式。"
            return
        }
        applyTargetMode(targetMode, on: row)
    }

    private func applyTargetMode(_ targetMode: DisplayModeMetrics, on row: Row) {
        // If another display already has an unconfirmed change, revert it first so we never strand two displays
        if let existing = pendingConfirmation, existing.displayID != row.id {
            revertDisplayModeChange()
        }

        let snapshots = snapshotProvider()
        guard let currentSnap = snapshots.first(where: { $0.id == row.id }) else {
            errorMessage = "显示器已断开。"
            return
        }
        if currentSnap.currentMode.modeID == targetMode.modeID {
            statusMessage = "当前已处于该显示模式。"
            return
        }

        // If the user directly clicked their original pre-trial mode while a 15s confirmation is pending,
        // revert immediately and cancel the countdown banner instead of starting a redundant A -> A countdown.
        if let pending = pendingConfirmation,
           pending.displayID == row.id,
           pending.previousModeID == targetMode.modeID {
            revertDisplayModeChange(timedOut: false)
            return
        }

        let previousModeID = pendingConfirmation?.previousModeID ?? currentSnap.currentMode.modeID
        let previousSummary = pendingConfirmation?.previousSummary
            ?? Self.describeMode(currentSnap.currentMode)
        let targetSummary = Self.describeMode(targetMode)

        // Apply with `permanent: false` (.forAppOnly) during the 15s trial so SIGKILL / black-screen reboot
        // automatically reverts via WindowServer without persisting an out-of-range display mode to disk.
        switch modeApplier(row.id, targetMode.modeID, false) {
        case .failure(let err):
            errorMessage = err.localizedDescription
            return
        case .success:
            break
        }

        refresh()
        startConfirmationCountdown(
            DisplayPendingConfirmation(
                displayID: row.id,
                displayName: row.name,
                previousModeID: previousModeID,
                targetModeID: targetMode.modeID,
                previousSummary: previousSummary,
                targetSummary: targetSummary,
                remainingSeconds: confirmationSeconds
            )
        )
    }

    func confirmDisplayModeChange() {
        guard let confirmed = pendingConfirmation else { return }
        confirmationTask?.cancel()
        confirmationTask = nil
        pendingConfirmation = nil
        // Promote the verified trial mode to permanent system display preferences
        _ = modeApplier(confirmed.displayID, confirmed.targetModeID, true)
        statusMessage = "已保留 \(confirmed.displayName) 的新显示模式（\(confirmed.targetSummary)）。"
    }

    func revertDisplayModeChange(timedOut: Bool = false) {
        guard let pending = pendingConfirmation else { return }
        confirmationTask?.cancel()
        confirmationTask = nil
        pendingConfirmation = nil

        switch modeApplier(pending.displayID, pending.previousModeID, true) {
        case .success:
            statusMessage = timedOut
                ? "未在 \(confirmationSeconds) 秒内确认，已自动还原为 \(pending.previousSummary)。"
                : "已还原为原显示模式（\(pending.previousSummary)）。"
            errorMessage = nil
        case .failure(let err):
            errorMessage = "自动还原显示模式失败：\(err.localizedDescription)"
        }
        refresh()
    }

    private func startConfirmationCountdown(_ initial: DisplayPendingConfirmation) {
        confirmationTask?.cancel()
        pendingConfirmation = initial
        let tickNs = confirmationTickNanoseconds
        confirmationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: tickNs)
                guard !Task.isCancelled, var current = self.pendingConfirmation else { return }
                if current.remainingSeconds <= 1 {
                    self.revertDisplayModeChange(timedOut: true)
                    return
                }
                current.remainingSeconds -= 1
                self.pendingConfirmation = current
            }
        }
    }

    private static func describeMode(_ mode: DisplayModeMetrics) -> String {
        let hz = mode.refreshRate > 0 ? " @ \(Int(mode.refreshRate.rounded())) Hz" : ""
        return "\(mode.width) × \(mode.height)\(mode.isHiDPI ? " HiDPI" : "")\(hz)"
    }

    // MARK: - Live CoreGraphics Snapshot & Mode Switch Implementations

    private static func liveSnapshots() -> [DisplaySnapshot] {
        let mainID = CGMainDisplayID()
        var out: [DisplaySnapshot] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = CGDirectDisplayID(truncating: number)
            guard let current = CGDisplayCopyDisplayMode(displayID) else { continue }
            let currentMetrics = DisplayModeMetrics(
                width: current.width,
                height: current.height,
                pixelWidth: current.pixelWidth,
                pixelHeight: current.pixelHeight,
                refreshRate: current.refreshRate,
                modeID: current.ioDisplayModeID
            )
            let usableModes = copyModes(displayID).filter { $0.isUsableForDesktopGUI() }
            var allMetrics = metrics(of: usableModes)
            if !allMetrics.contains(where: { $0.modeID == currentMetrics.modeID }) {
                allMetrics.append(currentMetrics)
            }
            out.append(DisplaySnapshot(
                id: displayID,
                name: screen.localizedName,
                vendorID: CGDisplayVendorNumber(displayID),
                productID: CGDisplayModelNumber(displayID),
                serialNumber: CGDisplaySerialNumber(displayID),
                isBuiltin: CGDisplayIsBuiltin(displayID) != 0,
                isMainDisplay: displayID == mainID,
                frame: screen.frame,
                currentMode: currentMetrics,
                availableModes: allMetrics
            ))
        }
        return out
    }

    private static func liveApplyMode(
        displayID: CGDirectDisplayID,
        modeID: Int32,
        permanent: Bool
    ) -> Result<Void, DisplayModeSwitchError> {
        let modes = copyModes(displayID)
        guard let mode = modes.first(where: { $0.ioDisplayModeID == modeID }) else {
            return .failure(.message("系统未找到目标显示模式（ID \(modeID)）。"))
        }
        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else {
            return .failure(.message("无法开始显示模式切换事务。"))
        }
        guard CGConfigureDisplayWithDisplayMode(configuration, displayID, mode, nil) == .success else {
            _ = CGCancelDisplayConfiguration(configuration)
            return .failure(.message("系统拒绝了所选分辨率或刷新率配置。"))
        }
        let option: CGConfigureOption = permanent ? .permanently : .forAppOnly
        let result = CGCompleteDisplayConfiguration(configuration, option)
        guard result == .success else {
            return .failure(.message("显示模式切换失败（错误码 \(result.rawValue)），原显示模式保持不变。"))
        }
        return .success(())
    }

    private static func copyModes(_ displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue!] as CFDictionary
        return CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode] ?? []
    }

    private static func metrics(of modes: [CGDisplayMode]) -> [DisplayModeMetrics] {
        modes.map {
            DisplayModeMetrics(
                width: $0.width,
                height: $0.height,
                pixelWidth: $0.pixelWidth,
                pixelHeight: $0.pixelHeight,
                refreshRate: $0.refreshRate,
                modeID: $0.ioDisplayModeID
            )
        }
    }

    // MARK: - Preserved MSI MD342CQP System Override Management (100% Backwards-Compatible)

    private func overrideURL(for preset: DisplayHiDPIPreset) -> URL {
        overrideRoot
            .appendingPathComponent(preset.vendorDirectoryName, isDirectory: true)
            .appendingPathComponent(preset.productFileName, isDirectory: false)
    }

    private func overrideState(for preset: DisplayHiDPIPreset) -> OverrideState {
        guard let data = fileManager.contents(atPath: overrideURL(for: preset).path) else { return .missing }
        return DisplayOverrideDocument.isManaged(data, for: preset) ? .managed : .external
    }

    private func presetAndRow(for displayID: CGDirectDisplayID) -> (DisplayHiDPIPreset, Row)? {
        guard let row = displays.first(where: { $0.id == displayID }), let preset = row.preset else {
            return nil
        }
        return (preset, row)
    }

    func switchClearMode(_ enabled: Bool, displayID: CGDirectDisplayID) {
        errorMessage = nil
        statusMessage = nil
        guard let (preset, row) = presetAndRow(for: displayID) else {
            errorMessage = "没有找到这台显示器的可用配置。"
            return
        }
        let snapshots = snapshotProvider()
        let allMetrics = snapshots.first(where: { $0.id == displayID })?.availableModes
            ?? Self.metrics(of: Self.copyModes(displayID))
        let chosen = enabled
            ? DisplayModePolicy.clearMode(in: allMetrics, for: preset)
            : DisplayModePolicy.nativeMode(in: allMetrics, for: preset)
        guard let chosen else {
            errorMessage = enabled
                ? "系统当前没有提供 \(preset.resolutionText) 的 HiDPI 模式。请先安装系统覆盖并重启。"
                : "系统当前没有提供 \(preset.nativeText) 原生模式。"
            return
        }
        applyTargetMode(chosen, on: row)
    }

    func installOverride(displayID: CGDirectDisplayID) async {
        guard !isBusy else { return }
        guard let (preset, _) = presetAndRow(for: displayID) else {
            errorMessage = "没有找到这台显示器的可用配置。"
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        do {
            let document = try DisplayOverrideDocument(preset: preset)
            let targetURL = overrideURL(for: preset)
            let currentData = fileManager.contents(atPath: targetURL.path)

            if currentData == nil || !DisplayOverrideDocument.isManaged(currentData!, for: preset) {
                if let currentData {
                    let backup = backupURL(for: preset)
                    if !fileManager.fileExists(atPath: backup.path) {
                        try DisplayOverrideStaging.writePrivateBackup(currentData, to: backup)
                    }
                }
                let digest = DisplayOverrideStaging.sha256Hex(document.data)
                try await Self.runPrivilegedOverride(
                    prompt: "QuintBar 需要管理员权限来安装显示器清晰放大配置。",
                    arguments: [
                        "write",
                        overrideRoot.path,
                        preset.vendorDirectoryName,
                        preset.productFileName,
                        document.data.base64EncodedString(),
                        digest,
                    ])
            }

            guard let installed = fileManager.contents(atPath: targetURL.path),
                  DisplayOverrideDocument.isManaged(installed, for: preset) else {
                errorMessage = "系统覆盖写入后的校验失败，没有切换显示模式。"
                refresh()
                return
            }
            needsRestart = true
            statusMessage = "已在系统中写入 QuintBar 的清晰放大配置。请重启 macOS 让新显示模式生效；重启后回到这里点击「清晰放大」。"
            refresh()
        } catch {
            errorMessage = error.localizedDescription
            refresh()
        }
    }

    func restoreOriginalOverride(displayID: CGDirectDisplayID) async {
        guard !isBusy else { return }
        guard let (preset, row) = presetAndRow(for: displayID) else {
            errorMessage = "没有找到这台显示器的可用配置。"
            return
        }
        let targetURL = overrideURL(for: preset)
        guard let data = fileManager.contents(atPath: targetURL.path),
              DisplayOverrideDocument.isManaged(data, for: preset) else {
            errorMessage = "当前系统覆盖不是由 QuintBar 安装的，未作改动。"
            return
        }
        isBusy = true
        errorMessage = nil
        statusMessage = nil
        defer { isBusy = false }

        if row.clearModeActive {
            if let native = DisplayModePolicy.nativeMode(
                in: snapshotProvider().first(where: { $0.id == displayID })?.availableModes ?? [],
                for: preset
            ) {
                _ = modeApplier(displayID, native.modeID, true)
            }
        }

        do {
            let backup = backupURL(for: preset)
            let hasBackup = fileManager.fileExists(atPath: backup.path)
            let args: [String]
            if hasBackup {
                let verifiedBackup = try DisplayOverrideStaging.readVerifiedBackup(at: backup)
                args = [
                    "write",
                    overrideRoot.path,
                    preset.vendorDirectoryName,
                    preset.productFileName,
                    verifiedBackup.base64EncodedString(),
                    DisplayOverrideStaging.sha256Hex(verifiedBackup),
                ]
            } else {
                args = [
                    "remove",
                    overrideRoot.path,
                    preset.vendorDirectoryName,
                    preset.productFileName,
                ]
            }
            try await Self.runPrivilegedOverride(
                prompt: "QuintBar 需要管理员权限来还原显示器系统配置。",
                arguments: args)
            if hasBackup {
                try? fileManager.removeItem(at: backup)
            }
            needsRestart = true
            statusMessage = "已还原安装前的系统显示配置。请重启 macOS 使其完全生效。"
            refresh()
        } catch {
            errorMessage = error.localizedDescription
            refresh()
        }
    }

    private func backupURL(for preset: DisplayHiDPIPreset) -> URL {
        backupRoot
            .appendingPathComponent(preset.vendorDirectoryName, isDirectory: true)
            .appendingPathComponent(preset.productFileName, isDirectory: false)
    }

    private static func runPrivilegedOverride(prompt: String, arguments: [String]) async throws {
        let allInputs = [DisplayOverrideStaging.privilegedScript, prompt] + arguments
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", DisplayOverrideStaging.administrationScript] + allInputs
                let errorPipe = Pipe()
                process.standardOutput = FileHandle.nullDevice
                process.standardError = errorPipe
                do {
                    try process.run()
                    let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus == 0 {
                        continuation.resume()
                        return
                    }
                    let message = String(data: data, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if message.contains("-128") || message.localizedCaseInsensitiveContains("User canceled") {
                        continuation.resume(throwing: DisplayOverrideAdministratorError.cancelled)
                    } else {
                        continuation.resume(throwing: DisplayOverrideAdministratorError.failed(message))
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

enum DisplayOverrideAdministratorError: LocalizedError {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "已取消管理员授权，系统显示配置未改动。"
        case .failed(let message):
            return message.isEmpty ? "管理员授权失败，系统显示配置未改动。" : message
        }
    }
}
