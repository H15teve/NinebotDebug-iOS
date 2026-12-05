import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RootView: View {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dismissedReleaseUpdate") private var dismissedRelease = ""
    @State private var availableUpdate: ReleaseUpdate?
    @State private var nextUpdateCheck: Date = .distantPast

    private let installedVersion = AppVersion(
        version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
        build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    )
    @State private var importingDIS = false
    @State private var importingTFT = false
    @State private var showHashes = false
    @State private var showDiff = false
    @State private var showLog = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                Form {
                    if !model.busy, let update = availableUpdate, update.tagName != dismissedRelease,
                       let version = AppVersion(tag: update.tagName), let url = update.releaseURL {
                        Section { updateBanner(update, version: version, url: url) }
                    }
                    connectionSection
                    if model.connected || model.identity != nil {
                        authSection
                    }
                    firmwareSection
                    writeSection.id("write")
                    if model.compatibleProfiles.isEmpty || model.profile.hasTFT {
                        tftSection

                    }
                    lightSection
                    if model.busy || !model.stage.isEmpty {
                        progressSection
                    }
                    logSection
                    aboutSection
                }
                .onChange(of: model.authenticated) { authenticated in
                    if authenticated { withAnimation { proxy.scrollTo("write", anchor: .top) } }
                }
            }
            .navigationTitle("九号调试")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        model.startScan()
                    } label: {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                    .disabled(model.scanning)
                }
            }
            .alert(item: $model.alert) { state in
                Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
        }
        .tint(.green)
        .preferredColorScheme(model.appearance.colorScheme)
        .sheet(isPresented: $model.showScanSheet) {
            ScanSheet(model: model)
        }
        .sheet(isPresented: $showHashes) {
            FirmwareHashView(model: model)
        }
        .sheet(isPresented: $showDiff) {
            FirmwareDiffView(model: model)
        }
        .sheet(isPresented: $showLog) {
            LogView(model: model)
        }
        .fullScreenCover(isPresented: $model.showDisclaimer) {
            DisclaimerView(
                onAccept: { model.acceptDisclaimer() },
                onCancel: { model.showDisclaimer = false },
                colorScheme: model.appearance.colorScheme
            )
        }
        .alert(item: $model.confirm) { state in
            Alert(
                title: Text(state.title),
                message: Text(state.message),
                primaryButton: state.destructive
                    ? .destructive(Text(state.confirmLabel)) { state.onConfirm() }
                    : .default(Text(state.confirmLabel)) { state.onConfirm() },
                secondaryButton: .cancel(Text("取消"))
            )
        }
        .fileImporter(isPresented: $importingDIS, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            handleImport(result, isTFT: false)
        }
        .fileImporter(isPresented: $importingTFT, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            handleImport(result, isTFT: true)
        }
        .onAppear { model.verifyProfile() }
        .task(id: scenePhase) {
            guard scenePhase == .active, let installedVersion, Date() >= nextUpdateCheck else { return }
            do {
                let update = try await ReleaseUpdate.check(newerThan: installedVersion)
                try Task.checkCancellation()
                availableUpdate = update
                nextUpdateCheck = Date().addingTimeInterval(60 * 60)
            } catch {
                if !Task.isCancelled {
                    nextUpdateCheck = Date().addingTimeInterval(5 * 60)
                }
            }
        }
    }

    private func updateBanner(_ update: ReleaseUpdate, version: AppVersion, url: URL) -> some View {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("发现新版本 \(version.label)")
                        .font(.subheadline.weight(.semibold))
                    if let installedVersion {
                        Text("当前 \(installedVersion.label)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Link("更新", destination: url)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("打开 GitHub 发布页")
                Button {
                    dismissedRelease = update.tagName
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭此版本的更新提醒")
            }
    }

    // MARK: - 连接

    private var connectionSection: some View {
        Section {
            HStack {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)
                Text(model.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if model.connected {
                LabeledContent("车辆", value: model.deviceTitle)
                if let serial = model.identity?.serial {
                    LabeledContent("序列号", value: serial)
                }
                Button("断开连接", role: .destructive) { model.disconnect() }
            } else {
                LabeledContent("车辆", value: model.deviceTitle)
                Button {
                    model.startScan()
                } label: {
                    Label(model.scanning ? "扫描中…" : "扫描车辆", systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(model.scanning)

                Button {
                    model.showScanner()
                } label: {
                    Label("设备列表", systemImage: "list.bullet")
                }

                if model.lastDeviceID != nil {
                    Button {
                        model.reconnectLast()
                    } label: {
                        Label("直连上次设备", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }
        } header: {
            Text("连接")
        } footer: {
            Text(model.connected ? "已连接，下一步完成 Encryption2 认证。" : "让仪表保持通电，扫描会持续 12 秒。")
        }
    }

    private var statusColor: Color {
        if model.authenticated { return .green }
        if model.connected { return .orange }
        return .secondary
    }

    // MARK: - 认证

    private var authSection: some View {
        Section {
            if model.authenticated {
                LabeledContent("Encryption2", value: "已认证")
                if let serial = model.identity?.maskedSerial {
                    LabeledContent("车辆序列号", value: serial)
                }
                Button("重新认证") { model.loginWithSavedKey() }
                if model.hasSavedKey {
                    Button("删除本机密钥", role: .destructive) { model.forgetKey() }
                }
            } else {
                LabeledContent("车辆密钥", value: model.identity?.savedKey == true ? "车端已保存" : "车端无密钥")
                LabeledContent("本机密钥", value: model.hasSavedKey ? "Keychain 已保存" : "无")

                Button {
                    model.pair()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("临时配对")
                        Text("60 秒内按下车辆按键确认")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(model.identity == nil || model.busy)

                Button {
                    model.loginWithSavedKey()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("使用本机密钥登录")
                        Text("发送 0x5D 认证帧")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!model.hasSavedKey || model.busy)

                Button("重新读取身份") {
                    Task {
                        do { _ = try await model.client.readIdentity() }
                        catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                    }
                }
                .disabled(model.busy)

                if model.hasSavedKey {
                    Button("删除本机密钥", role: .destructive) { model.forgetKey() }
                }
            }
        } header: {
            Text("认证")
        } footer: {
            Text(model.authenticated ? "认证已完成，可以执行固件写入。" : "身份读取成功后，车辆需要临时配对或本机密钥认证。")
        }
    }

    // MARK: - 固件方案

    private var firmwareSection: some View {
        Section {
            Menu {
                ForEach(FirmwareProfile.allCases) { profile in
                    Button {
                        model.selectProfile(profile)
                    } label: {
                        Label("\(profile.rawValue)（\(profile.subtitle)）",
                              systemImage: model.compatibleProfiles.contains(profile) && model.profile == profile
                                ? "checkmark" : "doc")
                    }
                    .disabled(model.busy || !model.compatibleProfiles.contains(profile))
                }
            } label: {
                LabeledContent("固件型号", value: model.compatibleProfiles.isEmpty
                               ? (model.identity == nil ? "等待读取车辆身份" : "无匹配固件") : model.profile.rawValue)
            }

            ForEach(model.compatibleProfiles.isEmpty ? [] : firmwareRows, id: \.fileName) { asset in
                HStack(spacing: 8) {
                    Image(systemName: checkOK(asset) ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .foregroundStyle(checkOK(asset) ? .green : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(asset.label)
                            .font(.subheadline)
                        Text(asset.fileName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(model.checks[asset.fileName] == "OK" ? "OK" : "校验中")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Button("重新校验内置固件") { model.verifyProfile() }
            Button("查看固件哈希") { showHashes = true }
            Button("固件对比") { showDiff = true }
        } header: {
            Text("固件方案")
        } footer: {
            Text("固件型号由车辆序列号匹配。校验和对比功能可用于检查固件文件。")
        }
    }

    private var firmwareRows: [FirmwareAsset] {
        [
            FirmwareCatalog.stock(for: model.profile),
            FirmwareCatalog.speed(for: model.profile),
            FirmwareCatalog.voltage(for: model.profile, stock: true),
            FirmwareCatalog.voltage(for: model.profile, stock: false),
            FirmwareCatalog.rescue(for: model.profile),
            FirmwareCatalog.tft(for: model.profile),
        ].compactMap { $0 }
    }

    private func checkOK(_ asset: FirmwareAsset) -> Bool {
        model.checks[asset.fileName] == "OK"
    }

    // MARK: - 写入

    private var writeSection: some View {
        Section {
            writeButton("恢复原厂固件", FirmwareCatalog.stock(for: model.profile).fileName) {
                model.requestWrite(.disStock)
            }
            writeButton("写入显示解锁", model.profile.isThirdPartySpeed ? "第三方上传固件" : "只改显示限速") {
                model.requestWrite(.disSpeed)
            }
            if model.profile == .f2z110 {
                writeButton("写入 F2Z 救砖固件", "MZ2024 兼容层，仅限被引导层拒绝时") {
                    model.requestWrite(.disRescue)
                }
            }
            if model.profile.hasVoltageOptions {
                writeButton("原厂 + 时间电压", FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName) {
                    model.requestWrite(.disVoltageStock)
                }
                writeButton("显示解锁 + 时间电压", FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName) {
                    model.requestWrite(.disVoltageUnlock)
                }
            }

            Button {
                importingDIS = true
            } label: {
                Label(model.customDIS.map { "自定义 DIS：\($0.name)" } ?? "选择自定义 DIS 文件…",
                      systemImage: "folder")
            }
            .disabled(!canWrite)
            if model.customDIS != nil {
                Button {
                    model.requestWrite(.customDIS)
                } label: {
                    Label("写入自定义 DIS", systemImage: "exclamationmark.triangle")
                }
                .foregroundStyle(.red)
                .disabled(!canWrite)
            }
        } header: {
            Text("写入 · DIS 0x01")
        } footer: {
            Text(model.selfTestOK == true
                 ? "写入前会进行两次确认，过程中请保持 App 在前台。"
                 : "协议自检未通过，写入不可用（在「关于」里运行）。")
        }
    }

    private func writeButton(_ title: String, _ subtitle: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .disabled(!canWrite)
    }

    private var canWrite: Bool {
        model.authenticated && !model.busy && model.selfTestOK == true
            && model.compatibleProfiles.contains(model.profile)
    }

    // MARK: - TFT

    private var tftSection: some View {
        Section {
            writeButton("恢复 TFT 原厂", FirmwareCatalog.tft(for: model.profile)?.fileName) {
                model.requestWrite(.tftStock)
            }
            .disabled(FirmwareCatalog.tft(for: model.profile) == nil)
            Button {
                importingTFT = true
            } label: {
                Label(model.customTFT.map { "自定义 TFT：\($0.name)" } ?? "选择自定义 TFT 文件…",
                      systemImage: "folder")
            }
            .disabled(!canWrite)
            if model.customTFT != nil {
                Button {
                    model.requestWrite(.customTFT)
                } label: {
                    Label("写入自定义 TFT", systemImage: "exclamationmark.octagon")
                }
                .foregroundStyle(.red)
                .disabled(!canWrite)
            }
        } header: {
            Text("TFT · 板 0x23")
        } footer: {
            Text("TFT 写错可能导致仪表无法启动。")
        }
    }

    // MARK: - 灯条

    private var lightSection: some View {
        Section {
            ColorPicker("颜色", selection: $model.lastRGB, supportsOpacity: false)
            Button("发送到两侧灯条") { model.setHandleLight(model.lastRGB) }
                .disabled(!model.authenticated)

            HStack(spacing: 18) {
                preset("白", .white)
                preset("红", .red)
                preset("绿", .green)
                preset("蓝", .blue)
                preset("关", .black)
                Spacer()
            }
            .padding(.vertical, 4)

            DisclosureGroup("高级") {
                Toggle("第 4 字节固定 255", isOn: $model.rgbForceWhiteChannel)
                Toggle("使用无应答写", isOn: Binding(
                    get: { !model.rgbUseResponseWrite },
                    set: { model.rgbUseResponseWrite = !$0 }
                ))
            }
        } header: {
            Text("灯条")
        } footer: {
            Text("命令是即时生效的；换颜色不变说明车机固件不接受自定义灯色。")
        }
    }

    private func preset(_ name: String, _ color: Color) -> some View {
        Button {
            model.lastRGB = color
            model.setHandleLight(color)
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 26, height: 26)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 1))
                Text(name).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .disabled(!model.authenticated)
    }

    // MARK: - 进度

    private var progressSection: some View {
        Section("写入进度") {
            HStack {
                Text("\(Int(model.progress * 100))%")
                    .font(.title2.bold())
                    .monospacedDigit()
                Spacer()
                Text(model.progressDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ProgressView(value: model.progress)
            Text(model.stage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 日志

    private var logSection: some View {
        Section {
            Button {
                showLog = true
            } label: {
                HStack {
                    Text("运行日志")
                    Spacer()
                    Text("\(model.logLines.count) 行")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .foregroundStyle(.tertiary)
                }
            }
            if let last = model.logLines.last {
                Text(last)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } header: {
            Text("日志")
        }
    }

    // MARK: - 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本", value: "2.7.9")
            Picker("外观", selection: Binding(
                get: { model.appearance },
                set: { model.appearance = $0; model.persistAppearance() }
            )) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            Button("协议自检") { model.runSelfTest() }

            if !model.selfTestLines.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(model.selfTestLines.indices, id: \.self) { index in
                        Text(model.selfTestLines[index])
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    if let ok = model.selfTestOK {
                        Text(ok ? "自检通过" : "自检失败")
                            .font(.caption.bold())
                            .foregroundStyle(ok ? .green : .red)
                    }
                }
                .padding(.vertical, 2)
            }

            Button("免责声明") { model.showDisclaimer = true }
        } header: {
            Text("关于")
        } footer: {
            Text("基于上游 Android 2.7.9 的 SwiftUI + CoreBluetooth 移植。固件写入有风险，请确认车型与固件包匹配。")
        }
    }

    // MARK: - 文件导入

    private func handleImport(_ result: Result<[URL], Error>, isTFT: Bool) {
        guard canWrite else { return }
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            do {
                let data = try FirmwareCatalog.loadExternal(url: url)
                if isTFT {
                    model.customTFT = CustomFirmware(name: url.lastPathComponent, data: data)
                } else {
                    model.customDIS = CustomFirmware(name: url.lastPathComponent, data: data)
                }
                model.appendLog("[FW] 加载\(isTFT ? "TFT" : "DIS") \(url.lastPathComponent) (\(data.count) 字节)")
            } catch {
                model.alert = AlertState(title: "无法读取文件", message: error.localizedDescription)
            }
        case .failure(let error):
            model.alert = AlertState(title: "选择文件失败", message: error.localizedDescription)
        }
    }
}
