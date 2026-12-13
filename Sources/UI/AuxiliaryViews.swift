import SwiftUI
import UIKit

struct LogView: View {
    @ObservedObject var model: AppModel

    var body: some View {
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
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = model.logTextForCopy()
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
            model.profile == .mmax2 ? FirmwareCatalog.mmax2TftCardToggle : nil,
        ].compactMap { $0 }
    }

    var body: some View {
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
                Text("上面是上游 .bin 的 SHA-256；App 内保存解密后的明文，写入前重新加密并比对这里的值。")
            }
        }
        .navigationTitle("固件哈希")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FirmwareDiffView: View {
    @ObservedObject var model: AppModel
    @State private var comparisons: [FirmwareDiff.Comparison] = []
    @State private var loading = true

    var body: some View {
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
                    .foregroundStyle(.secondary)
            }
            ForEach(model.savedKeys) { key in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(key.name.isEmpty ? "未知车型" : key.name)
                            .font(.subheadline.weight(.semibold))
                        if key.legacy {
                            Text("旧格式")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                        Spacer()
                    }
                    Text(key.serial.isEmpty ? key.id.uuidString : key.serial)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                    if let saved = key.savedAt {
                        let used = key.lastUsedAt.map { " · 最近使用 \(Self.formatter.string(from: $0))" } ?? ""
                        Text("保存于 \(Self.formatter.string(from: saved))\(used)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.vertical, 2)
            }
            .onDelete { indexSet in
                for index in indexSet {
                    model.deleteSavedKey(model.savedKeys[index])
                }
            }
        }
        .navigationTitle("已保存密钥")
        .navigationBarTitleDisplayMode(.inline)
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
