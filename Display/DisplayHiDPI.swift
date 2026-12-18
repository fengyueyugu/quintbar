import CoreGraphics
import CryptoKit
import Darwin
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

    static func expectedScaleResolutions(for preset: DisplayHiDPIPreset) -> [Data] {
        [
            DisplayScaleEntry.lowResolution(width: preset.logicalWidth, height: preset.logicalHeight),
            DisplayScaleEntry.lowResolution(width: preset.backingWidth, height: preset.backingHeight),
            DisplayScaleEntry.highResolution(width: preset.logicalWidth, height: preset.logicalHeight),
        ]
    }

    init(preset: DisplayHiDPIPreset) throws {
        let properties: [String: Any] = [
            "DisplayPixelDimensions": DisplayScaleEntry.dimensions(
                width: preset.logicalWidth, height: preset.logicalHeight),
            "DisplayVendorID": Int(preset.vendorID),
            "DisplayProductID": Int(preset.productID),
            "scale-resolutions": Self.expectedScaleResolutions(for: preset),
        ]
        self.preset = preset
        self.data = try PropertyListSerialization.data(
            fromPropertyList: properties, format: .xml, options: 0)
    }

    /// Recognises a QuintBar-managed override by its exact semantic schema and values
    /// rather than raw XML byte layout, so minor Foundation XML formatting differences
    /// across macOS 13–27 never strand a managed override while foreign keys/entries/comments
    /// (such as BetterDisplay profiles) remain strictly classified as external.
    static func isManaged(_ data: Data, for preset: DisplayHiDPIPreset) -> Bool {
        guard !data.isEmpty, data.count <= 65_536,
              let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!--") else {
            return false
        }
        var format = PropertyListSerialization.PropertyListFormat.xml
        guard let raw = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
              format == .xml,
              let dict = raw as? [String: Any],
              Set(dict.keys) == ["DisplayPixelDimensions", "DisplayVendorID", "DisplayProductID", "scale-resolutions"],
              let vendorNum = dict["DisplayVendorID"] as? NSNumber,
              CFGetTypeID(vendorNum) != CFBooleanGetTypeID(),
              vendorNum.intValue == Int(preset.vendorID),
              let productNum = dict["DisplayProductID"] as? NSNumber,
              CFGetTypeID(productNum) != CFBooleanGetTypeID(),
              productNum.intValue == Int(preset.productID),
              let dimensions = dict["DisplayPixelDimensions"] as? Data,
              dimensions == DisplayScaleEntry.dimensions(width: preset.logicalWidth, height: preset.logicalHeight),
              let resolutions = dict["scale-resolutions"] as? [Data],
              resolutions == expectedScaleResolutions(for: preset) else {
            return false
        }
        return true
    }
}

/// TOCTOU-free privileged staging & user-backup verification for display overrides.
/// Never copies from a user-writable path as root; passes verified inline bytes + SHA-256.
enum DisplayOverrideStaging {
    static let maxPayloadBytes = 262_144

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func writePrivateBackup(_ data: Data, to url: URL) throws {
        let fm = FileManager.default
        let parent = url.deletingLastPathComponent()
        try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var dirStat = stat()
        guard lstat(parent.path, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == getuid() else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let temp = parent.appendingPathComponent(".backup-\(UUID().uuidString).plist", isDirectory: false)
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {
            try handle.write(contentsOf: data)
            try handle.close()
            guard rename(temp.path, url.path) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        } catch {
            try? fm.removeItem(at: temp)
            throw error
        }
    }

    static func readVerifiedBackup(at url: URL) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .ENOENT) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(),
              info.st_nlink == 1,
              info.st_size > 0,
              info.st_size <= maxPayloadBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let bytes = try handle.read(upToCount: maxPayloadBytes + 1) ?? Data()
        guard bytes.count == info.st_size,
              (try? PropertyListSerialization.propertyList(from: bytes, options: [], format: nil)) is [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return bytes
    }

    /// Privileged inline shell program. Never reads user-owned paths; rejects symlinks on every component,
    /// stages in a root-only 0700 directory, verifies SHA-256 and `plutil -lint`, then atomically renames.
    static let privilegedScript = #"""
    set -eu
    umask 077
    export LC_ALL=C
    fail() { printf '%s\n' "$1" >&2; exit 1; }
    action=${1:-}
    root_dir=${2:-}
    vendor_dir=${3:-}
    product_file=${4:-}
    case "$vendor_dir" in DisplayVendorID-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) fail '无效的显示器厂商目录标识。' ;; esac
    case "$product_file" in DisplayProductID-[0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) fail '无效的显示器型号文件标识。' ;; esac
    case "$root_dir" in /*) ;; *) fail '覆盖根目录必须是绝对路径。' ;; esac

    check_no_symlinks() {
        cur=""
        old_ifs=$IFS
        IFS=/
        for part in $1; do
            [ -n "$part" ] || continue
            cur="$cur/$part"
            if [ -L "$cur" ]; then
                IFS=$old_ifs
                fail "检测到符号链接路径：$cur"
            fi
        done
        IFS=$old_ifs
    }

    check_no_symlinks "$root_dir"
    vendor_path="$root_dir/$vendor_dir"
    target="$vendor_path/$product_file"

    if [ "$action" = write ]; then
        [ "$#" -eq 6 ] || fail '写入参数数量不正确。'
        b64=$5
        expected_sha=$6
        case "$expected_sha" in *[!0-9a-f]*) fail '摘要格式无效。' ;; esac
        [ "${#expected_sha}" -eq 64 ] || fail '摘要长度无效。'
        /bin/mkdir -p "$vendor_path"
        check_no_symlinks "$vendor_path"
        [ -d "$vendor_path" ] && [ ! -L "$vendor_path" ] || fail '目标厂商目录异常。'
        [ ! -L "$target" ] && [ ! -d "$target" ] || fail '目标覆盖路径异常。'
        if [ "$(/usr/bin/id -u)" -eq 0 ]; then
            /usr/sbin/chown root:wheel "$vendor_path"
        fi
        /bin/chmod 755 "$vendor_path"
        stage=$(/usr/bin/mktemp -d "$vendor_path/.quintbar.XXXXXXXX")
        cleanup() {
            /bin/rm -f "$stage/override.plist" "$stage/payload.b64"
            /bin/rmdir "$stage" 2>/dev/null || :
        }
        trap cleanup EXIT HUP INT TERM
        printf '%s' "$b64" > "$stage/payload.b64"
        /usr/bin/base64 -D -i "$stage/payload.b64" -o "$stage/override.plist" || fail '覆盖配置解码失败。'
        actual_sha=$(/usr/bin/shasum -a 256 "$stage/override.plist" | /usr/bin/awk '{print $1}')
        [ "$actual_sha" = "$expected_sha" ] || fail '覆盖配置摘要校验失败。'
        /usr/bin/plutil -lint -s "$stage/override.plist" || fail '覆盖配置不是合法的 plist。'
        if [ "$(/usr/bin/id -u)" -eq 0 ]; then
            /usr/sbin/chown root:wheel "$stage/override.plist"
        fi
        /bin/chmod 644 "$stage/override.plist"
        [ ! -L "$target" ] || fail '目标文件为符号链接，已拒绝覆盖。'
        /bin/mv -f "$stage/override.plist" "$target"
    elif [ "$action" = remove ]; then
        [ "$#" -eq 4 ] || fail '移除参数数量不正确。'
        if [ -e "$vendor_path" ] || [ -L "$vendor_path" ]; then
            [ ! -L "$vendor_path" ] || fail '目标厂商目录为符号链接。'
        fi
        if [ -e "$target" ] || [ -L "$target" ]; then
            [ ! -L "$target" ] && [ -f "$target" ] || fail '目标覆盖文件类型异常。'
            /bin/rm -f "$target"
        fi
    else
        fail '不支持的显示覆盖操作。'
    fi
    """#

    static let administrationScript = """
    on run inputs
      set reason to item 2 of inputs
      set cmd to "/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/sh -c " & quoted form of (item 1 of inputs) & " quintbar-display-override"
      repeat with i from 3 to count of inputs
        set cmd to cmd & " " & quoted form of (item i of inputs)
      end repeat
      with timeout of 180 seconds
        return do shell script cmd with administrator privileges with prompt reason
      end timeout
    end run
    """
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
