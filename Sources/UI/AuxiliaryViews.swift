import SwiftUI
import UIKit

struct LogView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if model.logLines.isEmpty {
                    Text("还没有日志").foregroundStyle(.secondary)
                }
                ForEach(model.logLines.indices, id: \.self) { index in
                    Text(model.logLines[index])
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            }
            .navigationTitle("运行日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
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
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(model.appearance.colorScheme)
    }
}

struct FirmwareHashView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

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
        NavigationStack {
            List {
                Section {
                    Text(FirmwareCatalog.stock(for: model.profile).fileName)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                } header: {
                    Text("基线")
                }

                Section {
                    ForEach(assets, id: \.fileName) { asset in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(asset.label).font(.subheadline.weight(.semibold))
                            Text(asset.fileName)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            Text("\(asset.size) B · \(asset.sha256)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                            Text(model.checks[asset.fileName] ?? "待校验")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(model.checks[asset.fileName] == "OK" ? .green : .orange)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("固件")
                } footer: {
                    Text("上面是上游 .bin 的 SHA-256；App 内保存的是解密后的明文，写入前重新加密并比对这里的值。")
                }
            }
            .navigationTitle("固件哈希")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .preferredColorScheme(model.appearance.colorScheme)
    }
}

struct FirmwareDiffView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var comparisons: [FirmwareDiff.Comparison] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("基线：\(FirmwareCatalog.stock(for: model.profile).fileName)")
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                }

                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("逐字节对比中…").font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(comparisons) { item in
                        DisclosureGroup {
                            if item.samples.isEmpty {
                                Text(item.failed ? "无法对比" : "无差异样本")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(item.samples) { sample in
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(String(format: "偏移 0x%05X", sample.offset))
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.orange)
                                        Text("基线  \(sample.baseHex)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.secondary)
                                        Text("变体  \(sample.variantHex)")
                                            .font(.caption2.monospaced())
                                            .foregroundStyle(.green)
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title).font(.subheadline.weight(.semibold))
                                Text(item.variantName)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                Text(item.summary)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(item.failed ? .red : .green)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            }
            .navigationTitle("固件对比")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                let profile = model.profile
                let result = await Task.detached(priority: .userInitiated) {
                    FirmwareDiff.compareAll(profile: profile)
                }.value
                comparisons = result
                loading = false
            }
        }
        .preferredColorScheme(model.appearance.colorScheme)
    }
}
