import Foundation
import Security
import Synchronization

/// Secrets the app keeps: one generic-password item per name, all under one service.
/// Holds the Jellyfin token, the Seerr session cookie and the addon links (which carry
/// debrid keys). Preloads all items under the service in a single Keychain IPC call so
/// launch pays one `securityd` round-trip instead of three.
enum Keychain {
    struct Failure: Error { var status: OSStatus }

    private static let service = "Zen Media"
    /// Nil until the first read loads all items for `service` in one IPC.
    private static let cache = Mutex<[String: Data]?>(nil)

    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    private static func loadAllIfNeeded() -> [String: Data] {
        if let cached = cache.withLock({ $0 }) { return cached }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecReturnAttributes: true,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitAll,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        var loaded: [String: Data] = [:]
        if status == errSecSuccess, let rows = result as? [[CFString: Any]] {
            for row in rows {
                if let account = row[kSecAttrAccount] as? String, let data = row[kSecValueData] as? Data {
                    loaded[account] = data
                }
            }
        }
        cache.withLock { if $0 == nil { $0 = loaded } }
        return cache.withLock { $0 ?? loaded }
    }

    static func data(_ name: String) -> Data? {
        loadAllIfNeeded()[name]
    }

    static func set(_ data: Data, for name: String) throws {
        delete(name)
        var query = query(name)
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
        cache.withLock { $0?[name] = data }
    }

    static func delete(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
        cache.withLock { _ = $0?.removeValue(forKey: name) }
    }

    static func value<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        data(name).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    static func set(_ value: some Encodable, for name: String) throws {
        try set(try JSONEncoder().encode(value), for: name)
    }

    #if DEBUG
    /// Every item the app stored, for `-reset`.
    static func deleteAll() {
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service] as CFDictionary)
        cache.withLock { $0 = [:] }
    }
    #endif
}
