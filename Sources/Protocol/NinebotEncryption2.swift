import Foundation
import CommonCrypto
import Security

enum BLEError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// 九号 Encryption2：初帧掩码 + AES-CTR 风格流加密 + 4 字节 MAC。
/// 与 NinebotEncryption2.java 逐函数对应，勿改magic 常量。
final class NinebotEncryption2 {
    private static let apkConstant = Hex.data("97CFB802844143DE56002B3B34780A5D")

    private var first16: [UInt8] = [UInt8](repeating: 0, count: 16)
    private var fallbackPassword: [UInt8] = [UInt8](repeating: 0, count: 16)
    private var initialMask: [UInt8] = []
    private var sessionKey: [UInt8] = []
    private var authParameter: [UInt8] = []

    init(bluetoothName: String?) throws {
        let ascii = Self.asciiBytes(bluetoothName ?? "")
        var first = [UInt8](repeating: 0, count: 16)
        for index in 0..<min(16, ascii.count) {
            first[index] = ascii[index]
        }
        first16 = first
        fallbackPassword = ascii.count > 16
            ? Array(ascii[(ascii.count - 16)...])
            : first
        initialMask = try Self.aesBlock(
            key: Array(Self.sha1(first + Array(Self.apkConstant)).prefix(16)),
            block: Array(Self.apkConstant)
        )
    }

    func establish(password: [UInt8], auth: [UInt8]) throws {
        guard password.count == 16 else { throw BLEError.message("password 必须为 16 字节") }
        guard auth.count == 16 else { throw BLEError.message("auth 必须为 16 字节") }
        sessionKey = Array(Self.sha1(password + auth).prefix(16))
        authParameter = auth
    }

    func establishPairing(auth: [UInt8]) throws {
        try establish(password: fallbackPassword, auth: auth)
    }

    // MARK: - 初帧

    func encryptInitial(_ plain: Data) throws -> Data {
        let frame = plain.byteArray
        guard frame.count >= 3, frame[0] == 0x5A, frame[1] == 0xA5 else {
            throw BLEError.message("非法的九号明文帧")
        }
        guard !initialMask.isEmpty else { throw BLEError.message("Encryption2 尚未初始化") }
        var body = [UInt8](repeating: 0, count: frame.count - 3)
        var sum = 0
        for index in 3..<frame.count {
            let value = Int(frame[index])
            body[index - 3] = UInt8(Int(frame[index]) ^ Int(initialMask[(index - 3) & 15]))
            sum = (sum + value) & 0xFFFF
        }
        let complemented = (~sum) & 0xFFFF
        return Data(Array(frame[0..<3]) + body + [
            0, 0,
            UInt8(complemented & 0xFF),
            UInt8((complemented >> 8) & 0xFF),
            0, 0,
        ])
    }

    func decryptInitial(_ encrypted: Data) throws -> Data {
        let wire = encrypted.byteArray
        guard wire.count >= 9 else { throw BLEError.message("初帧过短") }
        var plain = Array(wire[0..<(wire.count - 6)])
        for index in 3..<plain.count {
            plain[index] = UInt8(Int(plain[index]) ^ Int(initialMask[(index - 3) & 15]))
        }
        return Data(plain)
    }

    // MARK: - 会话帧

    func encryptFrame(counter: Int, plain: Data) throws -> Data {
        try requireSession()
        let frame = plain.byteArray
        guard frame.count >= 3, frame[0] == 0x5A, frame[1] == 0xA5 else {
            throw BLEError.message("非法的九号明文帧")
        }
        guard counter >= 1, counter <= 0xFFFF else {
            throw BLEError.message("Encryption2 计数器越界")
        }
        let body = try counterXor(counter: counter, bytes: Array(frame[3...]))
        let mac = try mac(counter: counter, frame: frame)
        return Data(Array(frame[0..<3]) + body + mac + [
            UInt8((counter >> 8) & 0xFF),
            UInt8(counter & 0xFF),
        ])
    }

    struct DecryptedFrame {
        let counter: Int
        let valid: Bool
        let plain: Data
    }

    func decryptFrame(_ encrypted: Data) throws -> DecryptedFrame {
        try requireSession()
        let wire = encrypted.byteArray
        guard wire.count >= 9 else { throw BLEError.message("Encryption2 帧过短") }
        let counter = (Int(wire[wire.count - 2]) << 8) | Int(wire[wire.count - 1])
        let body = try counterXor(
            counter: counter,
            bytes: Array(wire[3..<(wire.count - 6)])
        )
        let plain = Array(wire[0..<3]) + body
        let expected = try mac(counter: counter, frame: plain)
        var valid = true
        for index in 0..<4 {
            valid = valid && expected[index] == wire[wire.count - 6 + index]
        }
        return DecryptedFrame(counter: counter, valid: valid, plain: Data(plain))
    }

    // MARK: - 原语

    private func counterXor(counter: Int, bytes: [UInt8]) throws -> [UInt8] {
        let nonce = self.nonce(counter: counter)
        var result = [UInt8](repeating: 0, count: bytes.count)
        var blockIndex = 1
        var offset = 0
        while offset < bytes.count {
            var block = [UInt8](repeating: 0, count: 16)
            block[0] = 1
            for index in 0..<nonce.count {
                block[1 + index] = nonce[index]
            }
            block[15] = UInt8(blockIndex & 0xFF)
            let mask = try Self.aesBlock(key: sessionKey, block: block)
            let count = min(16, bytes.count - offset)
            for index in 0..<count {
                result[offset + index] = bytes[offset + index] ^ mask[index]
            }
            offset += 16
            blockIndex += 1
        }
        return result
    }

    private func mac(counter: Int, frame: [UInt8]) throws -> [UInt8] {
        let nonce = self.nonce(counter: counter)
        var block = [UInt8](repeating: 0, count: 16)
        block[0] = 0x59
        for index in 0..<nonce.count {
            block[1 + index] = nonce[index]
        }
        block[15] = UInt8((frame.count - 3) & 0xFF)
        var state = try Self.aesBlock(key: sessionKey, block: block)

        state = try Self.aesBlock(
            key: sessionKey,
            block: Self.xor(state, Self.padded(Array(frame[0..<3])))
        )
        var offset = 3
        while offset < frame.count {
            var bodyBlock = [UInt8](repeating: 0, count: 16)
            let length = min(16, frame.count - offset)
            for index in 0..<length {
                bodyBlock[index] = frame[offset + index]
            }
            state = try Self.aesBlock(key: sessionKey, block: Self.xor(state, bodyBlock))
            offset += 16
        }

        block[0] = 1
        block[15] = 0
        let mask = try Self.aesBlock(key: sessionKey, block: block)
        return (0..<4).map { state[$0] ^ mask[$0] }
    }

    private func nonce(counter: Int) -> [UInt8] {
        var nonce = [UInt8](repeating: 0, count: 13)
        nonce[2] = UInt8((counter >> 8) & 0xFF)
        nonce[3] = UInt8(counter & 0xFF)
        for index in 0..<8 {
            nonce[4 + index] = authParameter[index]
        }
        return nonce
    }

    private func requireSession() throws {
        guard !sessionKey.isEmpty, !authParameter.isEmpty else {
            throw BLEError.message("Encryption2 会话尚未建立")
        }
    }

    // MARK: - 静态

    private static func asciiBytes(_ value: String) -> [UInt8] {
        value.unicodeScalars.map { $0.value <= 0x7F ? UInt8($0.value) : UInt8(ascii: "?") }
    }

    private static func padded(_ source: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: 16)
        for index in 0..<min(16, source.count) {
            result[index] = source[index]
        }
        return result
    }

    private static func xor(_ left: [UInt8], _ right: [UInt8]) -> [UInt8] {
        zip(left, right).map { $0 ^ $1 }
    }

    static func aesBlock(key: [UInt8], block: [UInt8]) throws -> [UInt8] {
        var output = [UInt8](repeating: 0, count: block.count + 16)
        var moved = 0
        let status = key.withUnsafeBytes { keyPtr -> CCCryptorStatus in
            block.withUnsafeBytes { dataPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(0),
                    keyPtr.baseAddress, key.count,
                    nil,
                    dataPtr.baseAddress, block.count,
                    &output, output.count,
                    &moved
                )
            }
        }
        guard status == CCCryptorStatus(kCCSuccess) else {
            throw BLEError.message("AES 加密失败：\(status)")
        }
        return Array(output[0..<moved])
    }

    static func sha1(_ data: [UInt8]) -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: Int(CC_SHA1_DIGEST_LENGTH))
        data.withUnsafeBufferPointer { pointer in
            _ = CC_SHA1(pointer.baseAddress, CC_LONG(data.count), &digest)
        }
        return digest
    }

    static func randomBytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        _ = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        return bytes
    }
}
