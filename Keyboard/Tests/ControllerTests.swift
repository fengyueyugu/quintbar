import Foundation

extension KeyboardTests {
    @MainActor static func controllerTests() async throws {
        let suite = "local.quintbar.keyboard.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let storage = TestStorage()
        let vault = KeyboardVault(storage: storage)
        let controller = KeyboardController(defaults: defaults, vault: vault, devices: [keyboard])
        check(!controller.enabled && !controller.running, "off by default")
        try controller.swapOptionCommand(in: keyboard.scope)
        try controller.save(KeyMapping(scope: .all, from: 53, to: 48), reverse: true)
        check(controller.rules.mappings.count == 6 && !controller.enabled, "editing does not start interception")
        let before = controller.rules
        do {
            try controller.save(KeyMapping(scope: .all, from: 36, to: 53), reverse: true)
            fatalError("second half of swap conflicts")
        } catch is KeyboardIssue {}
        check(controller.rules == before, "atomic two-way edits")
        try controller.removeSwap(in: keyboard.scope)
        check(controller.rules.mappings.count == 2, "only selected preset removed")
        let step = KeyboardStep(action: .text)
        let rule = KeyboardMacro(scope: keyboard.scope, trigger: 122, steps: [step])
        let value = "前" + UUID().uuidString + "后"
        try await controller.save(rule, drafts: [step.id: value])
        check(controller.masks[step.id] == "前********后", "saved preview")
        check(controller.rules.deviceNames[keyboard.id] == keyboard.name, "disconnected device retains name")
        controller.setEnabled(true)
        check(!controller.running, "missing permission and no app launch")
        controller.setTestingText(true)
        let afterRestart = KeyboardController(defaults: defaults, vault: vault)
        check(afterRestart.testingText && afterRestart.rules == controller.rules, "restart keeps test guard")
        controller.setTestingText(false)
        check(!KeyboardController(defaults: defaults, vault: vault).testingText, "leaving test mode restores ordinary typing")
        let encoded = defaults.data(forKey: KeyboardController.preferenceKey)!
        let plain = String(decoding: encoded, as: UTF8.self)
        check(!plain.contains(value) && !plain.contains("前") && !plain.contains("后"), "no secrets or previews in preferences")
        check(!plain.contains("senders"), "no volatile IDs")
        let reloaded = KeyboardController(defaults: defaults, vault: vault)
        check(reloaded.rules == controller.rules && reloaded.enabled && !reloaded.running, "persisted state")
        check(reloaded.offline == [keyboard.scope] && reloaded.masks.isEmpty, "no startup local storage reads")
        await reloaded.loadMasks(in: keyboard.scope)
        check(reloaded.masks == controller.masks, "mask restored only on demand")
        var duplicate = rule
        duplicate.id = UUID()
        do { try await reloaded.save(duplicate, drafts: [step.id: value]); fatalError("macro duplicate") }
        catch is KeyboardIssue {}
        check(storage.entries.count == 1, "duplicate rejected before local storage write")
        try reloaded.setEnabled(false, for: rule)
        let retained = try await vault.values(for: reloaded.rules.macros[0])
        check(retained[step.id] == value, "disabled rule retains local storage item")
        var edited = rule
        edited.steps = [.init(action: .shortcut(.init(keyCode: 8, modifiers: .command)))]
        try await reloaded.save(edited, drafts: [:])
        check(storage.entries.isEmpty && reloaded.masks.isEmpty, "non-text replacement cleans up")
        try await reloaded.remove(edited)
        check(reloaded.offline.isEmpty && reloaded.rules.deviceNames.isEmpty, "no stale offline entry")
        defaults.set(Data([0, 1, 2]), forKey: KeyboardController.preferenceKey)
        let corrupt = KeyboardController(defaults: defaults, vault: vault)
        check(!corrupt.enabled && corrupt.invalidConfiguration, "corrupt rules fail closed")
        check((try? corrupt.swapOptionCommand(in: .all)) == nil, "corrupt data protected")

        // External scope UI metadata and source matching helpers.
        let scopedSuite = "local.quintbar.keyboard.scope." + UUID().uuidString
        let scopedDefaults = UserDefaults(suiteName: scopedSuite)!
        defer { scopedDefaults.removePersistentDomain(forName: scopedSuite) }
        let scoped = KeyboardController(defaults: scopedDefaults, vault: KeyboardVault(storage: TestStorage()),
                                        devices: [keyboard, builtInKeyboard])
        try scoped.swapOptionCommand(in: .external)
        check(scoped.offline.isEmpty && scoped.rules.deviceNames.isEmpty, "external scope never shows offline")
        check(scoped.title(for: .external) == "非内建键盘（外接与远端）", "external scope title")
        check(!scoped.sourceMatches(.device(builtInKeyboard), scope: .external), "built-in excluded from external scope")
        check(scoped.sourceMatches(.device(keyboard), scope: .external), "USB keyboard matches external scope")
        check(scoped.sourceMatches(.unmatched(sender: 0x9648f16000181), scope: .external),
              "unmatched virtual sender matches external scope")
        check(scoped.sourceMatches(.noSender, scope: .external), "sender-0 matches external scope")
        check(scoped.sourceMatches(.crossScreen, scope: .external), "CrossScreen matches external scope")
        check(scoped.sourceDescription(.unmatched(sender: 0x9648f16000181)).contains("9648f16000181"),
              "unmatched source description shows hex sender ID")
        check(scoped.sourceDescription(.crossScreen) == "雷雳跨屏", "CrossScreen source description")
    }
}
