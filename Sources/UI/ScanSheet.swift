import SwiftUI

struct ScanSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var unfiltered = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.nbBackground.ignoresSafeArea()
                VStack(spacing: 0) {
                    Toggle("显示未命名的 BLE 设备", isOn: $unfiltered)
                        .font(.system(size: 12))
                        .tint(.nbAccent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)

                    if model.scanning {
                        VStack(spacing: 12) {
                            ProgressView().tint(.nbAccent)
                            Text("正在扫描，请让仪表保持通电…")
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if displayHits.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "antenna.radiowaves.left.and.right.slash")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.nbTextDim)
                            Text("没有发现车辆")
                                .font(.system(size: 14, weight: .semibold))
                            Text(unfiltered ? "打开无过滤扫描可看到全部 BLE 广播" : "缩短距离后重试，NBNavi 导航通道会被忽略")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.nbTextDim)
                                .multilineTextAlignment(.center)
                        }
                        .padding(30)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(displayHits) { hit in
                                Button {
                                    model.connect(hit)
                                    dismiss()
                                } label: {
                                    row(hit)
                                }
                                .listRowBackground(Color.nbCard)
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }

                    Button {
                        model.startScan(unfiltered: unfiltered)
                        model.showScanSheet = true
                    } label: {
                        Label(model.scanning ? "扫描中…" : "开始扫描", systemImage: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.nbAccent)
                    .foregroundStyle(Color.nbOnAccent)
                    .disabled(model.scanning)
                    .padding(16)
                }
            }
            .navigationTitle("选择车辆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if model.hits.isEmpty { model.startScan() }
            }
        }
        .preferredColorScheme(model.appearance.colorScheme)
    }

    private var displayHits: [ScanHit] {
        // 连接过一次之后，车辆可能不再广播名字，过滤会把目标藏掉，所以默认全部显示。
        let all = model.hits
        let filtered = all.filter { $0.isVehicleCandidate || $0.modelLabel != nil }
        guard !unfiltered, !filtered.isEmpty else { return all }
        let known = Set(filtered.map { $0.id })
        return filtered + all.filter { !known.contains($0.id) }
    }

    private func row(_ hit: ScanHit) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.nbAccent.opacity(0.1))
                    .frame(width: 38, height: 38)
                Image(systemName: "scooter")
                    .foregroundStyle(Color.nbAccent)
            }
            VStack(alignment: .leading, spacing: 3) {
                if let label = hit.modelLabel {
                    Text(label)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.nbText)
                }
                Text(hit.name.isEmpty ? "(未命名)" : hit.name)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(hit.modelLabel == nil ? Color.nbText : Color.nbTextDim)
                Text("\(hit.rssi) dBm · \(hit.shortIdentifier)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.nbTextDim)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.nbTextDim)
        }
        .padding(.vertical, 4)
    }
}

struct DisclaimerView: View {
    let onAccept: () -> Void
    let onCancel: () -> Void
    var colorScheme: ColorScheme? = nil
    @State private var checked = false

    var body: some View {
        ZStack {
            Color.nbBackground.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.shield")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.nbWarn)
                    Text("固件写入免责声明")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                }
                .padding(.top, 30)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        bullet("本工具会通过 BLE 向仪表写入 DIS / TFT 固件，写入内容会改变车辆行为，包括速度显示上限。")
                        bullet("仅在你拥有该车辆、并了解当地法规的前提下使用。解除限速可能违反电动自行车强制标准，并影响保险与事故责任认定。")
                        bullet("写入前必须确认目标板 ID、车型方案与固件包一致；过程中保持供电，不要熄火或远离蓝牙范围。")
                        bullet("写错固件、断电或信号中断都可能导致仪表无法启动；历史上有实验包使 TFTAPP 与仪表本地 BLE 服务失效。")
                        bullet("本项目公开提供源码和 IPA。向第三方付费不属于项目使用条件，请通过项目发布页核对来源。")
                        bullet("第三方上传固件不受本应用作者控制，请自行确认来源与哈希。")
                        bullet("本移植版与上游 Android 项目作者均不对设备损坏、数据丢失或法律后果承担责任。")
                    }
                    .padding(.vertical, 6)
                }

                Button {
                    checked.toggle()
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .foregroundStyle(checked ? Color.nbAccent : Color.nbTextDim)
                        Text("我已阅读并理解上述风险，确认在自有车辆上操作")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.nbText)
                            .multilineTextAlignment(.leading)
                    }
                }
                .buttonStyle(.plain)

                Button {
                    onAccept()
                } label: {
                    Text("进入应用")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)
                .tint(.nbAccent)
                .foregroundStyle(Color.nbOnAccent)
                .disabled(!checked)

                Button("退出") { onCancel() }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.nbTextDim)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 20)
            }
            .padding(.horizontal, 22)
        }
        .preferredColorScheme(colorScheme)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle().fill(Color.nbWarn).frame(width: 5, height: 5).padding(.top, 6)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(Color.nbText.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
