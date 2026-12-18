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
    static func main() {
        testKnownWorkingOverride()
        testManagedRecognition()
        testModePolicy()
        testPresetIdentity()
        testPrivilegedStagingSecurity()
        print("Display HiDPI tests passed: override bytes, semantic recognition, staging security, mode policy and preset identity.")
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
}
