import SwiftUI
import CoreBluetooth
import UIKit

@main
struct WorkbenchApp: App {
    @StateObject private var scanner = Scanner()
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup {
            DeviceList(scanner: scanner)
                .tint(.teal)
                .onChange(of: phase) { phase in
                    if phase == .background { scanner.stop(); scanner.disconnect() }
                    if phase == .active { scanner.refreshSystemConnectedDevices() }
                }
        }
    }
}

private struct DeviceList: View {
    @ObservedObject var scanner: Scanner
    @Environment(\.openURL) private var openURL
    private var matches: [NearbyDevice] {
        let connectedIDs = Set(scanner.systemConnectedIDs)
        return scanner.order.filter { !connectedIDs.contains($0) }
            .compactMap { scanner.devices[$0] }.filter { $0.matches(scanner.query) }
    }

    private var connectedMatches: [NearbyDevice] {
        scanner.systemConnectedIDs.compactMap { scanner.devices[$0] }.filter { $0.matches(scanner.query) }
    }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.title2).foregroundStyle(.teal)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(scanner.status).font(.headline)
                            Text("已扫描到 \(scanner.order.count) 个设备")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if scanner.state == .unauthorized {
                            Button("设置") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }.buttonStyle(.bordered)
                        } else {
                            Button(scanner.scanning ? "暂停" : "扫描") {
                                if scanner.scanning { scanner.stop() } else { scanner.start() }
                            }.buttonStyle(.borderedProminent)
                        }
                    }.padding(.vertical, 6)
                }
                Section("已连接车辆") {
                    Button {
                        scanner.refreshSystemConnectedDevices()
                    } label: {
                        Label("刷新已连接车辆", systemImage: "arrow.clockwise")
                    }
                    .disabled(scanner.state != .poweredOn)
                    if connectedMatches.isEmpty {
                        Text(scanner.query.isEmpty ? "没有找到已连接且提供九号 BLE 服务的设备。" : "没有匹配的已连接设备")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(connectedMatches, content: deviceRow)
                }
                Section("附近设备") {
                    if matches.isEmpty {
                        Text(scanner.query.isEmpty ? (scanner.scanning ? "正在等待附近设备的广播…" : "在设备附近轻点「扫描」。") : "没有匹配的设备")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(matches, content: deviceRow)
                }
            }
            .onAppear { scanner.refreshSystemConnectedDevices() }
            .searchable(text: $scanner.query, prompt: "设备名称或 UUID")
            .navigationTitle("蓝牙调试")
            .toolbar {
                NavigationLink(destination: FirmwareInspector(scanner: scanner)) {
                    Label("固件校验", systemImage: "checkmark.shield")
                }
            }
            .navigationDestination(for: UUID.self) { id in
                DeviceDetail(scanner: scanner, id: id)
            }
        }.environment(\.locale, Locale(identifier: "zh_CN"))
    }

    private func deviceRow(_ device: NearbyDevice) -> some View {
        NavigationLink(value: device.id) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(device.displayName).font(.headline).lineLimit(1)
                    Spacer()
                    if let signal = device.rssi {
                        Text("\(signal) dBm").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                Text(device.id.uuidString).font(.caption2.monospaced())
                    .lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(.secondary)
            }.padding(.vertical, 3)
        }
    }
}

private struct BytesView: View {
    let title: String
    let data: Data
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).font(.subheadline.weight(.medium))
                Spacer()
                Text("\(data.count) 字节").font(.caption).foregroundStyle(.secondary)
            }
            Text(data.isEmpty ? "空数据" : data.hexBytes)
                .font(.footnote.monospaced()).textSelection(.enabled)
        }.padding(.vertical, 2)
    }
}

private struct UUIDRow: View {
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let caption = serviceName(value) { Text(caption).font(.subheadline.weight(.medium)) }
            Text(value).font(.footnote.monospaced()).textSelection(.enabled)
        }
    }
}

private struct DeviceDetail: View {
    @ObservedObject var scanner: Scanner
    let id: UUID
    @State private var showFirmware = false
    @State private var leftLight = Color.red
    @State private var rightLight = Color.cyan

    private func colorBytes(_ color: Color) -> Data {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, alpha: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &alpha)
        let rgb = [r, g, b].map { UInt8((min(1, max(0, $0)) * 255).rounded()) }
        return Data(rgb + [rgb.allSatisfy { $0 == 255 } ? 255 : 0])
    }

    var body: some View {
        List {
            if let device = scanner.devices[id] {
                Section {
                    if scanner.activeID == id {
                        Button(scanner.connected ? "断开连接" : "取消连接") { scanner.disconnect() }
                    } else {
                        Button("连接并读取骑行数据") { scanner.connect(id) }
                            .disabled(scanner.state != .poweredOn
                                      || (device.connectable == false && !scanner.systemConnectedIDs.contains(id)))
                    }
                    if !scanner.detailStatus.isEmpty {
                        Text(scanner.detailStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                } header: { Text("蓝牙连接") }
                if scanner.connected && scanner.activeID == id {
                    if scanner.canStartNinebotSession || !scanner.ninebotStatus.isEmpty {
                        Section("九号认证") {
                            Button("读取车辆身份并认证") { scanner.startNinebotSession() }
                                .disabled(!scanner.canStartNinebotSession)
                            if !scanner.ninebotStatus.isEmpty { Text(scanner.ninebotStatus) }
                            if scanner.ninebotAuthenticated {
                                Button("固件校验与写入") { showFirmware = true }
                            }
                        }
                    }
                    if scanner.ninebotAuthenticated && scanner.ninebotAuthenticatedModel == "MzMIX 2024" {
                        Section("车把灯光") {
                            ColorPicker("第一组", selection: $leftLight, supportsOpacity: false)
                            ColorPicker("第二组", selection: $rightLight, supportsOpacity: false)
                            Button("发送灯光设置") {
                                scanner.setNinebotLights(colorBytes(leftLight), colorBytes(rightLight))
                            }
                        }
                    }
                    RidePanel(scanner: scanner)
                }
                Section("设备") {
                    LabeledContent("广播名称或系统名称", value: device.displayName)
                    if let model = device.ninebotModel {
                        LabeledContent("九号车型（按广播序列号）", value: model)
                    }
                    if let signal = device.rssi { LabeledContent("信号强度", value: "\(signal) dBm") }
                    LabeledContent("最近发现") { Text(device.lastSeen, style: .time) }
                    LabeledContent("允许连接", value: device.connectable.map { $0 ? "是" : "否" } ?? "未知")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("iOS 设备标识").font(.caption).foregroundStyle(.secondary)
                        UUIDRow(value: id.uuidString)
                    }
                }
                Section {
                    if let data = device.manufacturer {
                        BytesView(title: "厂商数据 · Manufacturer Data", data: data)
                    } else { Text("尚未收到厂商数据").foregroundStyle(.secondary) }
                    ForEach(device.serviceData.keys.sorted(), id: \.self) { uuid in
                        if let data = device.serviceData[uuid] { BytesView(title: "服务数据 · \(uuid)", data: data) }
                    }
                } header: { Text("广播数据") } footer: {
                    Text("显示本次扫描期间最近收到的各字段。字节数包含该字段的全部内容。")
                }
                Section("广播中的服务 UUID") {
                    if device.advertisedServices.isEmpty { Text("尚未收到服务列表").foregroundStyle(.secondary) }
                    ForEach(device.advertisedServices.sorted(), id: \.self) { UUIDRow(value: $0) }
                }
                ForEach(scanner.sections) { section in
                    Section {
                        if let error = scanner.errors[section.id] { Text(error).foregroundStyle(.red) }
                        else if section.service.characteristics == nil {
                            Text("正在发现特征…").foregroundStyle(.secondary)
                        } else if section.fields.isEmpty { Text("未发现特征").foregroundStyle(.secondary) }
                        ForEach(section.fields) { field in FieldView(scanner: scanner, field: field) }
                    } header: { UUIDRow(value: section.service.uuid.uuidString).textCase(nil) }
                }
            } else { Text(scanner.status) }
        }
        .navigationTitle("设备详情").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showFirmware) {
            NavigationStack {
                FirmwareInspector(scanner: scanner)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showFirmware = false }.disabled(scanner.ninebotFlashing)
                        }
                    }
            }
            .interactiveDismissDisabled(scanner.ninebotFlashing)
        }
        .onDisappear { scanner.disconnect() }
    }
}

private struct FieldView: View {
    @ObservedObject var scanner: Scanner
    let field: Field
    var properties: String {
        let bits: [(CBCharacteristicProperties, String)] = [
            (.read, "Read"), (.write, "Write"), (.writeWithoutResponse, "Write Without Response"),
            (.notify, "Notify"), (.indicate, "Indicate"), (.broadcast, "Broadcast"),
            (.authenticatedSignedWrites, "Signed Write"), (.extendedProperties, "Extended"),
            (.notifyEncryptionRequired, "Encrypted Notify"), (.indicateEncryptionRequired, "Encrypted Indicate")
        ]
        return bits.filter { field.characteristic.properties.contains($0.0) }.map { $0.1 }.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let name = field.label { Text(name).font(.headline) }
            Text(field.characteristic.uuid.uuidString).font(.footnote.monospaced()).textSelection(.enabled)
            Text(properties).font(.caption).foregroundStyle(.secondary)
            if field.label != nil && field.characteristic.properties.contains(.read) {
                Button(scanner.pending.contains(field.id) ? "读取中…" : "读取") { scanner.read(field) }
                    .buttonStyle(.bordered).disabled(scanner.pending.contains(field.id))
            }
            if let data = scanner.values[field.id] {
                if let value = field.display(data), !value.isEmpty { Text(value).textSelection(.enabled) }
                BytesView(title: "原始值", data: data)
            }
            if let error = scanner.errors[field.id] { Text(error).font(.footnote).foregroundStyle(.red) }
        }.padding(.vertical, 3)
    }
}
