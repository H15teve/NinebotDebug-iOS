import Foundation

enum RideMetric: Equatable {
    case battery, speed, wheel

    init?(service: String?, characteristic: String) {
        switch (service, characteristic) {
        case ("180F", "2A19"): self = .battery
        case ("1819", "2A67"): self = .speed
        case ("1816", "2A5B"): self = .wheel
        default: return nil
        }
    }
}

struct WheelEvent: Equatable {
    var turns: UInt32
    var ticks: UInt16

    init?(_ bytes: [UInt8]) {
        guard let flags = bytes.first, flags & 1 != 0,
              bytes.count >= (flags & 2 == 0 ? 7 : 11) else { return nil }
        turns = UInt32(bytes[1]) | UInt32(bytes[2]) << 8 | UInt32(bytes[3]) << 16 | UInt32(bytes[4]) << 24
        ticks = UInt16(bytes[5]) | UInt16(bytes[6]) << 8
    }
}

/// Stores the last usable value separately from the arrival of optional or duplicate frames.
struct RideSample {
    private(set) var value: Double?
    private(set) var updated: Date?
    private(set) var message = "等待设备数据"
    private var previous: WheelEvent?
    private var baselineTime: Date?

    mutating func receive(_ data: Data, for metric: RideMetric, at now: Date = Date()) {
        let bytes = Array(data)
        switch metric {
        case .battery:
            guard bytes.count == 1, bytes[0] <= 100 else { clear("电量值无效"); return }
            record(Double(bytes[0]), at: now)
        case .speed:
            guard bytes.count >= 2 else { clear("速度数据不完整"); return }
            let flags = Int(bytes[0]) | Int(bytes[1]) << 8
            guard flags & 1 != 0 else {
                if value == nil { message = "设备尚未上报速度字段" }
                return
            }
            let sizes = [2, 3, 8, 3, 2, 1, 7]
            let minimum = sizes.enumerated().reduce(2) {
                $0 + ((flags & (1 << $1.offset)) == 0 ? 0 : $1.element)
            }
            guard bytes.count >= minimum else { clear("速度数据不完整"); return }
            let raw = UInt16(bytes[2]) | UInt16(bytes[3]) << 8
            record(Double(raw) * 0.036, at: now)
        case .wheel:
            guard let first = bytes.first else { clear("轮速数据不完整"); return }
            guard first & 1 != 0 else {
                if value == nil { message = "设备尚未上报车轮转数" }
                return
            }
            guard let next = WheelEvent(bytes) else { clear("轮速数据不完整"); return }
            // Repeated CSC notifications can carry the same event while stationary.
            if next == previous { return }
            let last = previous
            let lastSeen = baselineTime
            previous = next
            baselineTime = now
            guard let last, let lastSeen, (0..<64).contains(now.timeIntervalSince(lastSeen)),
                  next.turns > last.turns else { clear("等待下一次车轮转动"); return }
            let ticks = next.ticks &- last.ticks
            guard ticks > 0 else { clear("等待有效的轮转间隔"); return }
            record(Double(next.turns - last.turns) * 1024 / Double(ticks), at: now)
        }
    }

    func displayedValue(for metric: RideMetric, wheelMM: Int?, at now: Date) -> Double? {
        guard let updated, let value else { return nil }
        if metric != .battery, now.timeIntervalSince(updated) >= 6 { return nil }
        if metric == .wheel {
            guard let wheelMM, (100...5000).contains(wheelMM) else { return nil }
            return value * Double(wheelMM) * 0.0036
        }
        return value
    }

    private mutating func clear(_ hint: String) {
        value = nil
        updated = nil
        message = hint
    }

    private mutating func record(_ number: Double, at date: Date) {
        value = number
        updated = date
        message = ""
    }
}
