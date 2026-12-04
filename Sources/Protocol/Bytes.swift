import Foundation
import CommonCrypto

/// 小工具：十六进制、大小端读写、九号 IAP 校验和。
enum Hex {
    static func data(_ string: String) -> Data {
        var bytes = [UInt8]()
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2, limitedBy: string.endIndex) ?? string.endIndex
            let chunk = String(string[index..<next])
            if let value = UInt8(chunk, radix: 16) {
                bytes.append(value)
            }
            index = next
        }
        return Data(bytes)
    }

    static func string(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined()
    }

    static func spaced(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    static func short(_ data: Data, limit: Int = 24) -> String {
        let text = spaced(data)
        return text.count <= limit ? text : String(text.prefix(limit)) + " …"
    }
}

extension Data {
    var byteArray: [UInt8] { [UInt8](self) }

    func u8(_ offset: Int) -> Int {
        guard offset >= 0, offset < count else { return 0 }
        return Int(self[self.index(startIndex, offsetBy: offset)])
    }

    func u16le(_ offset: Int) -> Int {
        u8(offset) | (u8(offset + 1) << 8)
    }

    func u32le(_ offset: Int) -> UInt32 {
        UInt32(u8(offset))
            | (UInt32(u8(offset + 1)) << 8)
            | (UInt32(u8(offset + 2)) << 16)
            | (UInt32(u8(offset + 3)) << 24)
    }

    func slice(_ start: Int, _ end: Int) -> Data {
        guard start >= 0, end <= count, start <= end else { return Data() }
        let lower = index(startIndex, offsetBy: start)
        let upper = index(startIndex, offsetBy: end)
        return self[lower..<upper]
    }

    static func le32(_ value: UInt32) -> Data {
        Data([
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF),
        ])
    }
}

/// 九号 IAP 的“CRC”其实是逐字节求和取反（与安卓版 calculateIapCrc 完全一致）。
func ninebotIapChecksum(_ data: Data) -> UInt32 {
    var sum: UInt32 = 0
    for byte in data {
        sum = sum &+ UInt32(byte)
    }
    return ~sum
}

func sha256Hex(_ data: Data) -> String {
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { buffer in
        _ = CC_SHA256(buffer.baseAddress, CC_LONG(data.count), &digest)
    }
    return digest.map { String(format: "%02x", $0) }.joined()
}

func md5(_ data: Data) -> Data {
    var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
    data.withUnsafeBytes { buffer in
        _ = CC_MD5(buffer.baseAddress, CC_LONG(data.count), &digest)
    }
    return Data(digest)
}
