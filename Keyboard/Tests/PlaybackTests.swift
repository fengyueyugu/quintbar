import AppKit

private final class FakeOutput: KeyboardOutput {
    var sent: [String] = []
    var grant = true
    var field = 1
    var drift = false
    var revokeAfterShortcut = false

    func check() throws {
        if !grant { throw KeyboardIssue("target changed") }
    }

    func focus() throws -> Int {
        defer { if drift { field += 1 } }
        return field
    }

    func send(_ chord: ShortcutChord) throws {
        sent.append(chord.displayName)
        field += 1
        if revokeAfterShortcut { grant = false }
    }

    func insert(_ value: String, into focus: Int) throws {
        precondition(field == focus)
        sent.append(value)
    }
}

extension KeyboardTests {
    static func playbackTests() async throws {
        let step = KeyboardStep(action: .text)
        let chord = ShortcutChord(keyCode: 37, modifiers: [.command])
        let shortcut = KeyboardStep(action: .shortcut(chord))
        let wait = KeyboardStep(action: .wait(50))
        var macro = KeyboardMacro(scope: .all, trigger: 122, steps: [shortcut, wait, step])
        let storage = TestStorage()
        let vault = KeyboardVault(storage: storage)
        let value = "测试 " + String(repeating: "x", count: 16) + "🧑🏽‍💻!"
        _ = try await vault.save(macro, replacing: nil, drafts: [step.id: value])
        func run(_ sink: FakeOutput, age: Duration = .zero, preparation: Duration = .zero) async throws {
            let receipt = ContinuousClock.now
            var elapsed = age
            try await KeyboardPlayback.run(macro, vault: vault, output: sink, receivedAt: receipt) {
                defer { elapsed += preparation }
                return receipt.advanced(by: elapsed)
            }
        }
        let success = FakeOutput()
        try await run(success)
        check(success.sent == [chord.displayName, value], "ordered actions and intentional focus change")
        let sampleOutput = FakeOutput()
        let priorSample = storage.reads
        try await KeyboardPlayback.run(macro, vault: vault, output: sampleOutput, receivedAt: .now, testingText: true)
        check(sampleOutput.sent == [KeyboardPlayback.sample] && storage.reads == priorSample,
              "test mode never reads saved text, dispatches shortcuts or submits")
        let expired = FakeOutput()
        let readsBeforeExpiry = storage.reads
        do { try await run(expired, age: .seconds(5)); fatalError("stale event") } catch is KeyboardIssue {}
        check(expired.sent.isEmpty && storage.reads == readsBeforeExpiry, "stale request rejected before reading secrets")
        let cold = FakeOutput()
        try await run(cold, preparation: .milliseconds(1250))
        check(cold.sent == [chord.displayName, value], "cold keychain lookup is not queue delay")
        let stalled = FakeOutput()
        do { try await run(stalled, preparation: .seconds(6)); fatalError("stalled lookup") } catch is KeyboardIssue {}
        check(stalled.sent.isEmpty, "stalled preparation must not replay")
        let denied = FakeOutput()
        denied.grant = false
        let prior = storage.reads
        do { try await run(denied); fatalError("no permission") } catch is KeyboardIssue {}
        check(denied.sent.isEmpty && storage.reads == prior, "check before keychain access")
        let stopped = FakeOutput()
        stopped.revokeAfterShortcut = true
        do { try await run(stopped); fatalError("target changed") } catch is KeyboardIssue {}
        check(stopped.sent == [chord.displayName], "foreground switch aborts remaining steps")
        macro.steps = [wait, step]
        _ = try await vault.save(macro, replacing: nil, drafts: [step.id: value])
        let moved = FakeOutput()
        moved.drift = true
        do { try await run(moved); fatalError("focus drift") } catch is KeyboardIssue {}
        check(moved.sent.isEmpty, "field changed during delay")
        let cancelled = FakeOutput()
        let task = Task { try await run(cancelled) }
        try await Task.sleep(for: .milliseconds(10))
        task.cancel()
        do { try await task.value; fatalError("cancelled macro") } catch is CancellationError {}
        check(cancelled.sent.isEmpty, "no delayed output after cancellation")

        check(!KeyboardAppOutput.acceptsText(role: kAXButtonRole, editable: nil), "reject button")
        check(!KeyboardAppOutput.acceptsText(role: nil, editable: nil), "reject unknown focus")
        check(!KeyboardAppOutput.acceptsText(role: kAXTextAreaRole, editable: false), "reject read-only view")
        check(KeyboardAppOutput.acceptsText(role: kAXTextFieldRole, editable: nil), "text field fallback")
        check(KeyboardAppOutput.acceptsText(role: "AXWebArea", editable: true), "contenteditable fallback")
        check(KeyboardAppOutput.acceptsText(role: "AXGroup", editable: nil, textCapability: true), "editable custom field")
        check(!KeyboardAppOutput.acceptsText(role: "AXGroup", editable: nil), "plain group is not writable")
        check(!KeyboardAppOutput.acceptsText(role: kAXButtonRole, editable: nil, textCapability: true), "plain buttons never receive text")
        let packets = KeyboardAppOutput.packets(value)
        check(packets.count == value.count, "one key pair per grapheme")
        let splits = KeyboardAppOutput.packets("e" + String(repeating: "\u{0301}", count: 51))
        check(splits.map(\.count) == [20,20,12], "oversize grapheme is split on scalar boundaries")
        let source = CGEventSource(stateID: .privateState)!
        var reconstructed = ""
        for packet in packets {
            check(packet.count <= 20, "packet size")
            let events = try KeyboardAppOutput.textEvents(packet, source: source)
            check(KeyboardEventAdapter.stroke(.keyDown, events.down) == nil, "ignore own events")
            check(events.down.flags == events.up.flags && events.down.flags.subtracting(.maskShift).isEmpty,
                  "text only uses optional shift")
            var actual = [UniChar](repeating: 0, count: 32)
            var count = 0
            events.down.keyboardGetUnicodeString(maxStringLength: actual.count, actualStringLength: &count,
                                                  unicodeString: &actual)
            reconstructed += String(decoding: actual.prefix(count), as: UTF16.self)
        }
        check(reconstructed == value, "Unicode packet round-trip including ZWJ and surrogates")
        let ascii = String((32...126).compactMap(Unicode.Scalar.init).map(Character.init))
        let asciiPackets = KeyboardAppOutput.packets(ascii)
        check(asciiPackets.count == 95 && asciiPackets.allSatisfy { $0.count == 1 }, "all printable ASCII")
        var seen = Set<String>()
        for packet in asciiPackets {
            let pair = try KeyboardAppOutput.textEvents(packet, source: source)
            let code = pair.down.getIntegerValueField(.keyboardEventKeycode)
            check(code == pair.up.getIntegerValueField(.keyboardEventKeycode) && code < 128, "printable physical key pair")
            check(pair.down.flags == pair.up.flags && pair.down.flags.subtracting(.maskShift).isEmpty, "no command shortcuts")
            check(seen.insert("\(code)-\(pair.down.flags.rawValue)").inserted, "distinct key for each printable symbol")
        }
        for (character, code, shift) in [("a", 0, false), ("Z", 6, true), ("7", 26, false), ("@", 19, true),
                                         ("!", 18, true), ("_", 27, true), (" ", 49, false)] {
            let pair = try KeyboardAppOutput.textEvents(Array(character.utf16), source: source)
            check(pair.down.getIntegerValueField(.keyboardEventKeycode) == Int64(code) &&
                  pair.down.flags.contains(.maskShift) == shift, "ANSI key and modifier")
        }
        let event = CGEvent(keyboardEventSource: source, virtualKey: 58, keyDown: true)!
        check(KeyboardEventAdapter.stroke(.keyDown, event) == nil, "ignore other apps' synthetic events")
        KeyboardEventAdapter.apply(.init(sender: 100, code: 55, phase: .flags, flags: .maskCommand), to: event)
        check(event.type == .flagsChanged && event.getIntegerValueField(.keyboardEventKeycode) == 55 &&
              event.flags == .maskCommand, "Quartz modifier mutation")
    }
}
