import XCTest
@testable import NinebotDebug

// 车机（原厂 AP 固件）OTA 服务的模型，逐条对应 scripts/wifi_ota_reference.py 里的 Dash；
// 那边的文件头列着每个行为在 nuttx_ap.bin 里的地址。校验请求帧用的是测试里自己写的
// ReferenceChecksum，不经过 App 里的实现——这样 App 的校验和算错时这里的模型会拒绝它。

enum ReferenceChecksum {
    /// TftWifiOtaClient.writeFrame / readResponse 里的 sum 与 csum（逐行照搬安卓版）。
    static func of(_ frame: [UInt8], from: Int, to: Int) -> Int {
        var sum = 0
        for i in from..<to { sum += Int(frame[i]) }
        return (~sum) & 0xFFFF
    }
}

/// 请求字节流 → 整帧（车机 com_protocol_process 的收包逻辑：找 5A A5，按 len 取 len+9 字节）。
struct RequestStream {
    private var buffer: [UInt8] = []

    mutating func append(_ data: Data) { buffer.append(contentsOf: data) }

    mutating func next() -> Data? {
        while true {
            while buffer.count >= 2, !(buffer[0] == 0x5A && buffer[1] == 0xA5) { buffer.removeFirst() }
            if buffer.count == 1 {
                if buffer[0] != 0x5A { buffer.removeAll() }
                return nil
            }
            guard buffer.count >= 3 else { return nil }
            let length = Int(buffer[2])
            guard length <= 0x80 else {
                buffer.removeFirst()
                continue
            }
            let total = length + 9
            guard buffer.count >= total else { return nil }
            let frame = Data(buffer[0..<total])
            buffer.removeFirst(total)
            return frame
        }
    }
}

final class TftMockDash {
    static let stockMaxFirmwareSize = 0x700000
    var window = 128
    var stationary = true
    /// 车速在这个包之后超过 0.9 km/h
    var moveAt: Int?
    /// 这些包每次都丢（kfifo 溢出那一类）
    var dropAlways: Set<Int> = []
    /// 这些包第一次出现时丢一次
    var dropOnce: Set<Int> = []
    /// 收到这么多包后仪表断开连接（重启 / 掉线）
    var closeAfter: Int?
    /// 不回任何应答
    var mute = false
    /// 校验阶段让车机算出不一样的 MD5
    var corruptForVerify = false
    /// 最后一包的确认发两遍（网络里重复的应答）
    var duplicateFinalAck = false

    private(set) var saved: [Data: (expected: Int, file: Data)] = [:]
    private(set) var beginCount = 0
    private(set) var closed = false
    private(set) var verified = false
    private(set) var installed = false
    private(set) var log: [String] = []
    /// 收到的全部包（含第 0 包），MD5 的输入
    private(set) var stream = Data()
    /// 写进 data/ota.zip 的部分（不含第 0 包）
    private(set) var file = Data()

    private var enter = 0
    private var expected = -1
    private var size = 0
    private var md5: Data?
    private var lastSessionStream = Data()

    init(window: Int = 128) {
        self.window = window
    }

    var expectedIndex: Int { expected }

    /// 模拟「车机断线后手机重新连上来」：连接重新可用，车机里留着上次的数据
    func reconnect() {
        precondition(closed, "dash is still connected")
        closed = false
        closeAfter = nil
    }

    /// 车机没开（TCP 端口没人听）
    func powerOff() {
        closed = true
    }

    private func resetSession() {
        if expected >= 0 { lastSessionStream = stream }
        enter = 0
        expected = -1
        size = 0
        md5 = nil
        stream = Data()
        file = Data()
    }

    private var lastIndex: Int { (size + TftWiFiOta.packetSize - 1) / TftWiFiOta.packetSize - 1 }

    private func reply(_ status: Int, _ payload: [UInt8] = []) -> Data {
        log.append("reply status=\(status) payload=\(payload.count)")
        var frame: [UInt8] = [0x5A, 0xA5, UInt8(payload.count), 0x23, 0x3E, 0x0B, UInt8(status)]
        frame.append(contentsOf: payload)
        let csum = ReferenceChecksum.of(frame, from: 2, to: frame.count)
        frame.append(UInt8(csum & 0xFF))
        frame.append(UInt8(csum >> 8))
        return Data(frame)
    }

    private func acked(_ status: Int) -> Data {
        reply(status, Self.le32(UInt32(bitPattern: Int32(expected))))
    }

    private static func le32(_ value: UInt32) -> [UInt8] {
        [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)]
    }

    private func save() {
        if let md5, expected >= 0 { saved[md5] = (expected, file) }
    }

    private func parse(_ frame: Data) -> (command: Int, index: Int, payload: [UInt8])? {
        let b = [UInt8](frame)
        guard b.count >= 9, b[0] == 0x5A, b[1] == 0xA5 else { return nil }
        let length = Int(b[2])
        guard length <= 0x80, b.count == length + 9 else { return nil }
        let stored = Int(b[7 + length]) | (Int(b[8 + length]) << 8)
        guard ReferenceChecksum.of(b, from: 2, to: 7 + length) == stored else {
            log.append("request checksum mismatch")
            return nil
        }
        return (Int(b[5]), Int(b[6]), Array(b[7..<(7 + length)]))
    }

    /// 处理一整帧请求，返回要发回手机的应答。之后 closed 为 true 表示车机断了连接。
    func onFrame(_ frame: Data) -> [Data] {
        precondition(!closed, "connection is closed")
        if mute { return [] }
        guard let request = parse(frame) else { return [reply(8)] }
        switch request.command {
        case TftWiFiOta.cmdIapBegin: return begin(request.payload)
        case TftWiFiOta.cmdIapWrite: return write(request.index, request.payload)
        case TftWiFiOta.cmdIapCrc: return verify()
        case TftWiFiOta.cmdIapReset:
            log.append("reset: reboot (installed=\(verified))")
            installed = verified
            closed = true
            return []
        default: return [reply(8)]
        }
    }

    private func begin(_ payload: [UInt8]) -> [Data] {
        beginCount += 1
        resetSession()
        if !stationary { return [reply(9, [3] + Self.windowBytes(window) + Self.le32(UInt32(bitPattern: -1)))] }
        let requested = payload.count >= 4
            ? Int(payload[0]) | (Int(payload[1]) << 8) | (Int(payload[2]) << 16) | (Int(payload[3]) << 24)
            : 0
        if requested > Self.stockMaxFirmwareSize {
            return [reply(1, [3] + Self.windowBytes(window) + Self.le32(UInt32(bitPattern: -1)))]
        }
        size = Int(requested)
        md5 = payload.count == 20 ? Data(payload[4..<20]) : nil
        var resume = -1
        // ota_begin_process：有同一 MD5 的 fota_item，且文件大小 == recved_packets << 7，才续传
        if let md5, let item = saved[md5], item.expected >= 0,
           item.file.count == item.expected << 7,
           lastSessionStream.count >= (item.expected + 1) * TftWiFiOta.packetSize {
            resume = item.expected
            expected = item.expected
            file = item.file
            stream = lastSessionStream.prefix((item.expected + 1) * TftWiFiOta.packetSize)
        }
        enter = 2
        log.append("begin size=\(size) resume=\(resume) window=\(window)")
        return [reply(0, [3] + Self.windowBytes(window) + Self.le32(UInt32(bitPattern: Int32(resume))))]
    }

    private static func windowBytes(_ window: Int) -> [UInt8] {
        [UInt8(window & 0xFF), UInt8((window >> 8) & 0xFF)]
    }

    private func write(_ index: Int, _ payload: [UInt8]) -> [Data] {
        if enter != 2 {
            resetSession()
            closed = true
            return [acked(4)]
        }
        let next = expected + 1
        guard next % window == index else {
            // 窗口最后一包重发、或已经全部收齐 → 再应答一次 0；其它乱序 → 5 + 期望序号
            if expected % window == window - 1, index == (expected & 0xFF) { return [acked(0)] }
            if expected == lastIndex { return [acked(0)] }
            return [acked(5)]
        }
        guard payload.count > 23 else {
            // protocol/ota_protocol.c:0x21b 的 assert
            log.append("assert: payload too short")
            closed = true
            return []
        }
        if dropAlways.contains(next) || dropOnce.remove(next) != nil {
            log.append("drop packet \(next)")
            return []
        }
        if expected == -1 {
            let magic = Array(payload[0..<4])
            guard magic == [0x44, 0x32, 0x58, 0x35] || magic == [0x50, 0x4B, 0x03, 0x04] else {
                log.append("invalid fw header: reboot, nothing installed")
                resetSession()
                closed = true
                return [acked(7)]
            }
            // 第 0 包：进 MD5，不写文件
        } else {
            file.append(contentsOf: payload)
        }
        stream.append(contentsOf: payload)
        expected = next

        if let moveAt, expected >= moveAt {
            stationary = false
        }
        if !stationary {
            log.append("speed too fast: abort")
            save()
            resetSession()
            closed = true
            return [acked(4)]
        }
        var replies: [Data] = []
        if index == window - 1 || expected == lastIndex {
            save()
            replies.append(acked(0))
            if duplicateFinalAck, expected == lastIndex { replies.append(acked(0)) }
        }
        if let closeAfter, expected >= closeAfter {
            log.append("connection dropped after packet \(expected)")
            save()
            resetSession()
            closed = true
        }
        return replies
    }

    private func verify() -> [Data] {
        if enter == 0 {
            resetSession()
            closed = true
            return [reply(4)]
        }
        enter = 3
        var input = stream
        if corruptForVerify, !input.isEmpty { input[input.startIndex] ^= 0xFF }
        let calc = NinebotDebug.md5(input)
        if let md5, calc == md5, stream.count == size {
            verified = true
            saved.removeValue(forKey: md5)   // /data/fota_item 被删
            log.append("md5 ok: dash reboots by itself within 8 s")
            return [reply(0)]
        }
        log.append("md5 mismatch: delete ota.zip, reboot without installing")
        resetSession()
        closed = true
        return [reply(8)]
    }
}
