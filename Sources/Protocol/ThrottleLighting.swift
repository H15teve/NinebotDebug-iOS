import Foundation
import SwiftUI

/// 对应上游 ThrottleLightingProtocol：DIS F2 设置存储 + F3 原始油门通道。
enum ThrottleLighting {
    static let settingsIndex = 0xF2
    static let inputsIndex = 0xF3
    static let version = 1
    static let marker = 0xA5

    static let mcuHandle = 0
    static let localHandleAD = 1
    static let vcuCanHandleAD = 2

    struct Settings {
        var enabled: Bool
        var thresholdPercent: Int
        var source: Int
        var red: Int
        var green: Int
        var blue: Int
        var releasedRaw: Int
        var fullThrottleRaw: Int

        var calibrated: Bool { releasedRaw != fullThrottleRaw }
        var color: Color { Color(red: Double(red)/255, green: Double(green)/255, blue: Double(blue)/255) }

        func validated() throws -> Settings {
            guard (0...100).contains(thresholdPercent) else { throw BLEError.message("油门阈值必须在 0 到 100% 之间") }
            guard (mcuHandle...vcuCanHandleAD).contains(source) else { throw BLEError.message("油门输入来源无效") }
            for channel in [red, green, blue] where !(0...255).contains(channel) {
                throw BLEError.message("RGB 通道必须在 0 到 255 之间")
            }
            let maximum = source == mcuHandle ? 255 : 65535
            guard (0...maximum).contains(releasedRaw), (0...maximum).contains(fullThrottleRaw) else {
                throw BLEError.message("油门校准端点超出来源范围")
            }
            if enabled && releasedRaw == fullThrottleRaw {
                throw BLEError.message("启用前必须完成有效油门端点校准")
            }
            return self
        }

        static let `default` = Settings(enabled: false, thresholdPercent: 50, source: mcuHandle,
                                        red: 255, green: 105, blue: 180,
                                        releasedRaw: 0, fullThrottleRaw: 0)
    }

    struct Inputs {
        let validMask: Int
        let mcuHandle: Int
        let localHandleAD: Int
        let vcuCanHandleAD: Int
        let vcu5vAD: Int

        func valid(for source: Int) -> Bool { (validMask & (1 << source)) != 0 }

        func value(for source: Int) -> Int {
            switch source {
            case ThrottleLighting.mcuHandle: return mcuHandle
            case ThrottleLighting.localHandleAD: return localHandleAD
            case ThrottleLighting.vcuCanHandleAD: return vcuCanHandleAD
            default: return 0
            }
        }
    }

    // MARK: - 帧

    static func readSettingsRequest() -> Data { frame(index: settingsIndex, payload: Data()) }
    static func resetSettingsRequest() -> Data { frame(index: settingsIndex, payload: Data(repeating: 0, count: 12)) }
    static func readInputsRequest() -> Data { frame(index: inputsIndex, payload: Data()) }

    static func setRequest(_ settings: Settings) -> Data {
        let payload = Data([
            UInt8(version),
            UInt8(settings.enabled ? 1 : 0),
            UInt8(settings.thresholdPercent & 0xFF),
            UInt8(settings.source & 0xFF),
            UInt8(settings.red & 0xFF),
            UInt8(settings.green & 0xFF),
            UInt8(settings.blue & 0xFF),
            UInt8(settings.releasedRaw & 0xFF),
            UInt8((settings.releasedRaw >> 8) & 0xFF),
            UInt8(settings.fullThrottleRaw & 0xFF),
            UInt8((settings.fullThrottleRaw >> 8) & 0xFF),
            UInt8(marker),
        ])
        return frame(index: settingsIndex, payload: payload)
    }

    private static func frame(index: Int, payload: Data) -> Data {
        var data = Data([0x5A, 0xA5, UInt8(payload.count & 0xFF), 0x3E, 1, 0x70, UInt8(index & 0xFF)])
        data.append(payload)
        return data
    }

    // MARK: - 解析

    static func isSettingsReply(_ value: Data) -> Bool {
        guard validHeader(value, index: settingsIndex, payloadLength: 12) else { return false }
        let enabled = value.u8(8)
        return value.u8(7) == version
            && enabled <= 1
            && value.u8(9) <= 100
            && value.u8(10) <= vcuCanHandleAD
            && value.u8(18) == marker
            && (value.u8(10) != mcuHandle || (value.u16le(14) <= 255 && value.u16le(16) <= 255))
            && (enabled == 0 || value.u16le(14) != value.u16le(16))
    }

    static func settings(from value: Data) throws -> Settings {
        guard isSettingsReply(value) else { throw BLEError.message("F2 油门设置应答格式无效") }
        return Settings(
            enabled: value.u8(8) != 0,
            thresholdPercent: value.u8(9),
            source: value.u8(10),
            red: value.u8(11),
            green: value.u8(12),
            blue: value.u8(13),
            releasedRaw: value.u16le(14),
            fullThrottleRaw: value.u16le(16)
        )
    }

    static func isInputsReply(_ value: Data) -> Bool {
        guard validHeader(value, index: inputsIndex, payloadLength: 10) else { return false }
        return value.u8(7) == version
            && value.u8(8) <= 15
            && value.u8(16) == marker
    }

    static func inputs(from value: Data) throws -> Inputs {
        guard isInputsReply(value) else { throw BLEError.message("F3 油门数据应答格式无效") }
        return Inputs(
            validMask: value.u8(8) & 15,
            mcuHandle: value.u8(9),
            localHandleAD: value.u16le(10),
            vcuCanHandleAD: value.u16le(12),
            vcu5vAD: value.u16le(14)
        )
    }

    private static func validHeader(_ value: Data, index: Int, payloadLength: Int) -> Bool {
        value.count == 7 + payloadLength
            && value.u8(0) == 0x5A
            && value.u8(1) == 0xA5
            && value.u8(2) == payloadLength
            && value.u8(3) == 1
            && value.u8(4) == 0x3E
            && value.u8(5) == 0x71
            && value.u8(6) == index
    }
}
