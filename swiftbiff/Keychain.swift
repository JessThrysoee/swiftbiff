import Foundation
import Security

struct KeychainError: Error, Equatable {
    let status: OSStatus
}

enum Keychain {
    enum Key: String {
        case clientID
        case clientSecret
        case refreshToken
    }

    private static let service = "dk.thrysoee.swiftbiff"

    static func string(for key: Key) throws -> String? {
        var query = baseQuery(for: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return try string(from: result as? Data, status: status)
    }

    static func string(from data: Data?, status: OSStatus) throws -> String? {
        switch status {
        case errSecSuccess: data.map { String(decoding: $0, as: UTF8.self) }
        case errSecItemNotFound: nil
        default: throw KeychainError(status: status)
        }
    }

    static func set(_ value: String, for key: Key) throws {
        let data = Data(value.utf8)
        let query = baseQuery(for: key)
        let attributes = [kSecValueData as String: data]

        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    static func delete(_ key: Key) throws {
        let status = SecItemDelete(baseQuery(for: key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private static func baseQuery(for key: Key) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key.rawValue,
        ]
    }
}
