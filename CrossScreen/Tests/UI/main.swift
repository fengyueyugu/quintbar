import AppKit
import SwiftUI

@MainActor final class CrossScreenUISmoke: NSObject, NSApplicationDelegate {
    private var failure: String?
    private var window: NSWindow?
    private var suite = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        suite = "test.quintbar.crossscreen.ui." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let bridge = CrossScreenUniversalControlBridge(
            inspect: {
                UniversalControlChecks(mainSwitch: .enabled, edgePush: .enabled,
                                       autoReconnect: .enabled, handoff: .enabled)
            },
            suspend: { nil },
            restore: { _ in true },
            enableAll: { true }
        )
        let controller = CrossScreenLinkController(defaults: defaults,
                                                   secretBackend: CrossScreenMemorySecretBackend(),
                                                   policy: .loopbackTest,
                                                   universalControl: bridge)
        let hosting = NSHostingView(rootView: CrossScreenSettingsView(controller: controller))
        let panel = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: 900, height: 700),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.contentView = hosting
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        window = panel
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            hosting.layoutSubtreeIfNeeded()
            let mounted = hosting.fittingSize.height > 100 && panel.contentView === hosting
            if !mounted { self.failure = "设备互联 SwiftUI 页未能完成布局" }
            defaults.removePersistentDomain(forName: self.suite)
            panel.orderOut(nil)
            if let failure = self.failure {
                print("FAIL:", failure)
                exit(1)
            }
            print("PASS: 设备互联 SwiftUI 页可在离屏窗口布局（默认关闭，不启动监听）")
            NSApp.terminate(nil)
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = CrossScreenUISmoke()
    app.setActivationPolicy(.accessory)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
