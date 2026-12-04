import CoreBluetooth
import CryptoKit
import Foundation
import Security

func CWL(_ text: String, _ arguments: [String] = []) -> String {
    arguments.enumerated().reduce(text) { result, entry in
        result.replacingOccurrences(of: "{\(entry.offset + 1)}", with: entry.element)
    }
}

final class NinebotSession {
    enum Phase { case idle, preparing, pairing, authenticating, ready }
    static let service = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
    static let tx = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
    static let rx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

    private let crypto = V2Crypto()
    private let assembler = VehicleBLEFrameAssembler()
    private let sendWire: (Data) throws -> Void
    private let writeDrained: () -> Bool
    private let report: (String) -> Void
    private let name: Data
    private let initialName: Data
    private var preparingPairing = false
    private var pendingIAP: ((Result<VehicleBLEFrame, Error>) -> Void)?
    private var iapBoard: UInt8?
    private var rebootRequested = false
    private var minimumAck: Int?
    private(set) var flashing = false
    var authenticatedModel: String? { NinebotCatalog.model(for: slot) }
    private var timeout: DispatchWorkItem?
    private var handshakeRetry: DispatchWorkItem?
    private var serial = Data(), parameter = Data(), candidate = Data()
    private var slot: String = ""
    private(set) var phase = Phase.idle

    init?(name: String, send: @escaping (Data) throws -> Void,
          writeDrained: @escaping () -> Bool, report: @escaping (String) -> Void) {
        guard !name.isEmpty else { return nil }
        self.name = Data(name.utf8.suffix(16))
        initialName = Data(name.utf8.prefix(16))
        sendWire = send
        self.writeDrained = writeDrained
        self.report = report
    }

    deinit {
        timeout?.cancel()
        handshakeRetry?.cancel()
    }

    func begin() {
        do {
            crypto.resetSerial()
            try crypto.setKey(initialName, nil)
            phase = .preparing
            report("正在读取九号认证参数…")
            try sendHandshake(0x5b, phase: .preparing, timeoutMessage: "读取车辆认证参数超时，请重新连接后重试")
        } catch { fail(error.localizedDescription) }
    }

    func receive(_ data: Data) {
        guard phase != .idle, !preparingPairing else { return }
        for wire in assembler.append(data) {
            do {
                let frame = try VehicleBLEFrame.decode(crypto.decrypt(wire))
                if frame.src == iapBoard, frame.dst == 0x3e, (7...11).contains(frame.command),
                   let complete = pendingIAP {
                    if let minimumAck, frame.index == 0, frame.payload.count >= 4,
                       Self.readLE(frame.payload, offset: 0, count: 4) < minimumAck { continue }
                    timeout?.cancel()
                    pendingIAP = nil
                    complete(.success(frame))
                    continue
                }
                guard frame.src == 0x04, frame.dst == 0x3e else { continue }
                switch (phase, frame.command) {
                case (.preparing, 0x5b):
                    handshakeRetry?.cancel()
                    timeout?.cancel()
                    guard frame.payload.count >= 30 else { fail("车辆身份数据长度无效"); return }
                    parameter = Data(frame.payload.prefix(16))
                    serial = Data(frame.payload.dropFirst(16).prefix(14))
                    guard let identity = String(data: serial, encoding: .ascii),
                          identity.range(of: "^[A-Z0-9]{14}$", options: .regularExpression) != nil else {
                        fail("车辆序列号无效"); return
                    }
                    slot = identity
                    try crypto.setAuthParam(parameter)
                    crypto.startSerial()
                    if frame.index != 0, let key = try loadKey() {
                        candidate = key
                        try authenticate()
                    } else {
                        var secret = Data(count: 32)
                        let status = secret.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
                        guard status == errSecSuccess else { fail("无法创建本机配对密钥"); return }
                        candidate = Data(secret.prefix(16))
                        phase = .pairing
                        preparingPairing = true
                        report("正在准备临时配对…")
                        primePairing(secret, remaining: 3)
                    }
                case (.pairing, 0x5c):
                    guard !preparingPairing else { continue }
                    if frame.index == 0 {
                        report("请短按车辆 P 键确认配对")
                    } else if frame.index == 1 {
                        // Preserve the acknowledged key before authentication in case the link drops.
                        try saveKey(candidate)
                        try authenticate()
                    } else {
                        fail("车辆拒绝配对")
                    }
                case (.authenticating, 0x5d):
                    guard frame.index == 1 else { fail("车辆拒绝认证"); return }
                    timeout?.cancel()
                    phase = .ready
                    handshakeRetry?.cancel()
                    report("九号认证成功")
                default: break
                }
            } catch V2CryptoError.staleSerial {
                continue
            } catch {
                fail(error.localizedDescription)
                return
            }
        }
    }

    func setLights(_ first: Data, _ second: Data) {
        guard phase == .ready, !flashing, first.count == 4, second.count == 4 else { return }
        do {
            try send(0x03, board: 0x01, index: 142, payload: first)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
                guard let self, self.phase == .ready, !self.flashing else { return }
                do {
                    try self.send(0x03, board: 0x01, index: 157, payload: second)
                    self.report("灯光命令已发送，车辆未提供确认")
                } catch { self.fail(error.localizedDescription) }
            }
        } catch { fail(error.localizedDescription) }
    }

    func disconnected() {
        if rebootRequested {
            fail("固件校验已通过，车辆已断开。请重连核对固件版本。")
        } else {
            fail(flashing ? "刷写期间蓝牙断开，车辆固件状态未知" : "蓝牙连接已断开")
        }
    }

    func fail(_ message: String) {
        timeout?.cancel()
        handshakeRetry?.cancel()
        preparingPairing = false
        let complete = pendingIAP
        pendingIAP = nil
        if let complete { complete(.failure(IAPError.message(message))) }
        phase = .idle
        candidate.resetBytes(in: candidate.indices)
        report(message)
    }

    private func primePairing(_ secret: Data, remaining: Int) {
        guard phase == .pairing, preparingPairing else { return }
        do {
            if remaining == 0 {
                try crypto.setKey(name, parameter)
                assembler.reset()
                preparingPairing = false
                try send(0x5c, board: 0x04, payload: secret)
                report("配对请求已发出，等待车辆提示")
                deadline(after: 60, message: "临时配对超时，请重连并在提示出现时短按车辆 P 键")
                return
            }
            try crypto.setKey(candidate, parameter)
            try send(0x5d, board: 0x04, payload: serial)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.51) { [weak self] in
                self?.primePairing(secret, remaining: remaining - 1)
            }
        } catch { fail(error.localizedDescription) }
    }

    enum IAPError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            switch self { case .message(let text): return text }
        }
    }

    @MainActor private func requestIAP(_ command: UInt8, board: UInt8, index: UInt8 = 0,
                            payload: Data, minimumAck: Int? = nil) async throws -> VehicleBLEFrame {
        guard phase == .ready, pendingIAP == nil else { throw IAPError.message("蓝牙会话未就绪") }
        return try await withCheckedThrowingContinuation { continuation in
            iapBoard = board
            self.minimumAck = minimumAck
            pendingIAP = { continuation.resume(with: $0) }
            do {
                try send(command, board: board, index: index, payload: payload)
                deadline(after: 5, message: "等待车辆固件操作响应超时")
            } catch { fail(error.localizedDescription) }
        }
    }

    @MainActor func flashKnownFirmware(_ bytes: Data, match: KnownFirmware) async {
        let digest = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard phase == .ready, !flashing, digest == match.digest,
              authenticatedModel == match.model || (authenticatedModel == "MMAX2 110P EVA" && match.model == "MMAX2 110P"),
              KnownFirmware.catalog.contains(where: { $0.digest == match.digest }) else {
            report("已认证车型与所选固件不匹配")
            return
        }
        flashing = true
        rebootRequested = false
        defer { flashing = false; iapBoard = nil; minimumAck = nil }
        let tft = match.board == "TFT"
        let board: UInt8 = tft ? 0x23 : 0x01
        do {
            report("正在启动 \(match.board) 固件传输…")
            var begin = Self.le(UInt32(bytes.count))
            if tft { begin.append(contentsOf: Insecure.MD5.hash(data: bytes)) }
            let info = try await requestIAP(7, board: board, payload: begin)
            try Self.check(info, "开始传输")
            let newProtocol = tft && info.payload.count >= 3
            let responseCount = newProtocol ? Self.readLE(info.payload, offset: 1, count: 2) : 0
            let resume = newProtocol && info.payload.count >= 7 && (info.payload[6] & 0x80) == 0
                ? Self.readLE(info.payload, offset: 3, count: 4) : 0
            let count = (bytes.count + 127) / 128
            var packet = resume > 0 ? resume + 1 : 0
            guard packet <= count else { throw IAPError.message("设备返回了无效的固件续传位置") }
            var retries = 0
            var lastProgress = -1
            while packet < count {
                try Task.checkCancellation()
                guard phase == .ready else { throw IAPError.message("蓝牙连接已结束") }
                let offset = packet * 128
                var chunk = Data(bytes[offset..<min(offset + 128, bytes.count)])
                if !tft && chunk.count < 128 { chunk.append(Data(count: 128 - chunk.count)) }
                let index = UInt8(truncatingIfNeeded: newProtocol ? (responseCount > 0 ? packet % responseCount : 0) : packet)
                let needsAck = !newProtocol || responseCount == 0 || (packet + 1).isMultiple(of: responseCount) || packet + 1 == count
                if needsAck {
                    let minimum = tft ? (newProtocol && responseCount > 0 ? max(0, packet - responseCount + 1) : packet) : nil
                    let reply = try await requestIAP(8, board: board, index: index, payload: chunk, minimumAck: minimum)
                    if reply.index == 5, retries < 3 {
                        retries += 1
                        if tft {
                            let ack = reply.payload.count >= 4 ? Self.readLE(reply.payload, offset: 0, count: 4) : packet
                            guard ack < count else { throw IAPError.message("TFT 返回无效重传位置") }
                            packet = ack + 1
                        }
                        continue
                    }
                    try Self.check(reply, "写入分包")
                } else {
                    try send(8, board: board, index: index, payload: chunk)
                    try await awaitWriteDrain()
                }
                if needsAck { retries = 0 }
                packet += 1
                let progress = min(99, packet * 100 / count)
                if progress != lastProgress {
                    lastProgress = progress
                    report("\(match.board) 正在写入 \(progress)%")
                }
                if tft { try await Task.sleep(nanoseconds: 10_000_000) }
            }
            report("正在等待车辆校验固件…")
            let checksum = ~bytes.reduce(UInt32(0)) { $0 &+ UInt32($1) }
            let check = try await requestIAP(9, board: board, payload: Self.le(checksum))
            try Self.check(check, "校验固件")
            try send(10, board: board)
            rebootRequested = true
            try await awaitWriteDrain()
            phase = .idle
            report("固件校验已通过，重启指令已发送。请重连核对固件版本。")
        } catch {
            if !rebootRequested || phase != .idle {
                fail("刷写中断：\(error.localizedDescription)")
            }
        }
    }

    @MainActor private func awaitWriteDrain() async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + 5
        while phase == .ready && !writeDrained() {
            guard ProcessInfo.processInfo.systemUptime < deadline else {
                throw IAPError.message("蓝牙发送队列超时")
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard phase == .ready else { throw IAPError.message("蓝牙连接已结束") }
    }

    private static func check(_ frame: VehicleBLEFrame, _ stage: String) throws {
        guard frame.index == 0 else { throw IAPError.message("\(stage)失败，车辆状态 \(frame.index)") }
    }

    private static func le(_ value: UInt32) -> Data {
        Data((0..<4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }

    private static func readLE(_ bytes: Data, offset: Int, count: Int) -> Int {
        (0..<count).reduce(0) { $0 | (Int(bytes[offset + $1]) << (8 * $1)) }
    }

    private func authenticate() throws {
        try crypto.setKey(candidate, parameter)
        phase = .authenticating
        report("正在认证…")
        try sendHandshake(0x5d, phase: .authenticating, payload: serial,
                          timeoutMessage: "车辆密钥认证超时，请重新连接后重试")
    }

    private func send(_ command: UInt8, board: UInt8, index: UInt8 = 0, payload: Data = Data()) throws {
        let frame = VehicleBLEFrame(src: 0x3e, dst: board, command: command, index: index, payload: payload)
        try sendWire(crypto.encrypt(frame.encode()))
    }

    private func sendHandshake(_ command: UInt8, phase expected: Phase,
                               payload: Data = Data(), timeoutMessage: String) throws {
        try send(command, board: 0x04, payload: payload)
        deadline(after: 9, message: timeoutMessage)
        scheduleHandshakeRetry(command, phase: expected, payload: payload, remaining: 2)
    }

    private func scheduleHandshakeRetry(_ command: UInt8, phase expected: Phase,
                                        payload: Data, remaining: Int) {
        handshakeRetry?.cancel()
        guard remaining > 0 else { return }
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.phase == expected, self.writeDrained() else { return }
            do {
                try self.send(command, board: 0x04, payload: payload)
                self.scheduleHandshakeRetry(command, phase: expected, payload: payload,
                                            remaining: remaining - 1)
            } catch {
                self.fail(error.localizedDescription)
            }
        }
        handshakeRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: retry)
    }

    private func deadline(after seconds: Double, message: String) {
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.fail(message) }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private var keyQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "dev.jason.ninebotdebug.encryption2",
         kSecAttrAccount as String: slot]
    }

    private func loadKey() throws -> Data? {
        var query = keyQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let key = result as? Data, key.count == 16 else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
        return key
    }

    private func saveKey(_ key: Data) throws {
        var attributes = keyQuery
        attributes[kSecValueData as String] = key
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(keyQuery as CFDictionary, [kSecValueData as String: key] as CFDictionary)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
