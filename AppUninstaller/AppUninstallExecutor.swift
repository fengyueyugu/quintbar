import AppKit
import Darwin
import Foundation

struct RunningProcessSnapshot: Equatable, Sendable {
    let pid: pid_t
    let bundleID: String?
    let bundleURL: URL?
}

/// Safely moves verified `.app` bundles and explicitly selected `~/Library` residuals
/// to the macOS Trash (supporting Finder "Put Back"), with TOCTOU identity re-verification
/// and zero root privilege escalation.
struct AppUninstallExecutor {
    let scanner: AppInventoryScanner
    let userHomeDirectory: URL
    let backgroundServiceInspector: AppBackgroundServiceInspector
    let runningProcessesProvider: () -> [RunningProcessSnapshot]
    let gracefulTerminateHandler: (InstalledAppRecord) async -> Bool
    let trashItemHandler: (URL) throws -> URL

    init(
        scanner: AppInventoryScanner = AppInventoryScanner(),
        userHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        backgroundServiceInspector: AppBackgroundServiceInspector? = nil,
        runningProcessesProvider: @escaping () -> [RunningProcessSnapshot] = AppUninstallExecutor.liveRunningProcesses,
        gracefulTerminateHandler: @escaping (InstalledAppRecord) async -> Bool = AppUninstallExecutor.liveGracefulTerminate,
        trashItemHandler: @escaping (URL) throws -> URL = AppUninstallExecutor.liveTrashItem
    ) {
        self.scanner = scanner
        self.userHomeDirectory = userHomeDirectory.standardizedFileURL
        self.backgroundServiceInspector = backgroundServiceInspector
            ?? AppBackgroundServiceInspector(userHomeDirectory: userHomeDirectory)
        self.runningProcessesProvider = runningProcessesProvider
        self.gracefulTerminateHandler = gracefulTerminateHandler
        self.trashItemHandler = trashItemHandler
    }

    func activeProcessIDs(for app: InstalledAppRecord) -> [pid_t] {
        let targetPath = app.url.standardizedFileURL.path
        let nestedPrefix = targetPath + "/"
        let targetID = app.bundleID.lowercased()
        return runningProcessesProvider().compactMap { proc in
            let procPath = proc.bundleURL?.standardizedFileURL.path
            let urlMatch = (procPath == targetPath) || (procPath?.hasPrefix(nestedPrefix) == true)
            let idMatch = (proc.bundleID?.lowercased() == targetID)
            return (urlMatch || idMatch) ? proc.pid : nil
        }
    }

    func uninstall(
        app: InstalledAppRecord,
        residuals: [AppResidualItem],
        backgroundServices: [AppBackgroundServiceItem]? = nil,
        requestQuitIfRunning: Bool = false
    ) async throws -> AppUninstallReceipt {
        if let protection = app.protection {
            throw AppUninstallError.protectedApplication(protection.explanation)
        }

        let detectedServices = backgroundServices ?? backgroundServiceInspector.inspectServices(for: app)
        var backgroundStopReport = BackgroundServiceStopReport()
        var didStopUserServices = false

        // 1. Check running state (never force-kill silently).
        var runningPIDs = activeProcessIDs(for: app)
        if !runningPIDs.isEmpty {
            if requestQuitIfRunning {
                let exited = await gracefulTerminateHandler(app)
                runningPIDs = activeProcessIDs(for: app)
                if !runningPIDs.isEmpty && !detectedServices.filter({ !$0.requiresAdministrator }).isEmpty {
                    // Stop user launchd/SMAppService KeepAlive helpers so they do not respawn.
                    backgroundStopReport = await backgroundServiceInspector.stopUserBackgroundServices(
                        for: app,
                        services: detectedServices
                    )
                    didStopUserServices = true
                    _ = await gracefulTerminateHandler(app)
                    runningPIDs = activeProcessIDs(for: app)
                }
                if !exited || !runningPIDs.isEmpty {
                    throw AppUninstallError.runningProcessesActive(appName: app.name, pids: runningPIDs)
                }
            } else {
                throw AppUninstallError.runningProcessesActive(appName: app.name, pids: runningPIDs)
            }
        }

        // 2. TOCTOU re-verification of `.app` bundle identity (`lstat`, `dev/inode`, `Info.plist`, protection).
        let stdAppURL = app.url.standardizedFileURL
        var currentStat = stat()
        guard lstat(stdAppURL.path, &currentStat) == 0,
              (currentStat.st_mode & S_IFMT) == S_IFDIR,
              currentStat.st_dev == app.deviceID,
              currentStat.st_ino == app.inode else {
            throw AppUninstallError.identityChangedOrReplaced(app.name)
        }

        if let dynamicProtection = scanner.evaluateProtection(appURL: stdAppURL, bundleID: app.bundleID, statInfo: currentStat) {
            throw AppUninstallError.protectedApplication(dynamicProtection.explanation)
        }

        let plistURL = stdAppURL.appendingPathComponent("Contents/Info.plist")
        guard let plistData = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any],
              let currentBundleID = (plist["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              currentBundleID == app.bundleID else {
            throw AppUninstallError.identityChangedOrReplaced(app.name)
        }

        // 3. Re-validate all explicitly selected residuals BEFORE recycling anything.
        let selectedResiduals = residuals.filter(\.isSelected)
        for item in selectedResiduals {
            guard let verified = AppResidualPathGuard.validateCandidate(item.url, userHomeDirectory: userHomeDirectory),
                  verified.deviceID == item.deviceID,
                  verified.inode == item.inode else {
                throw AppUninstallError.unsafeResidualPath(item.relativeDisplayPath)
            }
        }

        // 3.5. Disable and stop user-domain SMAppService / launchd agents BEFORE moving the `.app` to Trash
        // so orphaned background agents cannot keep running and trigger repeated LaunchServices fnfErr alerts.
        if !didStopUserServices && !detectedServices.filter({ !$0.requiresAdministrator }).isEmpty {
            backgroundStopReport = await backgroundServiceInspector.stopUserBackgroundServices(
                for: app,
                services: detectedServices
            )
        }

        // 4. Move `.app` bundle to Trash FIRST. If moving the `.app` fails, stop immediately
        // so user preferences/data are never orphaned while the app remains installed.
        let trashedAppURL: URL
        do {
            trashedAppURL = try trashItemHandler(stdAppURL)
        } catch {
            throw AppUninstallError.recycleAppFailed(error.localizedDescription)
        }
        let appRecycled = RecycledItemRecord(
            originalURL: stdAppURL,
            trashedURL: trashedAppURL,
            allocatedBytes: app.allocatedBytes ?? 0
        )

        // 5. Move only explicitly selected residuals to Trash.
        var recycledResiduals: [RecycledItemRecord] = []
        var failedResiduals: [FailedRecycleRecord] = []

        for item in selectedResiduals {
            // Final check right before trashing each residual
            guard let verified = AppResidualPathGuard.validateCandidate(item.url, userHomeDirectory: userHomeDirectory),
                  verified.deviceID == item.deviceID,
                  verified.inode == item.inode else {
                failedResiduals.append(FailedRecycleRecord(url: item.url, reason: "文件身份变化或路径不安全，已跳过"))
                continue
            }
            do {
                let trashedURL = try trashItemHandler(item.url.standardizedFileURL)
                recycledResiduals.append(RecycledItemRecord(
                    originalURL: item.url.standardizedFileURL,
                    trashedURL: trashedURL,
                    allocatedBytes: item.allocatedBytes
                ))
            } catch {
                failedResiduals.append(FailedRecycleRecord(
                    url: item.url.standardizedFileURL,
                    reason: error.localizedDescription
                ))
            }
        }

        return AppUninstallReceipt(
            appName: app.name,
            appBundleID: app.bundleID,
            appRecycled: appRecycled,
            residualsRecycled: recycledResiduals,
            failedResiduals: failedResiduals,
            stoppedBackgroundServices: backgroundStopReport.stoppedLabels,
            failedBackgroundServices: backgroundStopReport.failed,
            remainingAdminServices: detectedServices.filter(\.requiresAdministrator)
        )
    }

    // MARK: - Live System Adapters

    static func liveRunningProcesses() -> [RunningProcessSnapshot] {
        NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated }
            .map { app in
                RunningProcessSnapshot(
                    pid: app.processIdentifier,
                    bundleID: app.bundleIdentifier,
                    bundleURL: app.bundleURL
                )
            }
    }

    static func liveGracefulTerminate(_ target: InstalledAppRecord) async -> Bool {
        let targetPath = target.url.standardizedFileURL.path
        let nestedPrefix = targetPath + "/"
        let matches = NSWorkspace.shared.runningApplications.filter { app in
            guard !app.isTerminated else { return false }
            let procPath = app.bundleURL?.standardizedFileURL.path
            let pathMatch = (procPath == targetPath) || (procPath?.hasPrefix(nestedPrefix) == true)
            let idMatch = (app.bundleIdentifier?.caseInsensitiveCompare(target.bundleID) == .orderedSame)
            return pathMatch || idMatch
        }
        guard !matches.isEmpty else { return true }
        for running in matches {
            _ = running.terminate()
        }
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            let alive = matches.contains { !$0.isTerminated }
            if !alive { return true }
        }
        return matches.allSatisfy(\.isTerminated)
    }

    static func liveTrashItem(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return (resulting as URL?) ?? url
    }
}
