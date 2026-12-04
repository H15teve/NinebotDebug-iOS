import Foundation

@main
struct RideTelemetryCheck {
    static func main() {
        let start = Date(timeIntervalSince1970: 12345)
        var sample = RideSample()
        sample.receive(Data([86]), for: .battery, at: start)
        precondition(sample.displayedValue(for: .battery, wheelMM: nil, at: start.addingTimeInterval(600)) == 86)
        for bytes in [[], [101], [255], [10, 20]] as [[UInt8]] {
            sample.receive(Data(bytes), for: .battery, at: start)
            precondition(sample.value == nil)
        }
        for byte in [0, 100] as [UInt8] {
            sample.receive(Data([byte]), for: .battery, at: start)
            precondition(sample.value == Double(byte))
        }
        sample = RideSample()
        sample.receive(Data([1, 0, 0xf4, 1]), for: .speed, at: start)
        precondition(abs(sample.value! - 18) < 0.00001)
        sample.receive(Data([2, 0, 1, 0, 0]), for: .speed, at: start.addingTimeInterval(3))
        precondition(sample.updated == start)
        precondition(sample.displayedValue(for: .speed, wheelMM: nil, at: start.addingTimeInterval(6)) == nil)
        sample.receive(Data([3, 0, 0, 0]), for: .speed, at: start)
        precondition(sample.value == nil)
        sample.receive(Data([1, 0, 0, 0]), for: .speed, at: start)
        precondition(sample.value == 0)
        sample = RideSample()
        let first = Data([1, 10, 0, 0, 0, 0, 254])
        let second = Data([1, 11, 0, 0, 0, 0, 2])
        sample.receive(first, for: .wheel, at: start)
        precondition(sample.value == nil)
        let next = start.addingTimeInterval(1)
        sample.receive(second, for: .wheel, at: next)
        precondition(sample.displayedValue(for: .wheel, wheelMM: nil, at: next) == nil)
        precondition(abs(sample.displayedValue(for: .wheel, wheelMM: 1600, at: next)! - 5.76) < 0.00001)
        sample.receive(second, for: .wheel, at: start.addingTimeInterval(5))
        precondition(sample.updated == next)
        sample.receive(Data([1, 12, 0, 0, 0, 0, 4]), for: .wheel, at: start.addingTimeInterval(80))
        precondition(sample.value == nil)
        sample.receive(first, for: .wheel, at: start.addingTimeInterval(81))
        precondition(sample.value == nil)
        sample.receive(Data([3, 1, 2]), for: .wheel, at: start)
        precondition(sample.value == nil)
        precondition(RideMetric(service: "180F", characteristic: "2A19") == .battery)
        precondition(RideMetric(service: "180A", characteristic: "2A19") == nil)
        precondition(RideMetric(service: "1816", characteristic: "2A5B") == .wheel)
        precondition(RideMetric(service: "1819", characteristic: "2A67") == .speed)
        print("Ride telemetry checks passed")
    }
}
