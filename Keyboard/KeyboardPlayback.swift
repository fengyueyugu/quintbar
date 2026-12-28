import AppKit
import ApplicationServices
import Carbon.HIToolbox

protocol KeyboardOutput {
    associatedtype Focus: Equatable
    func check() throws
    func focus() throws -> Focus
    func send(_ chord: ShortcutChord) throws
    func insert(_ value: String, into focus: Focus) async throws
}

enum KeyboardPlayback {
    static let marker: Int64 = ShortcutChord.syntheticMarker
    static let sample = "QuintBar-Test"

    static func run<Output: KeyboardOutput>(_ macro: KeyboardMacro, vault: KeyboardVault,
                                            output: Output, receivedAt: ContinuousClock.Instant,
                                            testingText: Bool = false,
                                            now: () -> ContinuousClock.Instant = { .now }) async throws {
        try Task.checkCancellation()
        // Bound only the handoff to the worker. A cold local storage/AX lookup
        // must not make a promptly handled key look like a stale queued key.
        guard receivedAt.duration(to: now()) < .milliseconds(800) else {
            throw KeyboardIssue("键盘操作排队时间过长，请重新按键。")
        }
        try macro.validate()
        try output.check()
        if testingText && !macro.textIDs.isEmpty {
            // In test mode skip the vault and every original step, including
            // keyboard shortcuts that could submit or copy the test string.
            let field = try output.focus()
            try output.check()
            try await output.insert(sample, into: field)
            return
        }
        // Pin the field before reading any text. A deliberate shortcut (e.g.
        // Cmd-L or Tab) may change focus within the same foreground application.
        var pinned: Output.Focus?
        if let first = macro.steps.first(where: { if case .wait = $0.action { return false }; return true }),
           first.action == .text { pinned = try output.focus() }
        let values = try await vault.values(for: macro)
        try Task.checkCancellation()
        guard receivedAt.duration(to: now()) < .seconds(5) else {
            throw KeyboardIssue("准备操作耗时过长，已停止。请确认输入位置后重试。")
        }
        for (index, step) in macro.steps.enumerated() {
            try Task.checkCancellation()
            try output.check()
            switch step.action {
            case .shortcut(let chord):
                try output.send(chord)
                pinned = nil
            case .text:
                guard let value = values[step.id] else { throw KeyboardIssue("找不到已保存的文字。") }
                let field = try output.focus()
                if let pinned, pinned != field { throw KeyboardIssue("输入位置已改变，操作已停止。") }
                try Task.checkCancellation()
                try await output.insert(value, into: field)
                pinned = field
            case .wait(let milliseconds):
                try await Task.sleep(for: .milliseconds(milliseconds))
                continue
            }
            if index + 1 < macro.steps.count {
                try await Task.sleep(for: .milliseconds(35))
            }
        }
    }
}

struct KeyboardAppOutput: KeyboardOutput {
    struct Focus: Equatable {
        let element: AXUIElement
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
    }

    let pid: pid_t
    let application: KeyboardMacro.Application?

    func check() throws {
        try Task.checkCancellation()
        guard pid > 0, pid != getpid(), let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == pid, application == nil || application?.bundleID == front.bundleIdentifier else {
            throw KeyboardIssue("前台应用已改变，操作已停止。")
        }
        guard !IsSecureEventInputEnabled(), AXIsProcessTrusted(), CGPreflightPostEventAccess() else {
            throw KeyboardIssue("安全输入已开启或辅助功能不可用，操作已停止。")
        }
    }

    func focus() throws -> Focus {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.12)
        var element: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &element) == .success,
              let element, CFGetTypeID(element) == AXUIElementGetTypeID() else {
            throw KeyboardIssue("无法确认输入位置，请先点入目标输入框。")
        }
        let field = element as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.12)
        return Focus(element: field)
    }

    func send(_ chord: ShortcutChord) throws {
        guard let events = chord.makeKeyEvents() else { throw KeyboardIssue("无法发送此组合键。") }
        try check()
        for event in [events.down, events.up] {
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardPlayback.marker)
            event.post(tap: .cghidEventTap)
        }
    }

    func insert(_ value: String, into target: Focus) async throws {
        // Chromium can report AXSelectedText as writable and return success
        // without delivering a single DOM input event. Use AX to validate the
        // destination only. Never read, replace or paste the field contents.
        func attribute(_ name: String) -> CFTypeRef? {
            var result: CFTypeRef?
            guard AXUIElementCopyAttributeValue(target.element, name as CFString, &result) == .success else { return nil }
            return result
        }
        let role = attribute(kAXRoleAttribute) as? String
        let editable = attribute("AXEditable") as? Bool
        var settable = DarwinBoolean(false)
        let textCapability = AXUIElementIsAttributeSettable(target.element, kAXSelectedTextAttribute as CFString,
                                                            &settable) == .success && settable.boolValue
        guard attribute(kAXEnabledAttribute) as? Bool != false,
              Self.acceptsText(role: role, editable: editable, textCapability: textCapability) else {
            throw KeyboardIssue("未找到可编辑的输入框，已取消文字输入。")
        }
        guard let source = CGEventSource(stateID: .privateState) else { throw KeyboardIssue("无法创建键盘事件。") }
        for (index, packet) in Self.packets(value).enumerated() {
            if index > 0 { try await Task.sleep(for: .milliseconds(4)) }
            let events = try Self.textEvents(packet, source: source)
            try verify(target)
            events.down.postToPid(pid)
            events.up.postToPid(pid)
        }
    }

    private func verify(_ expected: Focus) throws {
        guard try focus() == expected else { throw KeyboardIssue("输入位置已改变，操作已停止。") }
        try check()
    }

    static func acceptsText(role: String?, editable: Bool?, textCapability: Bool = false) -> Bool {
        if let editable { return editable }
        if [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(where: { $0 == role }) { return true }
        return textCapability && (role == "AXWebArea" || role == "AXGroup")
    }

    // Some frameworks use the physical key and modifiers even when Unicode
    // is supplied. Match the printable ANSI keys, including shifted punctuation.
    private static let printable: [UInt16: (CGKeyCode, CGEventFlags)] = {
        let plain = "abcdefghijklmnopqrstuvwxyz0123456789-=[]\\;',./`"
        let shift = "ABCDEFGHIJKLMNOPQRSTUVWXYZ)!@#$%^&*(_+{}|:\"<>?~"
        var result: [UInt16: (CGKeyCode, CGEventFlags)] = [32: (49, [])]
        for (code, unit) in zip(KeyboardKeys.typing, plain.utf16) { result[unit] = (code, []) }
        for (code, unit) in zip(KeyboardKeys.typing, shift.utf16) { result[unit] = (code, .maskShift) }
        return result
    }()

    static func packets(_ text: String) -> [[UInt16]] {
        var result: [[UInt16]] = []
        for character in text {
            // One grapheme per key pair, splitting unusually long sequences
            // only at scalar boundaries to respect the Quartz packet limit.
            var part: [UInt16] = []
            for scalar in character.unicodeScalars {
                if part.count + scalar.utf16.count > 20 {
                    result.append(part)
                    part = []
                }
                part.append(contentsOf: scalar.utf16)
            }
            if !part.isEmpty { result.append(part) }
        }
        return result
    }

    static func textEvents(_ packet: [UInt16], source: CGEventSource) throws -> (down: CGEvent, up: CGEvent) {
        let key = packet.count == 1 ? printable[packet[0]] : nil
        let code: CGKeyCode = key?.0 ?? 0xFF
        guard !packet.isEmpty, packet.count <= 20,
              let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false) else {
            throw KeyboardIssue("无法创建文字事件。")
        }
        for event in [down, up] {
            event.flags = key?.1 ?? []
            event.setIntegerValueField(.eventSourceUserData, value: KeyboardPlayback.marker)
            event.keyboardSetUnicodeString(stringLength: packet.count, unicodeString: packet)
        }
        return (down, up)
    }
}
