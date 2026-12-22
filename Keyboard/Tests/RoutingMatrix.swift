import AppKit

extension KeyboardTests {
    // Every supported one-to-one mapping, including transitions between
    // flagsChanged and ordinary down/up events, must balance on release.
    static func routingMatrix() throws {
        var runs = 0
        for from in KeyboardKeys.simple {
            for to in KeyboardKeys.simple where from != to {
                let rules = KeyboardRules(mappings: [.init(scope: .all, from: from, to: to)])
                try rules.validate()
                var state = KeyboardRouter(rules: rules, devices: [])
                let source = KeyboardKeys.byCode[from]
                let target = KeyboardKeys.byCode[to]
                var down = KeyboardStroke(sender: 1, code: from, phase: source == nil ? .down : .flags, flags: [])
                if let source { down.flags = [source.flag, source.side] }
                let up = KeyboardStroke(sender: 1, code: from, phase: source == nil ? .up : .flags, flags: [])
                guard case .replace(let pressed) = state.route(down), pressed.code == to,
                      pressed.phase == (target == nil ? .down : .flags),
                      case .replace(let released) = state.route(up), released.code == to,
                      released.phase == (target == nil ? .up : .flags) else {
                    fatalError("bad transition \(from) → \(to)")
                }
                if let target {
                    check(pressed.flags.contains([target.flag, target.side]), "missing destination modifier flags")
                } else {
                    check(pressed.flags.intersection(KeyboardKeys.flags).isEmpty, "source modifier leaked")
                }
                check(released.flags.intersection(KeyboardKeys.flags).isEmpty, "release leaked modifier")
                check(state.route(.init(sender: 1, code: 0, phase: .pointer, flags: [])) == .pass,
                      "pointer modified after release")
                runs += 1
            }
        }
        print("Balanced press/release for \(runs) distinct mappings")
    }
}
