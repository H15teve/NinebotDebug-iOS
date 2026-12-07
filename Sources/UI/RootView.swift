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
    @State private var showDisclaimerDoc = false

    var body: some View {
        NavigationStack {
            ZStack {
                ConsoleBackground()
                ScrollView {
                    VStack(spacing: 16) {
                        header
                        if !model.busy, let update = availableUpdate, update.tagName != dismissedRelease,
                           let version = AppVersion(tag: update.tagName), let url = update.releaseURL {
                            updateBanner(update, version: version, url: url)
                        }
                        statusCard
                        authCard
                        firmwareCard
                        writeCard
                        if model.authenticated { lightCard }
                        if model.busy || !model.stage.isEmpty { progressCard }
                        moreCard
                    }
                    .frame(maxWidth: 700)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
            .background(ConsoleBackground().ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .alert(item: $model.alert) { state in
                Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
            .fileImporter(isPresented: $importingDIS, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                handleImport(result, isTFT: false)
            }
            .fileImporter(isPresented: $importingTFT, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                handleImport(result, isTFT: true)
            }
            .onAppear { model.verifyProfile() }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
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
        .sheet(isPresented: $model.showScanSheet) {
            ScanSheet(model: model)
        }
        .sheet(isPresented: $showDisclaimerDoc) {
            NavigationStack {
                DisclaimerDocumentView(colorScheme: .dark)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("完成") { showDisclaimerDoc = false }
                        }
                    }
            }
        }
        .fullScreenCover(isPresented: $model.showDisclaimer) {
            DisclaimerView(
                onAccept: { model.acceptDisclaimer() },
                onCancel: { model.showDisclaimer = false },
                colorScheme: .dark
            )
        }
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
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("发现新版本 \(version.label)")
                    .font(.subheadline.weight(.semibold))
                if let installedVersion {
                    Text("当前 \(installedVersion.label)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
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
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("关闭此版本的更新提醒")
        }
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 50, height: 50)
                Image(systemName: "wrench.and.screwdriver.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color(red: 0.16, green: 0.36, blue: 0.78))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("No.9调试")
                    .font(.system(size: 23, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("NINEBOT // CONSOLE")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.65))
            }
            Spacer()
            NavigationLink {
                LogView(model: model)
            } label: {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(Color.white.opacity(0.14)))
                    .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1))
            }
        }
    }

    // MARK: - 状态

    private var statusCard: some View {
        GlassCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Color(red: 0.09, green: 0.10, blue: 0.12))
                            .frame(width: 62, height: 62)
                        Image(systemName: model.connected ? "scooter" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.connected ? model.deviceTitle : "等待连接车辆")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(model.connected ? model.deviceMeta : "点击下方按钮选择 BLE 设备")
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    StatusChip(text: connectionLabel, color: connectionColor)
                }

                HStack(spacing: 8) {
                    Circle().fill(connectionColor).frame(width: 7, height: 7)
                    Text(model.status)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.8))
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.08)))

                if model.connected {
                    ConsoleButton(title: "断开连接", style: .secondary) { model.disconnect() }
                } else {
                    ConsoleButton(
                        title: model.scanning ? "扫描中…" : "连接车辆",
                        subtitle: model.scanning ? nil : "扫描 12 秒，选择广播名为 SN 的设备",
                        style: model.scanning ? .disabled : .primary
                    ) { model.startScan() }

                    HStack(spacing: 18) {
                        Button("设备列表") { model.showScanner() }
                        Button("重新扫描") { model.startScan() }
                            .disabled(model.scanning)
                        Spacer()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
                }
            }
        }
    }

    private var connectionLabel: String {
        if model.authenticated { return "已认证" }
        if model.connected { return "已连接" }
        return "未连接"
    }

    private var connectionColor: Color {
        if model.authenticated { return Color(red: 0.45, green: 0.95, blue: 0.65) }
        if model.connected { return Color(red: 1.0, green: 0.78, blue: 0.35) }
        return .white.opacity(0.7)
    }

    // MARK: - 认证

    private var authCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                ConsoleHeader(title: "连接与认证", chip: "ENCRYPTION2")

                if !model.connected {
                    Text("仪表通电后，在系统选择器里选择广播名为车辆 SN 的设备。配对需在车辆按键上确认。")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)

                    if model.lastDeviceID != nil {
                        Button {
                            model.reconnectLast()
                        } label: {
                            Label("高级：直连上次设备", systemImage: "link")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                } else if model.authenticated {
                    ConsoleRow(title: "Encryption2", value: "已认证")
                    ConsoleRow(title: "序列号", value: model.identity?.serial ?? "—")
                    ConsoleButton(title: "重新认证", style: .secondary) { model.loginWithSavedKey() }
                    if model.hasSavedKey {
                        Button(role: .destructive) {
                            model.forgetKey()
                        } label: {
                            Text("删除本机密钥")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color(red: 1.0, green: 0.5, blue: 0.55))
                        }
                    }
                } else {
                    ConsoleRow(title: "车端密钥", value: model.identity?.savedKey == true ? "已保存" : "未保存")
                    ConsoleRow(title: "本机密钥", value: model.hasSavedKey ? "Keychain" : "无")
                    ConsoleButton(title: "临时配对认证", subtitle: "60 秒内按下车辆按键",
                                  style: model.identity == nil ? .disabled : .primary) { model.pair() }
                    ConsoleButton(title: "使用本机密钥登录", subtitle: "发送 0x5D 认证帧",
                                  style: model.hasSavedKey ? .secondary : .disabled) { model.loginWithSavedKey() }
                    HStack(spacing: 16) {
                        Button("重新读取身份") {
                            Task {
                                do { _ = try await model.client.readIdentity() }
                                catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                            }
                        }
                        if model.hasSavedKey {
                            Button("删除本机密钥") { model.forgetKey() }
                        }
                        Spacer()
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
        }
    }
}

extension RootView {
    // MARK: - 固件方案

    var firmwareCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                ConsoleHeader(title: "固件方案", chip: model.profile.hasTFT ? "DIS + TFT" : "DIS")

                Picker(selection: Binding(
                    get: { model.profile },
                    set: { model.profile = $0; model.persistProfile(); model.verifyProfile() }
                )) {
                    ForEach(FirmwareProfile.allCases) { profile in
                        Text("\(profile.rawValue) · \(profile.subtitle)").tag(profile)
                    }
                } label: {
                    ConsoleRow(title: "型号", value: model.profile.subtitle)
                }
                .pickerStyle(.menu)
                .tint(.white)

                ConsoleDivider()

                ForEach(firmwareRows, id: \.fileName) { asset in
                    HStack(spacing: 9) {
                        Circle()
                            .fill(checkOK(asset) ? Color(red: 0.45, green: 0.95, blue: 0.6) : .white.opacity(0.3))
                            .frame(width: 6, height: 6)
                        Text(asset.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer(minLength: 6)
                        Text(checkLabel(asset))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(checkOK(asset) ? Color(red: 0.45, green: 0.95, blue: 0.6) : .white.opacity(0.45))
                    }
                }

                HStack(spacing: 16) {
                    Button("重新校验") { model.verifyProfile() }
                    NavigationLink("固件哈希") { FirmwareHashView(model: model) }
                    NavigationLink("固件对比") { FirmwareDiffView(model: model) }
                    Spacer()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    var firmwareRows: [FirmwareAsset] {
        [
            FirmwareCatalog.stock(for: model.profile),
            FirmwareCatalog.speed(for: model.profile),
            FirmwareCatalog.voltage(for: model.profile, stock: true),
            FirmwareCatalog.voltage(for: model.profile, stock: false),
            FirmwareCatalog.rescue(for: model.profile),
            FirmwareCatalog.tft(for: model.profile),
        ].compactMap { $0 }
    }

    func checkOK(_ asset: FirmwareAsset) -> Bool { model.checks[asset.fileName] == "OK" }

    func checkLabel(_ asset: FirmwareAsset) -> String {
        guard let value = model.checks[asset.fileName] else { return "待校验" }
        return value == "OK" ? "OK" : "失败"
    }

    // MARK: - 写入

    var writeCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                ConsoleHeader(title: "写入操作", chip: "DIS 0x01")

                if !model.authenticated {
                    Text("完成认证后解锁写入")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.55))
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                } else {
                    ConsoleButton(title: "恢复原厂固件",
                                  subtitle: FirmwareCatalog.stock(for: model.profile).fileName,
                                  style: canWrite ? .primary : .disabled) { model.requestWrite(.disStock) }
                    ConsoleButton(title: "写入显示解锁",
                                  subtitle: model.profile.isThirdPartySpeed ? "第三方上传固件" : "只改显示限速",
                                  style: canWrite ? .secondary : .disabled) { model.requestWrite(.disSpeed) }

                    if model.profile == .mzmix2024 {
                        ConsoleButton(title: "写入灯效固件 v6",
                                      subtitle: "DIS v601 专用，刷完才有灯光设置",
                                      style: canWrite ? .secondary : .disabled) { model.requestWrite(.lightingFirmware) }
                    }
                    if model.profile == .f2z110 {
                        ConsoleButton(title: "写入 F2Z 救砖固件",
                                      subtitle: "MZ2024 兼容层，仅限被引导层拒绝时",
                                      style: canWrite ? .secondary : .disabled) { model.requestWrite(.disRescue) }
                    }
                    if model.profile.hasVoltageOptions {
                        ConsoleButton(title: "原厂 + 时间电压",
                                      subtitle: FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName,
                                      style: canWrite ? .secondary : .disabled) { model.requestWrite(.disVoltageStock) }
                        ConsoleButton(title: "显示解锁 + 时间电压",
                                      subtitle: FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName,
                                      style: canWrite ? .secondary : .disabled) { model.requestWrite(.disVoltageUnlock) }
                    }

                    ConsoleDivider()

                    HStack(spacing: 12) {
                        Button {
                            importingDIS = true
                        } label: {
                            Text(model.customDIS.map { "自定义 DIS：\($0.name)" } ?? "选择自定义 DIS…")
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .foregroundStyle(.white.opacity(0.75))

                        Button("写入") { model.requestWrite(.customDIS) }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(model.customDIS == nil ? .white.opacity(0.3) : Color(red: 1, green: 0.6, blue: 0.6))
                            .disabled(model.customDIS == nil)
                    }

                    if model.profile.hasTFT {
                        ConsoleButton(title: "恢复 TFT 原厂",
                                      subtitle: FirmwareCatalog.tft(for: model.profile)?.fileName,
                                      style: canWrite ? .secondary : .disabled) { model.requestWrite(.tftStock) }
                        Button {
                            importingTFT = true
                        } label: {
                            Text(model.customTFT.map { "自定义 TFT：\($0.name)" } ?? "选择自定义 TFT…")
                                .font(.system(size: 12))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                }
            }
        }
    }

    var canWrite: Bool { model.authenticated && !model.busy && model.selfTestOK == true }

    // MARK: - 灯光

    var lightCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 12) {
                ConsoleHeader(title: "灯光", chip: "F0 · F1 · F2 · F3 · F5")

                ColorPicker("灯条颜色", selection: $model.lastRGB, supportsOpacity: false)
                    .font(.system(size: 13))
                ConsoleButton(title: "发送到两侧灯条", style: .secondary) {
                    model.setHandleLight(model.lastRGB)
                }

                if model.profile == .mzmix2024 {
                    DisclosureGroup {
                        Toggle("启用", isOn: $model.throttle.enabled)
                        HStack {
                            Text("阈值")
                            Slider(value: Binding(
                                get: { Double(model.throttle.thresholdPercent) },
                                set: { model.throttle.thresholdPercent = Int($0.rounded()) }
                            ), in: 0...100, step: 1)
                            Text("\(model.throttle.thresholdPercent)%")
                                .font(.caption.monospacedDigit())
                                .frame(width: 38, alignment: .trailing)
                        }
                        Picker("来源", selection: $model.throttle.source) {
                            Text("A · mcu_handle").tag(0)
                            Text("B · handle_ad").tag(1)
                            Text("C · vcu_can").tag(2)
                        }
                        HStack(spacing: 14) {
                            Button("读取设置") { model.readThrottle() }
                            Button("读取输入") { model.readThrottleInputs() }
                            Button("写入") { model.writeThrottle() }
                            Spacer()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    } label: {
                        Text("油门爆闪（F2/F3）").font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    }

                    DisclosureGroup {
                        HStack(spacing: 14) {
                            Button("读取灯效") { model.readLighting() }
                            Button("写入灯效") { model.writeLighting() }
                            Button("默认") { model.resetLighting() }
                            Spacer()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                        HStack(spacing: 14) {
                            Button("读 P 呼吸") { model.readPBreathe() }
                            Button("写 P 呼吸") { model.writePBreathe() }
                            Button("清峰值") { model.clearPowerPeak() }
                            Spacer()
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.75))
                    } label: {
                        Text("灯效 / P 呼吸 / 功率（F0·F1·F4·F5）")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                    }
                }
            }
        }
    }

    // MARK: - 进度

    var progressCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(model.progress * 100))%")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Spacer()
                    Text(model.progressDetail)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.6))
                }
                ProgressView(value: model.progress)
                    .tint(.white)
                Text(model.stage)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    // MARK: - 更多

    var moreCard: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 6) {
                ConsoleHeader(title: "更多")

                NavigationLink { FirmwareHashView(model: model) } label: {
                    ConsoleRow(title: "固件哈希", icon: "number", chevron: true)
                }
                NavigationLink { FirmwareDiffView(model: model) } label: {
                    ConsoleRow(title: "固件对比", icon: "arrow.left.arrow.right", chevron: true)
                }
                NavigationLink { SavedKeysView(model: model) } label: {
                    ConsoleRow(title: "已保存密钥", value: "\(model.savedKeys.count)", icon: "key.fill", chevron: true)
                }
                NavigationLink { LogView(model: model) } label: {
                    ConsoleRow(title: "运行日志", value: "\(model.logLines.count) 行", icon: "text.alignleft", chevron: true)
                }

                ConsoleDivider()

                HStack {
                    ConsoleRow(title: "外观", icon: "circle.lefthalf.filled")
                    Picker("外观", selection: Binding(
                        get: { model.appearance },
                        set: { model.appearance = $0; model.persistAppearance() }
                    )) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .tint(.white)
                }

                Button {
                    model.runSelfTest()
                } label: {
                    ConsoleRow(title: "协议自检",
                               value: model.selfTestOK == nil ? "未运行" : (model.selfTestOK == true ? "通过" : "失败"),
                               icon: "checkmark.seal", chevron: true)
                }

                Button {
                    showDisclaimerDoc = true
                } label: {
                    ConsoleRow(title: "免责声明", icon: "exclamationmark.shield", chevron: true)
                }

                Text("版本 2.8.0 · 基于上游 Android 2.8.0 的 SwiftUI + CoreBluetooth 移植")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.4))
                    .padding(.top, 6)
            }
        }
    }

    // MARK: - 文件导入

    func handleImport(_ result: Result<[URL], Error>, isTFT: Bool) {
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
