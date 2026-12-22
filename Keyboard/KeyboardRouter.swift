import CoreGraphics

/// Only the physical key, flags and device ID enter the router. No character
/// extraction, I/O, permissions prompts or UI work on the event tap thread.
struct KeyboardStroke: Equatable {
    enum Phase { case down, up, flags, pointer }
    var sender: UInt64
    var code: UInt16
    var phase: Phase
    var flags: CGEventFlags
    var repeating = false
}

struct KeyboardRouter {
    enum Result: Equatable {
        case pass
        case replace(KeyboardStroke)
        case consume
        case perform(KeyboardMacro)
    }

    private struct Key: Hashable {
        let sender: UInt64
        let code: UInt16
    }

    private enum Held {
        case mapped(UInt16)
        case consumed
    }

    private var held: [Key: Held] = [:]
    private let scopes: [UInt64: KeyboardScope]
    private let canonicalSenders: [UInt64: UInt64]
    private let mappings: [KeyboardScope: [UInt16: UInt16]]
    private let macros: [KeyboardScope: [UInt16: KeyboardMacro]]

    init(rules: KeyboardRules, devices: [KeyboardDevice]) {
        var scopes: [UInt64: KeyboardScope] = [:]
        var canonical: [UInt64: UInt64] = [:]
        for device in devices {
            let first = device.senders.min()
            for id in device.senders {
                scopes[id] = device.scope
                canonical[id] = first
            }
        }
        self.scopes = scopes
        canonicalSenders = canonical
        var mappings: [KeyboardScope: [UInt16: UInt16]] = [:]
        for map in rules.mappings where map.enabled { mappings[map.scope, default: [:]][map.from] = map.to }
        self.mappings = mappings
        var macros: [KeyboardScope: [UInt16: KeyboardMacro]] = [:]
        for macro in rules.macros where macro.enabled { macros[macro.scope, default: [:]][macro.trigger] = macro }
        self.macros = macros
    }

    mutating func reset() { held.removeAll() }

    // Compute all removals before all insertions. This makes swaps independent
    // of dictionary order, and keeps the other side of the same modifier intact.
    private func translated(_ flags: CGEventFlags) -> CGEventFlags {
        guard !held.isEmpty else { return flags }
        var result = flags
        var add: CGEventFlags = []
        for (key, target) in held {
            guard case .mapped(let code) = target else { continue }
            if let source = KeyboardKeys.byCode[key.code] {
                result.remove(source.side)
                if !KeyboardKeys.modifiers.contains(where: { $0.flag == source.flag && result.contains($0.side) }) {
                    result.remove(source.flag)
                }
            }
            if let destination = KeyboardKeys.byCode[code] {
                add.formUnion([destination.flag, destination.side])
            }
        }
        return result.union(add)
    }

    private func adjustingFlags(_ stroke: KeyboardStroke) -> Result {
        var output = stroke
        output.flags = translated(stroke.flags)
        return output.flags == stroke.flags ? .pass : .replace(output)
    }

    mutating func route(_ stroke: KeyboardStroke, allowMacro: (KeyboardMacro) -> Bool = { _ in true }) -> Result {
        guard stroke.phase != .pointer else { return adjustingFlags(stroke) }
        var key = Key(sender: canonicalSenders[stroke.sender] ?? stroke.sender, code: stroke.code)
        if stroke.sender == 0, stroke.repeating || stroke.phase == .up, held[key] == nil {
            // System-generated repeats can arrive without the original sender.
            // Never guess between two keyboards holding the same key.
            let matches = held.keys.filter { $0.code == stroke.code }
            if matches.count == 1, let original = matches.first { key = original }
        }
        if stroke.phase == .down && !stroke.repeating {
            // A release can be hidden by secure input. A fresh physical press
            // is authoritative, as are its current hardware modifier flags.
            held.removeValue(forKey: key)
            for previous in held.keys {
                guard let modifier = KeyboardKeys.byCode[previous.code] else { continue }
                let otherSide = KeyboardKeys.modifiers.contains {
                    $0.flag == modifier.flag && $0.side != modifier.side && stroke.flags.contains($0.side)
                }
                if !stroke.flags.contains(modifier.flag) || (otherSide && !stroke.flags.contains(modifier.side)) {
                    held[previous] = nil
                }
            }
        }
        let source = KeyboardKeys.byCode[stroke.code]
        let down: Bool
        if stroke.phase == .flags {
            guard let source else { return adjustingFlags(stroke) }
            let hasSides = KeyboardKeys.modifiers.contains { $0.flag == source.flag && stroke.flags.contains($0.side) }
            down = hasSides ? stroke.flags.contains(source.side) : stroke.flags.contains(source.flag) && held[key] == nil
        } else {
            guard source == nil else { return adjustingFlags(stroke) }
            down = stroke.phase == .down
        }

        // A repeat/release follows the initial press even if modifiers changed.
        // Do not translate an orphan release or a repeat from before activation.
        let destination: UInt16
        if let existing = held[key] {
            if !down { held[key] = nil }
            guard case .mapped(let code) = existing else { return .consume }
            destination = code
            if down && (source != nil || KeyboardKeys.byCode[code] != nil) { return .consume }
        } else {
            guard down, !stroke.repeating else { return adjustingFlags(stroke) }
            let scope = scopes[stroke.sender] ?? .all
            // A complex rule owns the unmodified physical key. No chaining:
            // F2 → F1 does not run a macro assigned to the physical F1.
            if source == nil, let macro = macros[scope]?[stroke.code] ?? macros[.all]?[stroke.code],
               translated(stroke.flags).intersection(KeyboardKeys.flags).isEmpty, allowMacro(macro) {
                held[key] = .consumed
                return .perform(macro)
            }
            guard let target = mappings[scope]?[stroke.code] ?? mappings[.all]?[stroke.code] else {
                return adjustingFlags(stroke)
            }
            destination = target
            held[key] = .mapped(target)
        }

        var output = stroke
        output.flags = translated(stroke.flags)
        output.code = destination
        output.phase = KeyboardKeys.byCode[destination] == nil ? (down ? .down : .up) : .flags
        if KeyboardKeys.functions.contains(stroke.code) || (123...126).contains(stroke.code) {
            output.flags.remove(.maskSecondaryFn)
        }
        if KeyboardKeys.keypad.contains(stroke.code) || (123...126).contains(stroke.code) {
            output.flags.remove(.maskNumericPad)
        }
        if KeyboardKeys.functions.contains(destination) || (123...126).contains(destination) {
            output.flags.insert(.maskSecondaryFn)
        }
        if KeyboardKeys.keypad.contains(destination) || (123...126).contains(destination) {
            output.flags.insert(.maskNumericPad)
        }
        return .replace(output)
    }
}
