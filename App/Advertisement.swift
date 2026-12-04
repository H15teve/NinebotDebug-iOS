import Foundation
import CoreBluetooth

extension Data {
    var hexBytes: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}

func serviceName(_ uuid: String) -> String? {
    switch uuid.uppercased() {
    case "6E400001-B5A3-F393-E0A9-E50E24DCCA9E": return "Nordic UART"
    case "180A": return "设备信息"
    case "1819": return "定位与导航"
    case "1816": return "车速与踏频"
    case "180F": return "电池服务"
    default: return nil
    }
}

struct NearbyDevice: Identifiable {
    let id: UUID
    var name = ""
    var rssi: Int?
    var lastSeen = Date()
    var manufacturer: Data?
    var serviceData: [String: Data] = [:]
    var advertisedServices: Set<String> = []
    var connectable: Bool?

    var displayName: String { name.isEmpty ? "未命名设备" : name }

    var ninebotModel: String? { NinebotCatalog.model(for: name) }

    mutating func update(_ adv: [String: Any], fallbackName: String?, signal: Int) {
        if let value = adv[CBAdvertisementDataLocalNameKey] as? String, !value.isEmpty {
            name = value
        } else if name.isEmpty, let fallbackName {
            name = fallbackName
        }
        rssi = signal == 127 ? nil : signal
        lastSeen = Date()
        if let data = adv[CBAdvertisementDataManufacturerDataKey] as? Data {
            manufacturer = data
        }
        if let data = adv[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data] {
            for (key, value) in data { serviceData[key.uuidString] = value }
        }
        for key in [CBAdvertisementDataServiceUUIDsKey, CBAdvertisementDataOverflowServiceUUIDsKey] {
            if let uuids = adv[key] as? [CBUUID] {
                advertisedServices.formUnion(uuids.map { $0.uuidString })
            }
        }
        if let value = adv[CBAdvertisementDataIsConnectable] as? NSNumber {
            connectable = value.boolValue
        }
    }

    func matches(_ query: String) -> Bool {
        let fields = [displayName, id.uuidString, ninebotModel ?? ""] + advertisedServices.sorted() + serviceData.keys.sorted()
        return query.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(query) }
    }
}
