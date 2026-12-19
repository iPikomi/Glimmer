import Foundation
import Security
import Synchronization

/// Stores secret strings (API keys, passwords). Keyed by source and item.
public protocol SecretStoring: Sendable {
    func read(_ key: String, source: String) throws -> String?
    func write(_ value: String, for key: String, source: String) throws
    func delete(_ key: String, source: String) throws
    func deleteAll(source: String) throws
}

public struct SecretStoreError: Error, LocalizedError, Sendable {
    public let status: OSStatus
    public var errorDescription: String? {
        "钥匙串操作失败（\(status)）" + ((SecCopyErrorMessageString(status, nil) as String?).map { "：\($0)" } ?? "")
    }
}

/// Keychain-backed `SecretStoring`. Items are this-device-only and readable after first unlock,
/// so background downloads can still sign requests.
public struct SecretStore: SecretStoring {
    public let servicePrefix: String

    // Keep the pre-rename prefix so existing installs keep their saved secrets.
    public init(servicePrefix: String = "FrameNest.source") {
        self.servicePrefix = servicePrefix
    }

    private func service(_ source: String) -> String { "\(servicePrefix).\(source)" }

    private func query(_ key: String?, source: String) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service(source),
        ]
        if let key { query[kSecAttrAccount] = key }
        return query
    }

    public func read(_ key: String, source: String) throws -> String? {
        var query = query(key, source: source)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw SecretStoreError(status: status) }
        return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func write(_ value: String, for key: String, source: String) throws {
        let data = Data(value.utf8)
        let update: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query(key, source: source) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(key, source: source)
            add.merge(update) { $1 }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecretStoreError(status: status) }
    }

    public func delete(_ key: String, source: String) throws {
        let status = SecItemDelete(query(key, source: source) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretStoreError(status: status) }
    }

    public func deleteAll(source: String) throws {
        let status = SecItemDelete(query(nil, source: source) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretStoreError(status: status) }
    }
}

/// In-memory `SecretStoring` for previews and tests.
public final class MemorySecretStore: SecretStoring {
    private let items = Mutex<[String: String]>([:])
    public init() {}

    public func read(_ key: String, source: String) throws -> String? { items.withLock { $0[source + "/" + key] } }
    public func write(_ value: String, for key: String, source: String) throws {
        items.withLock { $0[source + "/" + key] = value }
    }
    public func delete(_ key: String, source: String) throws { _ = items.withLock { $0.removeValue(forKey: source + "/" + key) } }
    public func deleteAll(source: String) throws {
        items.withLock { $0 = $0.filter { !$0.key.hasPrefix(source + "/") } }
    }
}
