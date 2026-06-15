import Foundation
import Security

/// Minimal string KV abstraction so device identity persistence is testable
/// without touching the real Keychain in unit tests.
protocol KeyValueStore {
    func string(forKey key: String) -> String?
    func set(_ value: String, forKey key: String) throws
}

/// In-memory store for tests.
final class InMemoryKeyValueStore: KeyValueStore {
    private var dict: [String: String] = [:]
    func string(forKey key: String) -> String? { dict[key] }
    func set(_ value: String, forKey key: String) throws { dict[key] = value }
}

enum KeychainError: Error {
    case itemAddFailed(OSStatus)
}

/// Keychain-backed store (generic password items, after-first-unlock).
final class KeychainStore: KeyValueStore {
    private let service: String
    init(service: String = "ai.stratton.pixel") { self.service = service }

    func string(forKey key: String) -> String? {
        var query: [String: Any] = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return nil }
        return value
    }

    func set(_ value: String, forKey key: String) throws {
        let data = Data(value.utf8)
        SecItemDelete(baseQuery(key) as CFDictionary)
        var add = baseQuery(key)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.itemAddFailed(status)
        }
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }
}
