import Foundation
import Security

struct SavedPairing: Identifiable {
    let id: UUID
    let name: String?
    let serial: String?
    let savedAt: Date?
    let lastUsedAt: Date?
}

/// 配对密钥只存在 iOS Keychain（kSecAttrAccessibleWhenUnlockedThisDeviceOnly）。
/// 安卓版用 Android Keystore 再包一层，这里依赖 Keychain 自身的硬件加密。
final class PairingKeyStore {
    private let service = "com.reawork.tftpatcher.pairing"

    @discardableResult
    func save(_ key: [UInt8], for device: UUID) -> Bool {
        guard key.count == 16 else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        let values: [String: Any] = [
            kSecValueData as String: Data(key),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            return SecItemAdd(query.merging(values) { _, value in value } as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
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

    private struct Metadata: Codable {
        var name: String
        var serial: String
        var lastUsedAt: Date?
    }

    func record(for device: UUID, name: String, serial: String, used: Bool) {
        let metadata = Metadata(name: name, serial: serial, lastUsedAt: used ? Date() : nil)
        guard let data = try? JSONEncoder().encode(metadata) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        let attributes = [kSecAttrComment as String: String(decoding: data, as: UTF8.self)]
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }

    func records() -> [SavedPairing] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { item -> SavedPairing? in
            guard let account = item[kSecAttrAccount as String] as? String,
                  let id = UUID(uuidString: account) else { return nil }
            let metadata = (item[kSecAttrComment as String] as? String).flatMap {
                try? JSONDecoder().decode(Metadata.self, from: Data($0.utf8))
            }
            return SavedPairing(id: id, name: metadata?.name, serial: metadata?.serial,
                                savedAt: item[kSecAttrCreationDate as String] as? Date,
                                lastUsedAt: metadata?.lastUsedAt)
        }.sorted { ($0.lastUsedAt ?? $0.savedAt ?? .distantPast) > ($1.lastUsedAt ?? $1.savedAt ?? .distantPast) }
    }

    @discardableResult
    func delete(for device: UUID) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}
