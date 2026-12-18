import AppKit
import CoreGraphics
import Darwin
import Foundation

/// Controls physical built-in display blackout (backlight = 0%) so remote desktop
/// tools (ToDesk / OPPO Connect / VNC) keep rendering normally while the physical
/// MacBook screen stays completely dark until awakened by the local physical keyboard.
/// Persists the pre-blackout brightness on disk (`0600`) so an abnormal exit or crash
/// automatically restores a visible backlight level on the next launch.
@MainActor
final class DisplayBlackoutController: ObservableObject {
    typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private struct PersistedSession: Codable {
        let levels: [String: Float]
        let createdAt: Date
    }

    @Published private(set) var isBlackedOut = false
    @Published private(set) var isSupported = false
    @Published private(set) var hasExternalDisplay = false
    @Published private(set) var lastNotice: String?

    var wakeMode: PowerWakeMode = .tripleEscape
    var onRestoredByLocalKey: (() -> Void)?
    var onFailure: ((String) -> Void)?
    var needsRestore: Bool { !savedBrightness.isEmpty }
    private var session = 0

    private var dlHandle: UnsafeMutableRawPointer?
    private var getBrightness: ((CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32)?
    private var setBrightness: ((CGDirectDisplayID, Float) -> Int32)?
    private var displayIDs: (() -> [CGDirectDisplayID])?
    private var startMonitor: (() -> Bool)?
    private let persistenceURL: URL?
    private var savedBrightness: [CGDirectDisplayID: Float] = [:]
    private var keepDarkTimer: Timer?
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var recentEscapeTimes: [TimeInterval] = []

    nonisolated static var defaultPersistenceURL: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("QuintBar", isDirectory: true)
            .appendingPathComponent("PowerLeases", isDirectory: true)
            .appendingPathComponent("blackout-session.json", isDirectory: false)
    }

    init(persistenceURL: URL? = DisplayBlackoutController.defaultPersistenceURL) {
        self.persistenceURL = persistenceURL
        loadDisplayServices()
        refreshDisplayTopology()
        if isSupported {
            _ = recoverFromCrashIfNeeded()
        }
    }

    init(displays: @escaping () -> [CGDirectDisplayID],
         read: @escaping (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32,
         write: @escaping (CGDirectDisplayID, Float) -> Int32,
         monitor: @escaping () -> Bool,
         persistenceURL: URL? = nil) {
        self.displayIDs = displays
        self.getBrightness = read
        self.setBrightness = write
        self.startMonitor = monitor
        self.persistenceURL = persistenceURL
        self.isSupported = true
        _ = recoverFromCrashIfNeeded()
    }

    private func loadDisplayServices() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            isSupported = false
            return
        }
        dlHandle = handle
        if let getSym = dlsym(handle, "DisplayServicesGetBrightness"),
           let setSym = dlsym(handle, "DisplayServicesSetBrightness") {
            getBrightness = unsafeBitCast(getSym, to: GetBrightnessFn.self)
            setBrightness = unsafeBitCast(setSym, to: SetBrightnessFn.self)
            isSupported = true
        } else {
            isSupported = false
        }
    }

    private func persistSavedBrightness(_ levels: [CGDirectDisplayID: Float]) {
        guard let url = persistenceURL else { return }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var dirStat = stat()
            guard lstat(dir.path, &dirStat) == 0,
                  (dirStat.st_mode & S_IFMT) == S_IFDIR,
                  dirStat.st_uid == getuid() else { return }
            var encodedMap: [String: Float] = [:]
            for (id, val) in levels where val.isFinite && val > 0 && val <= 1 {
                encodedMap[String(id)] = val
            }
            let data = try JSONEncoder().encode(PersistedSession(levels: encodedMap, createdAt: Date()))
            let temp = dir.appendingPathComponent(".blackout-\(UUID().uuidString).tmp", isDirectory: false)
            let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { return }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            try handle.write(contentsOf: data)
            try handle.close()
            if rename(temp.path, url.path) != 0 {
                try? fm.removeItem(at: temp)
            }
        } catch {
            return
        }
    }

    private func loadPersistedBrightness() -> [CGDirectDisplayID: Float]? {
        guard let url = persistenceURL else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(),
              info.st_size > 0,
              info.st_size <= 16_384,
              let data = try? handle.read(upToCount: 16_385),
              data.count == info.st_size,
              let record = try? JSONDecoder().decode(PersistedSession.self, from: data) else {
            return nil
        }
        var parsed: [CGDirectDisplayID: Float] = [:]
        for (rawID, val) in record.levels {
            if let id = UInt32(rawID), val.isFinite, val > 0, val <= 1 {
                parsed[id] = max(0.10, min(1.0, val))
            }
        }
        return parsed.isEmpty ? nil : parsed
    }

    private func clearPersistedBrightness() {
        guard let url = persistenceURL else { return }
        _ = unlink(url.path)
    }

    /// Restores built-in displays left at near-zero brightness after an abnormal process exit.
    @discardableResult
    func recoverFromCrashIfNeeded() -> Bool {
        guard isSupported, let getBrightness, let setBrightness,
              let persisted = loadPersistedBrightness() else {
            return false
        }
        let builtins = builtinDisplayIDs()
        guard !builtins.isEmpty else { return false }

        var remaining: [CGDirectDisplayID: Float] = [:]
        var restoredAny = false
        for id in builtins {
            var current: Float = 1
            let target = persisted[id] ?? persisted.values.first ?? 0.5
            guard getBrightness(id, &current) == 0, current.isFinite else {
                remaining[id] = target
                continue
            }
            if current <= 0.02 {
                var after: Float = 0
                if setBrightness(id, target) == 0, getBrightness(id, &after) == 0, after > 0.02 {
                    restoredAny = true
                } else {
                    remaining[id] = target
                }
            }
        }

        if remaining.isEmpty {
            clearPersistedBrightness()
            if restoredAny {
                lastNotice = "检测到上次黑屏会话异常退出，已自动恢复内建屏原亮度。"
            }
            return restoredAny
        } else {
            savedBrightness = remaining
            let message = "检测到上次黑屏会话尚未恢复亮度，请点击「恢复亮屏」或按亮度键调亮。"
            lastNotice = message
            return false
        }
    }

    func refreshDisplayTopology() {
        var displayCount: UInt32 = 0
        var active = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(16, &active, &displayCount) == .success else {
            hasExternalDisplay = false
            return
        }
        let ids = Array(active.prefix(Int(displayCount)))
        hasExternalDisplay = ids.contains { CGDisplayIsBuiltin($0) == 0 }
    }

    private func builtinDisplayIDs() -> [CGDirectDisplayID] {
        if let displayIDs { return displayIDs() }
        var displayCount: UInt32 = 0
        var active = [CGDirectDisplayID](repeating: 0, count: 16)
        guard CGGetActiveDisplayList(16, &active, &displayCount) == .success else { return [] }
        return active.prefix(Int(displayCount)).filter { CGDisplayIsBuiltin($0) != 0 }
    }

    @discardableResult
    func activate() -> Bool {
        refreshDisplayTopology()
        guard isSupported, let getBrightness, let setBrightness else {
            lastNotice = "当前设备不支持内建屏物理背光归零。"
            return false
        }
        let builtins = builtinDisplayIDs()
        guard !builtins.isEmpty else {
            lastNotice = "未检测到内建笔记本屏幕，无法执行物理背光黑屏。"
            return false
        }

        if isBlackedOut { return true }
        if !needsRestore {
            _ = recoverFromCrashIfNeeded()
        }
        guard !needsRestore else {
            lastNotice = "上次的屏幕亮度尚未恢复，请先重试恢复亮屏。"
            return false
        }
        var original: [CGDirectDisplayID: Float] = [:]
        for id in builtins {
            var current: Float = 0
            guard getBrightness(id, &current) == 0, current.isFinite, current > 0, current <= 1 else {
                lastNotice = "无法确认内建屏原亮度，未启用黑屏。"
                return false
            }
            original[id] = current
        }
        guard installLocalKeyMonitor() else {
            lastNotice = "键盘唤醒监听不可用，未启用黑屏。请检查输入监控和辅助功能权限。"
            return false
        }
        savedBrightness = original
        persistSavedBrightness(original)
        for id in builtins {
            var readback: Float = 1
            guard setBrightness(id, 0) == 0, getBrightness(id, &readback) == 0, abs(readback) <= 0.005 else {
                if restore() { lastNotice = "无法确认背光已关闭，已取消黑屏。" }
                return false
            }
        }

        isBlackedOut = true
        recentEscapeTimes.removeAll()
        lastNotice = hasExternalDisplay
            ? "内建屏已进入物理黑屏（外接显示器请手动关屏）。"
            : "内建屏已进入物理黑屏，远程连接可正常操作。"

        keepDarkTimer?.invalidate()
        keepDarkTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.enforceZeroBrightness() }
        }
        return true
    }

    @discardableResult
    func restore(triggeredByLocalKey: Bool = false) -> Bool {
        session &+= 1
        keepDarkTimer?.invalidate()
        keepDarkTimer = nil
        removeLocalKeyMonitor()
        recentEscapeTimes.removeAll()

        let wasBlackedOut = isBlackedOut
        isBlackedOut = false
        if let setBrightness, let getBrightness {
            for (id, level) in savedBrightness {
                var current: Float = 0
                if setBrightness(id, level) == 0, getBrightness(id, &current) == 0,
                   current > 0, abs(current - level) < 0.02 {
                    savedBrightness.removeValue(forKey: id)
                }
            }
        }
        guard !needsRestore else {
            persistSavedBrightness(savedBrightness)
            let message = "未能恢复内建屏原亮度，请用亮度键调亮，或点击「恢复亮屏」重试。"
            lastNotice = message
            onFailure?(message)
            return false
        }
        clearPersistedBrightness()
        if triggeredByLocalKey && wasBlackedOut {
            lastNotice = "检测到本地按键，内建屏已恢复亮屏。"
            onRestoredByLocalKey?()
        }
        return true
    }

    private func stopOnFailure() {
        guard isBlackedOut, restore() else { return }
        let message = "无法继续维持黑屏或键盘唤醒监听，已恢复原亮度。"
        lastNotice = message
        onFailure?(message)
    }

    private func enforceZeroBrightness() {
        guard isBlackedOut, let getBrightness, let setBrightness else { return }
        if let eventTap, !CGEvent.tapIsEnabled(tap: eventTap) { stopOnFailure(); return }
        for id in builtinDisplayIDs() {
            var current: Float = 0
            guard savedBrightness[id] != nil, getBrightness(id, &current) == 0 else { stopOnFailure(); return }
            if current > 0.005 {
                guard setBrightness(id, 0) == 0, getBrightness(id, &current) == 0, abs(current) <= 0.005
                    else { stopOnFailure(); return }
            }
        }
    }

    /// Evaluates whether a keyboard event is from the local physical keyboard and matches the wake rule.
    func handleKeyEvent(keyCode: Int64, sourcePID: Int64, timestamp: TimeInterval) -> Bool {
        guard isBlackedOut else { return false }
        // Remote desktop tools (ToDesk / OPPO Connect / VNC) typically inject events with a non-zero source PID.
        guard sourcePID == 0 else { return false }

        switch wakeMode {
        case .anyLocalKey:
            restore(triggeredByLocalKey: true)
            return true
        case .tripleEscape:
            guard keyCode == 53 else { recentEscapeTimes.removeAll(); return false }
            recentEscapeTimes.append(timestamp)
            recentEscapeTimes = recentEscapeTimes.filter { timestamp - $0 <= 1.5 }
            if recentEscapeTimes.count >= 3 {
                restore(triggeredByLocalKey: true)
                return true
            }
            return false
        }
    }

    private func installLocalKeyMonitor() -> Bool {
        if let startMonitor { return startMonitor() }
        removeLocalKeyMonitor()
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let controller = Unmanaged<DisplayBlackoutController>.fromOpaque(userInfo).takeUnretainedValue()
                // The tap runs on the main run loop. Capture its session before deferring teardown.
                let ticket = MainActor.assumeIsolated { controller.session }
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    Task { @MainActor in
                        if controller.session == ticket { controller.stopOnFailure() }
                    }
                    return Unmanaged.passUnretained(event)
                }
                guard type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else {
                    return Unmanaged.passUnretained(event)
                }
                let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
                let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
                let now = ProcessInfo.processInfo.systemUptime
                Task { @MainActor in
                    guard controller.session == ticket else { return }
                    _ = controller.handleKeyEvent(keyCode: keyCode, sourcePID: sourcePID, timestamp: now)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: refcon
        ), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        guard CGEvent.tapIsEnabled(tap: tap) else { removeLocalKeyMonitor(); return false }
        return true
    }

    private func removeLocalKeyMonitor() {
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        eventTap = nil
    }

    deinit {
        if let dlHandle {
            dlclose(dlHandle)
        }
    }
}
