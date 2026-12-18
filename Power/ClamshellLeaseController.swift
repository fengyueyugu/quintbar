import Darwin
import Foundation

/// The detached watchdog owns the system change. Only the app removes its user-owned lease.
/// Leases are stored in Application Support rather than `$TMPDIR` so macOS `dirhelper`
/// never reaps an active multi-day server lease after 72 hours.
@MainActor
final class ClamshellLeaseController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isBusy = false
    @Published private(set) var lastError: String?

    private var leaseFileURL: URL?
    private let leaseDirectory: URL
    private static let lockPath = "/private/var/run/local.quintbar.clamshell.lock"
    var isRestoring: Bool {
        !isActive && FileManager.default.fileExists(atPath: Self.lockPath)
    }
    var restoreDelayed: Bool { FileManager.default.fileExists(atPath: Self.lockPath + "/retrying") }
    var hasSession: Bool { isBusy || isActive || leaseFileURL != nil || isRestoring }
    private let authorize: ((String) async -> Bool)?

    nonisolated static var defaultLeaseDirectory: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("QuintBar", isDirectory: true)
            .appendingPathComponent("PowerLeases", isDirectory: true)
    }

    init(leaseDirectory: URL? = nil, authorize: ((String) async -> Bool)? = nil) {
        self.leaseDirectory = leaseDirectory ?? Self.defaultLeaseDirectory
        self.authorize = authorize
        pruneStaleLeaseFiles()
    }

    private func prepareLeaseDirectory() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: leaseDirectory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var info = stat()
        guard lstat(leaseDirectory.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid() else {
            throw CocoaError(.fileWriteNoPermission)
        }
        if info.st_mode & 0o777 != 0o700 {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: leaseDirectory.path)
        }
    }

    private func pruneStaleLeaseFiles() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: Self.lockPath),
              let files = try? fm.contentsOfDirectory(at: leaseDirectory, includingPropertiesForKeys: nil) else {
            return
        }
        let myPID = ProcessInfo.processInfo.processIdentifier
        for file in files where file.lastPathComponent.hasPrefix("quintbar-clamshell-") && file.pathExtension == "lease" {
            if let text = try? String(contentsOf: file, encoding: .utf8),
               text.hasPrefix("active:"),
               let rawPID = Int32(text.dropFirst("active:".count).trimmingCharacters(in: .whitespacesAndNewlines)),
               rawPID != myPID,
               Darwin.kill(rawPID, 0) == 0 || errno != ESRCH {
                continue
            }
            try? fm.removeItem(at: file)
        }
    }

    func enable() async -> Bool {
        guard !isActive, !isBusy else { return isActive }
        guard !isRestoring, leaseFileURL == nil else {
            lastError = "上一次合盖设置尚未恢复，请稍后重试。"
            return false
        }
        isBusy = true
        defer { isBusy = false }
        lastError = nil

        let token = UUID().uuidString
        let pid = ProcessInfo.processInfo.processIdentifier
        let fileURL: URL
        do {
            try prepareLeaseDirectory()
            pruneStaleLeaseFiles()
            fileURL = leaseDirectory.appendingPathComponent("quintbar-clamshell-\(token).lease", isDirectory: false)
            let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: Data("active:\(pid)\n".utf8))
            try handle.close()
        } catch {
            lastError = "无法创建合盖租约文件：\(error.localizedDescription)"
            return false
        }

        leaseFileURL = fileURL
        let command = Self.watchdogCommand(pid: pid, lease: fileURL.path, token: token)
        let ok = await runPrivileged(shellCommand: command)
        guard ok, !Task.isCancelled, leaseFileURL == fileURL,
              FileManager.default.fileExists(atPath: fileURL.path) else {
            disable()
            return false
        }
        isActive = true
        return true
    }

    @discardableResult
    func disable() -> Bool {
        if let fileURL = leaseFileURL {
            do { try FileManager.default.removeItem(at: fileURL) }
            catch let error as CocoaError where error.code == .fileNoSuchFile { }
            catch {
                lastError = "合盖设置尚未撤销，请重试或退出 QuintBar。"
                return false
            }
            leaseFileURL = nil
        }
        isActive = false
        return true
    }

    /// Recovers a persistent `SleepDisabled = 1` left behind by an unclean power loss or kernel panic
    /// when no live clamshell watchdog owns `/private/var/run/local.quintbar.clamshell.lock`.
    func restoreStrandedSystemSleep() async -> Bool {
        guard !isActive, !isBusy, !isRestoring else {
            lastError = "当前已有合盖看门狗正在运行或恢复，请稍候。"
            return false
        }
        isBusy = true
        defer { isBusy = false }
        lastError = nil
        let ok = await runPrivileged(shellCommand: Self.recoveryCommand())
        if !ok && lastError == nil {
            lastError = "未能恢复系统休眠开关，请重试。"
        }
        return ok
    }

    static func recoveryCommand() -> String {
        """
        [ ! -e '\(Self.lockPath)' ] && [ ! -L '\(Self.lockPath)' ] || exit 1
        /usr/bin/pmset -a disablesleep 0 || exit 1
        [ "$(/usr/bin/pmset -g | /usr/bin/awk '$1=="SleepDisabled" { print $2; exit }')" = 0 ]
        """
    }

    // The parent waits for an acknowledgement from the live watchdog. A failed
    // write or a pre-existing SleepDisabled setting never grants ownership.
    static func watchdogCommand(pid: Int32, lease: String, token: String) -> String {
        func quote(_ text: String) -> String {
            "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let worker = """
        umask 022
        lock=\(Self.lockPath)
        /bin/mkdir "$lock" || exit 1
        changed=0
        state() { /usr/bin/pmset -g | /usr/bin/awk '$1=="SleepDisabled" { print $2; exit }'; }
        live() { /bin/kill -0 "$1" 2>/dev/null && [ -f "$2" ]; }
        restore() {
            if [ "$changed" = 1 ]; then
                delay=1
                while [ "$(state)" != 0 ]; do
                    /usr/bin/pmset -a disablesleep 0 && [ "$(state)" = 0 ] && break
                    : > "$lock/retrying"
                    /bin/sleep "$delay"
                    if [ "$delay" -lt 16 ]; then delay=$((delay*2)); fi
                done
            fi
            /bin/rm -f "$lock/$token" "$lock/retrying"
            /bin/rmdir "$lock"
        }
        token=$3
        trap restore EXIT
        trap 'exit 1' INT TERM
        [ "$(state)" = 0 ] && live "$1" "$2" || exit 1
        changed=1
        /usr/bin/pmset -a disablesleep 1 && [ "$(state)" = 1 ] && live "$1" "$2" || exit 1
        : > "$lock/$token" || exit 1
        while live "$1" "$2"; do /bin/sleep 2; done
        """
        return """
        /usr/bin/nohup /bin/sh -c \(quote(worker)) quintbar \(pid) \(quote(lease)) \(quote(token)) </dev/null >/dev/null 2>&1 &
        watcher=$!
        n=0
        while [ "$n" -lt 50 ] && /bin/kill -0 "$watcher" 2>/dev/null; do
            [ -f \(quote(Self.lockPath + "/" + token)) ] && exit 0
            n=$((n+1))
            /bin/sleep 0.1
        done
        exit 1
        """
    }

    private func runPrivileged(shellCommand: String) async -> Bool {
        if let authorize { return await authorize(shellCommand) }
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let script = "do shell script \"\(escaped)\" with administrator privileges"

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", script]
                let errPipe = Pipe()
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = errPipe
                do {
                    try proc.run()
                    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let success = proc.terminationStatus == 0
                    let errMsg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { @MainActor in
                        if !success {
                            if let errMsg, errMsg.contains("-128") || errMsg.contains("User canceled") {
                                self.lastError = "已取消管理员授权，未更改系统休眠设置。"
                            } else {
                                self.lastError = errMsg?.isEmpty == false ? errMsg : "管理员授权失败。"
                            }
                        }
                        continuation.resume(returning: success)
                    }
                } catch {
                    Task { @MainActor in
                        self.lastError = error.localizedDescription
                        continuation.resume(returning: false)
                    }
                }
            }
        }
    }
}
