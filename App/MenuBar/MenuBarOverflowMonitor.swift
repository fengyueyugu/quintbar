import AppKit
import ApplicationServices

@MainActor final class MenuBarOverflowMonitor {
    private struct Press {
        let display: MenuBarDisplay
        let point: CGPoint
        let button: CGRect
        let timestamp: CGEventTimestamp
        var dragged = false

        func staysNear(_ point: CGPoint) -> Bool {
            button.insetBy(dx: -6, dy: -6).contains(point) &&
                hypot(point.x - self.point.x, point.y - self.point.y) < 12
        }
    }

    private static let modifiers: CGEventFlags = [.maskControl, .maskCommand, .maskAlternate, .maskShift]
    private let preferences: MenuBarPreferences
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var retryTask: Task<Void, Never>?
    private var cacheRefreshTask: Task<Void, Never>?
    private var cacheTimer: Timer?
    private var cachedOverflowButtons: [String: CGRect] = [:]
    private var press: Press?
    private var generation = 0
    var onClick: ((MenuBarDisplay, CGRect) -> Void)?

    init(preferences: MenuBarPreferences) { self.preferences = preferences }

    /// Pure in-memory geometry hit test for the synchronous `CGEventTap` callback (zero AX IPC).
    nonisolated static func cachedOverflowHit(
        at point: CGPoint,
        on display: MenuBarDisplay,
        cachedButtons: [String: CGRect]
    ) -> CGRect? {
        guard display.statusArea.contains(point),
              let rect = cachedButtons[display.id],
              rect.width > 1, rect.height > 1,
              rect.insetBy(dx: -3, dy: -3).contains(point) else {
            return nil
        }
        return rect
    }

    func update() {
        retryTask?.cancel()
        retryTask = nil
        guard #available(macOS 27.0, *), AXIsProcessTrusted(),
              preferences.displays.contains(where: { preferences.settings(for: $0.id).replacesSystemOverflow }) else {
            stop()
            return
        }
        installObserversIfNeeded()
        scheduleOverflowCacheRefresh(delayMilliseconds: 0)
        ensureCacheTimer()
        if let tap, CFMachPortIsValid(tap) {
            if !CGEvent.tapIsEnabled(tap: tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            if CGEvent.tapIsEnabled(tap: tap) {
                preferences.updateSystemOverflowInput(active: true)
                return
            }
        }
        teardownTap()
        SystemMenuBarOverflow.prepareLabels()
        let events: [CGEventType] = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let mask = events.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: mask, callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let monitor = Unmanaged<MenuBarOverflowMonitor>.fromOpaque(context).takeUnretainedValue()
                // The event source is attached to the main run loop below.
                let consumed = MainActor.assumeIsolated { monitor.handle(type, event) }
                return consumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            preferences.updateSystemOverflowInput(active: false)
            scheduleRetry()
            return
        }
        self.tap = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else {
            teardownTap()
            scheduleRetry()
            return
        }
        preferences.updateSystemOverflowInput(active: true)
    }

    func stop() {
        retryTask?.cancel()
        retryTask = nil
        cacheRefreshTask?.cancel()
        cacheRefreshTask = nil
        cacheTimer?.invalidate()
        cacheTimer = nil
        cachedOverflowButtons.removeAll()
        for token in observers { NSWorkspace.shared.notificationCenter.removeObserver(token) }
        observers.removeAll()
        teardownTap()
    }

    private func teardownTap() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        source = nil
        tap = nil
        press = nil
        generation &+= 1
        preferences.updateSystemOverflowInput(active: false)
    }

    private func ensureCacheTimer() {
        guard cacheTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in
                self.scheduleOverflowCacheRefresh(delayMilliseconds: 0)
            }
        }
        timer.tolerance = 1.0
        cacheTimer = timer
    }

    private func scheduleOverflowCacheRefresh(delayMilliseconds: Int) {
        cacheRefreshTask?.cancel()
        let activeDisplays = preferences.displays.filter { preferences.settings(for: $0.id).replacesSystemOverflow }
        guard !activeDisplays.isEmpty, AXIsProcessTrusted() else {
            cachedOverflowButtons.removeAll()
            return
        }
        let agentPID = NSRunningApplication.runningApplications(withBundleIdentifier: MenuBarItems.agentBundleID)
            .first?.processIdentifier
        guard let agentPID else {
            cachedOverflowButtons.removeAll()
            return
        }
        cacheRefreshTask = Task { [weak self] in
            if delayMilliseconds > 0 {
                do { try await Task.sleep(for: .milliseconds(delayMilliseconds)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            let next = await Task.detached(priority: .utility) {
                MenuBarItems.overflowButtonFrames(on: activeDisplays, agent: agentPID)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.cachedOverflowButtons = next
        }
    }

    private func installObserversIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [
            NSWorkspace.didWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.activeSpaceDidChangeNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in
                    guard let self else { return }
                    if note.name == NSWorkspace.didLaunchApplicationNotification,
                       let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                       let id = app.bundleIdentifier, MenuBarItems.systemHosts.contains(id) {
                        self.update()
                    } else if note.name == NSWorkspace.didWakeNotification
                                || note.name == NSWorkspace.sessionDidBecomeActiveNotification {
                        self.update()
                    } else {
                        self.scheduleOverflowCacheRefresh(delayMilliseconds: 200)
                    }
                }
            })
        }
    }

    private func scheduleRetry() {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
            self?.update()
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        switch type {
        case .leftMouseDown:
            generation &+= 1
            press = nil
            let point = event.location
            guard let display = preferences.displays.first(where: { $0.statusArea.contains(point) }),
                  preferences.settings(for: display.id).replacesSystemOverflow else { return false }
            guard event.flags.intersection(Self.modifiers).isEmpty,
                  let rect = Self.cachedOverflowHit(at: point, on: display, cachedButtons: cachedOverflowButtons) else {
                // Any click in the menu bar may add/remove or expand items; refresh geometry asynchronously.
                scheduleOverflowCacheRefresh(delayMilliseconds: 180)
                return false
            }
            press = Press(display: display, point: point, button: rect, timestamp: event.timestamp)
            // The system can expand on mouse-down. Consume this event before
            // MenuBarAgent sees it and pair it with the corresponding release.
            return true
        case .leftMouseDragged:
            guard let current = press else { return false }
            if !current.staysNear(event.location) { press?.dragged = true }
            return true
        case .leftMouseUp:
            guard let current = press else { return false }
            press = nil
            scheduleOverflowCacheRefresh(delayMilliseconds: 220)
            if !current.dragged, current.staysNear(event.location),
               event.flags.intersection(Self.modifiers).isEmpty,
               event.timestamp >= current.timestamp, event.timestamp - current.timestamp < 1_250_000_000 {
                let request = generation
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.generation == request, AXIsProcessTrusted(),
                          let liveDisplay = self.preferences.displays.first(where: { $0.id == current.display.id }),
                          self.preferences.settings(for: liveDisplay.id).replacesSystemOverflow else { return }
                    self.onClick?(liveDisplay, current.button)
                }
            }
            return true
        case .tapDisabledByTimeout:
            press = nil
            generation &+= 1
            if let tap, CFMachPortIsValid(tap) {
                CGEvent.tapEnable(tap: tap, enable: true)
                if CGEvent.tapIsEnabled(tap: tap) { return false }
            }
            let disabledTap = tap
            DispatchQueue.main.async { [weak self] in
                guard let self, let disabledTap, self.tap === disabledTap else { return }
                self.teardownTap()
                self.scheduleRetry()
            }
            return false
        case .tapDisabledByUserInput:
            press = nil
            generation &+= 1
            let disabledTap = tap
            DispatchQueue.main.async { [weak self] in
                guard let self, let disabledTap, self.tap === disabledTap else { return }
                self.teardownTap()
                self.scheduleRetry()
            }
            return false
        default:
            return false
        }
    }
}
