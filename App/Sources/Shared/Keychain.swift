import Foundation
import Security

/// Secrets the app keeps: one generic-password item per name, all under one service.
/// Holds the Jellyfin token, the Seerr session cookie and the addon links (which carry
/// debrid keys).
enum Keychain {
    struct Failure: Error { var status: OSStatus }

    private static let service = "Zen Media"

    private static func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name]
    }

    static func data(_ name: String) -> Data? {
        var query = query(name)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    static func set(_ data: Data, for name: String) throws {
        delete(name)
        var query = query(name)
        query[kSecValueData] = data
        query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    static func delete(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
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
    }
    #endif
}
