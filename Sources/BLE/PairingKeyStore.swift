import Foundation
import Security

struct SavedKey: Identifiable {
    let id: UUID
    let key: [UInt8]
    let name: String
    let serial: String
    let savedAt: Date?
    let lastUsedAt: Date?
    let legacy: Bool
}

/// 配对密钥存 Keychain，按车辆的 CBPeripheral.identifier 分开存。
/// 现在每条记录里带车型/序列号/时间；旧版本留下的 16 字节裸密钥仍然能读。
final class PairingKeyStore {
    private let service = "com.reawork.tftpatcher.pairing"

    private struct Stored: Codable {
        var key: String
        var name: String
        var serial: String
        var savedAt: Date
        var lastUsedAt: Date?
    }

    // MARK: - 读写

    func save(_ key: [UInt8], name: String, serial: String, for device: UUID) {
        guard key.count == 16 else { return }
        let stored = Stored(
            key: Data(key).base64EncodedString(),
            name: name,
            serial: serial,
            savedAt: Date(),
            lastUsedAt: nil
        )
        let data = (try? JSONEncoder().encode(stored)) ?? Data(key)
        delete(for: device)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    func load(for device: UUID) -> [UInt8]? {
        guard let data = rawData(for: device) else { return nil }
        if data.count == 16 { return [UInt8](data) }
        guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
              let key = Data(base64Encoded: stored.key),
              key.count == 16 else { return nil }
        return [UInt8](key)
    }

    /// 记录一次成功登录时间；旧格式会在此时顺手升级。
    func touch(for device: UUID) {
        guard let data = rawData(for: device) else { return }
        var stored: Stored
        if data.count == 16 {
            stored = Stored(key: data.base64EncodedString(), name: "", serial: "", savedAt: Date(), lastUsedAt: nil)
        } else if let decoded = try? JSONDecoder().decode(Stored.self, from: data) {
            stored = decoded
        } else {
            return
        }
        stored.lastUsedAt = Date()
        guard let updated = try? JSONEncoder().encode(stored) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        SecItemUpdate(query as CFDictionary, [kSecValueData as String: updated] as CFDictionary)
    }

    func delete(for device: UUID) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
        ]
        SecItemDelete(query as CFDictionary)
    }

    func deleteAll() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        SecItemDelete(query as CFDictionary)
    }

    // MARK: - 列表

    func all() -> [SavedKey] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }

        return items.compactMap { item -> SavedKey? in
            guard let account = item[kSecAttrAccount as String] as? String,
                  let uuid = UUID(uuidString: account),
                  let data = item[kSecValueData as String] as? Data else { return nil }
            if data.count == 16 {
                return SavedKey(id: uuid, key: [UInt8](data), name: "", serial: "",
                                savedAt: nil, lastUsedAt: nil, legacy: true)
            }
            guard let stored = try? JSONDecoder().decode(Stored.self, from: data),
                  let key = Data(base64Encoded: stored.key), key.count == 16 else { return nil }
            return SavedKey(id: uuid, key: [UInt8](key), name: stored.name, serial: stored.serial,
                            savedAt: stored.savedAt, lastUsedAt: stored.lastUsedAt, legacy: false)
        }
        .sorted { ($0.lastUsedAt ?? $0.savedAt ?? .distantPast) > ($1.lastUsedAt ?? $1.savedAt ?? .distantPast) }
    }

    private func rawData(for device: UUID) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: device.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }
}
