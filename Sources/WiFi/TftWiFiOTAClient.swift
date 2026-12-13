import Foundation
import Network

/// NinebotDebug v2.8.5's TFT Wi-Fi OTA protocol over the instrument hotspot.
struct TftWiFiOTAClient {
    private static let port: NWEndpoint.Port = 16868
    private static let packetSize = 128
    private static let defaultWindow = 128
    private static let maxRetransmits = 5

    func write(
        firmware: Data,
        host: String,
        onBegin: () -> Void = {},
        onStage: @escaping (String) -> Void,
        onProgress: @escaping (Int, Int, Int) -> Void
    ) async throws {
        guard !firmware.isEmpty, let size = UInt32(exactly: firmware.count) else {
            throw BLEError.message("TFT 固件大小无效")
        }
        guard let address = IPv4Address(host), let firstByte = address.rawValue.first,
              firstByte > 0, firstByte < 224, firstByte != 127 else {
            throw BLEError.message("仪表 Wi-Fi 地址无效")
        }

        let checksum = ninebotIapChecksum(firmware)
        var beginPayload = Data.le32(size)
        beginPayload.append(md5(firmware))
        let packetCount = (firmware.count + Self.packetSize - 1) / Self.packetSize

        onStage("正在通过 Wi-Fi 连接仪表")
        let socket = try await connect(to: address)
        defer { socket.cancel() }
        var reader = FrameReader()

        onBegin()
        onStage("TFT Wi-Fi OTA：发送 IAP BEGIN（size=\(size)）")
        let begin = try await request(.begin, payload: beginPayload, socket: socket,
                                      reader: &reader, timeout: .seconds(8))
        try requireSuccess(begin, stage: Command.begin.name)

        let advertisedWindow = begin.payload.count >= 3 ? begin.payload.u16le(1) : 0
        let window = (1...255).contains(advertisedWindow) ? advertisedWindow : Self.defaultWindow
        let resumeIndex = begin.payload.count >= 7
            ? Int(Int32(bitPattern: begin.payload.u32le(3)))
            : -1
        var packetIndex = max(0, resumeIndex + 1)
        guard packetIndex <= packetCount else {
            throw BLEError.message("TFT Wi-Fi 断点索引非法：\(resumeIndex)/\(packetCount)")
        }
        onStage("TFT Wi-Fi IAP BEGIN 成功，窗口 \(window)，从第 \(packetIndex) 包继续，共 \(packetCount) 包")

        var retries = 0
        var lastPercent = -1
        var lastProgressAt: UInt64 = 0
        while packetIndex < packetCount {
            let windowEnd = min(packetCount - 1, (packetIndex / window + 1) * window - 1)
            let deadline = DispatchTime.now() + .seconds(10)
            try await writeWindow(firmware, window: window, packets: packetIndex...windowEnd,
                                  socket: socket, deadline: deadline)
            let ack = try await readAck(socket, reader: &reader, deadline: deadline, stage: Command.write.name)
            if ack.status == 5 && retries < Self.maxRetransmits {
                retries += 1
                let lastAccepted = ack.payload.count >= 4
                    ? Int(Int32(bitPattern: ack.payload.u32le(0)))
                    : windowEnd
                if lastAccepted >= -1 && lastAccepted <= windowEnd {
                    packetIndex = lastAccepted + 1
                }
                onStage("TFT Wi-Fi 请求重传（\(retries)/\(Self.maxRetransmits)），从第 \(packetIndex) 包继续")
                continue
            }
            try requireSuccess(ack, stage: Command.write.name)
            retries = 0
            packetIndex = windowEnd + 1

            let percent = min(99, packetIndex * 100 / packetCount)
            let now = DispatchTime.now().uptimeNanoseconds
            if percent != lastPercent || packetIndex == packetCount || now - lastProgressAt >= 80_000_000 {
                lastPercent = percent
                lastProgressAt = now
                onProgress(percent, packetIndex, packetCount)
            }
        }

        onStage("TFT Wi-Fi 传输完成，正在校验固件")
        let verify = try await request(.verify, payload: .le32(checksum), socket: socket,
                                       reader: &reader, timeout: .seconds(20))
        try requireSuccess(verify, stage: Command.verify.name)

        onStage("TFT Wi-Fi 校验通过，正在请求仪表重启")
        try await socket.send(frame(.reset), deadline: DispatchTime.now() + .seconds(8),
                              stage: Command.reset.name)
        try await Task.sleep(nanoseconds: 600_000_000)
        onProgress(100, packetCount, packetCount)
        onStage("TFT Wi-Fi 传输已完成，等待仪表自动重启刷写")
    }

    private func connect(to address: IPv4Address) async throws -> Socket {
        var lastError: Error = BLEError.message("无法连接仪表 Wi-Fi")
        for attempt in 0..<3 {
            let socket = Socket(host: address, port: Self.port)
            do {
                try await socket.waitUntilReady()
                return socket
            } catch {
                socket.cancel()
                try Task.checkCancellation()
                lastError = error
                if attempt < 2 {
                    try await Task.sleep(nanoseconds: 400_000_000)
                }
            }
        }
        throw lastError
    }

    private func writeWindow(
        _ firmware: Data,
        window: Int,
        packets: ClosedRange<Int>,
        socket: Socket,
        deadline: DispatchTime
    ) async throws {
        var batch = Data()
        for packet in packets {
            let offset = packet * Self.packetSize
            let end = min(offset + Self.packetSize, firmware.count)
            let payload = firmware.slice(offset, end)
            batch.append(frame(.write, index: UInt8(packet % window), payload: payload))

            // The instrument's receive buffer is small. Match upstream's four-frame flushes.
            if (packet - packets.lowerBound + 1).isMultiple(of: 4) || packet == packets.upperBound {
                try await socket.send(batch, deadline: deadline, stage: Command.write.name)
                batch.removeAll(keepingCapacity: true)
            }
        }
    }

    private func request(
        _ command: Command,
        payload: Data,
        socket: Socket,
        reader: inout FrameReader,
        timeout: DispatchTimeInterval
    ) async throws -> Ack {
        let deadline = DispatchTime.now() + timeout
        try await socket.send(frame(command, payload: payload), deadline: deadline, stage: command.name)
        return try await readAck(socket, reader: &reader, deadline: deadline, stage: command.name)
    }

    private func readAck(
        _ socket: Socket,
        reader: inout FrameReader,
        deadline: DispatchTime,
        stage: String
    ) async throws -> Ack {
        while true {
            if let ack = try reader.nextAck() { return ack }
            let data = try await socket.receive(deadline: deadline, stage: stage)
            reader.append(data)
        }
    }

    private func requireSuccess(_ ack: Ack, stage: String) throws {
        guard ack.status == 0 else {
            throw BLEError.message("\(stage) 被仪表拒绝（状态 \(ack.status)）")
        }
    }

    private enum Command: UInt8 {
        case begin = 0x07
        case write = 0x08
        case verify = 0x09
        case reset = 0x0A

        var name: String {
            switch self {
            case .begin: return "TFT Wi-Fi IAP BEGIN"
            case .write: return "TFT Wi-Fi IAP WRITE"
            case .verify: return "TFT Wi-Fi 固件校验"
            case .reset: return "TFT Wi-Fi 仪表重启"
            }
        }
    }

    private func frame(_ command: Command, index: UInt8 = 0, payload: Data = Data()) -> Data {
        var frame = Data([0x5A, 0xA5, UInt8(payload.count), 0x3E, 0x23, command.rawValue, index])
        frame.append(payload)
        let checksum = Self.frameChecksum(frame.dropFirst(2))
        frame.append(UInt8(truncatingIfNeeded: checksum))
        frame.append(UInt8(checksum >> 8))
        return frame
    }

    private static func frameChecksum(_ bytes: Data) -> UInt16 {
        ~bytes.reduce(UInt16(0)) { $0 &+ UInt16($1) }
    }

    private struct Ack {
        let status: Int
        let payload: Data
    }

    private struct FrameReader {
        private static let sync = Data([0x5A, 0xA5])
        private var buffer = Data()

        mutating func append(_ data: Data) {
            buffer.append(data)
        }

        mutating func nextAck() throws -> Ack? {
            while !buffer.isEmpty {
                guard let sync = buffer.range(of: Self.sync) else {
                    buffer = buffer.last == 0x5A ? Data([0x5A]) : Data()
                    return nil
                }
                buffer.removeFirst(buffer.distance(from: buffer.startIndex, to: sync.lowerBound))
                guard buffer.count >= 3 else { return nil }

                let payloadSize = buffer.u8(2)
                let frameSize = 9 + payloadSize
                guard buffer.count >= frameSize else { return nil }
                let frame = buffer.prefix(frameSize)
                buffer.removeFirst(frameSize)
                let checksum = TftWiFiOTAClient.frameChecksum(frame.dropFirst(2).dropLast(2))
                guard frame.u16le(frameSize - 2) == Int(checksum) else {
                    throw BLEError.message("TFT Wi-Fi 应答校验失败")
                }
                if frame.u8(3) == 0x23 && frame.u8(5) == 0x0B {
                    return Ack(status: frame.u8(6), payload: frame.slice(7, 7 + payloadSize))
                }
            }
            return nil
        }
    }

    /// All lifecycle callbacks and the one pending operation are serialized on queue.
    private final class Socket: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.reawork.tftpatcher.wifi-ota")
        private let connection: NWConnection
        private var cancelPending: (() -> Void)?
        private var cancelled = false

        init(host: IPv4Address, port: NWEndpoint.Port) {
            let tcp = NWProtocolTCP.Options()
            tcp.noDelay = true
            let parameters = NWParameters(tls: nil, tcp: tcp)
            parameters.requiredInterfaceType = .wifi
            connection = NWConnection(host: .ipv4(host), port: port, using: parameters)
        }

        func waitUntilReady() async throws {
            do {
                try await perform(deadline: DispatchTime.now() + .seconds(8), stage: "连接仪表 Wi-Fi TCP") {
                    (finish: @escaping (Result<Void, Error>) -> Void) in
                    self.connection.stateUpdateHandler = { state in
                        switch state {
                        case .ready:
                            self.connection.stateUpdateHandler = nil
                            finish(.success(()))
                        case .failed(let error):
                            finish(.failure(BLEError.message("连接仪表 Wi-Fi 失败：\(error.localizedDescription)")))
                        case .cancelled:
                            finish(.failure(CancellationError()))
                        default:
                            break
                        }
                    }
                    self.connection.start(queue: self.queue)
                }
            } catch {
                try Task.checkCancellation()
                if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
                    throw BLEError.message("iOS 未允许访问本地网络，请在设置中为 No.9调试开启本地网络权限")
                }
                throw error
            }
        }

        func send(_ data: Data, deadline: DispatchTime, stage: String) async throws {
            try await perform(deadline: deadline, stage: stage) {
                (finish: @escaping (Result<Void, Error>) -> Void) in
                self.connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        finish(.failure(BLEError.message("\(stage) 发送失败：\(error.localizedDescription)")))
                    } else {
                        finish(.success(()))
                    }
                })
            }
        }

        func receive(deadline: DispatchTime, stage: String) async throws -> Data {
            try await perform(deadline: deadline, stage: stage) { finish in
                self.connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, error in
                    if let data, !data.isEmpty {
                        finish(.success(data))
                    } else if let error {
                        finish(.failure(BLEError.message("\(stage) 读取失败：\(error.localizedDescription)")))
                    } else {
                        finish(.failure(BLEError.message("\(stage)：仪表 Wi-Fi TCP 已断开")))
                    }
                }
            }
        }

        func cancel() {
            queue.async {
                guard !self.cancelled else { return }
                self.cancelled = true
                self.cancelPending?()
                self.connection.stateUpdateHandler = nil
                self.connection.cancel()
            }
        }

        private func perform<Value>(
            deadline: DispatchTime,
            stage: String,
            start: @escaping (@escaping (Result<Value, Error>) -> Void) -> Void
        ) async throws -> Value {
            try Task.checkCancellation()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    queue.async {
                        guard !self.cancelled else {
                            continuation.resume(throwing: CancellationError())
                            return
                        }
                        guard DispatchTime.now() < deadline else {
                            continuation.resume(throwing: BLEError.message("\(stage) 超时"))
                            return
                        }

                        let timer = DispatchSource.makeTimerSource(queue: self.queue)
                        var pending = true
                        let finish: (Result<Value, Error>) -> Void = { result in
                            guard pending else { return }
                            pending = false
                            self.cancelPending = nil
                            timer.setEventHandler(handler: nil)
                            timer.cancel()
                            continuation.resume(with: result)
                        }
                        self.cancelPending = { finish(.failure(CancellationError())) }
                        timer.schedule(deadline: deadline)
                        timer.setEventHandler { finish(.failure(BLEError.message("\(stage) 超时"))) }
                        timer.resume()
                        start(finish)
                    }
                }
            } onCancel: {
                self.cancel()
            }
        }
    }
}
