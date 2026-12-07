import SwiftUI

struct ScanSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showUnnamed = false

    var body: some View {
        NavigationStack {
            ZStack {
                ConsoleBackground()
                List {
                    Toggle("显示未命名的 BLE 设备", isOn: $showUnnamed)
                        .tint(.white)
                        .foregroundStyle(.white)
                        .glassRow()

                    if model.scanning {
                        HStack(spacing: 10) {
                            ProgressView().tint(.white)
                            Text("正在扫描，请让仪表保持通电…")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.6))
                        }
                        .glassRow()
                    }

                    ForEach(displayHits) { hit in
                        Button {
                            model.connect(hit)
                            dismiss()
                        } label: {
                            row(hit)
                        }
                        .glassRow()
                    }

                    if displayHits.isEmpty && !model.scanning {
                        Text("没有发现车辆。缩短距离后重试；NBNavi 导航通道会被忽略。")
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.55))
                            .glassRow()
                    }
                }
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
            }
            .navigationTitle("选择车辆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("重新扫描") { model.startScan(unfiltered: showUnnamed) }
                        .disabled(model.scanning)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                if model.hits.isEmpty { model.startScan() }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var displayHits: [ScanHit] {
        showUnnamed ? model.hits : model.hits.filter { $0.isVehicleCandidate || $0.modelLabel != nil }
    }

    private func row(_ hit: ScanHit) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "scooter")
                .font(.system(size: 18))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.12)))
            VStack(alignment: .leading, spacing: 2) {
                if let label = hit.modelLabel {
                    Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                }
                Text(hit.name.isEmpty ? "(未命名)" : hit.name)
                    .font(.caption.monospaced())
                    .foregroundStyle(hit.modelLabel == nil ? .white : .white.opacity(0.6))
                Text("\(hit.rssi) dBm · \(hit.shortIdentifier)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white.opacity(0.3))
        }
        .contentShape(Rectangle())
    }
}

enum DisclaimerCopy {
    static let points: [String] = [
        "本工具会通过 BLE 向仪表写入 DIS / TFT 固件，写入内容会改变车辆行为，包括速度显示上限。",
        "仅在你拥有该车辆、并了解当地法规的前提下使用。解除限速可能违反电动自行车强制标准，并影响保险与事故责任认定。",
        "写入前必须确认目标板 ID、车型方案与固件包一致；过程中保持供电，不要熄火或远离蓝牙范围。",
        "写错固件、断电或信号中断都可能导致仪表无法启动；历史上有实验包使 TFTAPP 与仪表本地 BLE 服务失效。",
        "第三方上传固件不受本应用作者控制，请自行确认来源与哈希。",
        "本项目源码免费公开。如果你为它付过钱，那是转卖者收取的费用，与开发者无关；任何转卖或盈利行为都不代表本项目的授权。",
    ]
}

struct DisclaimerView: View {
    let onAccept: () -> Void
    let onCancel: () -> Void
    var colorScheme: ColorScheme? = nil
    @State private var agreed = false

    var body: some View {
        ZStack {
            ConsoleBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("固件写入免责声明")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.top, 24)

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(DisclaimerCopy.points, id: \.self) { text in
                            HStack(alignment: .top, spacing: 8) {
                                Circle().fill(Color.orange).frame(width: 5, height: 5).padding(.top, 6)
                                Text(text)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.white.opacity(0.8))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 24).fill(Color.white.opacity(0.1)))
                    .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.22), lineWidth: 1))
                }

                Toggle("我已阅读并理解上述风险，确认在自有车辆上操作", isOn: $agreed)
                    .font(.system(size: 12))
                    .tint(.white)
                    .foregroundStyle(.white)

                ConsoleButton(title: "进入应用", style: agreed ? .primary : .disabled) { onAccept() }
                Button("退出") { onCancel() }
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 14)
            }
            .padding(.horizontal, 20)
        }
        .preferredColorScheme(colorScheme)
    }
}

struct DisclaimerDocumentView: View {
    var colorScheme: ColorScheme? = nil

    var body: some View {
        ZStack {
            ConsoleBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(DisclaimerCopy.points, id: \.self) { text in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(Color.orange).frame(width: 5, height: 5).padding(.top, 6)
                            Text(text)
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 24).fill(Color.white.opacity(0.1)))
                .padding(16)
            }
        }
        .navigationTitle("免责声明")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .preferredColorScheme(colorScheme)
    }
}
