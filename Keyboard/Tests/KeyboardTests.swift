import AppKit
import Foundation

#if !QUINTBAR_KEYBOARD_UI_FIXTURE
@main
#endif
struct KeyboardTests {
    static func check(_ condition: @autoclosure () -> Bool, _ why: String) {
        precondition(condition(), why)
    }

    @MainActor
    static func main() async throws {
        try rulesAndDevices()
        try routing()
        try routingMatrix()
        try recording()
        try await vaultTests()
        try await localFileTests()
        try await playbackTests()
        try await controllerTests()
        print("Keyboard management checks passed")
    }

    static let keyboard = KeyboardDevice(properties: [
        "PrimaryUsagePage": 1, "PrimaryUsage": 6, "VendorID": 4660, "ProductID": 22136,
        "Transport": "USB", "LocationID": 10
    ], senders: [100, 101])!

    static func rulesAndDevices() throws {
        check(keyboard.name == "USB 键盘" && keyboard.detail == "VID 4660 · PID 22136", "unnamed USB keyboard")
        let pairs = ["DeviceUsagePairs": [["DeviceUsagePage": 1, "DeviceUsage": 6]]]
        let another = KeyboardDevice(properties: pairs, senders: [103])!
        let alias = KeyboardDevice(properties: pairs, senders: [104])!
        let grouped = KeyboardDevice.grouped([keyboard, alias, another])
        check(grouped.count == 2 && grouped.contains { $0.senders == [103, 104] }, "coalesce aliases")
        check(KeyboardDevice(properties: ["PrimaryUsagePage": 1, "PrimaryUsage": 2], senders: [12]) == nil, "mouse filtered")
        let virtual = KeyboardDevice(properties: [
            "PrimaryUsagePage": 1, "PrimaryUsage": 6, "Product": "Karabiner DriverKit VirtualHIDKeyboard"
        ], senders: [105])!
        check(virtual.isVirtual && virtual.id != keyboard.id, "virtual is separate")
        var rules = KeyboardRules()
        rules.swapOptionCommand(in: keyboard.scope)
        let before = rules
        rules.swapOptionCommand(in: keyboard.scope)
        check(rules == before && rules.mappings.count == 4, "swap preset is idempotent")
        try rules.validate()
        rules.mappings.append(.init(scope: keyboard.scope, from: 58, to: 56))
        check((try? rules.validate()) == nil, "reject repeated source")
        check(KeyboardKeys.simple.count == Set(KeyboardKeys.simple).count, "unique key codes")
        check(KeyboardMacro.mask("a") == "*" && KeyboardMacro.mask("ab") == "**", "short text private")
        check(KeyboardMacro.mask("你abc🌸") == "你***🌸", "mask by grapheme")
    }

    static func routing() throws {
        let f1: UInt16 = 122, f2: UInt16 = 120
        var rules = KeyboardRules()
        rules.swapOptionCommand(in: keyboard.scope)
        let action = KeyboardStep(action: .text)
        let global = KeyboardMacro(scope: .all, trigger: f1, steps: [action])
        let local = KeyboardMacro(scope: keyboard.scope, trigger: f1, steps: [action])
        rules.mappings += [.init(scope: .all, from: f2, to: f1), .init(scope: keyboard.scope, from: f1, to: 53)]
        rules.macros = [global, local]
        try rules.validate()
        var router = KeyboardRouter(rules: rules, devices: [keyboard])
        func key(_ code: UInt16, _ phase: KeyboardStroke.Phase = .down, _ flags: CGEventFlags = [],
                 id: UInt64 = 100, repeatKey: Bool = false) -> KeyboardStroke {
            KeyboardStroke(sender: id, code: code, phase: phase, flags: flags, repeating: repeatKey)
        }
        let opt: CGEventFlags = [.maskAlternate, KeyboardKeys.byCode[58]!.side]
        let cmd: CGEventFlags = [.maskCommand, KeyboardKeys.byCode[55]!.side]
        let rightOpt: CGEventFlags = [.maskAlternate, KeyboardKeys.byCode[61]!.side]
        let rightCmd: CGEventFlags = [.maskCommand, KeyboardKeys.byCode[54]!.side]
        check(router.route(key(58, .flags, opt, id: 500)) == .pass, "unrelated keyboard untouched")
        check(router.route(key(58, .flags, opt)) == .replace(key(55, .flags, cmd)), "option → command")
        check(router.route(key(8, .down, opt)) == .replace(key(8, .down, cmd)), "command-C down")
        check(router.route(key(8, .up, opt)) == .replace(key(8, .up, cmd)), "command-C up")
        check(router.route(key(0, .pointer, opt)) == .replace(key(0, .pointer, cmd)), "command-click")
        check(router.route(key(54, .flags, opt.union(rightCmd))) == .replace(key(61, .flags, cmd.union(rightOpt))), "both sides held")
        check(router.route(key(58, .flags, rightCmd)) == .replace(key(55, .flags, rightOpt)), "release left first")
        check(router.route(key(54, .flags)) == .replace(key(61, .flags)), "release right")
        check(router.route(key(8)) == .pass, "no sticky modifiers")
        check(router.route(key(f1)) == .perform(local), "local complex wins")
        check(router.route(key(f1, repeatKey: true)) == .consume, "suppress repeats")
        check(router.route(key(f1, .up, .maskShift)) == .consume, "consume paired release")
        check(router.route(key(f1, id: 300)) == .perform(global), "unknown device only uses global")
        check(router.route(key(f1, .up, id: 300)) == .consume, "unknown device release")
        check(router.route(key(f1, .down, .maskShift)) == .replace(key(53, .down, .maskShift)), "modified F1 uses simple mapping")
        check(router.route(key(f1, .up)) == .replace(key(53, .up)), "same mapping on release")
        check(router.route(key(f2)) == .replace(key(f1, .down, .maskSecondaryFn)), "never chain into macro")
        router.reset()
        check(router.route(key(f1, repeatKey: true)) == .pass, "orphan repeat")
        check(router.route(key(f1, .up)) == .pass, "orphan up")
        check(router.route(key(f1, id: 101)) == .perform(local), "alternate service sender")
        check(router.route(key(f1, id: 0, repeatKey: true)) == .consume, "system repeat without sender")
        check(router.route(key(f1, .up)) == .consume, "release via other alias")
        check(router.route(key(58, .flags, opt)) == .replace(key(55, .flags, cmd)), "prepare missing up")
        check(router.route(key(8)) == .pass, "missed modifier release cannot stick")
        check(router.route(key(f1)) == .perform(local), "first press")
        check(router.route(key(f1)) == .perform(local), "recover press after missing release")
        router.reset()
        let restricted = KeyboardMacro.Application(bundleID: "test.editor", name: "Editor")
        rules.macros[1].application = restricted
        router = KeyboardRouter(rules: rules, devices: [keyboard])
        check(router.route(key(f1), allowMacro: { $0.matches("test.other") }) == .replace(key(53)),
              "wrong app cannot trigger text")
        check(router.route(key(f1, .up)) == .replace(key(53, .up)), "wrong app release")
        check(router.route(key(f1), allowMacro: { $0.matches("test.editor") }) == .perform(rules.macros[1]),
              "matching app enables high priority rule")
        router.reset()
        rules.macros[1].enabled = false
        router = KeyboardRouter(rules: rules, devices: [keyboard])
        check(router.route(key(f1)) == .perform(global), "disabled local falls back to global complex before simple")
    }
}
