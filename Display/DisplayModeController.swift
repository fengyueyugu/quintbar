import AppKit
import Combine
import CoreGraphics
import Foundation

@MainActor
final class DisplayModeController: ObservableObject {
    struct Row: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let name: String
        let vendorID: UInt32
        let productID: UInt32
        let width: Int
        let height: Int
        let pixelWidth: Int
        let pixelHeight: Int
        let refreshRate: Double
        let isBuiltin: Bool
        let preset: DisplayHiDPIPreset?
        let clearModeAvailable: Bool
        let nativeModeAvailable: Bool
        let clearModeActive: Bool
        let nativeModeActive: Bool
        let override: OverrideState

        var isHiDPI: Bool { pixelWidth > width && pixelHeight > height }
        var currentText: String {
            let hz = refreshRate > 0 ? " · \(Int(refreshRate.rounded())) Hz" : ""
            return "界面 \(width) × \(height) · 实际 \(pixelWidth) × \(pixelHeight)\(hz)"
        }
    }

    enum OverrideState: Equatable {
        case missing
        case managed
        case external
    }

    @Published private(set) var displays: [Row] = []
    @Published private(set) var isBusy = false
    @Published private(set) var statusMessage: String?
    @Published private(set) var errorMessage: String?
    @Published private(set) var needsRestart = false

    private let fileManager: FileManager
    private let overrideRoot: URL
    private let backupRoot: URL

    init(
        fileManager: FileManager = .default,
        overrideRoot: URL = URL(fileURLWithPath: DisplayHiDPIPreset.overrideRootPath, isDirectory: true),
        backupRoot: URL? = nil
    ) {
        self.fileManager = fileManager
        self.overrideRoot = overrideRoot
        self.backupRoot = backupRoot ?? URL.applicationSupportDirectory
            .appendingPathComponent("QuintBar", isDirectory: true)
            .appendingPathComponent("DisplayOverrides", isDirectory: true)
            .appendingPathComponent("Backup", isDirectory: true)
    }

    var summaryStatus: String {
        guard let row = displays.first(where: { $0.preset != nil }) else { return "清晰缩放与显示模式" }
        if row.clearModeActive { return "清晰放大 \(row.width)×\(row.height)" }
        if let preset = row.preset { return "\(row.width)×\(row.height) · 可切换 \(preset.resolutionText)" }
        return "\(row.width)×\(row.height)"
    }

    // MARK: - Reading the current state

    func refresh() {
        var rows: [Row] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            let displayID = CGDirectDisplayID(truncating: number)
            guard let current = CGDisplayCopyDisplayMode(displayID) else { continue }

            let vendorID = CGDisplayVendorNumber(displayID)
            let productID = CGDisplayModelNumber(displayID)
            let preset = DisplayHiDPIPreset.match(vendorID: vendorID, productID: productID)
            // Mode enumeration is the expensive part of a refresh; only the
            // whitelisted display needs the full scaled/HiDPI mode list.
            let metrics = preset == nil ? [] : Self.metrics(of: Self.copyModes(displayID))
            let clearMode = preset.flatMap { DisplayModePolicy.clearMode(in: metrics, for: $0) }
            let nativeMode = preset.flatMap { DisplayModePolicy.nativeMode(in: metrics, for: $0) }
            let isClear = preset.map {
                current.width == $0.logicalWidth && current.height == $0.logicalHeight &&
                    current.pixelWidth == $0.backingWidth && current.pixelHeight == $0.backingHeight
            } ?? false
            let isNative = preset.map {
                current.width == $0.panelWidth && current.height == $0.panelHeight &&
                    current.pixelWidth == $0.panelWidth && current.pixelHeight == $0.panelHeight
            } ?? false

            rows.append(Row(
                id: displayID,
                name: screen.localizedName,
                vendorID: vendorID,
                productID: productID,
                width: current.width,
                height: current.height,
                pixelWidth: current.pixelWidth,
                pixelHeight: current.pixelHeight,
                refreshRate: current.refreshRate,
                isBuiltin: CGDisplayIsBuiltin(displayID) != 0,
                preset: preset,
                clearModeAvailable: clearMode != nil,
                nativeModeAvailable: nativeMode != nil,
                clearModeActive: isClear,
                nativeModeActive: isNative && nativeMode != nil,
                override: preset.map(overrideState(for:)) ?? .missing
            ))
        }
        rows.sort {
            if $0.isBuiltin != $1.isBuiltin { return !$0.isBuiltin }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        displays = rows
    }

    private static func copyModes(_ displayID: CGDirectDisplayID) -> [CGDisplayMode] {
        // Without this option CoreGraphics hides HiDPI modes from third-party
        // displays; the current mode is still reported correctly without it.
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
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
                modeID: $0.ioDisplayModeID)
        }
    }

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

    // MARK: - Switching modes (no administrator authorization)

    func switchClearMode(_ enabled: Bool, displayID: CGDirectDisplayID) {
        errorMessage = nil
        statusMessage = nil
        guard let (preset, _) = presetAndRow(for: displayID) else {
            errorMessage = "没有找到这台显示器的可用配置。"
            return
        }
        let modes = Self.copyModes(displayID)
        let allMetrics = Self.metrics(of: modes)
        let chosen = enabled
            ? DisplayModePolicy.clearMode(in: allMetrics, for: preset)
            : DisplayModePolicy.nativeMode(in: allMetrics, for: preset)
        guard let chosen, let mode = modes.first(where: { $0.ioDisplayModeID == chosen.modeID }) else {
            errorMessage = enabled
                ? "系统当前没有提供 \(preset.resolutionText) 的 HiDPI 模式。请先安装系统覆盖并重启。"
                : "系统当前没有提供 \(preset.nativeText) 原生模式。"
            return
        }

        var configuration: CGDisplayConfigRef?
        guard CGBeginDisplayConfiguration(&configuration) == .success, let configuration else {
            errorMessage = "无法开始显示模式切换。"
            return
        }
        guard CGConfigureDisplayWithDisplayMode(configuration, displayID, mode, nil) == .success else {
            _ = CGCancelDisplayConfiguration(configuration)
            errorMessage = "系统拒绝了这次显示模式切换。"
            return
        }
        let result = CGCompleteDisplayConfiguration(configuration, .permanently)
        guard result == .success else {
            errorMessage = "显示模式切换失败（\(result.rawValue)）。原显示模式保持不变。"
            return
        }
        statusMessage = enabled
            ? "已切换到清晰放大：界面 \(preset.resolutionText)，按 \(preset.backingText) 渲染。"
            : "已恢复原生：\(preset.nativeText)。"
        refresh()
    }

    // MARK: - Installing / restoring the system override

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

            if currentData != document.data {
                if let currentData {
                    let backup = backupURL(for: preset)
                    if !fileManager.fileExists(atPath: backup.path) {
                        try fileManager.createDirectory(
                            at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try currentData.write(to: backup, options: .atomic)
                    }
                }
                let temporaryURL = fileManager.temporaryDirectory
                    .appendingPathComponent("quintbar-display-override-\(UUID().uuidString).plist")
                try document.data.write(to: temporaryURL, options: .atomic)
                defer { try? fileManager.removeItem(at: temporaryURL) }

                let command = [
                    "/bin/mkdir -p \(Self.shellQuote(targetURL.deletingLastPathComponent().path))",
                    "/bin/cp \(Self.shellQuote(temporaryURL.path)) \(Self.shellQuote(targetURL.path))",
                    "/usr/sbin/chown root:wheel \(Self.shellQuote(targetURL.path))",
                    "/bin/chmod 644 \(Self.shellQuote(targetURL.path))",
                ].joined(separator: " && ")
                try await Self.runAdministratorCommand(
                    command,
                    prompt: "QuintBar 需要管理员权限来安装显示器清晰放大配置。")
            }

            guard let installed = fileManager.contents(atPath: targetURL.path), installed == document.data else {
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

        // Return to the original panel mode first, while the custom
        // DisplayPixelDimensions override is still loaded.
        if row.clearModeActive {
            switchClearMode(false, displayID: displayID)
            if errorMessage != nil { return }
        }

        do {
            let backup = backupURL(for: preset)
            let command: String
            if fileManager.fileExists(atPath: backup.path) {
                command = [
                    "/bin/cp \(Self.shellQuote(backup.path)) \(Self.shellQuote(targetURL.path))",
                    "/usr/sbin/chown root:wheel \(Self.shellQuote(targetURL.path))",
                    "/bin/chmod 644 \(Self.shellQuote(targetURL.path))",
                ].joined(separator: " && ")
            } else {
                command = "/bin/rm -f \(Self.shellQuote(targetURL.path))"
            }
            try await Self.runAdministratorCommand(
                command,
                prompt: "QuintBar 需要管理员权限来还原显示器系统配置。")
            if fileManager.fileExists(atPath: backup.path) {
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

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func runAdministratorCommand(_ command: String, prompt: String) async throws {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let escapedPrompt = prompt
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let script = "do shell script \"\(escaped)\" with administrator privileges with prompt \"\(escapedPrompt)\""

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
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
