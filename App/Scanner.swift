import CoreBluetooth
import Combine
import Foundation

private let infoFields = [
    "2A29": "制造商", "2A24": "型号", "2A26": "固件版本",
    "2A27": "硬件版本", "2A28": "软件版本"
]

struct Field: Identifiable {
    let characteristic: CBCharacteristic
    var id: ObjectIdentifier { ObjectIdentifier(characteristic) }

    var metric: RideMetric? {
        RideMetric(service: characteristic.service?.uuid.uuidString, characteristic: characteristic.uuid.uuidString)
    }

    var label: String? {
        switch characteristic.service?.uuid.uuidString {
        case "180A": return infoFields[characteristic.uuid.uuidString]
        case "180F" where characteristic.uuid.uuidString == "2A19": return "电量"
        case "1819" where metric == .speed: return "定位与速度"
        case "1816" where metric == .wheel: return "车轮转速与踏频"
        default: return nil
        }
    }

    func display(_ data: Data) -> String? {
        if characteristic.service?.uuid.uuidString == "180F", data.count == 1,
           let level = data.first, level <= 100 { return "\(level)%" }
        guard characteristic.service?.uuid.uuidString == "180A" else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters)
    }
}

struct ServiceSection: Identifiable {
    let service: CBService
    var id: ObjectIdentifier { ObjectIdentifier(service) }
    var fields: [Field] { (service.characteristics ?? []).map(Field.init) }
}

final class Scanner: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var ninebotStatus = ""
    @Published private(set) var ninebotLog: [String] = []
    private(set) var ninebotSessionID: UUID?
    var ninebotLogText: String { ninebotLog.joined(separator: "\n") }

    private func reportNinebot(_ message: String) {
        ninebotStatus = message
        let time = Date.now.formatted(date: .omitted, time: .standard)
        ninebotLog.append("\(time)  \(message)")
        if ninebotLog.count > 200 { ninebotLog.removeFirst(ninebotLog.count - 200) }
    }
    @Published private(set) var ninebotAuthenticated = false
    @Published private(set) var ninebotFlashing = false
    var ninebotAuthenticatedModel: String? { ninebotSession?.authenticatedModel }
    private var ninebotSession: NinebotSession?
    private var outbound = Data()
    private var writingWithResponse = false

    private func uart(_ uuid: CBUUID) -> CBCharacteristic? {
        sections.first { $0.service.uuid == NinebotSession.service }?.fields
            .first { $0.characteristic.uuid == uuid }?.characteristic
    }

    var canStartNinebotSession: Bool {
        connected && uart(NinebotSession.tx) != nil && uart(NinebotSession.rx) != nil
            && ninebotSession == nil
    }

    func startNinebotSession() {
        guard canStartNinebotSession, let id = activeID, let peripheral = peripherals[id],
              let name = devices[id]?.name, let receive = uart(NinebotSession.rx) else { return }
        ninebotSession = NinebotSession(name: name, send: { [weak self] data in
            guard let self, self.connected, self.outbound.count + data.count <= 8192 else {
                throw NinebotSession.IAPError.message("蓝牙连接已断开或发送队列已满")
            }
            self.outbound.append(data)
            self.pumpNinebotWrites()
        }, writeDrained: { [weak self] in
            guard let self else { return false }
            return self.connected && self.outbound.isEmpty && !self.writingWithResponse
        }, report: { [weak self] message in
            guard let self else { return }
            self.reportNinebot(message)
            self.ninebotAuthenticated = self.ninebotSession?.phase == .ready
            if self.ninebotSession?.phase == .idle { self.outbound.removeAll() }
        })
        guard let ninebotSession else {
            ninebotStatus = "设备没有提供蓝牙广播名称"
            return
        }
        ninebotSessionID = UUID()
        if receive.isNotifying {
            ninebotSession.begin()
        } else {
            reportNinebot("正在订阅九号蓝牙通知…")
            peripheral.setNotifyValue(true, for: receive)
        }
    }

    func setNinebotLights(_ first: Data, _ second: Data) {
        guard ninebotAuthenticatedModel == "MzMIX 2024", !ninebotFlashing else { return }
        ninebotSession?.setLights(first, second)
    }

    @MainActor func flashNinebotFirmware(_ data: Data, match: KnownFirmware) async {
        guard let session = ninebotSession, !ninebotFlashing else { return }
        ninebotFlashing = true
        defer { ninebotFlashing = false }
        await session.flashKnownFirmware(data, match: match)
    }

    private func pumpNinebotWrites() {
        guard !writingWithResponse, let id = activeID, let device = peripherals[id],
              let tx = uart(NinebotSession.tx) else { return }
        let type: CBCharacteristicWriteType = tx.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        guard type == .withoutResponse || tx.properties.contains(.write) else {
            ninebotSession?.fail("设备没有可写的九号蓝牙通道")
            return
        }
        let maximum = min(20, device.maximumWriteValueLength(for: type))
        guard maximum > 0 else { return }
        while !outbound.isEmpty && (type == .withResponse || device.canSendWriteWithoutResponse) {
            let chunk = Data(outbound.prefix(maximum))
            outbound.removeFirst(chunk.count)
            writingWithResponse = type == .withResponse
            device.writeValue(chunk, for: tx, type: type)
            if writingWithResponse { return }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral.identifier == activeID { pumpNinebotWrites() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral.identifier == activeID, characteristic === uart(NinebotSession.tx) else { return }
        writingWithResponse = false
        if let error {
            outbound.removeAll()
            ninebotSession?.fail(error.localizedDescription)
        } else {
            pumpNinebotWrites()
        }
    }

    @Published var query = ""
    @Published private(set) var devices: [UUID: NearbyDevice] = [:]
    @Published private(set) var order: [UUID] = []
    @Published private(set) var systemConnectedIDs: [UUID] = []
    @Published private(set) var scanning = false
    @Published private(set) var state: CBManagerState = .unknown
    @Published private(set) var status = "尚未扫描"
    @Published private(set) var activeID: UUID?
    @Published private(set) var connected = false
    @Published private(set) var detailStatus = ""
    @Published private(set) var sections: [ServiceSection] = []
    @Published private(set) var values: [ObjectIdentifier: Data] = [:]
    @Published private(set) var errors: [ObjectIdentifier: String] = [:]
    @Published private(set) var pending: Set<ObjectIdentifier> = []

    @Published private(set) var samples: [ObjectIdentifier: RideSample] = [:]
    @Published private(set) var notifyErrors: [ObjectIdentifier: String] = [:]
    @Published private(set) var discoveredServices: Set<ObjectIdentifier> = []
    @Published private(set) var receivedServiceList = false
    @Published var wheelText = "" {
        didSet {
            if let id = activeID {
                UserDefaults.standard.set(wheelText, forKey: "wheelMM." + id.uuidString)
            }
        }
    }

    var discoveryComplete: Bool {
        receivedServiceList && sections.allSatisfy { discoveredServices.contains($0.id) }
    }

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantsScan = false
    private var timeout: DispatchWorkItem?

    func start() {
        wantsScan = true
        if central == nil {
            status = "正在检查蓝牙权限…"
            central = CBCentralManager(delegate: self, queue: .main)
        } else if state == .poweredOn { scan() }
    }

    func refreshSystemConnectedDevices() {
        guard let central, central.state == .poweredOn else { return }
        let connectedPeripherals = central.retrieveConnectedPeripherals(withServices: [NinebotSession.service])
        for peripheral in connectedPeripherals {
            let id = peripheral.identifier
            if id != activeID { peripherals[id] = peripheral }
            var device = devices[id] ?? NearbyDevice(id: id)
            if device.name.isEmpty, let name = peripheral.name { device.name = name }
            devices[id] = device
        }
        systemConnectedIDs = connectedPeripherals.map(\.identifier)
    }

    private func scan() {
        guard let central, central.state == .poweredOn, wantsScan, !scanning else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanning = true
        status = "正在扫描"
    }

    func stop() {
        wantsScan = false
        if scanning {
            central?.stopScan()
            scanning = false
            status = "扫描已暂停"
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        state = central.state
        if state == .poweredOn {
            status = "蓝牙已就绪"
            refreshSystemConnectedDevices()
            if wantsScan { scan() }
            return
        }
        scanning = false
        clearConnection()
        peripherals.removeAll()
        devices.removeAll()
        order.removeAll()
        systemConnectedIDs.removeAll()
        switch state {
        case .unauthorized: status = "请在系统设置中允许蓝牙访问"
        case .poweredOff: status = "请在系统设置中打开蓝牙"
        case .unsupported: status = "此设备不支持蓝牙扫描"
        case .resetting: status = "蓝牙正在重置"
        default: status = "正在检查蓝牙状态…"
        }
        detailStatus = status
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let id = peripheral.identifier
        if devices[id]?.rssi == nil, !order.contains(id) { order.append(id) }
        peripherals[id] = peripheral
        var item = devices[id] ?? NearbyDevice(id: id)
        item.update(advertisementData, fallbackName: peripheral.name, signal: RSSI.intValue)
        devices[id] = item
    }

    func connect(_ id: UUID) {
        guard activeID == nil, let peripheral = peripherals[id], state == .poweredOn else { return }
        guard peripheral.state == .disconnected || peripheral.state == .connected else {
            detailStatus = "连接状态正在更新，请稍后重试"
            return
        }
        stop()
        clearConnection()
        activeID = id
        wheelText = UserDefaults.standard.string(forKey: "wheelMM." + id.uuidString) ?? ""
        detailStatus = "正在连接…"
        peripheral.delegate = self
        central?.connect(peripheral)
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, self.activeID == id, !self.connected else { return }
            self.disconnect()
            self.detailStatus = "连接超时，请确认设备在附近并可连接。"
        }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: deadline)
    }

    func disconnect() {
        if let id = activeID, let peripheral = peripherals[id], central?.state == .poweredOn {
            central?.cancelPeripheralConnection(peripheral)
        }
        clearConnection()
        detailStatus = ""
    }

    private func clearConnection() {
        ninebotSession?.disconnected()
        ninebotSessionID = nil
        ninebotSession = nil
        ninebotAuthenticated = false
        ninebotStatus = ""
        outbound.removeAll()
        writingWithResponse = false
        timeout?.cancel()
        timeout = nil
        activeID = nil
        connected = false
        clearServices()
    }

    private func clearServices() {
        sections = []
        discoveredServices = []
        receivedServiceList = false
        samples = [:]
        notifyErrors = [:]
        values = [:]
        errors = [:]
        pending = []
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard activeID == peripheral.identifier else { return }
        timeout?.cancel()
        connected = true
        detailStatus = "正在发现服务…"
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard activeID == peripheral.identifier else { return }
        clearConnection()
        detailStatus = error?.localizedDescription ?? "设备连接失败，请重试"
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard activeID == peripheral.identifier else { return }
        clearConnection()
        detailStatus = error?.localizedDescription ?? "设备已断开"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard activeID == peripheral.identifier, connected else { return }
        if let error { detailStatus = error.localizedDescription; return }
        receivedServiceList = true
        let services = peripheral.services ?? []
        sections = services.map(ServiceSection.init)
        detailStatus = services.isEmpty ? "设备未返回服务" : "已连接 · \(services.count) 项服务"
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard activeID == peripheral.identifier, connected else { return }
        clearServices()
        detailStatus = "服务已更新，正在重新发现…"
        peripheral.discoverServices(nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard activeID == peripheral.identifier, connected else { return }
        guard sections.contains(where: { $0.service === service }) else { return }
        let key = ObjectIdentifier(service)
        guard discoveredServices.insert(key).inserted else { return }
        if let error {
            errors[key] = error.localizedDescription
            return
        }
        sections = (peripheral.services ?? []).map(ServiceSection.init)
        for field in ServiceSection(service: service).fields where field.metric != nil {
            if field.characteristic.properties.contains(.read) { read(field) }
            if !field.characteristic.properties.intersection([.notify, .indicate]).isEmpty {
                peripheral.setNotifyValue(true, for: field.characteristic)
            }
        }
    }

    func read(_ field: Field) {
        guard let id = activeID, let peripheral = peripherals[id], connected,
              field.label != nil, field.characteristic.properties.contains(.read),
              !pending.contains(field.id) else { return }
        pending.insert(field.id)
        errors[field.id] = nil
        values[field.id] = nil
        peripheral.readValue(for: field.characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let key = ObjectIdentifier(characteristic)
        guard activeID == peripheral.identifier, connected,
              let service = characteristic.service,
              discoveredServices.contains(ObjectIdentifier(service)) else { return }
        if characteristic === uart(NinebotSession.rx), let data = characteristic.value, error == nil {
            ninebotSession?.receive(data)
        }
        let requested = pending.remove(key) != nil
        let metric = Field(characteristic: characteristic).metric
        guard requested || metric != nil else { return }
        if let error {
            errors[key] = error.localizedDescription
            return
        }
        guard let data = characteristic.value else { errors[key] = "设备没有返回数值"; return }
        errors[key] = nil
        values[key] = data
        if let metric { samples[key, default: RideSample()].receive(data, for: metric) }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard activeID == peripheral.identifier, connected,
              let service = characteristic.service,
              discoveredServices.contains(ObjectIdentifier(service)) else { return }
        notifyErrors[ObjectIdentifier(characteristic)] = error?.localizedDescription
        if characteristic === uart(NinebotSession.rx), ninebotSession?.phase == .idle {
            if let error { ninebotSession?.fail(error.localizedDescription) }
            else if characteristic.isNotifying { ninebotSession?.begin() }
        }
    }
}
