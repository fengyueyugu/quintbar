import Foundation

protocol KeyboardSecretStorage: Sendable {
    func contains(_ id: UUID) -> Bool
    func read(_ id: UUID) throws -> Data
    func write(_ data: Data, for id: UUID) throws
    func remove(_ id: UUID) throws
}

/// All of a rule's text steps share one atomic local update. A reference
/// copied into another rule (or a changed trigger/action in preferences) cannot
/// replay the secret. Only the on/off switch is independent of the binding.
actor KeyboardVault {
    private struct Item: Codable {
        let rule: KeyboardMacro
        let values: [UUID: String]
    }

    private let storage: KeyboardSecretStorage
    init(storage: KeyboardSecretStorage = KeyboardFileStorage()) { self.storage = storage }

    func missingRecords(in rules: [KeyboardMacro]) -> Set<UUID> {
        Set(rules.compactMap { !$0.textIDs.isEmpty && !storage.contains($0.id) ? $0.id : nil })
    }

    func values(for rule: KeyboardMacro) throws -> [UUID: String] {
        guard !rule.textIDs.isEmpty else { return [:] }
        let data = try storage.read(rule.id)
        var binding = rule
        binding.enabled = true
        guard let item = try? PropertyListDecoder().decode(Item.self, from: data),
              item.rule == binding, Set(rule.textIDs) == Set(item.values.keys) else {
            throw KeyboardIssue("本机文字与规则不匹配，请重新录入。")
        }
        for value in item.values.values { try KeyboardMacro.validateText(value) }
        return item.values
    }

    func previews(for rule: KeyboardMacro) throws -> [UUID: String] {
        try values(for: rule).mapValues(KeyboardMacro.mask)
    }

    func save(_ rule: KeyboardMacro, replacing original: KeyboardMacro?, drafts: [UUID: String]) throws -> [UUID: String] {
        try rule.validate()
        guard original == nil || original?.id == rule.id else { throw KeyboardIssue("规则已变化，请重新打开。") }
        let ids = Set(rule.textIDs)
        if ids.isEmpty {
            if let original { try remove(original) }
            return [:]
        }
        var next = drafts.filter { ids.contains($0.key) }
        if let original, next.count < ids.count {
            let existing = try values(for: original)
            for id in ids where next[id] == nil { next[id] = existing[id] }
        }
        guard next.count == ids.count else { throw KeyboardIssue("请先完成文字录入。") }
        for value in next.values { try KeyboardMacro.validateText(value) }
        var binding = rule
        binding.enabled = true
        let item = Item(rule: binding, values: next)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(item) else { throw KeyboardIssue("无法保存这条文字规则。") }
        try storage.write(data, for: rule.id)
        return next.mapValues(KeyboardMacro.mask)
    }

    func remove(_ rule: KeyboardMacro) throws {
        if !rule.textIDs.isEmpty { try storage.remove(rule.id) }
    }
}
