import Foundation

enum Mz3SpeedDisplay: Int {
    case limited = 0x5A00
    case actual = 0x5A01

    static let register = 0xFE

    var payload: Data {
        Data([UInt8(truncatingIfNeeded: rawValue), UInt8(rawValue >> 8)])
    }

    static func isSupportedSerial(_ serial: String) -> Bool {
        ["4LDA", "4LDB"].contains(String(serial.prefix(4)).uppercased())
    }

    static func isReadReply(_ frame: Data) -> Bool {
        frame.count == 9 && frame.u8(2) == 2
            && matchesHeader(frame, command: 0x04)
            && frame.u8(6) == register
    }

    static func isWriteAck(_ frame: Data) -> Bool {
        guard frame.count >= 7, matchesHeader(frame, command: 0x05) else { return false }
        if frame.u8(6) == register { return true }
        if frame.count >= 8 { return frame.u8(6) == 0 && frame.u8(7) == register }
        return frame.u8(6) == 0
    }

    static func state(from frame: Data) -> Self? {
        guard isReadReply(frame) else { return nil }
        return Self(rawValue: frame.u16le(7))
    }

    private static func matchesHeader(_ frame: Data, command: Int) -> Bool {
        frame.u8(0) == 0x5A && frame.u8(1) == 0xA5
            && frame.u8(3) == 0x01 && frame.u8(4) == 0x3E && frame.u8(5) == command
    }
}
