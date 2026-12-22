import AppKit
import SwiftUI

/// Opt-in, window-server-only integration check. The fixture owns an invisible
/// window, private preferences and a memory vault. It never starts a tap.
@MainActor @main struct KeyboardUITests {
    private static func descendants(_ parent: NSView) -> [NSView] {
        [parent] + parent.subviews.flatMap(descendants)
    }

    private static func click(_ window: NSWindow, _ x: CGFloat, _ y: CGFloat) {
        let point = window.contentView!.convert(NSPoint(x: x, y: y), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        NSApplication.shared.postEvent(event(.leftMouseUp), atStart: true)
        window.sendEvent(event(.leftMouseDown))
    }

    private static func settle() async { try? await Task.sleep(for: .milliseconds(480)) }

    // Deliver generated events only to the fixture's own AppKit responder.
    // No CGEventPost, accessibility grant, system clipboard or active app.
    static func checkNativeText() throws {
        let window = NSWindow(contentRect: NSRect(x: -9400, y: -9400, width: 420, height: 140),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 140))
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        window.contentView = field
        window.orderBack(nil)
        _ = window.makeFirstResponder(field)
        defer { window.orderOut(nil); window.close() }
        let source = CGEventSource(stateID: .privateState)!
        for sample in ["QuintBar", "中文 模拟⛄️", "a@b.org!", String(repeating: "AB", count: 9) + "🍐🧑🏽‍💻",
                       String(repeating: "1234测", count: 30)] {
            field.string = "ABC|XYZ"
            field.setSelectedRange(NSRange(location: 3, length: 1))
            for packet in KeyboardAppOutput.packets(sample) {
                let pair = try KeyboardAppOutput.textEvents(packet, source: source)
                field.keyDown(with: NSEvent(cgEvent: pair.down)!)
                field.keyUp(with: NSEvent(cgEvent: pair.up)!)
            }
            precondition(field.string == "ABC" + sample + "XYZ", "Native text insertion preserves surrounding text")
        }
        print("Five Unicode insertion cases passed in an isolated NSTextView")
    }

    static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        try checkNativeText()
        let suite = "local.quintbar.keyboard.ui." + UUID().uuidString
        let prefs = UserDefaults(suiteName: suite)!
        let controller = KeyboardController(defaults: prefs, vault: KeyboardVault(storage: TestStorage()),
                                            devices: [KeyboardTests.keyboard])
        let root = NSHostingView(rootView: KeyboardSettingsView(controller: controller, authorize: {})
            .padding(18).frame(width: 600, height: 560, alignment: .top))
        let window = NSWindow(contentRect: NSRect(x: -8900, y: -8900, width: 600, height: 560),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.contentView = root
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.orderBack(nil)
        Task { @MainActor in
            await settle()
            click(window, 530, 150)
            await settle()
            precondition(controller.rules.mappings.count == 4 && !controller.enabled, "one-click swap")
            let segments = descendants(root).compactMap { $0 as? NSSegmentedControl }.first!
            segments.selectedSegment = 1
            precondition(segments.sendAction(segments.action, to: segments.target))
            await settle()
            window.displayIfNeeded()
            click(window, 260, 298)
            await settle()
            guard let sheet = window.attachedSheet, let content = sheet.contentView,
                  let field = descendants(content).compactMap({ $0 as? NSSecureTextField }).first else {
                fatalError("text action must open a secure field on the first click")
            }
            let sample = "A" + UUID().uuidString + "花"
            _ = sheet.makeFirstResponder(field)
            guard let editor = field.currentEditor() as? NSTextView else { fatalError("secure field editor") }
            editor.insertText(sample, replacementRange: NSRange(location: 0, length: 0))
            await settle()
            precondition(field.stringValue == sample && field.accessibilityValue() != sample, "secure field privacy")
            click(sheet, 490, content.bounds.height - 34)
            await settle()
            guard let macro = controller.rules.macros.first, let id = macro.textIDs.first,
                  window.attachedSheet == nil, macro.trigger == 122 else { fatalError("save F1") }
            precondition(controller.masks[id] == KeyboardMacro.mask(sample))
            click(window, 200, 198)
            await settle()
            guard let edited = window.attachedSheet, let editView = edited.contentView else { fatalError("edit sheet") }
            precondition(!descendants(editView).contains { $0 is NSSecureTextField }, "no plaintext prefill")
            click(edited, 322, 132)
            await settle()
            let fields = descendants(editView).compactMap { $0 as? NSSecureTextField }
            precondition(fields.count == 1 && fields.first?.stringValue.isEmpty == true, "blank replacement")
            click(edited, 430, editView.bounds.height - 34)
            await settle()
            precondition(controller.masks[id] == KeyboardMacro.mask(sample), "cancel preserves secret")
            do { try await controller.remove(macro) } catch { fatalError("remove failed") }
            await settle()
            window.displayIfNeeded()
            click(window, 260, 240)
            await settle()
            guard let other = window.attachedSheet, let view = other.contentView else { fatalError("combo sheet") }
            precondition(descendants(view).contains { $0 is ChordRecorderButton }, "combo action opens shortcut recorder")
            click(other, 430, view.bounds.height - 34)
            await settle()
            let text = KeyboardStep(action: .text)
            let legacy = KeyboardMacro(scope: .all, trigger: 111, steps: [text])
            prefs.set(try! JSONEncoder().encode(KeyboardRules(macros: [legacy])), forKey: KeyboardController.preferenceKey)
            let replacement = KeyboardController(defaults: prefs, vault: KeyboardVault(storage: TestStorage()))
            await replacement.locateMissingText()
            precondition(replacement.needsText == [legacy.id] && replacement.masks.isEmpty)
            let repair = NSHostingView(rootView: KeyboardMacroEditor(controller: replacement, macro: legacy))
            window.contentView = repair
            await settle()
            let blank = descendants(repair).compactMap { $0 as? NSSecureTextField }
            precondition(blank.count == 1 && blank[0].stringValue.isEmpty, "old F12 opens directly in a blank secure field")
            print("Existing F12 rule opens for local re-entry without reading previous contents")
            window.orderOut(nil)
            window.close()
            prefs.removePersistentDomain(forName: suite)
            print("Native swap, text and shortcut entry, secure AX, masked edit and cancel passed")
            exit(0)
        }
        app.run()
    }
}
