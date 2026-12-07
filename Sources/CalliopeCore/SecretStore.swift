import Foundation
#if canImport(Security)
import Security
#endif

/// Stockage de secrets (clés d'API). Sur macOS : le Trousseau. En test : la mémoire.
public protocol SecretStore: Sendable {
    func secret(for key: String) throws -> String?
    func setSecret(_ value: String?, for key: String) throws
}

public enum SecretKeys {
    /// Clé de l'API Tavily.
    public static let tavilyAPIKey = "tavily-api-key"
}

/// Implémentation en mémoire, pour les tests et les aperçus SwiftUI.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private var values: [String: String]
    private let lock = NSLock()

    public init(_ values: [String: String] = [:]) {
        self.values = values
    }

    public func secret(for key: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func setSecret(_ value: String?, for key: String) throws {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }
}

#if canImport(Security)
/// Stockage dans le Trousseau macOS (élément « mot de passe générique »).
public struct KeychainSecretStore: SecretStore {
    public var service: String

    public init(service: String = "fr.calliope.app") {
        self.service = service
    }

    public enum KeychainError: Error, LocalizedError {
        case status(OSStatus)
        public var errorDescription: String? {
            if case let .status(code) = self {
                let message = SecCopyErrorMessageString(code, nil) as String? ?? "code \(code)"
                return "Trousseau : \(message)"
            }
            return nil
        }
    }

    private func baseQuery(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
        ]
    }

    public func secret(for key: String) throws -> String? {
        var query = baseQuery(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
        guard let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public func setSecret(_ value: String?, for key: String) throws {
        let query = baseQuery(key)
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError.status(status) }
            return
        }
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError.status(status) }
    }
}
#endif
