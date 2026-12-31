import Foundation
import Security

/// API keys on iPhone. They live only in the Keychain: readable while the
/// phone is unlocked, never backed up or synced to another device, and shared
/// between the app and the keyboard through their App Group.
struct KeychainStore: Sendable {
    static let appGroup = "group.com.uttr.app"

    struct KeychainError: LocalizedError, Equatable {
        let status: OSStatus

        var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "The iPhone Keychain refused: \(detail) (\(status))."
        }
    }

    var service = "com.uttr.app.ios.api-keys"
    /// nil uses the app's own Keychain group (unit tests).
    var accessGroup: String? = Self.appGroup

    func key(for provider: APIKeyProvider) throws -> String {
        var query = query(for: provider)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return String(bytes: data, encoding: .utf8) ?? ""
    }

    /// Saves the trimmed key. An empty key removes the stored one.
    func setKey(_ key: String, for provider: APIKeyProvider) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = query(for: provider)
        guard !trimmed.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
            return
        }
        let values: [CFString: Any] = [
            kSecValueData: Data(trimmed.utf8),
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(values) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func allKeys() throws -> APIKeys {
        var keys = APIKeys()
        for provider in APIKeyProvider.mobile {
            keys[provider] = try key(for: provider)
        }
        return keys
    }

    private func query(for provider: APIKeyProvider) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: provider.rawValue,
        ]
        if let accessGroup { query[kSecAttrAccessGroup] = accessGroup }
        return query
    }
}

extension APIKeyProvider {
    /// Providers offered on iPhone.
    static let mobile: [APIKeyProvider] = [.openAI, .meta, .anthropic]
}
