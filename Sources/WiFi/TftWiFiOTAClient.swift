import Foundation
import Network

/// NinebotDebug v2.8.5's TFT Wi-Fi OTA protocol over the instrument hotspot.
///
/// 传输的状态机。仪表的行为（按原厂 AP 固件读出）决定了下面三处和安卓版不同的地方：
/// 窗口按「序号字段 = 序号 % window」划分；乱序的包每个都会换来一条重传请求（要等到安静再重发）；
/// 校验之前要把迟到的旧确认读掉。都由 Tests/NinebotDebugTests 逐帧比对参考实现。
struct TftWiFiOTAClient {
    struct Timing {
        var beginTimeout: TimeInterval = 8
        /// 安卓版是 10 秒；仪表写 flash 慢的时候留点余量
        var writeTimeout: TimeInterval = 20
        var verifyTimeout: TimeInterval = 20
        /// 收到「重传」之后，等多久没有新的应答才算安静（车机对乱序的包会每包回一条重传请求）
        var quietAfterResend: TimeInterval = 0.5
        var maxResends = 5
        /// 每 4 包（约 548 字节）交给协议栈一次，对应车机 AP 的 512 字节读取 / 1024 字节 kfifo
        var packetsPerSend = 4

        static let production = Timing()
    }

    struct Events {
        var onStage: (String) -> Void = { _ in }
        /// (百分比, 已确认的包数, 总包数)
        var onProgress: (Int, Int, Int) -> Void = { _, _, _ in }
        /// 每一帧：("c" 手机→车机 / "d" 车机→手机, 十六进制)。默认不记，测试用它逐帧比对
        var onTrace: (String, String) -> Void = { _, _ in }
        /// 连上车机之后调用一次（发 IAP BEGIN 之前）
        var onConnected: () -> Void = {}
    }

    /// 对外的入口：校验地址，连仪表的 16868 端口，跑 transfer。错误信息直接给用户看。
    func write(
        firmware: Data,
        host: String,
        onBegin: @escaping () -> Void = {},
        onStage: @escaping (String) -> Void,
        onProgress: @escaping (Int, Int, Int) -> Void
    ) async throws {
        guard !firmware.isEmpty, UInt32(exactly: firmware.count) != nil else {
            throw BLEError.message("TFT 固件大小无效")
        }
        guard let address = IPv4Address(host), let firstByte = address.rawValue.first,
              firstByte > 0, firstByte < 224, firstByte != 127 else {
            throw BLEError.message("仪表 Wi-Fi 地址无效")
        }
        var events = Events(onStage: onStage, onProgress: onProgress)
        events.onConnected = onBegin
        // 连接阶段留够时间：第一次连接时 iOS 先弹「本地网络」权限请求，点了允许连接才继续
        try await Self.transfer(
            firmware: firmware,
            connection: NetworkTcpConnection(host: host, connectTimeout: 25),
            events: events
        )
    }

    static func transfer(firmware: Data, connection: TftTcpConnection,
                         timing: Timing = .production, events: Events = Events()) async throws {
        guard !firmware.isEmpty else { throw BLEError.message("TFT 固件为空") }
        guard firmware.count <= TftWiFiOta.maxFirmwareSize else {
            throw BLEError.message("固件太大：\(firmware.count) 字节，车机最多接受 7 MiB")
        }
        let packetCount = (firmware.count + TftWiFiOta.packetSize - 1) / TftWiFiOta.packetSize
        var stream = TftResponseStream()

        try await connection.open()
        defer { connection.close() }
        events.onConnected()
        events.onStage("已连上车机，发送 IAP BEGIN（\(firmware.count) 字节，共 \(packetCount) 包）")

        // 1. IAP BEGIN：payload = u32(大小) + 整个固件的 MD5
        var beginPayload = Data.le32(UInt32(firmware.count))
        beginPayload.append(md5(firmware))
        let begin = try await exchange(TftWiFiOta.request(command: TftWiFiOta.cmdIapBegin, index: 0, payload: beginPayload),
                                       timeout: timing.beginTimeout, stage: "TFT Wi-Fi IAP BEGIN",
                                       connection: connection, stream: &stream, events: events)
        guard begin.status == 0 else {
            throw BLEError.message("TFT Wi-Fi IAP BEGIN 被车机拒绝：\(TftWiFiOta.statusText(begin.status))")
        }
        let ack = TftBeginAck(payload: begin.payload)
        var packetIndex = ack.resumeIndex >= 0 ? ack.resumeIndex + 1 : 0
        guard packetIndex >= 0, packetIndex <= packetCount else {
            throw BLEError.message("车机给出的断点位置非法：\(ack.resumeIndex)/\(packetCount)")
        }
        events.onStage("IAP BEGIN 成功；window=\(ack.window)，resume=\(ack.resumeIndex)，共 \(packetCount) 包"
                       + (ack.resumeIndex >= 0 ? "（车机保留了上次同一固件的断点，从第 \(packetIndex + 1) 包继续）" : ""))

        // 2. IAP WRITE：一个窗口一个确认。序号字段 = 序号 % window；窗口最后一包或最后一包才应答
        var resends = 0
        while packetIndex < packetCount {
            let window = ack.window
            // 窗口按「序号字段 = 序号 % window」划分（车机在序号字段 == window-1 或最后一包时才应答）。
            // 断点续传的起点不在窗口边界上：从 101 续传时车机会在 127 处先应答一次，
            // 所以这里也先发 101…127 等这一次确认，再发下一窗。
            let windowEnd = min(packetCount - 1, packetIndex + (window - 1 - packetIndex % window))
            var batch = Data()
            for index in packetIndex...windowEnd {
                let offset = index * TftWiFiOta.packetSize
                let end = min(firmware.count, offset + TftWiFiOta.packetSize)
                let frame = TftWiFiOta.request(command: TftWiFiOta.cmdIapWrite, index: index % window,
                                               payload: firmware.slice(offset, end))
                events.onTrace("c", Hex.string(frame))
                batch.append(frame)
                if (index - packetIndex + 1) % timing.packetsPerSend == 0 || index == windowEnd {
                    try await connection.send(batch)
                    batch.removeAll(keepingCapacity: true)
                }
            }

            // 等这个窗口的确认。车机对乱序的包会连着回好几条「重传」，收到之后要等到安静再重发，
            // 否则下一次读到的还是旧的重传请求（把它当成又一次失败，重传次数很快用完）。
            var resendFrom: Int?
            var confirmed = false
            while !confirmed {
                let limit = resendFrom == nil ? timing.writeTimeout : timing.quietAfterResend
                guard let response = try await nextResponse(connection, stream: &stream, timeout: limit,
                                                            events: events) else {
                    if resendFrom != nil { break }
                    throw BLEError.message(
                        "等待车机确认第 \(windowEnd + 1)/\(packetCount) 包超时（车机没有应答，连接可能已被它断开）")
                }
                switch response.status {
                case 0:
                    confirmed = true
                    resendFrom = nil
                case 5:
                    let acked = response.payload.count >= 4
                        ? Int(Int32(bitPattern: response.payload.u32le(0)))
                        : packetIndex - 1
                    resendFrom = (acked >= -1 && acked < packetCount) ? acked + 1 : packetIndex
                default:
                    throw BLEError.message("TFT Wi-Fi IAP WRITE 失败：\(TftWiFiOta.statusText(response.status))，"
                        + "packet=\(windowEnd)")
                }
            }
            if let from = resendFrom {
                guard resends < timing.maxResends else {
                    throw BLEError.message("车机连续 \(timing.maxResends) 次要求重传，放弃（最后要从第 \(from + 1) 包重发）")
                }
                resends += 1
                events.onStage("车机要求重传（\(resends)/\(timing.maxResends)），从第 \(from + 1) 包继续")
                packetIndex = from
                continue
            }
            resends = 0
            packetIndex = windowEnd + 1
            events.onProgress(min(99, packetIndex * 100 / packetCount), packetIndex, packetCount)
        }

        // 窗口的确认都读干净再校验：不让一条迟到的旧确认冒充校验结果
        try await drain(connection, stream: &stream, events: events)

        // 3. IAP VERIFY（固件里的命令名叫 CRC）：车机对收到的全部内容算 MD5，与 BEGIN 里的一致才通过
        events.onStage(String(format: "传输完成，车机校验固件（IAP CRC 0x%08X）…", ninebotIapChecksum(firmware)))
        let verify = try await exchange(TftWiFiOta.request(command: TftWiFiOta.cmdIapCrc, index: 0,
                                                            payload: Data.le32(ninebotIapChecksum(firmware))),
                                        timeout: timing.verifyTimeout, stage: "TFT Wi-Fi 校验",
                                        connection: connection, stream: &stream, events: events)
        guard verify.status == 0 else {
            throw BLEError.message("TFT Wi-Fi 校验失败：\(TftWiFiOta.statusText(verify.status))")
        }

        // 4. IAP RESET：车机收到就关闭连接并重启安装（校验通过后它 8 秒内也会自己重启），
        //    所以这一帧发不出去也不算失败。
        events.onStage("校验通过，通知车机重启并安装…")
        let reset = TftWiFiOta.request(command: TftWiFiOta.cmdIapReset, index: 0, payload: Data())
        events.onTrace("c", Hex.string(reset))
        try? await connection.send(reset)
        try? await Task.sleep(nanoseconds: 600_000_000)
        events.onProgress(100, packetCount, packetCount)
        events.onStage("TFT Wi-Fi 写入完成；车机会自动重启并安装，期间不要断电")
    }

    /// 发一帧、等一个应答（BEGIN / VERIFY 用）。
    private static func exchange(_ frame: Data, timeout: TimeInterval, stage: String,
                                 connection: TftTcpConnection, stream: inout TftResponseStream,
                                 events: Events) async throws -> TftWireFrame {
        events.onTrace("c", Hex.string(frame))
        try await connection.send(frame)
        guard let response = try await nextResponse(connection, stream: &stream, timeout: timeout, events: events) else {
            throw BLEError.message("\(stage)：车机没有应答（连接可能已被它断开）")
        }
        return response
    }

    /// 把已经到了、但还没读的应答读掉（每一条照常记进 trace），之后 50 毫秒内没有新的就算读干净。
    /// 连接已经被车机关掉时直接返回：下一条请求发出去会报出来。
    private static func drain(_ connection: TftTcpConnection, stream: inout TftResponseStream,
                              events: Events) async throws {
        while true {
            guard case .data(let chunk) = await connection.receive(timeout: 0.05) else { return }
            stream.append(chunk)
            read: while true {
                switch stream.next() {
                case .response(let frame):
                    events.onTrace("d", Hex.string(frame.raw))
                case .invalid:
                    throw BLEError.message("车机应答的校验和不符，已停止（传输中止，不会安装）")
                case nil:
                    break read
                }
            }
        }
    }

    private static func nextResponse(_ connection: TftTcpConnection, stream: inout TftResponseStream,
                                     timeout: TimeInterval?, events: Events) async throws -> TftWireFrame? {
        while true {
            switch stream.next() {
            case .response(let frame):
                events.onTrace("d", Hex.string(frame.raw))
                return frame
            case .invalid:
                throw BLEError.message("车机应答的校验和不符，已停止（传输中止，不会安装）")
            case nil:
                break
            }
            switch await connection.receive(timeout: timeout) {
            case .data(let chunk):
                stream.append(chunk)
            case .closed(let reason):
                throw BLEError.message("车机断开了连接" + (reason.map { "（\($0)）" } ?? "")
                    + "。如果它正在重启，说明本次传输没有完成，不会安装。")
            case .timeout:
                return nil
            }
        }
    }
}
