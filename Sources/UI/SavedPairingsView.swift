import SwiftUI

struct SavedPairingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var records: [SavedPairing] = []
    @State private var confirmClear = false
    @State private var deleteFailed = false

    var body: some View {
        NavigationStack {
            List {
                if records.isEmpty { Text("暂无已保存的配对记录").foregroundStyle(.secondary) }
                ForEach(records) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.name ?? "旧版配对记录").font(.headline)
                        Text(record.serial ?? record.id.uuidString).font(.caption.monospaced())
                        if let saved = record.savedAt {
                            Text("保存于 \(saved.formatted(date: .numeric, time: .shortened))").font(.caption)
                        }
                        if let used = record.lastUsedAt {
                            Text("最近使用 \(used.formatted(date: .numeric, time: .shortened))").font(.caption)
                        }
                    }
                }
                .onDelete(perform: model.busy ? nil : { offsets in remove(offsets.map { records[$0] }) })
            }
            .navigationTitle("已保存配对记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("清空", role: .destructive) { confirmClear = true }
                        .disabled(model.busy || records.isEmpty)
                }
            }
            .confirmationDialog("清空本机的配对记录？", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("清空全部", role: .destructive) { remove(records) }
                Button("取消", role: .cancel) {}
            }
            .alert("部分配对记录未能删除", isPresented: $deleteFailed) {
                Button("好", role: .cancel) {}
            }
            .onAppear { records = model.savedPairings() }
        }
        .preferredColorScheme(model.appearance.colorScheme)
    }

    private func remove(_ selected: [SavedPairing]) {
        let results = selected.map { model.deleteSavedPairing($0.id) }
        records = model.savedPairings()
        deleteFailed = results.contains(false)
    }
}
