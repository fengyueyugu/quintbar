import Foundation
import LocalAuthentication
import Security

protocol KeyboardSecretStorage: Sendable {
    func read(_ id: UUID, interactive: Bool) throws -> Data
    func write(_ data: Data, for id: UUID) throws
    func remove(_ id: UUID) throws
}

/// Use the user's local login keychain. QuintBar also supports local/ad-hoc
/// signing without the entitlements required for the data protection keychain.
struct KeyboardKeychain: KeyboardSecretStorage {
    var service = (Bundle.main.bundleIdentifier ?? "local.quintbar.app") + ".keyboard.v1"

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    func read(_ id: UUID, interactive: Bool) throws -> Data {
        var request = query(id)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        if !interactive {
            let context = LAContext()
            context.interactionNotAllowed = true
            request[kSecUseAuthenticationContext as String] = context
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            throw KeyboardIssue("无法从钥匙串读取文字。请解锁钥匙串，或编辑规则重新录入。")
        }
        return data
    }

    func write(_ data: Data, for id: UUID) throws {
        var item = query(id)
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "QuintBar · 键盘管理"
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // Never delete a working item before the new value has been accepted.
            status = SecItemUpdate(query(id) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw KeyboardIssue("钥匙串未能保存文字，原规则未更改。") }
    }

    func remove(_ id: UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeyboardIssue("钥匙串未能删除文字，原规则已保留。请解锁钥匙串后重试。")
        }
    }
}

/// All of a rule's text steps share one atomic keychain update. A reference
/// copied into another rule (or a changed trigger/action in preferences) cannot
/// replay the secret. Only the on/off switch is independent of the binding.
actor KeyboardVault {
    private struct Item: Codable {
        let rule: KeyboardMacro
        let values: [UUID: String]
    }

    private let storage: KeyboardSecretStorage
    init(storage: KeyboardSecretStorage = KeyboardKeychain()) { self.storage = storage }

    func values(for rule: KeyboardMacro, interactive: Bool = false) throws -> [UUID: String] {
        guard !rule.textIDs.isEmpty else { return [:] }
        let data = try storage.read(rule.id, interactive: interactive)
        var binding = rule
        binding.enabled = true
        guard let item = try? PropertyListDecoder().decode(Item.self, from: data),
              item.rule == binding, Set(rule.textIDs) == Set(item.values.keys) else {
            throw KeyboardIssue("钥匙串内容与规则不匹配，请重新录入文字。")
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
            let existing = try values(for: original, interactive: true)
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
