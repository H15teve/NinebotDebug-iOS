import Foundation

/// 上电自检：在真正连车之前，用内置固件与已知帧验证密码学移植是否正确。
/// 任何一项失败都应该停止使用写入功能。
enum ProtocolSelfTest {
    struct Result {
        let passed: Bool
        let lines: [String]
    }

    static func run() -> Result {
        var lines: [String] = []
        var passed = true

        // 1. TEA：解密 DIS 原厂固件，校验和与容器头必须正确
        if let raw = FirmwareCatalog.readBundled(FirmwareCatalog.disStock.fileName) {
            do {
                let plain = try NinebotTEA().decrypt(raw)
                let header = String(data: plain.prefix(4), encoding: .ascii) ?? "????"
                let okHeader = header == "RAW "
                lines.append("TEA 解密：\(plain.count) 字节，头 \(header)，校验和 OK")
                passed = passed && okHeader && plain.count == raw.count - 4
            } catch {
                lines.append("TEA 解密失败：\(error.localizedDescription)")
                passed = false
            }
        } else {
            lines.append("TEA 自检跳过：内置固件未找到")
            passed = false
        }

        // 2. Encryption2：初帧往返
        do {
            let crypto = try NinebotEncryption2(bluetoothName: "0WDAB2422J3513")
            let frame = Hex.data("5AA5003E045B00")
            let wire = try crypto.encryptInitial(frame)
            let back = try crypto.decryptInitial(wire)
            let ok = back == frame && wire.count == frame.count + 6
            lines.append("Encryption2 初帧：\(wire.count) 字节，往返 \(ok ? "一致" : "不一致")")
            passed = passed && ok

            // 3. 会话帧 + MAC
            let password = [UInt8](repeating: 0x11, count: 16)
            let auth = [UInt8](repeating: 0x22, count: 16)
            try crypto.establish(password: password, auth: auth)
            let payload = Hex.data("5AA50E3E045D00") + Data(repeating: 0x30, count: 14)
            let encrypted = try crypto.encryptFrame(counter: 2, plain: payload)
            let decoded = try crypto.decryptFrame(encrypted)
            let okSession = decoded.valid && decoded.counter == 2 && decoded.plain == payload
            lines.append("Encryption2 会话帧：\(encrypted.count) 字节，MAC \(decoded.valid ? "有效" : "无效")，明文 \(okSession ? "一致" : "不一致")")
            passed = passed && okSession
        } catch {
            lines.append("Encryption2 自检失败：\(error.localizedDescription)")
            passed = false
        }

        return Result(passed: passed, lines: lines)
    }
}
