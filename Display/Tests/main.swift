import CoreGraphics
import Darwin
import Foundation

func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct DisplayTestsCLI {
    static func main() async {
        testKnownWorkingOverride()
        testManagedRecognition()
        testModePolicy()
        testPresetIdentity()
        testPrivilegedStagingSecurity()
        testHardwareFingerprintDDCAndGammaSafety()
        testModeCatalogGroupingAndSorting()
        await testThreeTierBrightnessAndAutoRollback()
        print("Display Assistant & HiDPI tests passed: override bytes, semantic recognition, staging security, mode catalog, 3-tier brightness, DDC framing and 15s auto-rollback.")
    }

    private static func testKnownWorkingOverride() {
        let preset = DisplayHiDPIPreset.msiMD342CQP
        guard let document = try? DisplayOverrideDocument(preset: preset),
              let plist = try? PropertyListSerialization.propertyList(
                from: document.data, options: [], format: nil) as? [String: Any],
              let dimensions = plist["DisplayPixelDimensions"] as? Data,
              let resolutions = plist["scale-resolutions"] as? [Data],
              let vendor = plist["DisplayVendorID"] as? Int,
              let product = plist["DisplayProductID"] as? Int else {
            expect(false, "override document should be a readable property list")
            return
        }

        expect(vendor == Int(preset.vendorID), "vendor ID is written")
        expect(product == Int(preset.productID), "product ID is written")
        expect(dimensions == Data([0x00, 0x00, 0x0A, 0x14, 0x00, 0x00, 0x04, 0x38]),
               "DisplayPixelDimensions is 2580×1080 big-endian")
        expect(resolutions.count == 3, "document adds the LoDPI logical, LoDPI backing and HiDPI entries")
        expect(resolutions.contains(Data([
            0x00, 0x00, 0x0A, 0x14, 0x00, 0x00, 0x04, 0x38,
        ])), "contains 2580×1080 LoDPI")
        expect(resolutions.contains(Data([
            0x00, 0x00, 0x14, 0x28, 0x00, 0x00, 0x08, 0x70,
        ])), "contains 5160×2160 LoDPI")
        expect(resolutions.contains(Data([
            0x00, 0x00, 0x14, 0x28, 0x00, 0x00, 0x08, 0x70,
            0x00, 0x00, 0x00, 0x09, 0x00, 0x20, 0x00, 0x00,
        ])), "contains the verified 5160×2160 HiDPI entry and marker")
    }

    private static func testManagedRecognition() {
        let preset = DisplayHiDPIPreset.msiMD342CQP
        guard let document = try? DisplayOverrideDocument(preset: preset) else {
            expect(false, "document should build")
            return
        }
        expect(DisplayOverrideDocument.isManaged(document.data, for: preset),
               "our exact document is recognised as managed")
        expect(DisplayOverrideDocument.isManaged(document.data + Data("\n".utf8), for: preset),
               "benign XML whitespace variation stays recognised across macOS versions")

        let commented = String(decoding: document.data, as: UTF8.self)
            .replacingOccurrences(of: "<dict>", with: "<dict><!-- BetterDisplay -->")
        expect(!DisplayOverrideDocument.isManaged(Data(commented.utf8), for: preset),
               "comment-annotated foreign plist is not silently adopted")

        if var foreignDict = try? PropertyListSerialization.propertyList(
            from: document.data, options: [], format: nil) as? [String: Any] {
            foreignDict["DisplayProductName"] = "BetterDisplay"
            let foreignData = try! PropertyListSerialization.data(fromPropertyList: foreignDict, format: .xml, options: 0)
            expect(!DisplayOverrideDocument.isManaged(foreignData, for: preset),
                   "extra keys mark the override as external")

            let binaryData = try! PropertyListSerialization.data(
                fromPropertyList: try! PropertyListSerialization.propertyList(from: document.data, options: [], format: nil),
                format: .binary, options: 0)
            expect(!DisplayOverrideDocument.isManaged(binaryData, for: preset),
                   "binary plist format is not silently adopted")
        }

        let other = DisplayHiDPIPreset(
            id: "other", displayName: "Other", vendorID: preset.vendorID, productID: preset.productID + 1,
            panelWidth: preset.panelWidth, panelHeight: preset.panelHeight,
            logicalWidth: preset.logicalWidth, logicalHeight: preset.logicalHeight,
            refreshRate: preset.refreshRate)
        expect(!DisplayOverrideDocument.isManaged(document.data, for: other),
               "a matching vendor is not enough to claim ownership")
    }

    private static func testPrivilegedStagingSecurity() {
        let fm = FileManager.default
        let resolvedTmp: URL = {
            if let ptr = Darwin.realpath(fm.temporaryDirectory.path, nil) {
                defer { free(ptr) }
                return URL(fileURLWithPath: String(cString: ptr), isDirectory: true)
            }
            return fm.temporaryDirectory
        }()
        let root = resolvedTmp.appendingPathComponent("quintbar-display-test-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let preset = DisplayHiDPIPreset.msiMD342CQP
        let doc = try! DisplayOverrideDocument(preset: preset)
        let sha = DisplayOverrideStaging.sha256Hex(doc.data)
        let overrides = root.appendingPathComponent("Overrides", isDirectory: true)

        func runStaging(_ args: [String]) -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/sh")
            p.arguments = ["-c", DisplayOverrideStaging.privilegedScript, "quintbar-display-override"] + args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try! p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }

        // 1. Valid inline write succeeds and matches exact bytes.
        expect(runStaging(["write", overrides.path, preset.vendorDirectoryName, preset.productFileName,
                           doc.data.base64EncodedString(), sha]) == 0,
               "valid inline staging write succeeds")
        let target = overrides.appendingPathComponent(preset.vendorDirectoryName).appendingPathComponent(preset.productFileName)
        expect((try? Data(contentsOf: target)) == doc.data, "staged override matches exact bytes")

        // 2. Symlink ancestor (such as /var -> /private/var or attacker-created parent symlink) is rejected!
        let symlinkRoot = root.appendingPathComponent("SymlinkOverrides")
        try! fm.createSymbolicLink(at: symlinkRoot, withDestinationURL: overrides)
        expect(runStaging(["write", symlinkRoot.path, preset.vendorDirectoryName, preset.productFileName,
                           doc.data.base64EncodedString(), sha]) != 0,
               "symlink ancestor path rejected")

        // 3. Digest mismatch fails closed without corrupting existing file.
        expect(runStaging(["write", overrides.path, preset.vendorDirectoryName, preset.productFileName,
                           doc.data.base64EncodedString(), String(repeating: "0", count: 64)]) != 0,
               "tampered SHA-256 is rejected")
        expect((try? Data(contentsOf: target)) == doc.data, "existing override preserved after digest rejection")

        // 4. Symlink target is rejected (both write and remove) without touching symlink target.
        let secret = root.appendingPathComponent("secret.plist")
        try! Data("protected".utf8).write(to: secret)
        try! fm.removeItem(at: target)
        try! fm.createSymbolicLink(at: target, withDestinationURL: secret)
        expect(runStaging(["write", overrides.path, preset.vendorDirectoryName, preset.productFileName,
                           doc.data.base64EncodedString(), sha]) != 0,
               "symlink destination rejected on write")
        expect(runStaging(["remove", overrides.path, preset.vendorDirectoryName, preset.productFileName]) != 0,
               "symlink destination rejected on remove")
        expect((try? String(contentsOf: secret, encoding: .utf8)) == "protected", "symlink target untouched")
        try! fm.removeItem(at: target)

        // 5. Backup helper rejects symlinks and non-plist payloads.
        let backup = root.appendingPathComponent("Backup").appendingPathComponent(preset.productFileName)
        try! DisplayOverrideStaging.writePrivateBackup(doc.data, to: backup)
        expect((try? DisplayOverrideStaging.readVerifiedBackup(at: backup)) == doc.data, "valid backup verified")
        let badLink = root.appendingPathComponent("Backup").appendingPathComponent("symlink.plist")
        try! fm.createSymbolicLink(at: badLink, withDestinationURL: backup)
        expect((try? DisplayOverrideStaging.readVerifiedBackup(at: badLink)) == nil, "symlink backup rejected via O_NOFOLLOW")
    }

    private static func testModePolicy() {
        let preset = DisplayHiDPIPreset.msiMD342CQP
        func mode(
            _ width: Int, _ height: Int, _ pixelWidth: Int, _ pixelHeight: Int,
            _ refresh: Double, _ id: Int32
        ) -> DisplayModeMetrics {
            DisplayModeMetrics(
                width: width, height: height, pixelWidth: pixelWidth, pixelHeight: pixelHeight,
                refreshRate: refresh, modeID: id)
        }

        let clear120 = mode(2580, 1080, 5160, 2160, 120, 1200)
        let clear60 = mode(2580, 1080, 5160, 2160, 60, 600)
        let clearSlow = mode(2580, 1080, 5160, 2160, 100, 1000)
        let loDPI = mode(2580, 1080, 2580, 1080, 120, 10)
        let native = mode(3440, 1440, 3440, 1440, 120, 20)
        let native60 = mode(3440, 1440, 3440, 1440, 60, 60)
        let wrongWidth = mode(3440, 1440, 3440, 1440, 100, 30)
        let all = [clear60, clearSlow, clear120, loDPI, native, native60, wrongWidth]

        expect(DisplayModePolicy.clearMode(in: all, for: preset)?.modeID == 1200,
               "clear mode prefers 120 Hz HiDPI and rejects the LoDPI namesake")
        expect(DisplayModePolicy.clearMode(in: [clear60, clearSlow], for: preset)?.modeID == 1000,
               "if 120 Hz HiDPI is absent, pick the fastest available matching HiDPI mode")
        expect(DisplayModePolicy.clearMode(in: [loDPI], for: preset) == nil,
               "a LoDPI mode with the same logical size is not a clear mode")
        expect(DisplayModePolicy.nativeMode(in: all, for: preset)?.modeID == 20,
               "native mode prefers the original panel size at 120 Hz")
        expect(DisplayModePolicy.nativeMode(in: [clear120], for: preset) == nil,
               "native mode is not satisfied by the HiDPI backing size")
        expect(clear120.isHiDPI && !loDPI.isHiDPI, "HiDPI is derived from backing pixels")
    }

    private static func testPresetIdentity() {
        let preset = DisplayHiDPIPreset.msiMD342CQP
        expect(DisplayHiDPIPreset.match(vendorID: 0x3669, productID: 0x30C5) == preset,
               "MSI MD342CQP vendor/model pair maps to the verified preset")
        expect(DisplayHiDPIPreset.match(vendorID: 0x3669, productID: 0x30C4) == nil,
               "another model never shares the preset accidentally")
        expect(preset.overrideRelativePath == "DisplayVendorID-3669/DisplayProductID-30c5",
               "override path uses the same lowercase hex layout as the working system file")
        expect(preset.backingText == "5160 × 2160" && preset.nativeText == "3440 × 1440",
               "user-facing sizes match the verified modes")
        expect(preset.enlargementPercent == 133, "2580 logical width is about 33% larger than native")
    }

    private static func testHardwareFingerprintDDCAndGammaSafety() {
        let builtin = DisplayHardwareFingerprint(isBuiltin: true, vendorID: 0x0610, productID: 0xA05E, serialNumber: 0xFD626D62)
        let extWithSerial = DisplayHardwareFingerprint(isBuiltin: false, vendorID: 0x61A9, productID: 0x27A1, serialNumber: 0x112)
        let extNoSerial = DisplayHardwareFingerprint(isBuiltin: false, vendorID: 0x3669, productID: 0x30C5, serialNumber: 0)
        expect(builtin.storageKey == "builtin-0610-a05e", "built-in fingerprint ignores transient serial variations")
        expect(extWithSerial.storageKey == "ext-61a9-27a1-00000112", "external fingerprint includes serial number")
        expect(extNoSerial.storageKey == "ext-3669-30c5", "external without serial falls back cleanly to vendor+product")

        let identity = DisplayGammaFormula.compute(softwareBrightness: 1.0, warmth: 0.0)
        expect(identity.isIdentity, "100% brightness and 0% warmth must be identity transfer")

        let darkest = DisplayGammaFormula.compute(softwareBrightness: 0.0, warmth: 0.0)
        expect(darkest.redMax >= Float(DisplayGammaFormula.minimumGainFloor) - 0.001,
               "0% software brightness enforces >= 0.22 visible safety floor to prevent black screen")
        expect(!darkest.isIdentity, "0% software brightness is non-identity")

        let warm = DisplayGammaFormula.compute(softwareBrightness: 1.0, warmth: 1.0)
        expect(warm.redMax > warm.greenMax && warm.greenMax > warm.blueMax,
               "warmth attenuates blue more strongly than green while preserving red")

        // DDC/CI VCP 0x10 framing & reply parser verification
        let getPkt = DisplayDDCActor.buildGetVCPPacket(vcpCode: 0x10)
        expect(getPkt == [0x82, 0x01, 0x10, 0x6E ^ 0x51 ^ 0x82 ^ 0x01 ^ 0x10], "Get VCP 0x10 packet checksum")

        let setPkt = DisplayDDCActor.buildSetVCPPacket(vcpCode: 0x10, value: 75)
        expect(setPkt == [0x84, 0x03, 0x10, 0x00, 75, 0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x10 ^ 0x00 ^ 75],
               "Set VCP 0x10 packet checksum")

        var reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 100, 0x00, 64, 0x00]
        var csum: UInt8 = 0x50
        for i in 0..<10 { csum ^= reply[i] }
        reply[10] = csum
        let parsed = DisplayDDCActor.parseGetVCPResponse(reply, expectedVCP: 0x10)
        expect(parsed?.current == 64 && parsed?.maximum == 100, "Valid DDC VCP 0x10 response parsed")

        var corrupted = reply
        corrupted[10] ^= 0xFF
        expect(DisplayDDCActor.parseGetVCPResponse(corrupted, expectedVCP: 0x10) == nil,
               "Corrupted DDC checksum rejected")
    }

    private static func testModeCatalogGroupingAndSorting() {
        let modes: [DisplayModeMetrics] = [
            .init(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 30, modeID: 101),
            .init(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 60, modeID: 102),
            .init(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, refreshRate: 60, modeID: 103),
            .init(width: 2560, height: 1440, pixelWidth: 5120, pixelHeight: 2880, refreshRate: 60, modeID: 104),
            .init(width: 3840, height: 2160, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 30, modeID: 105),
            .init(width: 640, height: 480, pixelWidth: 640, pixelHeight: 480, refreshRate: 60, modeID: 106),
        ]
        let groups = DisplayModeCatalog.buildGroups(from: modes, currentWidth: 1920, currentHeight: 1080)
        expect(!groups.contains(where: { $0.width == 640 }), "legacy tiny <800x500 mode filtered out")
        expect(groups.first?.isHiDPI == true && groups.first?.width == 2560,
               "16:9 HiDPI modes sort ahead of 1x modes in descending logical area")
        let fhdHiDPI = groups.first { $0.width == 1920 && $0.isHiDPI }
        expect(fhdHiDPI?.refreshRates == [60.0, 30.0], "refresh rates sorted descending and deduplicated")
        expect(fhdHiDPI?.bestMode(preferredRefreshRate: 30)?.modeID == 101, "exact refresh rate selected when requested")
        expect(fhdHiDPI?.bestMode(preferredRefreshRate: 120)?.modeID == 102, "closest available refresh rate selected")
    }

    private final class MockDDCTransport: DisplayDDCTransport, @unchecked Sendable {
        var supportedKeys: Set<String>
        var writtenValues: [String: Double] = [:]

        init(supportedKeys: Set<String>) {
            self.supportedKeys = supportedKeys
        }

        func probeLuminance(for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> DisplayDDCProbeResult {
            if supportedKeys.contains(fingerprint.storageKey) {
                return DisplayDDCProbeResult(supported: true, normalizedBrightness: 0.60, maximumRawValue: 100)
            }
            return DisplayDDCProbeResult(supported: false, normalizedBrightness: nil, maximumRawValue: 100)
        }

        func writeLuminance(_ normalized: Double, for fingerprint: DisplayHardwareFingerprint, externalIndex: Int) async -> Bool {
            guard supportedKeys.contains(fingerprint.storageKey) else { return false }
            writtenValues[fingerprint.storageKey] = normalized
            return true
        }

        func invalidateCache(for storageKey: String?) async {}
    }

    @MainActor
    private static func testThreeTierBrightnessAndAutoRollback() async {
        let suiteName = "local.quintbar.tests.display-assistant." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        final class MockHardwareState: @unchecked Sendable {
            var nativeLevels: [CGDirectDisplayID: Double] = [1: 0.50]
            var gammaApplied: [CGDirectDisplayID: DisplayGammaFormula] = [:]
            var gammaRestoreCount = 0
            var nightEnabled = false
            var activeModeByDisplay: [CGDirectDisplayID: Int32] = [1: 11, 5: 51, 9: 91]
            var modeApplyLog: [(displayID: CGDirectDisplayID, modeID: Int32, permanent: Bool)] = []
            var mousePoint = CGPoint(x: 300, y: 1200) // on display 1
        }
        let hw = MockHardwareState()

        let ddcExtFP = DisplayHardwareFingerprint(isBuiltin: false, vendorID: 0x3669, productID: 0x30C5, serialNumber: 0x99)
        let mockDDC = MockDDCTransport(supportedKeys: [ddcExtFP.storageKey])

        let builtinModes: [DisplayModeMetrics] = [
            .init(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 120, modeID: 11),
            .init(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 60, modeID: 12),
            .init(width: 1512, height: 982, pixelWidth: 3024, pixelHeight: 1964, refreshRate: 48, modeID: 13),
        ]
        let hdmiExtModes: [DisplayModeMetrics] = [
            .init(width: 1920, height: 1080, pixelWidth: 3840, pixelHeight: 2160, refreshRate: 30, modeID: 51),
            .init(width: 1920, height: 1080, pixelWidth: 1920, pixelHeight: 1080, refreshRate: 60, modeID: 52),
        ]
        let ddcExtModes: [DisplayModeMetrics] = [
            .init(width: 2580, height: 1080, pixelWidth: 5160, pixelHeight: 2160, refreshRate: 120, modeID: 91),
        ]

        let controller = DisplayModeController(
            defaults: defaults,
            displayServices: DisplayServicesDriver(
                canChange: { $0 == 1 },
                getBrightness: { hw.nativeLevels[$0] },
                setBrightness: { id, val in hw.nativeLevels[id] = val; return true }
            ),
            ddcTransport: mockDDC,
            gammaDriver: DisplayGammaDriver(
                applyFormula: { id, f in hw.gammaApplied[id] = f; return true },
                restoreAll: { hw.gammaApplied.removeAll(); hw.gammaRestoreCount += 1 }
            ),
            nightShiftDriver: SystemNightShiftDriver(
                readState: { SystemNightShiftState(isSupported: true, isEnabled: hw.nightEnabled, strength: 0.5) },
                setEnabled: { hw.nightEnabled = $0; return true },
                setStrength: { _ in true }
            ),
            snapshotProvider: {
                [
                    .init(
                        id: 1, name: "Built-in Retina", vendorID: 0x0610, productID: 0xA05E, serialNumber: 1,
                        isBuiltin: true, isMainDisplay: false, frame: CGRect(x: 94, y: 1080, width: 1512, height: 982),
                        currentMode: builtinModes.first { $0.modeID == hw.activeModeByDisplay[1] }!,
                        availableModes: builtinModes
                    ),
                    .init(
                        id: 5, name: "Mi Monitor", vendorID: 0x61A9, productID: 0x27A1, serialNumber: 0x112,
                        isBuiltin: false, isMainDisplay: true, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                        currentMode: hdmiExtModes.first { $0.modeID == hw.activeModeByDisplay[5] }!,
                        availableModes: hdmiExtModes
                    ),
                    .init(
                        id: 9, name: "MSI MD342CQP", vendorID: 0x3669, productID: 0x30C5, serialNumber: 0x99,
                        isBuiltin: false, isMainDisplay: false, frame: CGRect(x: 1920, y: 0, width: 2580, height: 1080),
                        currentMode: ddcExtModes[0],
                        availableModes: ddcExtModes
                    ),
                ]
            },
            modeApplier: { id, modeID, permanent in
                hw.activeModeByDisplay[id] = modeID
                hw.modeApplyLog.append((id, modeID, permanent))
                return .success(())
            },
            mouseLocationProvider: { hw.mousePoint },
            confirmationSeconds: 3,
            confirmationTickNanoseconds: 15_000_000
        )

        // Audit regression #3: pre-seed software dimming on DDC monitor (id=9) before async DDC probe resolves
        let preSeedProfile = [ddcExtFP.storageKey: DisplaySavedProfile(softwareBrightness: 0.45, ddcBrightness: 0.80, warmth: 0.0)]
        defaults.set(try! JSONEncoder().encode(preSeedProfile), forKey: DisplayModeController.profilesDefaultsKey)
        let seededController = DisplayModeController(
            defaults: defaults,
            displayServices: DisplayServicesDriver(
                canChange: { $0 == 1 },
                getBrightness: { hw.nativeLevels[$0] },
                setBrightness: { id, val in hw.nativeLevels[id] = val; return true }
            ),
            ddcTransport: mockDDC,
            gammaDriver: DisplayGammaDriver(
                applyFormula: { id, f in hw.gammaApplied[id] = f; return true },
                restoreAll: { hw.gammaApplied.removeAll(); hw.gammaRestoreCount += 1 }
            ),
            nightShiftDriver: SystemNightShiftDriver(
                readState: { SystemNightShiftState(isSupported: true, isEnabled: hw.nightEnabled, strength: 0.5) },
                setEnabled: { hw.nightEnabled = $0; return true },
                setStrength: { _ in true }
            ),
            snapshotProvider: {
                [
                    .init(
                        id: 9, name: "MSI MD342CQP", vendorID: 0x3669, productID: 0x30C5, serialNumber: 0x99,
                        isBuiltin: false, isMainDisplay: true, frame: CGRect(x: 0, y: 0, width: 2580, height: 1080),
                        currentMode: ddcExtModes[0],
                        availableModes: ddcExtModes
                    )
                ]
            },
            modeApplier: { _, _, _ in .success(()) },
            mouseLocationProvider: { .zero },
            confirmationSeconds: 3,
            confirmationTickNanoseconds: 15_000_000
        )
        seededController.refresh()
        expect(hw.gammaApplied[9] != nil, "Before async DDC probe resolves, software Gamma applies saved fallback dimming")
        try? await Task.sleep(nanoseconds: 40_000_000)
        expect(hw.gammaApplied[9] == nil && hw.gammaRestoreCount >= 1,
               "Upgrading to hardwareDDC automatically restores ColorSync Gamma so dimming never double-stacks")
        defaults.removeObject(forKey: DisplayModeController.profilesDefaultsKey)

        // Audit regression #2: CoreBrightness runtime type-encoding size & signature guards
        expect(SystemNightShiftDriver.validateStatusTypeEncoding("B24@0:8^{?=BBBi{?={?=ii}{?=ii}}QB}16", bufferCapacity: 512),
               "Current macOS CBBlueLightClient Status struct passes NSGetSizeAndAlignment check")
        expect(!SystemNightShiftDriver.validateStatusTypeEncoding("B24@0:8^{?=BBBi{?={?=ii}{?=ii}}QB}16", bufferCapacity: 16),
               "Oversized CBBlueLightClient struct is safely rejected before buffer write")
        expect(SystemNightShiftDriver.validateStrengthGetterEncoding("B24@0:8^f16") &&
               !SystemNightShiftDriver.validateStrengthGetterEncoding("B24@0:8^d16"),
               "getStrength: rejects double* signature mutation preventing 4-byte stack corruption")

        controller.refresh()
        // Wait briefly for async background DDC probes to finish
        try? await Task.sleep(nanoseconds: 40_000_000)

        let rowBuiltin = controller.displays.first { $0.id == 1 }!
        let rowHDMI = controller.displays.first { $0.id == 5 }!
        let rowDDC = controller.displays.first { $0.id == 9 }!

        expect(rowBuiltin.brightnessChannel == .nativeBacklight, "Built-in display uses native DisplayServices")
        expect(rowHDMI.brightnessChannel == .softwareGamma, "Non-DDC external display honestly reports softwareGamma")
        expect(rowDDC.brightnessChannel == .hardwareDDC, "DDC-capable external display upgrades asynchronously to hardwareDDC")

        // Stepping brightness follows mouse cursor display
        _ = controller.stepBrightnessOnMouseDisplay(by: 0.10)
        expect(abs((hw.nativeLevels[1] ?? 0) - 0.60) < 0.001, "Mouse on built-in display steps native backlight")

        hw.mousePoint = CGPoint(x: 500, y: 500) // Move mouse to Mi Monitor (softwareGamma)
        _ = controller.stepBrightnessOnMouseDisplay(by: -0.30)
        expect(hw.gammaApplied[5] != nil && hw.gammaApplied[5]!.redMax < 0.9, "Mouse on non-DDC external applies software Gamma")

        controller.resetSoftwareEffects(for: 5)
        expect(hw.gammaRestoreCount >= 1, "Resetting software effects restores ColorSync transfer tables")

        // Night Shift toggle
        expect(controller.toggleNightShift() == true && hw.nightEnabled, "Night Shift toggles on")

        // Audit regression #5: 15-second automatic mode rollback across TWO consecutive unconfirmed switches (11 -> 12 -> 13)
        hw.modeApplyLog.removeAll()
        controller.applyRefreshRate(60, for: 1)
        expect(hw.activeModeByDisplay[1] == 12 && hw.modeApplyLog.last?.permanent == false &&
               controller.pendingConfirmation?.previousModeID == 11,
               "First unconfirmed switch applies .forAppOnly (permanent=false) anchored to mode 11")
        controller.applyRefreshRate(48, for: 1)
        expect(hw.activeModeByDisplay[1] == 13 && hw.modeApplyLog.last?.permanent == false &&
               controller.pendingConfirmation?.previousModeID == 11,
               "Second consecutive unconfirmed switch keeps original anchor mode 11")
        try? await Task.sleep(nanoseconds: 90_000_000)
        expect(hw.activeModeByDisplay[1] == 11 && controller.pendingConfirmation == nil,
               "Unconfirmed A -> B -> C mode switch automatically rolls all the way back to A (mode 11)")

        // Clicking original mode A directly while A -> B is pending immediately cancels countdown (no A -> A banner)
        controller.applyRefreshRate(60, for: 1)
        expect(controller.pendingConfirmation != nil, "Trial switch to 60Hz active")
        controller.applyRefreshRate(120, for: 1)
        expect(hw.activeModeByDisplay[1] == 11 && controller.pendingConfirmation == nil,
               "Re-selecting original mode 120Hz immediately cancels countdown banner")

        // Manual confirmation promotes trial mode to permanent=true and cancels rollback
        hw.modeApplyLog.removeAll()
        controller.applyRefreshRate(60, for: 1)
        expect(hw.activeModeByDisplay[1] == 12 && hw.modeApplyLog.last?.permanent == false, "Trial uses permanent=false")
        controller.confirmDisplayModeChange()
        expect(hw.modeApplyLog.last?.modeID == 12 && hw.modeApplyLog.last?.permanent == true,
               "Confirmation promotes mode 12 to permanent=true")
        try? await Task.sleep(nanoseconds: 70_000_000)
        expect(hw.activeModeByDisplay[1] == 12 && controller.pendingConfirmation == nil,
               "Confirmed mode switch persists after countdown window")
    }
}
