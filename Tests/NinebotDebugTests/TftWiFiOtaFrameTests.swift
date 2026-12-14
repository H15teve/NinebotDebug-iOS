import XCTest
@testable import NinebotDebug

/// 帧格式：与 scripts/wifi_ota_reference.py（安卓 TftWifiOtaClient.java 的逐行移植）给出的向量比对。
final class TftWiFiOtaFrameTests: XCTestCase {
    private var vectors: [String: String] { Reference.fixture.vectors }

    private func requestHex(_ command: Int, _ index: Int, _ payload: Data) -> String {
        Hex.string(TftWiFiOta.request(command: command, index: index, payload: payload)).lowercased()
    }

    private static let text = Data("1234567890".utf8)

    func testRequestFramesMatchTheAndroidImplementation() {
        var begin = Data.le32(4_116_336)
        begin.append(md5(Self.text))
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapBegin, 0, begin), vectors["begin"])
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapWrite, 0, Data((0..<128).map { UInt8($0) })),
                       vectors["write_index_0"])
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapWrite, 7, Data(repeating: 0xFF, count: 128)),
                       vectors["write_index_7"])
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapCrc, 0, Data.le32(ninebotIapChecksum(Self.text))),
                       vectors["crc"])
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapReset, 0, Data()), vectors["reset"])
    }

    func testIapChecksumMatchesTheAndroidImplementation() {
        XCTAssertEqual(String(format: "%08x", ninebotIapChecksum(Self.text)), vectors["crc_1234567890"])
        XCTAssertEqual(String(format: "%08x", ninebotIapChecksum(Data())), vectors["crc_empty"])
        // 手算：'1'…'9' + '0' = 49+…+57+48 = 525 = 0x20D，取反 = 0xFFFFDF2
        XCTAssertEqual(ninebotIapChecksum(Self.text), 0xFFFF_FDF2)
    }

    /// 手抄的几条：万一参考实现和 fixtures 一起被改坏，这里还能拦住。
    func testHandCopiedVectors() {
        XCTAssertEqual(vectors["reset"], "5aa5003e230a0094ff")
        XCTAssertEqual(vectors["begin_ok_reply"], "5aa507233e0b00038000ffffffff0dfb")
        XCTAssertEqual(vectors["ack_127"], "5aa504233e0b007f00000010ff")
        XCTAssertEqual(vectors["resend_from_4"], "5aa504233e0b050400000086ff")
        XCTAssertEqual(requestHex(TftWiFiOta.cmdIapReset, 0, Data()), "5aa5003e230a0094ff")
    }

    private func parse(_ hex: String) throws -> TftWireFrame {
        var stream = TftResponseStream()
        stream.append(Hex.data(hex))
        guard case .response(let frame)? = stream.next() else {
            XCTFail("not parsed as a response: \(hex)")
            throw BLEError.message("not a response")
        }
        return frame
    }

    func testResponseFrames() throws {
        let ok = try parse(vectors["begin_ok_reply"]!)
        XCTAssertEqual(ok.source, 0x23)
        XCTAssertEqual(ok.destination, 0x3E)
        XCTAssertEqual(ok.command, 0x0B)
        XCTAssertEqual(ok.status, 0)
        XCTAssertEqual(TftBeginAck(payload: ok.payload), TftBeginAck(window: 128, resumeIndex: -1))

        let resumed = try parse(vectors["begin_ok_resume_199"]!)
        XCTAssertEqual(TftBeginAck(payload: resumed.payload), TftBeginAck(window: 64, resumeIndex: 199))

        XCTAssertEqual(try parse(vectors["ack_127"]!).payload, Data.le32(127))
        let resend = try parse(vectors["resend_from_4"]!)
        XCTAssertEqual(resend.status, 5)
        XCTAssertEqual(resend.payload, Data.le32(4))
        XCTAssertEqual(try parse(vectors["verify_fail"]!).status, 8)
        XCTAssertEqual(try parse(vectors["speed_too_fast"]!).status, 9)
        XCTAssertEqual(try parse(vectors["too_large"]!).status, 1)
    }

    func testBeginAckFallsBackToTheDefaultWindow() {
        XCTAssertEqual(TftBeginAck(payload: Data()), TftBeginAck(window: 128, resumeIndex: -1))
        XCTAssertEqual(TftBeginAck(payload: Data([3, 0, 0])), TftBeginAck(window: 128, resumeIndex: -1))
        XCTAssertEqual(TftBeginAck(payload: Data([3, 0xFF, 0x01])), TftBeginAck(window: 128, resumeIndex: -1))
        XCTAssertEqual(TftBeginAck(payload: Data([3, 0xFF, 0x00, 0, 0, 0, 0])), TftBeginAck(window: 255, resumeIndex: 0))
        // resume = 0xFFFFFFFF：没有断点（安卓版按有符号数读，负数 = 从头传）
        XCTAssertEqual(TftBeginAck(payload: Data([3, 8, 0, 0xFF, 0xFF, 0xFF, 0xFF])),
                       TftBeginAck(window: 8, resumeIndex: -1))
    }

    func testResponseStreamHandlesGarbageFragmentedAndForeignFrames() throws {
        let first = Hex.data(vectors["ack_127"]!)
        let second = Hex.data(vectors["begin_ok_reply"]!)
        // 一帧来自别的板子（校验和是对的，但不是 0x23 → 手机）：应当被跳过
        var foreign: [UInt8] = [0x5A, 0xA5, 0x00, 0x04, 0x3E, 0x0B, 0x00]
        let sum = (~(0x00 + 0x04 + 0x3E + 0x0B + 0x00)) & 0xFFFF
        foreign.append(contentsOf: [UInt8(sum & 0xFF), UInt8(sum >> 8)])
        XCTAssertTrue(TftWireFrame(Data(foreign)) != nil, "the foreign frame must itself be valid")

        // 开头是无关字节。注意它们不能以 5A A5 结尾紧贴真帧：那样会像一个不完整的帧头，
        // 流会留着它等更多数据（车机和安卓版的解析也是这样）。
        var wire = Data([0x00, 0x5A, 0x11, 0x5A, 0x33])
        wire.append(first)
        wire.append(contentsOf: foreign)
        wire.append(second.prefix(4))
        var stream = TftResponseStream()
        stream.append(wire)
        guard case .response(let frame)? = stream.next() else { return XCTFail("first frame missing") }
        XCTAssertEqual(frame.raw, first)
        XCTAssertNil(stream.next(), "the second frame is incomplete")
        stream.append(second.dropFirst(4).dropLast(2))
        XCTAssertNil(stream.next(), "still missing the checksum")
        stream.append(second.suffix(2))
        guard case .response(let last)? = stream.next() else { return XCTFail("second frame missing") }
        XCTAssertEqual(last.raw, second)
        XCTAssertNil(stream.next())
    }

    func testResponseStreamReportsABadChecksum() {
        var bytes = [UInt8](Hex.data(vectors["ack_127"]!))
        bytes[9] ^= 0x01
        var stream = TftResponseStream()
        stream.append(Data(bytes))
        var outcome: TftResponseStream.Outcome?
        if let first = stream.next() { outcome = first }
        XCTAssertEqual(outcome, .invalid)
    }

    func testResponseStreamIgnoresTftReplyAddressedToAnotherModule() {
        var frame: [UInt8] = [0x5A, 0xA5, 0, 0x23, 0x01, 0x0B, 0]
        let checksum = ReferenceChecksum.of(frame, from: 2, to: frame.count)
        frame.append(contentsOf: [UInt8(checksum & 0xFF), UInt8(checksum >> 8)])
        XCTAssertNotNil(TftWireFrame(Data(frame)))
        var stream = TftResponseStream()
        stream.append(Data(frame))
        XCTAssertNil(stream.next())
    }

    func testWireFrameValidation() {
        let good = Hex.data(vectors["reset"]!)
        XCTAssertNotNil(TftWireFrame(good))
        XCTAssertNil(TftWireFrame(good.dropLast()), "truncated")
        var long = [UInt8](good)
        long.append(0x00)
        XCTAssertNil(TftWireFrame(Data(long)), "trailing byte")
        var badMagic = [UInt8](good)
        badMagic[1] = 0x5A
        XCTAssertNil(TftWireFrame(Data(badMagic)))
        var tooLong = [UInt8](good)
        tooLong[2] = 0x81
        XCTAssertNil(TftWireFrame(Data(tooLong)), "com_proto_header_check only accepts len <= 0x80")
    }

    func testStatusTextNamesEveryStatusTheDashCanSend() {
        for status in [1, 3, 4, 5, 7, 8, 9, 11] {
            XCTAssertFalse(TftWiFiOta.statusText(status).contains("status=\(status)"), "status \(status) has no explanation")
        }
        XCTAssertTrue(TftWiFiOta.statusText(42).contains("status=42"))
    }
}
