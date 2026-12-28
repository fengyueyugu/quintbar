import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// All public methods are called on the app's main thread.
final class GestureController: NSObject, NSWindowDelegate {
    private typealias Mode = GestureCaptureMode

    private(set) var status = "已关闭" {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }
    var onStatusChange: ((String) -> Void)?
    var onActionOutcome: ((String) -> Void)?
    var onToolCommand: ((QuintBarCommand, String) -> Void)?
    var onAdopt: ((GestureAdoptionRequest) -> Void)?
    var onLocalTrackpadReadyChange: ((Bool) -> Void)?
    var onControlledDemandChange: ((_ wantsActions: Bool, _ wantsPreview: Bool, _ extraMask: UInt32) -> Void)?
    var shouldRouteToRemotePeer: ((_ localPreviewFocused: Bool) -> Bool)?
    var onRelayFrameToPeer: ((_ device: Int, _ kind: Int, _ duration: Double, _ progress: Int, _ interval: Double, _ points: [Double]) -> Void)?

    private enum HardwareState {
        case idle, connecting, ready, waiting, clamshell, error(String)
    }

    private var enabled = false
    private var sleeping = false
    private var inactiveSession = false
    private var hardwareState: HardwareState = .idle {
        didSet {
            let ready = if case .ready = hardwareState { true } else { false }
            if ready != localTrackpadReady {
                localTrackpadReady = ready
                onLocalTrackpadReadyChange?(ready)
            }
        }
    }
    private(set) var localTrackpadReady = false
    private var remoteTrackpadAvailable = false
    private var remotePeerDemand: (wantsActions: Bool, wantsPreview: Bool, extraMask: UInt32) = (false, false, 0)
    private var generation = 0
    private var mode: Mode?
    private var process: Process?
    private var parentInput: FileHandle?
    private var outputSource: DispatchSourceRead?
    private var buffer = Data()
    private var retry: DispatchWorkItem?
    private var failures = 0
    private var tapInterval = 0.5

    private let actions = GestureActions()
    private var activeMask: UInt32 = 0
    private var rulesToken: AnyCancellable?
    private var preview: GesturePreview?
    private var window: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []
    private var lastExternalBundle: String?
    private var activeSince = ProcessInfo.processInfo.systemUptime

    override init() {
        super.init()
        rulesToken = GestureBindingStore.shared.$bindings.dropFirst().sink { [weak self] _ in
            self?.activeSince = ProcessInfo.processInfo.systemUptime
            self?.actions.invalidate()
            DispatchQueue.main.async { self?.configure() }
        }
        actions.onOutcome = { [weak self] in self?.onActionOutcome?($0) }
        actions.onToolCommand = { [weak self] cmd, desc in self?.onToolCommand?(cmd, desc) }
        observe(NSWorkspace.willSleepNotification) { $0.sleeping = true; $0.configure() }
        observe(NSWorkspace.didWakeNotification) { $0.sleeping = false; $0.configure() }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.inactiveSession = true; $0.configure() }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.inactiveSession = false; $0.configure() }
        lastExternalBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        observe(NSWorkspace.didActivateApplicationNotification) {
            if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid() {
                $0.lastExternalBundle = front.bundleIdentifier
            }
            $0.activeSince = ProcessInfo.processInfo.systemUptime
            $0.actions.invalidate()
            $0.refreshTestFocus()
        }
        for name in [NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification] {
            appObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
                [weak self] _ in self?.refreshTestFocus()
            })
        }
    }

    private func observe(_ name: Notification.Name, _ handle: @escaping (GestureController) -> Void) {
        let token = NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) {
            [weak self] _ in
            if let self { handle(self) }
        }
        observers.append(token)
    }

    deinit {
        for token in appObservers { NotificationCenter.default.removeObserver(token) }
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        retry?.cancel()
        outputSource?.cancel()
        try? parentInput?.close()
        actions.invalidate()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        failures = 0
        configure()
    }

    func setRemoteTrackpadAvailable(_ available: Bool) {
        guard remoteTrackpadAvailable != available else { return }
        remoteTrackpadAvailable = available
        preview?.remoteSourceActive = available && !localTrackpadReady
        refreshPublishedStatus()
    }

    func setRemotePeerDemand(wantsActions: Bool, wantsPreview: Bool, extraMask: UInt32) {
        guard remotePeerDemand.wantsActions != wantsActions
            || remotePeerDemand.wantsPreview != wantsPreview
            || remotePeerDemand.extraMask != extraMask else { return }
        remotePeerDemand = (wantsActions, wantsPreview, extraMask)
        configure()
    }

    func receiveRelayedFrame(
        device: Int,
        kind: Int,
        duration: Double,
        progress: Int,
        interval: Double,
        points rawPoints: [Double]
    ) {
        guard !sleeping, !inactiveSession, let gesture = TrackpadGesture(rawValue: kind) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let clampedDuration = min(max(0, duration), 86_400)
        let began = max(0, now - clampedDuration)
        if context.testHasFocus, preview?.paused != true, let preview {
            preview.remoteSourceActive = true
            var pts: [CGPoint] = []
            for i in stride(from: 0, to: rawPoints.count - 1, by: 2) {
                pts.append(CGPoint(x: rawPoints[i], y: rawPoints[i + 1]))
            }
            preview.points = pts
            preview.update(gesture, progress: progress, stamp: now, interval: interval, began: began)
        } else if enabled, !context.testHasFocus, gesture != .none, began >= activeSince + 0.12, now >= activeSince {
            refreshPublishedStatus()
            actions.submit(gesture, device: device + 100, timestamp: now, interval: interval)
        }
    }

    func stop() {
        enabled = false
        remotePeerDemand = (false, false, 0)
        window?.close()
        shutdownCapture()
        hardwareState = .idle
        status = "已关闭"
    }

    var isTestWindowVisible: Bool { window?.isVisible == true }

    @MainActor func showTestWindow(on targetScreen: NSScreen? = nil) {
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        let resolvedScreen = targetScreen ?? NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens.first
        if let window {
            window.collectionBehavior.insert(.moveToActiveSpace)
            if (!window.isVisible || !window.isOnActiveSpace), let screen = resolvedScreen {
                Self.centerWindow(window, on: screen)
            }
            if window.isMiniaturized { window.deminiaturize(nil) }
            QuintBarAppKitCompat.activateApp()
            window.orderFrontRegardless()
            window.makeKeyAndOrderFront(nil)
            refreshTestFocus()
            return
        }
        let model = GesturePreview(preferredBundle: lastExternalBundle)
        model.remoteSourceActive = remoteTrackpadAvailable && !localTrackpadReady
        model.togglePause = { [weak self, weak model] in
            model?.paused.toggle()
            self?.configure()
        }
        model.onAdopt = { [weak self] request in
            guard let self, let onAdopt = self.onAdopt else { return }
            self.window?.close()
            onAdopt(request)
        }
        preview = model
        let newWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 690, height: 565),
                                 styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                 backing: .buffered, defer: false)
        newWindow.title = "QuintBar · 手势测试"
        newWindow.collectionBehavior.insert(.moveToActiveSpace)
        configureGlassWindow(newWindow)
        newWindow.contentView = NSHostingView(rootView: GestureTestView(model: model))
        newWindow.contentMinSize = NSSize(width: 570, height: 495)
        newWindow.isReleasedWhenClosed = false
        newWindow.delegate = self
        window = newWindow
        if let screen = resolvedScreen {
            Self.centerWindow(newWindow, on: screen)
        } else {
            newWindow.center()
        }
        QuintBarAppKitCompat.activateApp()
        newWindow.orderFrontRegardless()
        newWindow.makeKeyAndOrderFront(nil)
        refreshTestFocus()
    }

    private static func centerWindow(_ window: NSWindow, on screen: NSScreen) {
        let visible = screen.visibleFrame
        let size = window.frame.size
        let x = visible.minX + floor((visible.width - size.width) / 2)
        let y = visible.minY + floor((visible.height - size.height) / 2)
        window.setFrameOrigin(NSPoint(x: max(visible.minX, x), y: max(visible.minY, y)))
    }

    var testing: Bool { context.testHasFocus }

    private var context: GestureContext {
        GestureContext(appActive: NSApp.isActive, windowVisible: window?.isVisible == true,
                       windowKey: window?.isKeyWindow == true, miniaturized: window?.isMiniaturized == true)
    }

    private func refreshTestFocus() {
        guard window != nil else { return }
        configure()
    }

    func windowDidBecomeKey(_ notification: Notification) { refreshTestFocus() }
    func windowDidResignKey(_ notification: Notification) { refreshTestFocus() }
    func windowDidMiniaturize(_ notification: Notification) { refreshTestFocus() }
    func windowDidDeminiaturize(_ notification: Notification) { refreshTestFocus() }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow, closed === window else { return }
        window = nil
        preview = nil
        configure()
        let hasOtherMainWindows = NSApp.windows.contains {
            $0 !== closed && $0.isVisible && $0.styleMask.contains(.titled) && $0.canBecomeMain
        }
        if !hasOtherMainWindows {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    private func shutdownCapture() {
        generation &+= 1
        retry?.cancel()
        retry = nil
        actions.invalidate()
        outputSource?.cancel()
        outputSource = nil
        try? parentInput?.close()
        parentInput = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        mode = nil
        buffer.removeAll()
        preview?.points = []
        if preview?.lesson?.phase != .passed { preview?.startLesson(nil) }
        preview?.cancelHint()
    }

    private func notifyControlledDemand() {
        let wantsPreview = !sleeping && !inactiveSession && context.testHasFocus && preview?.paused != true
        let extra = wantsPreview ? TrackpadGesture.previewMask : GestureBindingStore.shared.extraMask
        onControlledDemandChange?(enabled && !sleeping && !inactiveSession, wantsPreview, extra)
    }

    private func refreshPublishedStatus() {
        preview?.remoteSourceActive = remoteTrackpadAvailable && !localTrackpadReady
        if sleeping || inactiveSession {
            status = "会话已暂停"
            preview?.status = status
            return
        }
        if context.testHasFocus {
            if preview?.paused == true {
                status = "测试已暂停"
                preview?.status = status
                return
            }
            switch hardwareState {
            case .ready:
                status = "手势测试中"
                preview?.status = "等待触点"
            case .clamshell, .waiting, .connecting, .idle, .error:
                if remoteTrackpadAvailable {
                    status = "手势测试中（雷雳跨屏触控板）"
                    preview?.status = "等待触点（雷雳跨屏触控板）"
                } else if case .clamshell = hardwareState {
                    status = "合盖未连外接触控板（可通过设备互联复用主控端触控板）"
                    preview?.status = "当前 Mac 处于合盖状态且未直连触控板；开启「设备互联」后可直接使用主控端触控板"
                } else if case .waiting = hardwareState {
                    status = "等待触控板连接"
                    preview?.status = status
                } else if case .error(let msg) = hardwareState {
                    status = msg
                    preview?.status = msg
                } else {
                    status = "正在连接触控板"
                    preview?.status = status
                }
            }
            return
        }
        guard enabled else {
            status = "已关闭"
            preview?.status = status
            return
        }
        guard AXIsProcessTrusted() else {
            status = "需要辅助功能权限"
            preview?.status = status
            return
        }
        switch hardwareState {
        case .ready:
            status = "已启用"
        case .clamshell:
            status = remoteTrackpadAvailable
                ? "已启用（雷雳跨屏触控板）"
                : "合盖未连外接触控板（可通过设备互联复用主控端触控板）"
        case .waiting:
            status = remoteTrackpadAvailable ? "已启用（雷雳跨屏触控板）" : "等待触控板连接"
        case .error(let msg):
            status = remoteTrackpadAvailable ? "已启用（雷雳跨屏触控板）" : msg
        case .connecting, .idle:
            status = remoteTrackpadAvailable ? "已启用（雷雳跨屏触控板）" : "正在连接触控板"
        }
        preview?.status = status
    }

    private func configure() {
        notifyControlledDemand()
        let localDesired = context.mode(enabled: enabled, suspended: sleeping || inactiveSession,
                                        testPaused: preview?.paused == true)
        let desired: Mode?
        if sleeping || inactiveSession {
            desired = nil
        } else if localDesired == .preview || remotePeerDemand.wantsPreview {
            desired = .preview
        } else if localDesired == .actions || remotePeerDemand.wantsActions {
            desired = .actions
        } else {
            desired = nil
        }
        let localMask = enabled ? GestureBindingStore.shared.extraMask : 0
        let remoteMask = remotePeerDemand.wantsActions ? remotePeerDemand.extraMask : 0
        let mask = desired == .preview ? TrackpadGesture.previewMask : (localMask | remoteMask)
        if let desired, mode == desired, activeMask == mask, process?.isRunning == true {
            refreshPublishedStatus()
            return
        }
        activeMask = mask
        shutdownCapture()
        guard let desired else {
            hardwareState = .idle
            refreshPublishedStatus()
            return
        }
        start(desired)
    }

    private func start(_ desired: Mode) {
        let expected = generation
        let task = Process()
        task.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/QuintBarTouch")
        tapInterval = min(1.2, max(0.2, NSEvent.doubleClickInterval))
        task.arguments = (desired == .preview ? ["--preview"] : []) + ["--interval", String(tapInterval), "--patterns", String(activeMask)]
        let input = Pipe(), output = Pipe()
        task.standardInput = input
        task.standardOutput = output
        task.terminationHandler = { [weak self] child in
            DispatchQueue.main.async {
                guard let self, self.generation == expected else { return }
                self.exited(code: child.terminationStatus, signalled: child.terminationReason == .uncaughtSignal)
            }
        }
        do { try task.run() } catch {
            hardwareState = .error("触控板组件启动失败")
            refreshPublishedStatus()
            return
        }
        process = task
        if desired == .actions { activeSince = ProcessInfo.processInfo.systemUptime }
        mode = desired
        parentInput = input.fileHandleForWriting
        hardwareState = .connecting
        refreshPublishedStatus()

        let handle = output.fileHandleForReading
        let fd = handle.fileDescriptor
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { try? handle.close() }
        source.setEventHandler { [weak self] in
            guard let self, self.generation == expected else { return }
            self.readFrames(fd)
        }
        outputSource = source
        source.resume()
    }

    private func exited(code: Int32, signalled: Bool) {
        shutdownCapture()
        if !signalled && code == 69 {
            hardwareState = .error("当前系统的触控板接口不可用")
        } else if !signalled && code == 75 {
            scheduleRetry(after: 0.4)
            return
        } else if failures < 2 {
            failures += 1
            scheduleRetry(after: Double(failures))
            return
        } else {
            hardwareState = .error("触控板连接中断，可重新启用")
        }
        refreshPublishedStatus()
    }

    private func scheduleRetry(after delay: Double) {
        let expected = generation
        hardwareState = .connecting
        status = "正在重新连接触控板"
        preview?.status = status
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.generation == expected else { return }
            self.configure()
        }
        retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func readFrames(_ fd: Int32) {
        var bytes = [UInt8](repeating: 0, count: 4096)
        let n = bytes.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
        if n == 0 { outputSource?.cancel(); return }
        guard n > 0 else { return }
        buffer.append(contentsOf: bytes.prefix(n))
        while let end = buffer.firstIndex(of: 10) {
            let line = String(decoding: buffer[..<end], as: UTF8.self)
            buffer.removeSubrange(...end)
            consume(line)
        }
        if buffer.count > 4096 { buffer.removeAll() }
    }

    private func consume(_ line: String) {
        if line == "ready" || line == "waiting" || line == "clamshell" {
            if GestureActions.failureResetEligible(for: line) { failures = 0 }
            switch line {
            case "ready": hardwareState = .ready
            case "clamshell": hardwareState = .clamshell
            default: hardwareState = .waiting
            }
            refreshPublishedStatus()
            return
        }
        let fields = line.split(separator: " ")
        guard fields.count >= 6, fields[0] == "F",
              let device = Int(fields[1]), let kind = Int(fields[2]),
              let gesture = TrackpadGesture(rawValue: kind), let stamp = Double(fields[3]),
              let began = Double(fields[4]), let progress = Int(fields[5]) else { return }
        var rawCoords: [Double] = []
        if fields.count > 6 {
            for i in stride(from: 6, to: fields.count - 1, by: 2) {
                if let x = Double(fields[i]), let y = Double(fields[i + 1]) {
                    rawCoords.append(x)
                    rawCoords.append(y)
                }
            }
        }
        let localPreviewFocused = context.testHasFocus && preview?.paused != true
        if shouldRouteToRemotePeer?(localPreviewFocused) == true {
            onRelayFrameToPeer?(device, kind, max(0, stamp - began), progress, tapInterval, rawCoords)
            return
        }
        if mode == .preview, localPreviewFocused, let preview {
            preview.remoteSourceActive = false
            var points: [CGPoint] = []
            for i in stride(from: 0, to: rawCoords.count - 1, by: 2) {
                points.append(CGPoint(x: rawCoords[i], y: rawCoords[i + 1]))
            }
            preview.points = points
            preview.update(gesture, progress: progress, stamp: stamp, interval: tapInterval, began: began)
        } else if enabled, !context.testHasFocus, began >= activeSince + 0.12, stamp >= activeSince, gesture != .none {
            refreshPublishedStatus()
            actions.submit(gesture, device: device, timestamp: stamp, interval: tapInterval)
        }
    }
}
