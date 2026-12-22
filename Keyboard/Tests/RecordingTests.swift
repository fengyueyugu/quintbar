import AppKit

extension KeyboardTests {
    /// Feed only in-memory strokes through the same translation, event mutation
    /// and shortcut decoder as the production tap. No keys are posted globally.
    static func recording() throws {
        var rules = KeyboardRules()
        rules.swapOptionCommand(in: keyboard.scope)
        rules.mappings += [
            .init(scope: .all, from: 58, to: 59),       // Option → Control on other keyboards
            .init(scope: .all, from: 120, to: 122),     // F2 → F1
            .init(scope: .all, from: 99, to: 56),       // F3 → Shift
            .init(scope: .all, from: 62, to: 8),        // right Control → C
            .init(scope: .all, from: 8, to: 9, enabled: false)
        ]
        rules.macros = [.init(scope: .all, trigger: 120, steps: [.init(action: .text)])]
        try rules.validate()
        var router = KeyboardRouter(rules: rules, devices: [keyboard])
        var session: ShortcutCaptureSession?
        var macros = 0
        func flags(_ code: UInt16) -> CGEventFlags {
            let modifier = KeyboardKeys.byCode[code]!
            return [modifier.flag, modifier.side]
        }
        @discardableResult
        func send(_ code: UInt16, _ phase: KeyboardStroke.Phase, _ modifiers: CGEventFlags = [],
                  sender: UInt64 = 100, repeatKey: Bool = false) -> ShortcutCaptureSession.Result {
            let stroke = KeyboardStroke(sender: sender, code: code, phase: phase, flags: modifiers, repeating: repeatKey)
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: phase != .up)!
            KeyboardEventAdapter.apply(stroke, to: event)
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeatKey ? 1 : 0)
            var decision = ShortcutCaptureSession.Result.pass
            let record: ((CGEventType, CGEvent) -> Bool)? = session.map { capture in
                { type, mapped in
                    decision = capture.routeQuartz(type, event: mapped, ownerPID: getpid()) { true }
                    return decision.consumes
                }
            }
            let consumed = KeyboardEventAdapter.route(stroke, event: event, using: &router, record: record,
                allowMacro: { _ in
                    check(session == nil, "no macro lookup while recording")
                    return true
                }, perform: { _ in macros += 1 })
            if session != nil { check(consumed == decision.consumes, "only recorder consumes the mapped key") }
            return decision
        }

        for (from, to) in KeyboardKeys.optionCommand {
            let original = flags(from)
            let expected = ShortcutChord(keyCode: 8, modifiers: to == 55 || to == 54 ? .command : .option)
            // Option/Command can already be held when recording starts.
            session = nil
            send(from, .flags, original)
            session = ShortcutCaptureSession()
            check(send(8, .down, original, sender: 101) == .consume, "mapped C press")
            check(send(8, .down, original, repeatKey: true) == .consume, "auto-repeat belongs to the same chord")
            send(from, .flags, sender: 101)
            check(send(8, .up) == .recorded(expected), "capture the effective modifier on press, even when released first")
        }

        session = ShortcutCaptureSession()
        send(58, .flags, flags(58), sender: 500)
        check(send(8, .down, flags(58), sender: 500) == .consume, "other keyboard press")
        check(send(8, .up, flags(58), sender: 500) == .recorded(.init(keyCode: 8, modifiers: .control)),
              "other keyboard uses global rule and ignores disabled C mapping")
        session = nil
        send(58, .flags, sender: 500)

        session = ShortcutCaptureSession()
        send(58, .flags, flags(58))
        check(send(99, .down, flags(58)) == .pass, "ordinary key mapped to a modifier cannot complete the recorder")
        send(8, .down, flags(58))
        check(send(8, .up, flags(58)) == .recorded(.init(keyCode: 8, modifiers: [.command, .shift])),
              "combined mapped modifiers")
        session = nil
        send(99, .up, flags(58))
        send(58, .flags)

        session = ShortcutCaptureSession()
        check(send(62, .flags, flags(62)) == .consume, "modifier mapped to a letter becomes a press")
        check(send(62, .flags) == .recorded(.init(keyCode: 8, modifiers: [])), "mapped letter release")
        session = ShortcutCaptureSession()
        send(120, .down)
        check(send(120, .up) == .recorded(.init(keyCode: 122, modifiers: [])) && macros == 0,
              "simple mapping wins during capture without invoking text")
        session = nil
        send(120, .down)
        send(120, .up)
        check(macros == 1, "normal macro behavior resumes")

        let capture = ShortcutCaptureSession()
        let source = ShortcutCaptureTap(session: capture) { _ in }
        check(source.useMappedInput() && source.start(), "reuse one already installed input source")
        check(!source.useMappedInput(), "no second mapping source")
        let logical = ShortcutChord(keyCode: 8, modifiers: .command)
        check(capture.route(logical, isDown: true) == .consume, "already logical Carbon or AppKit chord")
        source.mappedInputEnded()
        check(capture.route(logical, isDown: false) == .pass && !source.start(), "loss of mapping cancels stale release")
        print("Mapped shortcut recording passed: both swaps, held modifiers, device fallback, phase changes, macro isolation and interruption")
    }
}
