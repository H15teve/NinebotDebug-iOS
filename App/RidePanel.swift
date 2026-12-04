import CoreBluetooth
import SwiftUI

struct RidePanel: View {
    @ObservedObject var scanner: Scanner
    private var fields: [Field] { scanner.sections.flatMap(\.fields).filter { $0.metric != nil } }

    var body: some View {
        Section {
            if fields.isEmpty {
                if !scanner.receivedServiceList {
                    Text(scanner.detailStatus).foregroundStyle(.secondary)
                } else if !scanner.discoveryComplete {
                    Text("正在检查速度和电池服务…").foregroundStyle(.secondary)
                } else if scanner.sections.contains(where: { scanner.errors[$0.id] != nil }) {
                    Text("部分服务读取失败，尚不能确定车辆支持哪些数据。")
                } else {
                    Text("未发现已支持的速度或电量特征。可以分享下方的服务清单来核对车型。")
                }
            } else {
                ForEach(Array(fields.enumerated()), id: \.element.id) { index, field in
                    if let metric = field.metric {
                        metricRow(field, metric: metric, index: index)
                    }
                }
                if scanner.discoveryComplete && !fields.contains(where: { $0.metric == .battery }) {
                    Text("未发现标准电量特征").font(.footnote).foregroundStyle(.secondary)
                }
                if scanner.discoveryComplete && !fields.contains(where: { $0.metric == .speed || $0.metric == .wheel }) {
                    Text("未发现已支持的速度特征").font(.footnote).foregroundStyle(.secondary)
                }
                if fields.contains(where: { $0.metric == .wheel }) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("车轮周长（毫米）").font(.subheadline)
                        TextField("输入车轮滚动一圈的实测距离", text: $scanner.wheelText)
                            .keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                    }
                }
            }
            if scanner.discoveryComplete && !scanner.sections.isEmpty {
                ShareLink(item: manifest) { Label("分享服务清单", systemImage: "square.and.arrow.up") }
            }
        } header: { Text("骑行数据") } footer: {
            if fields.contains(where: { $0.metric == .battery }) {
                Text("设备电量来自所连设备的电池服务。动力电池的身份需结合车型确认。")
            }
        }
    }

    private var manifest: String {
        var lines = ["BLEWorkbench 1.1 · GATT 服务"]
        for section in scanner.sections {
            lines.append("服务 " + section.service.uuid.uuidString)
            if scanner.errors[section.id] != nil { lines.append("  特征发现失败") }
            for field in section.fields {
                let properties = field.characteristic.properties.rawValue
                lines.append("  " + field.characteristic.uuid.uuidString + String(format: "  属性 0x%02X", properties))
            }
        }
        return lines.joined(separator: "\n")
    }

    @ViewBuilder
    private func metricRow(_ field: Field, metric: RideMetric, index: Int) -> some View {
        let wheelMM = Int(scanner.wheelText)
        let sample = scanner.samples[field.id] ?? RideSample()
        let battery = metric == .battery
        let multiple = fields.filter { $0.metric == metric }.count > 1
        let ordinal = fields.prefix(index).filter { $0.metric == metric }.count + 1
        let title = (battery ? "设备电量" : "车速") + (multiple ? " · \(ordinal)" : "")
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let value = sample.displayedValue(for: metric, wheelMM: wheelMM, at: context.date)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Label(title, systemImage: battery ? "battery.75" : "speedometer")
                    Spacer()
                    if let value {
                        Text(battery ? "\(Int(value))%" : String(format: "%.1f km/h", value))
                            .font(.title2.weight(.semibold).monospacedDigit())
                    } else {
                        Text("—").font(.title2).foregroundStyle(.secondary)
                    }
                }
                Text(source(metric)).font(.caption).foregroundStyle(.secondary)
                if let error = scanner.errors[field.id] {
                    Text("读取失败 · " + error).font(.footnote).foregroundStyle(.red)
                }
                if let error = scanner.notifyErrors[field.id] {
                    Text("订阅失败 · " + error).font(.footnote).foregroundStyle(.red)
                }
                if metric == .wheel && !(100...5000).contains(wheelMM ?? 0) {
                    Text("请填写实际车轮周长以换算车速").font(.footnote)
                } else if let date = sample.updated {
                    HStack(spacing: 4) {
                        Text(value == nil ? "暂无新速度 · 上次更新" : "更新于")
                        Text(date, style: .time)
                    }.font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(sample.message).font(.footnote).foregroundStyle(.secondary)
                }
                if field.characteristic.properties.contains(.read) {
                    Button("刷新") { scanner.read(field) }.buttonStyle(.borderless)
                        .disabled(scanner.pending.contains(field.id)).font(.footnote)
                }
            }.padding(.vertical, 4)
        }
    }

    private func source(_ metric: RideMetric) -> String {
        switch metric {
        case .battery: return "标准电池服务 · 180F / 2A19"
        case .speed: return "设备上报瞬时速度 · 1819 / 2A67"
        case .wheel: return "由轮转数和周长换算 · 1816 / 2A5B"
        }
    }
}
