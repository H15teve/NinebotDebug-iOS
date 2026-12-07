import Foundation
import SwiftUI

/// 对应上游 LightingProtocol：DIS v601 独立的 P 档灯 / 行车灯设置（索引 F1）。
enum LightingProtocol {
    static let boardId = 0x01
    static let btId = 0x3E
    static let command = 0x70
    static let ackCommand = 0x71
    static let index = 0xF1
    static let marker = 0xA5
    static let version = 2

    static let parking = 0
    static let running = 1

    static let solid = 0
    static let strobe = 1
    static let breathing = 2

    struct State: Equatable {
        var zone: Int
        var mode: Int
        var red: Int
        var green: Int
        var blue: Int

        var color: Color { Color(red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }
    }

    struct Settings {
        var parking: State
        var running: State

        func state(_ zone: Int) -> State { zone == LightingProtocol.parking ? parking : running }
        func with(_ replacement: State) -> Settings {
            replacement.zone == LightingProtocol.parking
                ? Settings(parking: replacement, running: running)
                : Settings(parking: parking, running: replacement)
        }
    }

    static func defaultState(_ zone: Int) -> State {
        zone == parking
            ? State(zone: zone, mode: breathing, red: 255, green: 105, blue: 180)
            : State(zone: zone, mode: solid, red: 135, green: 206, blue: 250)
    }

    static var defaults: Settings {
        Settings(parking: defaultState(parking), running: defaultState(running))
    }

    static func setRequest(_ settings: Settings) -> Data {
        let p = settings.parking
        let r = settings.running
        return frame([
            UInt8(version),
            UInt8(p.mode), UInt8(p.red), UInt8(p.green), UInt8(p.blue),
            UInt8(r.mode), UInt8(r.red), UInt8(r.green), UInt8(r.blue),
            UInt8(marker),
        ])
    }

    static func readRequest() -> Data { frame([]) }
    static func resetRequest() -> Data { frame([UInt8](repeating: 0, count: 10)) }

    static func isReply(_ value: Data) -> Bool {
        value.count == 17
            && value.u8(0) == 0x5A && value.u8(1) == 0xA5
            && value.u8(2) == 10
            && value.u8(3) == boardId && value.u8(4) == btId
            && value.u8(5) == ackCommand && value.u8(6) == index
            && value.u8(7) == version
            && value.u8(8) <= breathing && value.u8(12) <= breathing
            && value.u8(16) == marker
    }

    static func settings(from value: Data) throws -> Settings {
        guard isReply(value) else { throw BLEError.message("灯效应答格式或版本无效") }
        return Settings(
            parking: State(zone: parking, mode: value.u8(8), red: value.u8(9), green: value.u8(10), blue: value.u8(11)),
            running: State(zone: running, mode: value.u8(12), red: value.u8(13), green: value.u8(14), blue: value.u8(15))
        )
    }

    static func zoneName(_ zone: Int) -> String { zone == parking ? "P 档灯" : "行车灯" }
    static func modeName(_ mode: Int) -> String { ["单色", "爆闪", "呼吸"][max(0, min(2, mode))] }

    static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), UInt8(btId), UInt8(boardId), UInt8(command), UInt8(index)] + payload)
    }
}

/// 对应上游 PBreathProtocol：P 档呼吸灯颜色（索引 F0）。
enum PBreathe {
    static let index = 0xF0
    static let defaultRed = 0xFF
    static let defaultGreen = 0x69
    static let defaultBlue = 0xB4

    static func setRequest(red: Int, green: Int, blue: Int) -> Data {
        frame([UInt8(red & 0xFF), UInt8(green & 0xFF), UInt8(blue & 0xFF), 0xA5])
    }

    static func resetRequest() -> Data { frame([0, 0, 0, 0]) }
    static func readRequest() -> Data { frame([]) }

    static func isReply(_ value: Data) -> Bool {
        value.count == 11
            && value.u8(0) == 0x5A && value.u8(1) == 0xA5 && value.u8(2) == 4
            && value.u8(3) == LightingProtocol.boardId && value.u8(4) == LightingProtocol.btId
            && value.u8(5) == LightingProtocol.ackCommand && value.u8(6) == index
            && value.u8(10) == 0xA5
    }

    static func color(from value: Data) throws -> (Int, Int, Int) {
        guard isReply(value) else { throw BLEError.message("P 档呼吸灯应答格式无效") }
        return (value.u8(7), value.u8(8), value.u8(9))
    }

    private static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), UInt8(LightingProtocol.btId),
              UInt8(LightingProtocol.boardId), UInt8(LightingProtocol.command), UInt8(index)] + payload)
    }
}

/// 对应上游 PowerDiagnosticProtocol：只读 F4 功率快照。
enum PowerDiagnostic {
    static let index = 0xF4
    static let normalizedValid = 1
    static let rawValid = 2
    static let divisorValid = 4

    struct Sample {
        let status: Int
        let normalized: Int
        let raw: Int
        let divisor: Int
        let tick: Int64

        var hasNormalized: Bool { status & PowerDiagnostic.normalizedValid != 0 }
        var hasRaw: Bool { status & PowerDiagnostic.rawValid != 0 }
        var hasDivisor: Bool { status & PowerDiagnostic.divisorValid != 0 }
    }

    static func readRequest() -> Data {
        Data([0x5A, 0xA5, 0, 0x3E, 1, 0x70, UInt8(index)])
    }

    static func isReply(_ value: Data) -> Bool {
        guard value.count == 20,
              value.u8(0) == 0x5A, value.u8(1) == 0xA5, value.u8(2) == 13,
              value.u8(3) == 1, value.u8(4) == 0x3E, value.u8(5) == 0x71, value.u8(6) == index,
              value.u8(7) == 1, value.u8(19) == 0xA5 else { return false }
        let flags = value.u8(8)
        if flags & ~7 != 0 { return false }
        if flags & normalizedValid == 0 { return true }
        return flags & (rawValid | divisorValid) == (rawValid | divisorValid) && signed16(value, 13) > 0
    }

    static func sample(from value: Data) throws -> Sample {
        guard isReply(value) else { throw BLEError.message("F4 功率应答格式无效") }
        let tick = Int64(value.u8(15)) | (Int64(value.u8(16)) << 8)
            | (Int64(value.u8(17)) << 16) | (Int64(value.u8(18)) << 24)
        return Sample(status: value.u8(8), normalized: signed16(value, 9),
                      raw: signed16(value, 11), divisor: signed16(value, 13), tick: tick)
    }

    private static func signed16(_ value: Data, _ offset: Int) -> Int {
        Int(Int16(bitPattern: UInt16(value.u8(offset) | (value.u8(offset + 1) << 8))))
    }
}

/// 对应上游 PowerPeakProtocol：F5 上电以来的正向原始峰值 + 独立行车灯规则。
enum PowerPeak {
    static let index = 0xF5
    static let rawValid = 1, peakValid = 2, thresholdMet = 4, sampled = 8

    struct Settings {
        var enabled: Bool
        var thresholdPercent: Int
        var red: Int
        var green: Int
        var blue: Int

        var color: Color { Color(red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }
        static let `default` = Settings(enabled: false, thresholdPercent: 50, red: 255, green: 105, blue: 180)
    }

    struct Snapshot {
        let settings: Settings
        let flags: Int
        let raw: Int
        let peak: Int
        let percent: Int
        let tick: Int64

        var hasRaw: Bool { flags & PowerPeak.rawValid != 0 }
        var hasPeak: Bool { flags & PowerPeak.peakValid != 0 }
        var isSampled: Bool { flags & PowerPeak.sampled != 0 }
        var isThresholdMet: Bool { flags & PowerPeak.thresholdMet != 0 }
        var hasPercent: Bool { hasRaw && hasPeak && raw >= 0 }
    }

    static func readRequest() -> Data { frame([]) }
    static func clearPeakRequest() -> Data { frame([UInt8](repeating: 0, count: 8)) }

    static func setRequest(_ value: Settings) throws -> Data {
        guard (0...100).contains(value.thresholdPercent) else { throw BLEError.message("阈值须为 0 到 100") }
        for channel in [value.red, value.green, value.blue] where !(0...255).contains(channel) {
            throw BLEError.message("颜色须为 0 到 255")
        }
        return frame([1, value.enabled ? 1 : 0, UInt8(value.thresholdPercent),
                      UInt8(value.red), UInt8(value.green), UInt8(value.blue), 0, 0xA5])
    }

    static func isReply(_ value: Data) -> Bool {
        guard value.count == 24,
              value.u8(0) == 0x5A, value.u8(1) == 0xA5, value.u8(2) == 17,
              value.u8(3) == 1, value.u8(4) == 0x3E, value.u8(5) == 0x71, value.u8(6) == index,
              value.u8(7) == 1, value.u8(8) <= 1, value.u8(9) <= 100,
              value.u8(13) & ~15 == 0, value.u8(18) <= 100, value.u8(23) == 0xA5 else { return false }
        let flags = value.u8(13)
        let raw = signed16(value, 14)
        let peak = unsigned16(value, 16)
        let percent = value.u8(18)
        if (flags & peakValid != 0) != (peak > 0) || peak > 32767 { return false }
        if flags & sampled == 0 && (flags != 0 || raw != 0 || peak != 0 || percent != 0 || uint32(value, 19) != 0) {
            return false
        }
        if flags & rawValid == 0 && raw != 0 { return false }
        if flags & rawValid != 0 && raw > peak { return false }
        let expected = (flags & rawValid != 0 && raw > 0 && peak > 0) ? raw * 100 / peak : 0
        if percent != expected { return false }
        let met = value.u8(8) == 1 && flags & rawValid != 0 && raw > 0 && peak > 0
            && raw * 100 > value.u8(9) * peak
        return (flags & thresholdMet != 0) == met
    }

    static func snapshot(from value: Data) throws -> Snapshot {
        guard isReply(value) else { throw BLEError.message("F5 功率峰值回执格式无效") }
        let settings = Settings(enabled: value.u8(8) == 1, thresholdPercent: value.u8(9),
                                red: value.u8(10), green: value.u8(11), blue: value.u8(12))
        return Snapshot(settings: settings, flags: value.u8(13),
                        raw: signed16(value, 14), peak: unsigned16(value, 16),
                        percent: value.u8(18), tick: Int64(uint32(value, 19)))
    }

    private static func frame(_ payload: [UInt8]) -> Data {
        Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), 0x3E, 1, 0x70, UInt8(index)] + payload)
    }

    private static func unsigned16(_ value: Data, _ offset: Int) -> Int {
        value.u8(offset) | (value.u8(offset + 1) << 8)
    }

    private static func signed16(_ value: Data, _ offset: Int) -> Int {
        Int(Int16(bitPattern: UInt16(unsigned16(value, offset))))
    }

    private static func uint32(_ value: Data, _ offset: Int) -> Int64 {
        Int64(value.u8(offset)) | (Int64(value.u8(offset + 1)) << 8)
            | (Int64(value.u8(offset + 2)) << 16) | (Int64(value.u8(offset + 3)) << 24)
    }
}
