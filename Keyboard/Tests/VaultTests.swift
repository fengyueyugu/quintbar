import Foundation

final class TestStorage: KeyboardSecretStorage, @unchecked Sendable {
    var entries: [UUID: Data] = [:]
    var rejectWrite = false
    var reads = 0

    func contains(_ id: UUID) -> Bool { entries[id] != nil }

    func read(_ id: UUID) throws -> Data {
        reads += 1
        guard let value = entries[id] else { throw KeyboardIssue("missing") }
        return value
    }
    func write(_ data: Data, for id: UUID) throws {
        if rejectWrite { throw KeyboardIssue("write refused") }
        entries[id] = data
    }
    func remove(_ id: UUID) throws { entries.removeValue(forKey: id) }
}

extension KeyboardTests {
    static func vaultTests() async throws {
        let storage = TestStorage()
        let vault = KeyboardVault(storage: storage)
        let step = KeyboardStep(action: .text)
        let word = "A" + UUID().uuidString + "文"
        var rule = KeyboardMacro(scope: .all, trigger: 122, steps: [step])
        let previews = try await vault.save(rule, replacing: nil, drafts: [step.id: word])
        check(previews[step.id] == "A********文", "masked preview only")
        let json = try JSONEncoder().encode(KeyboardRules(macros: [rule]))
        check(!String(decoding: json, as: UTF8.self).contains(word), "settings JSON never contains text")
        var changed = rule
        changed.trigger = 111
        if (try? await vault.values(for: changed)) != nil { fatalError("tampered trigger") }
        changed = rule
        changed.scope = keyboard.scope
        if (try? await vault.values(for: changed)) != nil { fatalError("tampered scope") }
        changed = rule
        changed.application = .init(bundleID: "fake.browser", name: "Browser")
        if (try? await vault.values(for: changed)) != nil { fatalError("tampered application") }
        changed = rule
        changed.steps.append(.init(action: .wait(50)))
        if (try? await vault.values(for: changed)) != nil { fatalError("tampered steps") }
        rule.enabled = false
        let disabled = try await vault.values(for: rule)
        check(disabled[step.id] == word, "simple toggle preserves binding")
        storage.rejectWrite = true
        do {
            _ = try await vault.save(changed, replacing: rule, drafts: [step.id: "new"])
            fatalError("failed save must throw")
        } catch is KeyboardIssue {}
        storage.rejectWrite = false
        let original = try await vault.values(for: rule)
        check(original[step.id] == word, "failed save preserves original")
        let second = KeyboardStep(action: .text)
        changed.steps.insert(second, at: 0)
        _ = try await vault.save(changed, replacing: rule, drafts: [second.id: "新文本"])
        let after = try await vault.values(for: changed)
        check(after == [second.id: "新文本", step.id: word], "edit without reloading plaintext to UI")
        try await vault.remove(changed)
        check(storage.entries.isEmpty, "delete removes all values")
        check((try? KeyboardMacro.validateText("send\n")) == nil, "no implicit submission")
        check((try? KeyboardMacro.validateText("")) == nil, "no empty secret")
        check((try? KeyboardMacro.validateText(String(repeating: "a", count: 1025))) == nil, "size bound")
    }
}
