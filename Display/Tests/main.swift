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
        print("Display HiDPI tests passed: override bytes, managed recognition, mode policy and preset identity.")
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
        // These are the exact bytes read from the working MSI override.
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
        expect(!DisplayOverrideDocument.isManaged(document.data + Data("\n".utf8), for: preset),
               "a foreign modification is not silently adopted")

        let other = DisplayHiDPIPreset(
            id: "other", displayName: "Other", vendorID: preset.vendorID, productID: preset.productID + 1,
            panelWidth: preset.panelWidth, panelHeight: preset.panelHeight,
            logicalWidth: preset.logicalWidth, logicalHeight: preset.logicalHeight,
            refreshRate: preset.refreshRate)
        expect(!DisplayOverrideDocument.isManaged(document.data, for: other),
               "a matching vendor is not enough to claim ownership")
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
