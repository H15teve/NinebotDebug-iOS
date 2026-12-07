import SwiftUI
import UIKit

private struct ConsoleListBackground: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            ConsoleBackground().ignoresSafeArea()
            Color.black.opacity(0.18).ignoresSafeArea()
            content
                .scrollContentBackground(.hidden)
                .listStyle(.plain)
        }
        .background(ConsoleBackground().ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .preferredColorScheme(.dark)
    }
}

private extension View {
    func consoleList() -> some View { modifier(ConsoleListBackground()) }
}

struct LogView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        List {
            if model.logLines.isEmpty {
                Text("还没有日志")
                    .foregroundStyle(.white.opacity(0.6))
                    .glassRow()
            }
            ForEach(model.logLines.indices, id: \.self) { index in
                Text(model.logLines[index])
                    .font(.caption2.monospaced())
                    .foregroundStyle(.white.opacity(0.85))
                    .textSelection(.enabled)
                    .glassRow()
            }
        }
        .consoleList()
        .navigationTitle("运行日志")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = model.logLines.joined(separator: "\n")
                    } label: {
                        Label("复制全部", systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        model.clearLog()
                    } label: {
                        Label("清空", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }
}

struct FirmwareHashView: View {
    @ObservedObject var model: AppModel

    private var assets: [FirmwareAsset] {
        [
            FirmwareCatalog.stock(for: model.profile),
            FirmwareCatalog.speed(for: model.profile),
            FirmwareCatalog.voltage(for: model.profile, stock: true),
            FirmwareCatalog.voltage(for: model.profile, stock: false),
            FirmwareCatalog.rescue(for: model.profile),
            FirmwareCatalog.tft(for: model.profile),
        ].compactMap { $0 }
    }

    var body: some View {
        List {
            Text("基线").glassSectionHeader()
            Text(FirmwareCatalog.stock(for: model.profile).fileName)
                .font(.caption2.monospaced())
                .foregroundStyle(.white.opacity(0.8))
                .glassRow()

            Text("固件").glassSectionHeader()
            ForEach(assets, id: \.fileName) { asset in
                VStack(alignment: .leading, spacing: 5) {
                    Text(asset.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Text(asset.fileName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.55))
                    Text("\(asset.size) B")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.4))
                    Text(asset.sha256)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.4))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(model.checks[asset.fileName] ?? "待校验")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(model.checks[asset.fileName] == "OK"
                                         ? Color(red: 0.45, green: 0.95, blue: 0.6)
                                         : Color.orange)
                }
                .glassRow()
            }

            Text("说明").glassSectionHeader()
            Text("上面是上游 .bin 的 SHA-256；App 内保存解密后的明文，写入前重新加密并比对这里的值。")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
                .glassRow()
        }
        .consoleList()
        .navigationTitle("固件哈希")
    }
}

struct FirmwareDiffView: View {
    @ObservedObject var model: AppModel
    @State private var comparisons: [FirmwareDiff.Comparison] = []
    @State private var loading = true

    var body: some View {
        List {
            Text("基线").glassSectionHeader()
            Text(FirmwareCatalog.stock(for: model.profile).fileName)
                .font(.caption2.monospaced())
                .foregroundStyle(.white.opacity(0.8))
                .glassRow()

            if loading {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("逐字节对比中…")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                }
                .glassRow()
            } else {
                ForEach(comparisons) { item in
                    DisclosureGroup {
                        VStack(alignment: .leading, spacing: 8) {
                            if item.samples.isEmpty {
                                Text(item.failed ? "无法对比" : "无差异样本")
                                    .font(.caption)
                                    .foregroundStyle(.white.opacity(0.55))
                            } else {
                                ForEach(item.samples) { sample in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(String(format: "偏移 0x%05X", sample.offset))
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.orange)
                                        Text("基线  \(sample.baseHex)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.white.opacity(0.55))
                                        Text("变体  \(sample.variantHex)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(Color(red: 0.45, green: 0.95, blue: 0.6))
                                    }
                                }
                            }
                        }
                        .padding(.top, 4)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            Text(item.variantName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.white.opacity(0.55))
                            Text(item.summary)
                                .font(.caption2.monospaced())
                                .foregroundStyle(item.failed ? .red : Color(red: 0.45, green: 0.95, blue: 0.6))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .tint(.white)
                    .glassRow()
                }
            }
        }
        .consoleList()
        .navigationTitle("固件对比")
        .task {
            let profile = model.profile
            let result = await Task.detached(priority: .userInitiated) {
                FirmwareDiff.compareAll(profile: profile)
            }.value
            comparisons = result
            loading = false
        }
    }
}

struct SavedKeysView: View {
    @ObservedObject var model: AppModel
    @State private var confirmClear = false

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        List {
            if model.savedKeys.isEmpty {
                Text("还没有保存的密钥。配对成功后会自动记录在这里。")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
                    .glassRow()
            }
            ForEach(model.savedKeys) { key in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(key.name.isEmpty ? "未知车型" : key.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                        if key.legacy {
                            Text("旧格式").font(.caption2).foregroundStyle(.orange)
                        }
                        Spacer()
                    }
                    Text(key.serial.isEmpty ? key.id.uuidString : key.serial)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.55))
                    if let saved = key.savedAt {
                        let used = key.lastUsedAt.map { " · 最近使用 \(Self.formatter.string(from: $0))" } ?? ""
                        Text("保存于 \(Self.formatter.string(from: saved))\(used)")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.4))
                    }
                }
                .glassRow()
            }
            .onDelete { indexSet in
                for index in indexSet { model.deleteSavedKey(model.savedKeys[index]) }
            }
        }
        .consoleList()
        .navigationTitle("已保存密钥")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("清空", role: .destructive) { confirmClear = true }
                    .disabled(model.savedKeys.isEmpty)
            }
        }
        .confirmationDialog("清空全部已保存的密钥？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) { model.deleteAllSavedKeys() }
            Button("取消", role: .cancel) {}
        }
        .onAppear { model.refreshSavedKeys() }
    }
}
