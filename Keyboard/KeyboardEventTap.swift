import AppKit
import Carbon.HIToolbox

/// Quartz has no public, device-specific keyboard field. Some macOS versions
/// carry the IORegistry sender in field 87. Only exact matches to connected
/// service trees are identified as specific devices; other hardware/virtual
/// senders (including Universal Control) and same-process Thunderbolt
/// CrossScreen injections fall through to the non-built-in scope before global rules.
enum KeyboardEventAdapter {
    static let senderField = CGEventField(rawValue: 87)

    static func stroke(_ type: CGEventType, _ event: CGEvent, ownerPID: Int64 = Int64(getpid())) -> KeyboardStroke? {
        // Ignore programmatic events (including our own shortcuts) before
        // reading key data, except authenticated same-process CrossScreen input.
        // Never read the event's Unicode payload.
        let sourcePID = event.getIntegerValueField(.eventSourceUnixProcessID)
        let userData = event.getIntegerValueField(.eventSourceUserData)
        guard userData != KeyboardPlayback.marker else { return nil }
        let isCrossScreen = sourcePID == ownerPID && userData == CrossScreenInputMarker.value
        guard sourcePID == 0 || isCrossScreen else { return nil }
        let phase: KeyboardStroke.Phase
        switch type {
        case .flagsChanged: phase = .flags
        case .keyDown: phase = .down
        case .keyUp: phase = .up
        default:
            return KeyboardStroke(sender: 0, code: 0, phase: .pointer, flags: event.flags, isRemote: isCrossScreen)
        }
        let sender = isCrossScreen ? 0 : (senderField.map { UInt64(bitPattern: event.getIntegerValueField($0)) } ?? 0)
        guard let code = UInt16(exactly: event.getIntegerValueField(.keyboardEventKeycode)) else { return nil }
        return KeyboardStroke(sender: sender, code: code, phase: phase, flags: event.flags,
                              repeating: type == .keyDown && event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
                              isRemote: isCrossScreen)
    }

    static func apply(_ result: KeyboardStroke, to event: CGEvent) {
        if result.phase != .pointer {
            switch result.phase {
            case .flags: event.type = .flagsChanged
            case .down: event.type = .keyDown
            case .up: event.type = .keyUp
            case .pointer: break
            }
            event.setIntegerValueField(.keyboardEventKeycode, value: Int64(result.code))
        }
        event.flags = result.flags
    }

    /// Recording and normal delivery share one stateful translation. The
    /// recorder sees the resulting key phase too (a modifier can be a letter).
    static func route(_ stroke: KeyboardStroke, event: CGEvent, using router: inout KeyboardRouter,
                      record: ((CGEventType, CGEvent) -> Bool)?,
                      allowMacro: (KeyboardMacro) -> Bool, perform: (KeyboardMacro) -> Void) -> Bool {
        switch router.route(stroke, allowMacro: { record == nil && allowMacro($0) }) {
        case .pass: break
        case .replace(let replacement): apply(replacement, to: event)
        case .consume: return true
        case .perform(let macro):
            perform(macro)
            return true
        }
        return record?(event.type, event) ?? false
    }
}

/// A separate run loop keeps expensive SwiftUI/AppKit work out of the tap.
/// Configuration is immutable for this tap's lifetime. stop() closes the gate
/// synchronously, including for a macro about to start on the worker.
final class KeyboardEventTap: @unchecked Sendable {
    enum Notice {
        case unavailable
        case missingText(UUID)
        case issue(String)
        case didSendText
        case source(sender: UInt64, isRemote: Bool)
    }

    private struct SourceKey: Equatable {
        let sender: UInt64
        let isRemote: Bool
    }

    private let startup = ShortcutTapStartup()
    private let lock = NSLock()
    private var loop: CFRunLoop?
    private var playback: Task<Void, Never>?
    private var recorder: ShortcutCaptureTap?
    private let vault: KeyboardVault
    private let testingText: Bool
    private let notify: @MainActor (KeyboardEventTap, Notice) -> Void
    // Only accessed on the worker.
    private var port: CFMachPort?
    private var router: KeyboardRouter
    private var lastSource: SourceKey?

    init(rules: KeyboardRules, devices: [KeyboardDevice], vault: KeyboardVault, testingText: Bool,
         notify: @escaping @MainActor (KeyboardEventTap, Notice) -> Void) {
        self.vault = vault
        self.testingText = testingText
        self.notify = notify
        router = KeyboardRouter(rules: rules, devices: devices)
    }

    func start() -> Bool {
        Thread.detachNewThread { [self] in install() }
        guard startup.accept(until: .now() + .milliseconds(250)) else { stop(); return false }
        return true
    }

    func cancelPlayback() {
        lock.withLock {
            playback?.cancel()
            playback = nil
        }
    }

    func setRecorder(_ input: ShortcutCaptureTap?) {
        lock.withLock {
            if let input {
                guard startup.isActive, input.useMappedInput() else { return }
                playback?.cancel()
                playback = nil
            }
            recorder = input
        }
    }

    private func disconnectRecorder() {
        let input = lock.withLock {
            defer { recorder = nil }
            return recorder
        }
        input?.mappedInputEnded()
    }

    func stop() {
        startup.close()
        cancelPlayback()
        disconnectRecorder()
        if let worker = lock.withLock({ loop }) {
            CFRunLoopPerformBlock(worker, CFRunLoopMode.defaultMode.rawValue) { CFRunLoopStop(CFRunLoopGetCurrent()) }
            CFRunLoopWakeUp(worker)
        }
    }

    private func report(_ notice: Notice) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.notify(self, notice)
        }
    }

    private func install() {
        Thread.current.name = "QuintBar keyboard"
        defer {
            if startup.close() {
                disconnectRecorder()
                report(.unavailable)
            }
        }
        guard startup.isPreparing, AXIsProcessTrusted() else { return }
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
            .otherMouseDown, .leftMouseUp, .rightMouseUp, .otherMouseUp, .leftMouseDragged,
            .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, raw in
            guard let raw else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<KeyboardEventTap>.fromOpaque(raw).takeUnretainedValue()
            return tap.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }
        for location in [CGEventTapLocation.cghidEventTap, .cgSessionEventTap] {
            guard startup.isPreparing else { return }
            guard let port = CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap,
                        eventsOfInterest: mask, callback: callback,
                        userInfo: Unmanaged.passUnretained(self).toOpaque()) else { continue }
            self.port = port
            let worker = CFRunLoopGetCurrent()!
            defer {
                CFMachPortInvalidate(port)
                self.port = nil
                lock.withLock { loop = nil }
            }
            guard let source = ShortcutCaptureTap.attachNewPort(port, to: worker) else { return }
            defer { CFRunLoopRemoveSource(worker, source, .defaultMode) }
            lock.withLock { loop = worker }
            guard CGEvent.tapIsEnabled(tap: port), startup.publishReady() else { return }
            CFRunLoopRun()
            return
        }
    }

    private func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard startup.isActive else { return false }
        let input = lock.withLock { recorder }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            cancelPlayback()
            router.reset()
            input?.mappedInputEnded()
            if type == .tapDisabledByTimeout, let port, AXIsProcessTrusted() {
                CGEvent.tapEnable(tap: port, enable: true)
                if CGEvent.tapIsEnabled(tap: port) { return false }
            }
            CFRunLoopStop(CFRunLoopGetCurrent())
            return false
        }
        if IsSecureEventInputEnabled() {
            cancelPlayback()
            router.reset()
            input?.mappedInputEnded("安全输入已启用，录入已结束。")
            return false
        }
        guard let stroke = KeyboardEventAdapter.stroke(type, event) else {
            // Programmatic keys already carry their effective modifiers.
            return input?.receive(type, event) ?? false
        }
        if (stroke.phase == .down && !stroke.repeating) ||
            type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            cancelPlayback()
        }
        let currentSource = SourceKey(sender: stroke.sender, isRemote: stroke.isRemote)
        if stroke.phase != .pointer, lastSource != currentSource {
            lastSource = currentSource
            report(.source(sender: stroke.sender, isRemote: stroke.isRemote))
        }
        // Date the request where it enters our process. Quartz hardware
        // timestamps can be zero or use a different sleep/timebase epoch.
        let receivedAt = ContinuousClock.now
        var pid: pid_t = 0
        return KeyboardEventAdapter.route(stroke, event: event, using: &router, record: input?.receive, allowMacro: { macro in
            guard let app = NSWorkspace.shared.frontmostApplication, app.activationPolicy != .prohibited else { return false }
            pid = app.processIdentifier
            return pid > 0 && pid != getpid() && macro.matches(app.bundleIdentifier)
        }) { macro in
            let target = KeyboardAppOutput(pid: pid, application: macro.application)
            lock.withLock {
                guard startup.isActive, recorder == nil else { return }
                playback = Task.detached(priority: .userInitiated) { [weak self, vault, testingText] in
                    do {
                        try await KeyboardPlayback.run(macro, vault: vault, output: target,
                                                       receivedAt: receivedAt, testingText: testingText)
                        if !macro.textIDs.isEmpty && !Task.isCancelled { self?.report(.didSendText) }
                    } catch is CancellationError {
                        return
                    } catch let issue as KeyboardIssue where issue == .missingText {
                        self?.report(.missingText(macro.id))
                    } catch let issue as KeyboardIssue {
                        self?.report(.issue(issue.message))
                    } catch {
                        self?.report(.issue("操作未完成，请检查输入位置与辅助功能权限。"))
                    }
                }
            }
        }
    }
}
