import CoreGraphics
import Foundation

/// A display profile whose logical-size HiDPI mode has been verified on this Mac.
///
/// macOS normally refuses to offer a HiDPI size unless it considers the display
/// Retina-class.  A display override can add one extra resolution pair.  Keep
/// the verified values here instead of guessing them at runtime.
struct DisplayHiDPIPreset: Equatable, Sendable {
    let id: String
    let displayName: String
    let vendorID: UInt32
    let productID: UInt32
    /// Physical output pixels of the panel.
    let panelWidth: Int
    let panelHeight: Int
    /// The desktop ("looks like") size the user wants.
    let logicalWidth: Int
    let logicalHeight: Int
    /// The framebuffer macOS should render before the panel scales it.
    let backingWidth: Int
    let backingHeight: Int
    let refreshRate: Double

    init(
        id: String,
        displayName: String,
        vendorID: UInt32,
        productID: UInt32,
        panelWidth: Int,
        panelHeight: Int,
        logicalWidth: Int,
        logicalHeight: Int,
        refreshRate: Double
    ) {
        self.id = id
        self.displayName = displayName
        self.vendorID = vendorID
        self.productID = productID
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
        self.logicalWidth = logicalWidth
        self.logicalHeight = logicalHeight
        self.backingWidth = logicalWidth * 2
        self.backingHeight = logicalHeight * 2
        self.refreshRate = refreshRate
    }

    /// MSI Modern MD342CQP, 34-inch 3440×1440 VA, verified with the current
    /// macOS 27 / M5 Max host.  The 2× framebuffer is 5160×2160 and is scaled
    /// down to the 3440×1440 panel.  It is intentionally the only whitelisted
    /// profile until another one has been tested on real hardware.
    static let msiMD342CQP = DisplayHiDPIPreset(
        id: "msi-md342cqp",
        displayName: "MSI MD342CQP",
        vendorID: 0x3669,
        productID: 0x30C5,
        panelWidth: 3440,
        panelHeight: 1440,
        logicalWidth: 2580,
        logicalHeight: 1080,
        refreshRate: 120
    )

    static let verified: [DisplayHiDPIPreset] = [.msiMD342CQP]

    static func match(vendorID: UInt32, productID: UInt32) -> DisplayHiDPIPreset? {
        verified.first { $0.vendorID == vendorID && $0.productID == productID }
    }

    var resolutionText: String { "\(logicalWidth) × \(logicalHeight)" }
    var backingText: String { "\(backingWidth) × \(backingHeight)" }
    var nativeText: String { "\(panelWidth) × \(panelHeight)" }
    var refreshText: String { "\(Int(refreshRate.rounded())) Hz" }
    var enlargementPercent: Int {
        Int((Double(panelWidth) / Double(logicalWidth) * 100).rounded())
    }
}

extension DisplayHiDPIPreset {
    static let overrideRootPath = "/Library/Displays/Contents/Resources/Overrides"

    var vendorDirectoryName: String { String(format: "DisplayVendorID-%04x", vendorID) }
    var productFileName: String { String(format: "DisplayProductID-%04x", productID) }
    var overrideRelativePath: String { vendorDirectoryName + "/" + productFileName }
    var overrideURL: URL {
        URL(fileURLWithPath: Self.overrideRootPath, isDirectory: true)
            .appendingPathComponent(vendorDirectoryName, isDirectory: true)
            .appendingPathComponent(productFileName, isDirectory: false)
    }
}

/// A single entry in the `scale-resolutions` display override array.
///
/// Each entry starts with two big-endian `UInt32` values.  A 16-byte entry
/// adds the two-word marker that makes macOS enumerate the dimensions as a
/// HiDPI (2× backing) mode.  The marker below is the exact one produced by
/// the working override on the verified MSI display.
enum DisplayScaleEntry {
    static let hiDPIMarker = Data([0x00, 0x00, 0x00, 0x09, 0x00, 0x20, 0x00, 0x00])

    static func dimensions(width: Int, height: Int) -> Data {
        var data = Data(capacity: 8)
        appendBigEndian(UInt32(width), to: &data)
        appendBigEndian(UInt32(height), to: &data)
        return data
    }

    /// LoDPI entry: logical width and height, no marker.
    static func lowResolution(width: Int, height: Int) -> Data {
        dimensions(width: width, height: height)
    }

    /// HiDPI entry: the caller passes the logical width and height; the data
    /// stores the doubled framebuffer dimensions followed by the HiDPI marker.
    static func highResolution(width: Int, height: Int) -> Data {
        var data = dimensions(width: width * 2, height: height * 2)
        data.append(hiDPIMarker)
        return data
    }

    private static func appendBigEndian(_ value: UInt32, to data: inout Data) {
        data.append(UInt8((value >> 24) & 0xFF))
        data.append(UInt8((value >> 16) & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
        data.append(UInt8(value & 0xFF))
    }
}

/// Generates the XML property list understood by macOS display overrides.
struct DisplayOverrideDocument: Equatable {
    let preset: DisplayHiDPIPreset
    let data: Data

    init(preset: DisplayHiDPIPreset) throws {
        let properties: [String: Any] = [
            "DisplayPixelDimensions": DisplayScaleEntry.dimensions(
                width: preset.logicalWidth, height: preset.logicalHeight),
            "DisplayVendorID": Int(preset.vendorID),
            "DisplayProductID": Int(preset.productID),
            "scale-resolutions": [
                DisplayScaleEntry.lowResolution(width: preset.logicalWidth, height: preset.logicalHeight),
                DisplayScaleEntry.lowResolution(width: preset.backingWidth, height: preset.backingHeight),
                DisplayScaleEntry.highResolution(width: preset.logicalWidth, height: preset.logicalHeight),
            ],
        ]
        self.preset = preset
        self.data = try PropertyListSerialization.data(
            fromPropertyList: properties, format: .xml, options: 0)
    }

    /// True only for the exact document this helper writes.  A foreign file
    /// (for example BetterDisplay's flexible-scaling override) stays foreign
    /// and is never overwritten without an explicit user confirmation.
    static func isManaged(_ data: Data, for preset: DisplayHiDPIPreset) -> Bool {
        guard let document = try? DisplayOverrideDocument(preset: preset) else { return false }
        return document.data == data
    }
}

/// CoreGraphics-free view of a display mode, used by the selection policy and
/// its unit tests.
struct DisplayModeMetrics: Equatable, Sendable {
    let width: Int
    let height: Int
    let pixelWidth: Int
    let pixelHeight: Int
    let refreshRate: Double
    let modeID: Int32

    var isHiDPI: Bool { pixelWidth > width && pixelHeight > height }
}

enum DisplayModePolicy {
    /// The 2580×1080 @ 2× mode.  Prefer the highest refresh rate that does not
    /// exceed the panel's verified rate, but accept a slower matching mode when
    /// it is the only HiDPI option available.
    static func clearMode(
        in modes: [DisplayModeMetrics],
        for preset: DisplayHiDPIPreset
    ) -> DisplayModeMetrics? {
        let matching = modes.filter {
            $0.width == preset.logicalWidth &&
                $0.height == preset.logicalHeight &&
                $0.pixelWidth == preset.backingWidth &&
                $0.pixelHeight == preset.backingHeight
        }
        return preferred(matching, notExceeding: preset.refreshRate)
    }

    /// The original 3440×1440 LoDPI mode, used by "恢复原生".
    static func nativeMode(
        in modes: [DisplayModeMetrics],
        for preset: DisplayHiDPIPreset
    ) -> DisplayModeMetrics? {
        let matching = modes.filter {
            $0.width == preset.panelWidth &&
                $0.height == preset.panelHeight &&
                $0.pixelWidth == preset.panelWidth &&
                $0.pixelHeight == preset.panelHeight
        }
        return preferred(matching, notExceeding: preset.refreshRate)
    }

    private static func preferred(
        _ modes: [DisplayModeMetrics], notExceeding maximum: Double
    ) -> DisplayModeMetrics? {
        guard !modes.isEmpty else { return nil }
        let notOverMaximum = modes.filter { $0.refreshRate <= maximum + 0.5 }
        let pool = notOverMaximum.isEmpty ? modes : notOverMaximum
        return pool.max { lhs, rhs in
            if lhs.refreshRate != rhs.refreshRate { return lhs.refreshRate < rhs.refreshRate }
            return lhs.modeID < rhs.modeID
        }
    }
}
