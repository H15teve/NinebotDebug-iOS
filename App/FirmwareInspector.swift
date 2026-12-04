import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

struct FirmwareFingerprint {
    let filename: String
    let bytes: Int
    let digest: String
    var match: KnownFirmware? { KnownFirmware.catalog.first { $0.digest == digest } }

    static func inspect(_ url: URL) throws -> Self {
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var sha = SHA256()
        var bytes = 0
        while let block = try file.read(upToCount: 64 * 1024), !block.isEmpty {
            sha.update(data: block)
            bytes += block.count
        }
        let digest = sha.finalize().map { String(format: "%02x", $0) }.joined()
        return Self(filename: url.lastPathComponent, bytes: bytes, digest: digest)
    }
}

struct FirmwareInspector: View {
    @ObservedObject var scanner: Scanner
    @State private var sourceFile: URL?
    @State private var confirmTarget = false
    @State private var confirmWrite = false
    @State private var importing = false
    @State private var checking = false
    @State private var fingerprint: FirmwareFingerprint?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Button("选择固件文件") { importing = true }.disabled(checking || scanner.ninebotFlashing)
                if checking { ProgressView("正在计算 SHA-256") }
                if let error { Text(error).foregroundStyle(.red) }
                if !scanner.ninebotStatus.isEmpty { Text(scanner.ninebotStatus) }
            }
            Section("内置 DIS 固件 · v2.6.8") {
                ForEach(["MMAX2_110P", "MZMIX25"], id: \.self) { model in
                    let title = model == "MMAX2_110P" ? "MMAX2 110P" : "MZ MIX 25"
                    Button("\(title) · 原厂恢复") { selectBundled(model + "_stock") }
                    Button("\(title) · 第三方解速") { selectBundled(model + "_speed") }
                }
            }
            .disabled(checking || scanner.ninebotFlashing)
            if !scanner.ninebotLog.isEmpty {
                Section {
                    ShareLink(item: scanner.ninebotLogText) {
                        Label("导出诊断记录", systemImage: "square.and.arrow.up")
                    }
                    ForEach(Array(scanner.ninebotLog.suffix(5).enumerated()), id: \.offset) { entry in
                        Text(entry.element).font(.footnote)
                    }
                } header: { Text("最近记录") }
            }
            if let fingerprint {
                Section("校验结果") {
                    LabeledContent("文件", value: fingerprint.filename)
                    LabeledContent("大小", value: "\(fingerprint.bytes) 字节")
                    Text(fingerprint.digest).font(.footnote.monospaced()).textSelection(.enabled)
                    if let match = fingerprint.match {
                        LabeledContent("目录匹配", value: match.name)
                        LabeledContent("车型", value: match.model)
                        LabeledContent("目标板", value: match.board)
                        let matchesVehicle = scanner.ninebotAuthenticatedModel == match.model ||
                            (scanner.ninebotAuthenticatedModel == "MMAX2 110P EVA" && match.model == "MMAX2 110P")
                        Button("写入或恢复 \(match.board) 固件", role: .destructive) { confirmTarget = true }
                            .disabled(!scanner.ninebotAuthenticated || !matchesVehicle || scanner.ninebotFlashing)
                        if !matchesVehicle {
                            Text("请先连接并认证与固件匹配的车型。")
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("此文件未匹配 v2.6.8 的固件目录。")
                    }
                }
            }
        }
        .navigationTitle("固件校验")
        .confirmationDialog("确认目标板与固件", isPresented: $confirmTarget, titleVisibility: .visible) {
            Button("继续") { DispatchQueue.main.async { confirmWrite = true } }
        } message: {
            Text(fingerprint?.match.map { "\($0.model) · \($0.board) · \($0.name)" } ?? "")
        }
        .alert("开始向车辆写入固件？", isPresented: $confirmWrite) {
            Button("取消", role: .cancel) {}
            Button("开始写入", role: .destructive) { flash() }
        } message: {
            Text("车辆需静止并保持供电。写入期间请保持 App 在前台和蓝牙连接。")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { selection in
            switch selection {
            case .failure(let failure): error = failure.localizedDescription
            case .success(let url): inspect(url)
            }
        }
    }

    private func selectBundled(_ name: String) {
        guard let url = Bundle.main.url(forResource: name, withExtension: "bin", subdirectory: "Firmware") else {
            fingerprint = nil
            sourceFile = nil
            error = "内置固件文件缺失"
            return
        }
        inspect(url)
    }

    private func inspect(_ url: URL) {
        fingerprint = nil
        sourceFile = nil
        error = nil
        checking = true
        Task { @MainActor in
            defer { checking = false }
            do {
                fingerprint = try await Task.detached(priority: .userInitiated) {
                    try FirmwareFingerprint.inspect(url)
                }.value
                sourceFile = url
            } catch let failure {
                error = failure.localizedDescription
            }
        }
    }

    private func flash() {
        guard let sourceFile, let fingerprint, let match = fingerprint.match, let target = scanner.ninebotSessionID else { return }
        Task { @MainActor in
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    let granted = sourceFile.startAccessingSecurityScopedResource()
                    defer { if granted { sourceFile.stopAccessingSecurityScopedResource() } }
                    let file = try FileHandle(forReadingFrom: sourceFile)
                    defer { try? file.close() }
                    let bytes = try file.read(upToCount: fingerprint.bytes + 1) ?? Data()
                    guard bytes.count == fingerprint.bytes else {
                        throw NinebotSession.IAPError.message("所选固件已发生变化，请重新校验")
                    }
                    return bytes
                }.value
                guard scanner.ninebotSessionID == target, scanner.ninebotAuthenticated else {
                    throw NinebotSession.IAPError.message("车辆连接已变化，请重新确认目标")
                }
                await scanner.flashNinebotFirmware(bytes, match: match)
            } catch let failure { error = failure.localizedDescription }
        }
    }

}
