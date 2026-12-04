import Foundation
import Security

/// 配对密钥只存在 iOS Keychain（kSecAttrAccessibleWhenUnlockedThisDeviceOnly）。
/// 安卓版用 Android Keystore 再包一层，这里依赖 Keychain 自身的硬件加密。
final class PairingKeyStore {
    private let service = "com.reawork.tftpatcher.pairing"

    func save(_ key: [UInt8], for device: UUID) {
        guard key.count == 16 else { return }
        delete(for: device)
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
            kSecValueData as String: Data(key),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    func load(for device: UUID) -> [UInt8]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              data.count == 16 else { return nil }
        return [UInt8](data)
    }

    func delete(for device: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
