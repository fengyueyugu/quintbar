import Darwin
import Foundation

struct BSDProcessEntry: Equatable, Sendable {
    let pid: pid_t
    let uid: uid_t
    let executablePath: String
}

struct LaunchctlListEntry: Equatable, Sendable {
    let pid: pid_t?
    let label: String
}

struct LaunchctlCommandResult: Equatable, Sendable {
    let exitCode: Int32
    let output: String
}

struct BackgroundServiceStopReport: Equatable, Sendable {
    var stoppedLabels: [String] = []
    var failed: [FailedRecycleRecord] = []
}

/// Inspects and safely disables user-domain `SMAppService` / `launchd` background agents
/// and headless helper processes belonging to an `.app` bundle before moving the bundle to Trash,
/// preventing orphaned daemons from repeatedly triggering LaunchServices `fnfErr` ("找不到该文件") alerts.
struct AppBackgroundServiceInspector: Sendable {
    typealias LaunchctlRunner = @Sendable ([String]) -> LaunchctlCommandResult
    typealias BSDProcessProvider = @Sendable () -> [BSDProcessEntry]
    typealias ProcessSignalHandler = @Sendable (pid_t, Int32) -> Int32
    typealias ProcessAliveCheck = @Sendable (pid_t) -> Bool

    let currentUID: uid_t
    let userHomeDirectory: URL
    let systemLaunchDaemonsDirectory: URL
    let systemLaunchAgentsDirectory: URL
    let launchctlRunner: LaunchctlRunner
    let bsdProcessProvider: BSDProcessProvider
    let signalHandler: ProcessSignalHandler
    let processAliveCheck: ProcessAliveCheck

    init(
        currentUID: uid_t = geteuid(),
        userHomeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        systemLaunchDaemonsDirectory: URL = URL(fileURLWithPath: "/Library/LaunchDaemons", isDirectory: true),
        systemLaunchAgentsDirectory: URL = URL(fileURLWithPath: "/Library/LaunchAgents", isDirectory: true),
        launchctlRunner: @escaping LaunchctlRunner = { AppBackgroundServiceInspector.liveRunLaunchctl($0) },
        bsdProcessProvider: @escaping BSDProcessProvider = { AppBackgroundServiceInspector.liveBSDProcesses() },
        signalHandler: @escaping ProcessSignalHandler = { pid, sig in Darwin.kill(pid, sig) },
        processAliveCheck: @escaping ProcessAliveCheck = { pid in Darwin.kill(pid, 0) == 0 || errno == EPERM }
    ) {
        self.currentUID = currentUID
        self.userHomeDirectory = userHomeDirectory.standardizedFileURL
        self.systemLaunchDaemonsDirectory = systemLaunchDaemonsDirectory.standardizedFileURL
        self.systemLaunchAgentsDirectory = systemLaunchAgentsDirectory.standardizedFileURL
        self.launchctlRunner = launchctlRunner
        self.bsdProcessProvider = bsdProcessProvider
        self.signalHandler = signalHandler
        self.processAliveCheck = processAliveCheck
    }

    static func isSafeLaunchdLabel(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 255, !trimmed.hasPrefix("-") else {
            return false
        }
        return trimmed.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || v == 0x2E || v == 0x2D || v == 0x5F // . - _
        }
    }

    static func parseLaunchctlList(_ output: String) -> [LaunchctlListEntry] {
        var entries: [LaunchctlListEntry] = []
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let parts = rawLine.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard parts.count >= 3 else { continue }
            if parts[0] == "PID" && parts[1] == "Status" { continue }
            let pidToken = String(parts[0])
            let label = parts[2...].joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty else { continue }
            let pid = (pidToken == "-") ? nil : Int32(pidToken)
            entries.append(LaunchctlListEntry(pid: pid, label: label))
        }
        return entries
    }

    /// Reads a launchd plist without following symlinks and checks whether it references `app`.
    static func parseLaunchdPlist(at url: URL) -> (label: String?, program: String?, associatedBundleIDs: [String])? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            return nil
        }
        guard let data = try? Data(contentsOf: url),
              let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        let label = (dict["Label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleProgram = (dict["BundleProgram"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let program = (dict["Program"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let arg0 = (dict["ProgramArguments"] as? [String])?.first?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveProgram = bundleProgram ?? program ?? arg0

        var associated: [String] = []
        if let single = dict["AssociatedBundleIdentifiers"] as? String {
            associated.append(single)
        } else if let list = dict["AssociatedBundleIdentifiers"] as? [String] {
            associated.append(contentsOf: list)
        }
        return (label, effectiveProgram, associated)
    }

    /// Inspects `SMAppService` LaunchAgents/LaunchDaemons/SystemExtensions embedded in the bundle,
    /// matching launchd plists in `~/Library/LaunchAgents` and `/Library/Launch*`, and live BSD processes.
    func inspectServices(
        for app: InstalledAppRecord,
        otherInstalledBundleIDs: Set<String> = []
    ) -> [AppBackgroundServiceItem] {
        let appPath = app.url.standardizedFileURL.path
        let appPrefix = appPath + "/"
        let bundleLower = app.bundleID.lowercased()
        let siblingLowerIDs = Set(
            otherInstalledBundleIDs
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty && $0 != bundleLower }
        )

        let launchctlOutput = launchctlRunner(["list"]).output
        let launchdEntries = Self.parseLaunchctlList(launchctlOutput)
        let activeUserLabels = Set(launchdEntries.map(\.label))
        var pidToLabel: [pid_t: String] = [:]
        var labelToRunningPID: [String: pid_t] = [:]
        for entry in launchdEntries {
            if let pid = entry.pid {
                pidToLabel[pid] = entry.label
                labelToRunningPID[entry.label] = pid
            }
        }

        let bsdProcesses = bsdProcessProvider().filter { proc in
            proc.executablePath == appPath || proc.executablePath.hasPrefix(appPrefix)
        }
        var claimedPIDs = Set<pid_t>()

        var collected: [AppBackgroundServiceItem] = []
        var seenIDs = Set<String>()

        func appendIfUnique(_ item: AppBackgroundServiceItem) {
            if seenIDs.insert(item.id).inserted {
                collected.append(item)
            }
        }

        func matchingRunningPIDs(label: String, program: String?, uidMatches: (uid_t) -> Bool) -> [pid_t] {
            var pids: [pid_t] = []
            if let directPID = labelToRunningPID[label],
               let matchedProc = bsdProcesses.first(where: { $0.pid == directPID && uidMatches($0.uid) }) {
                pids.append(matchedProc.pid)
                claimedPIDs.insert(matchedProc.pid)
            }
            if let program, !program.isEmpty {
                let resolvedProgram = program.hasPrefix("/")
                    ? URL(fileURLWithPath: program).standardizedFileURL.path
                    : app.url.appendingPathComponent(program).standardizedFileURL.path
                for proc in bsdProcesses where uidMatches(proc.uid) {
                    if proc.executablePath == resolvedProgram || proc.executablePath.hasPrefix(resolvedProgram + "/") {
                        if !pids.contains(proc.pid) {
                            pids.append(proc.pid)
                        }
                        claimedPIDs.insert(proc.pid)
                    }
                }
            }
            return pids
        }

        func scanEmbeddedPlistDirectory(
            relativePath: String,
            kind: AppBackgroundServiceKind,
            requiresAdmin: Bool
        ) {
            let dir = app.url.appendingPathComponent(relativePath, isDirectory: true)
            var dirStat = stat()
            guard lstat(dir.path, &dirStat) == 0, (dirStat.st_mode & S_IFMT) == S_IFDIR,
                  let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                return
            }
            for entry in entries where entry.pathExtension.lowercased() == "plist" {
                guard let parsed = Self.parseLaunchdPlist(at: entry) else { continue }
                let label = (parsed.label?.isEmpty == false)
                    ? parsed.label!
                    : entry.deletingPathExtension().lastPathComponent
                guard Self.isSafeLaunchdLabel(label) else { continue }
                let target = requiresAdmin ? "system/\(label)" : "gui/\(currentUID)/\(label)"
                let pids = matchingRunningPIDs(label: label, program: parsed.program) { uid in
                    requiresAdmin ? (uid != currentUID) : (uid == currentUID)
                }
                let isActive = requiresAdmin ? !pids.isEmpty : (activeUserLabels.contains(label) || !pids.isEmpty)
                let resolvedExec: String? = parsed.program.map { prog in
                    prog.hasPrefix("/") ? prog : app.url.appendingPathComponent(prog).standardizedFileURL.path
                }
                appendIfUnique(AppBackgroundServiceItem(
                    id: "\(kind.rawValue):\(target)",
                    label: label,
                    kind: kind,
                    domainTarget: target,
                    plistURL: entry.standardizedFileURL,
                    executablePath: resolvedExec,
                    runningPIDs: pids,
                    isActiveInLaunchd: isActive,
                    requiresAdministrator: requiresAdmin
                ))
            }
        }

        // 1. Embedded SMAppService LaunchAgents & LaunchDaemons
        scanEmbeddedPlistDirectory(relativePath: "Contents/Library/LaunchAgents", kind: .userLaunchAgent, requiresAdmin: false)
        scanEmbeddedPlistDirectory(relativePath: "Contents/Library/LaunchDaemons", kind: .systemLaunchDaemon, requiresAdmin: true)

        // 2. Embedded SystemExtensions / DriverKit
        let sysExtDir = app.url.appendingPathComponent("Contents/Library/SystemExtensions", isDirectory: true)
        var sysExtStat = stat()
        if lstat(sysExtDir.path, &sysExtStat) == 0,
           (sysExtStat.st_mode & S_IFMT) == S_IFDIR,
           let extEntries = try? FileManager.default.contentsOfDirectory(at: sysExtDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for ext in extEntries where ext.pathExtension.lowercased() == "systemextension" {
                var extStat = stat()
                guard lstat(ext.path, &extStat) == 0, (extStat.st_mode & S_IFMT) == S_IFDIR else { continue }
                let infoURL = ext.appendingPathComponent("Contents/Info.plist")
                let extID: String = {
                    if let data = try? Data(contentsOf: infoURL),
                       let dict = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                       let bid = (dict["CFBundleIdentifier"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !bid.isEmpty {
                        return bid
                    }
                    return ext.deletingPathExtension().lastPathComponent
                }()
                appendIfUnique(AppBackgroundServiceItem(
                    id: "\(AppBackgroundServiceKind.systemExtension.rawValue):\(extID)",
                    label: extID,
                    kind: .systemExtension,
                    domainTarget: nil,
                    plistURL: ext.standardizedFileURL,
                    executablePath: nil,
                    runningPIDs: [],
                    isActiveInLaunchd: false,
                    requiresAdministrator: true
                ))
            }
        }

        // 3. External launchd plists in ~/Library/LaunchAgents, /Library/LaunchAgents, /Library/LaunchDaemons
        func scanExternalPlistDirectory(
            _ dir: URL,
            kind: AppBackgroundServiceKind,
            requiresAdmin: Bool,
            domainPrefix: String
        ) {
            var dirStat = stat()
            guard lstat(dir.path, &dirStat) == 0, (dirStat.st_mode & S_IFMT) == S_IFDIR,
                  let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                return
            }
            for entry in entries where entry.pathExtension.lowercased() == "plist" {
                guard let parsed = Self.parseLaunchdPlist(at: entry) else { continue }
                let label = (parsed.label?.isEmpty == false)
                    ? parsed.label!
                    : entry.deletingPathExtension().lastPathComponent
                guard Self.isSafeLaunchdLabel(label) else { continue }
                let lowerLabel = label.lowercased()

                let belongsToSibling = siblingLowerIDs.contains { sibling in
                    lowerLabel == sibling || lowerLabel.hasPrefix("\(sibling).")
                }
                if belongsToSibling { continue }

                let programMatchesApp: Bool = {
                    guard let prog = parsed.program, prog.hasPrefix("/") else { return false }
                    let stdProg = URL(fileURLWithPath: prog).standardizedFileURL.path
                    return stdProg == appPath || stdProg.hasPrefix(appPrefix)
                }()
                let associatedMatchesApp = parsed.associatedBundleIDs.contains {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == bundleLower
                }
                let exactLabelMatchesApp = (lowerLabel == bundleLower)

                guard programMatchesApp || associatedMatchesApp || exactLabelMatchesApp else { continue }

                let target = "\(domainPrefix)/\(label)"
                let pids = matchingRunningPIDs(label: label, program: parsed.program) { uid in
                    requiresAdmin ? true : (uid == currentUID)
                }
                let isActive = requiresAdmin ? !pids.isEmpty : (activeUserLabels.contains(label) || !pids.isEmpty)
                appendIfUnique(AppBackgroundServiceItem(
                    id: "\(kind.rawValue):\(target)",
                    label: label,
                    kind: kind,
                    domainTarget: target,
                    plistURL: entry.standardizedFileURL,
                    executablePath: parsed.program,
                    runningPIDs: pids,
                    isActiveInLaunchd: isActive,
                    requiresAdministrator: requiresAdmin
                ))
            }
        }

        let userAgentsDir = userHomeDirectory.appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        scanExternalPlistDirectory(userAgentsDir, kind: .userLaunchAgent, requiresAdmin: false, domainPrefix: "gui/\(currentUID)")
        scanExternalPlistDirectory(systemLaunchAgentsDirectory, kind: .userLaunchAgent, requiresAdmin: true, domainPrefix: "gui/\(currentUID)")
        scanExternalPlistDirectory(systemLaunchDaemonsDirectory, kind: .systemLaunchDaemon, requiresAdmin: true, domainPrefix: "system")

        // 4. Reverse-map any remaining live BSD processes running inside `<App.app>/Contents/...`
        //    (e.g., SMAppService agents whose label differs from plist filename, or standalone daemons)
        for proc in bsdProcesses where !claimedPIDs.contains(proc.pid) {
            if proc.uid == currentUID, let label = pidToLabel[proc.pid], Self.isSafeLaunchdLabel(label) {
                let target = "gui/\(currentUID)/\(label)"
                appendIfUnique(AppBackgroundServiceItem(
                    id: "\(AppBackgroundServiceKind.userLaunchAgent.rawValue):\(target)",
                    label: label,
                    kind: .userLaunchAgent,
                    domainTarget: target,
                    plistURL: nil,
                    executablePath: proc.executablePath,
                    runningPIDs: [proc.pid],
                    isActiveInLaunchd: true,
                    requiresAdministrator: false
                ))
            } else {
                let isAdmin = (proc.uid != currentUID)
                let exeName = URL(fileURLWithPath: proc.executablePath).lastPathComponent
                let kind: AppBackgroundServiceKind = isAdmin ? .systemLaunchDaemon : .backgroundProcess
                appendIfUnique(AppBackgroundServiceItem(
                    id: "\(kind.rawValue):pid:\(proc.pid):\(exeName)",
                    label: exeName,
                    kind: kind,
                    domainTarget: nil,
                    plistURL: nil,
                    executablePath: proc.executablePath,
                    runningPIDs: [proc.pid],
                    isActiveInLaunchd: false,
                    requiresAdministrator: isAdmin
                ))
            }
        }

        return collected.sorted { lhs, rhs in
            if lhs.requiresAdministrator != rhs.requiresAdministrator {
                return !lhs.requiresAdministrator
            }
            if lhs.isActiveInLaunchd != rhs.isActiveInLaunchd {
                return lhs.isActiveInLaunchd
            }
            return lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
        }
    }

    /// Disables and stops user-domain `SMAppService` / `launchd` agents and user headless helpers
    /// before moving the `.app` bundle to Trash. Never escalates privileges or touches root services.
    func stopUserBackgroundServices(
        for app: InstalledAppRecord,
        services: [AppBackgroundServiceItem]
    ) async -> BackgroundServiceStopReport {
        var report = BackgroundServiceStopReport()
        let appPath = app.url.standardizedFileURL.path
        let appPrefix = appPath + "/"

        for service in services where !service.requiresAdministrator {
            if let target = service.domainTarget, Self.isSafeLaunchdLabel(service.label) {
                let disableResult = launchctlRunner(["disable", target])
                var bootoutResult = launchctlRunner(["bootout", target])
                if bootoutResult.exitCode != 0, let plistURL = service.plistURL,
                   plistURL.path.hasPrefix(userHomeDirectory.appendingPathComponent("Library/LaunchAgents").path + "/") {
                    bootoutResult = launchctlRunner(["bootout", "gui/\(currentUID)", plistURL.path])
                }

                // Exit code 3 / 113 means service is already unloaded (not loaded), which is safe.
                let unloadedOK = bootoutResult.exitCode == 0
                    || bootoutResult.exitCode == 3
                    || bootoutResult.exitCode == 113
                    || bootoutResult.output.contains("Could not find service")
                    || bootoutResult.output.contains("No such process")

                if disableResult.exitCode == 0 || unloadedOK {
                    report.stoppedLabels.append(service.label)
                } else {
                    report.failed.append(FailedRecycleRecord(
                        url: service.plistURL ?? app.url,
                        reason: "未能停用后台服务 \(service.label)：\(bootoutResult.output.isEmpty ? "exit \(bootoutResult.exitCode)" : bootoutResult.output)"
                    ))
                }
            }

            // Gracefully terminate any remaining user-owned headless helper still executing from inside the `.app`.
            let candidatePIDs = service.runningPIDs.filter { pid in
                guard pid > 1 && pid != getpid() else { return false }
                if let exec = service.executablePath {
                    return exec == appPath || exec.hasPrefix(appPrefix)
                }
                return false
            }
            if !candidatePIDs.isEmpty {
                var signaled: [pid_t] = []
                for pid in candidatePIDs where processAliveCheck(pid) {
                    if signalHandler(pid, SIGTERM) == 0 {
                        signaled.append(pid)
                    }
                }
                if !signaled.isEmpty {
                    for _ in 0..<10 {
                        if signaled.allSatisfy({ !processAliveCheck($0) }) { break }
                        try? await Task.sleep(nanoseconds: 150_000_000)
                    }
                    if service.domainTarget == nil {
                        if signaled.allSatisfy({ !processAliveCheck($0) }) {
                            report.stoppedLabels.append(service.label)
                        } else {
                            report.failed.append(FailedRecycleRecord(
                                url: URL(fileURLWithPath: service.executablePath ?? app.url.path),
                                reason: "后台进程 \(service.label) 未能在预期时间内退出"
                            ))
                        }
                    }
                }
            }
        }

        return report
    }

    // MARK: - Live System Adapters

    static func liveRunLaunchctl(_ arguments: [String]) -> LaunchctlCommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        let outPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = outPipe

        do {
            try process.run()
        } catch {
            return LaunchctlCommandResult(exitCode: -1, output: error.localizedDescription)
        }

        // Drain stdout/stderr concurrently so output larger than the pipe buffer (~64 KB)
        // cannot block the child process until timeout.
        let readGroup = DispatchGroup()
        let dataLock = NSLock()
        var outputData = Data()
        readGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            dataLock.lock()
            outputData = data
            dataLock.unlock()
            readGroup.leave()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exitSemaphore.signal() }
        if !process.isRunning { exitSemaphore.signal() }

        if exitSemaphore.wait(timeout: .now() + 3.0) == .timedOut {
            process.terminate()
            _ = exitSemaphore.wait(timeout: .now() + 0.5)
            try? outPipe.fileHandleForReading.close()
            _ = readGroup.wait(timeout: .now() + 0.5)
            return LaunchctlCommandResult(exitCode: -2, output: "launchctl timed out")
        }

        _ = readGroup.wait(timeout: .now() + 1.0)
        dataLock.lock()
        let data = outputData
        dataLock.unlock()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return LaunchctlCommandResult(exitCode: process.terminationStatus, output: text)
    }

    static func liveBSDProcesses() -> [BSDProcessEntry] {
        let initialCount = proc_listallpids(nil, 0)
        guard initialCount > 0 else { return [] }
        let capacity = Int(initialCount) + 64
        var pids = [pid_t](repeating: 0, count: capacity)
        let bytesReturned = proc_listallpids(&pids, Int32(capacity * MemoryLayout<pid_t>.stride))
        guard bytesReturned > 0 else { return [] }
        let count = Int(bytesReturned) / MemoryLayout<pid_t>.stride

        var pathBuffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        var results: [BSDProcessEntry] = []
        results.reserveCapacity(min(count, 512))

        for index in 0..<min(count, pids.count) {
            let pid = pids[index]
            guard pid > 0 else { continue }
            let pathLen = proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count))
            guard pathLen > 0 else { continue }
            let path = String(cString: pathBuffer)
            var bsdInfo = proc_bsdinfo()
            let infoSize = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsdInfo, Int32(MemoryLayout<proc_bsdinfo>.stride))
            let uid: uid_t = (infoSize == MemoryLayout<proc_bsdinfo>.stride) ? bsdInfo.pbi_uid : 0
            results.append(BSDProcessEntry(pid: pid, uid: uid, executablePath: path))
        }
        return results
    }
}
