import Foundation
import Security


/// Keychain failure details are surfaced so the app never silently falls back to
/// storing an SM2 private key in UserDefaults.
enum SecureKeychainError: LocalizedError {
    case saveFailed(OSStatus)
    case readFailed(OSStatus)
    case invalidEncoding

    var errorDescription: String? {
        switch self {
        case .saveFailed(let status):
            return "SM2 私钥写入钥匙串失败（错误码：\\(status)）"
        case .readFailed(let status):
            return "SM2 私钥读取失败（错误码：\\(status)）"
        case .invalidEncoding:
            return "SM2 私钥编码无效"
        }
    }
}

/// 门禁 Key 等同于实体钥匙，放在 Keychain 而不是 UserDefaults。
enum Keychain {

    private static let service = "com.example.baiyunkeys.doors"

    static func save(_ data: Data, account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            _ = SecItemAdd(query.merging(attributes) { $1 } as CFDictionary, nil)
        }
    }

    static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        _ = SecItemDelete(query as CFDictionary)
    }

    // MARK: - SM2 private key (separate service, device-only)

    static let sm2PrivateKeyAccount = "sm2.private-key"
    private static let sm2Service = "com.example.baiyunkeys.sm2"

    /// Stores the private key only in this device's Keychain, available while unlocked.
    static func saveSM2PrivateKey(_ privateKey: String) throws {
        guard let data = privateKey.data(using: .utf8) else {
            throw SecureKeychainError.invalidEncoding
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sm2Service,
            kSecAttrAccount as String: sm2PrivateKeyAccount
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            let addQuery = query.merging(attributes) { _, new in new }
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecureKeychainError.saveFailed(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw SecureKeychainError.saveFailed(updateStatus)
        }
    }

    /// Returns nil only when no SM2 private key has been saved.
    static func loadSM2PrivateKey() throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sm2Service,
            kSecAttrAccount as String: sm2PrivateKeyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw SecureKeychainError.readFailed(status)
        }
        guard let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw SecureKeychainError.invalidEncoding
        }
        return value
    }

    static func deleteSM2PrivateKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: sm2Service,
            kSecAttrAccount as String: sm2PrivateKeyAccount
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}
