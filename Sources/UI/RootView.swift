import SwiftUI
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

    var body: some View {
        NavigationStack {
            ZStack {
                Color.nbBackground.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        if !model.busy, let update = availableUpdate, update.tagName != dismissedRelease,
                           let version = AppVersion(tag: update.tagName), let url = update.releaseURL {
                            updateBanner(update, version: version, url: url)
                        }
                        headerCard
                        connectCard
                        firmwareCard
                        disCard
                        if model.profile.hasTFT { tftCard }
                        lightCard
                        if model.busy || !model.stage.isEmpty { progressCard }
                        logCard
                        aboutCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("九号调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.nbBackground, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .alert(item: $model.alert) { state in
                Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
        }
        .tint(.nbAccent)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $model.showScanSheet) {
            ScanSheet(model: model)
        }
        .fullScreenCover(isPresented: $model.showDisclaimer) {
            DisclaimerView {
                model.acceptDisclaimer()
            } onCancel: {
                model.showDisclaimer = false
            }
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
        .fileImporter(
            isPresented: $importingDIS,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let data = try FirmwareCatalog.loadExternal(url: url)
                    model.customDIS = CustomFirmware(name: url.lastPathComponent, data: data)
                    model.appendLog("[FW] 加载自定义 DIS \(url.lastPathComponent) (\(data.count) 字节)")
                } catch {
                    model.alert = AlertState(title: "无法读取文件", message: error.localizedDescription)
                }
            case .failure(let error):
                model.alert = AlertState(title: "选择文件失败", message: error.localizedDescription)
            }
        }
        .fileImporter(
            isPresented: $importingTFT,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let data = try FirmwareCatalog.loadExternal(url: url)
                    model.customTFT = CustomFirmware(name: url.lastPathComponent, data: data)
                    model.appendLog("[FW] 加载自定义 TFT \(url.lastPathComponent) (\(data.count) 字节)")
                } catch {
                    model.alert = AlertState(title: "无法读取文件", message: error.localizedDescription)
                }
            case .failure(let error):
                model.alert = AlertState(title: "选择文件失败", message: error.localizedDescription)
            }
        }
        .onAppear {
            model.verifyProfile()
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

    // MARK: - 顶部

    private func updateBanner(_ update: ReleaseUpdate, version: AppVersion, url: URL) -> some View {
        Card(padding: 12) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.nbAccent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("发现新版本 \(version.label)")
                        .font(.subheadline.weight(.semibold))
                    if let installedVersion {
                        Text("当前 \(installedVersion.label)")
                            .font(.caption)
                            .foregroundStyle(Color.nbTextDim)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Link("更新", destination: url)
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .foregroundStyle(Color.nbBackground)
                    .accessibilityHint("打开 GitHub 发布页")
                Button {
                    dismissedRelease = update.tagName
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(Color.nbTextDim)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭此版本的更新提醒")
            }
        }
    }

    private var headerCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    StatusPill(text: connectionLabel, color: connectionColor)
                    Spacer()
                    Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-") · iOS")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.nbTextDim)
                }

                HStack(alignment: .center, spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.nbAccent.opacity(0.1))
                            .frame(width: 48, height: 48)
                        Image(systemName: "scooter")
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.nbAccent)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(model.deviceTitle)
                            .font(.system(size: 18, weight: .bold, design: .rounded))
                        Text(model.deviceMeta)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.nbTextDim)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }

                Text(model.status)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(connectionColor)
                    .frame(maxWidth: .infinity, alignment: .leading)

                HStack(spacing: 10) {
                    Button {
                        model.startScan()
                    } label: {
                        Label(model.scanning ? "扫描中…" : "扫描车辆",
                              systemImage: "dot.radiowaves.left.and.right")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.nbAccent)
                    .foregroundStyle(.black)
                    .disabled(model.scanning)

                    Button {
                        model.showScanner()
                    } label: {
                        Label("设备列表", systemImage: "list.bullet")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                    .tint(.nbStroke)
                }
            }
        }
    }

    private var connectionLabel: String {
        if model.authenticated { return "已认证" }
        if model.connected { return "已连接" }
        return model.bluetoothState == .poweredOn ? "蓝牙就绪" : "未连接"
    }

    private var connectionColor: Color {
        if model.authenticated { return .nbAccent }
        if model.connected { return .nbWarn }
        return .nbTextDim
    }

    // MARK: - 认证

    private var connectCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "连接与认证", trailing: model.identity?.maskedSerial)

                HStack(spacing: 8) {
                    infoChip("车辆密钥", model.identity == nil ? "—" : (model.identity!.savedKey ? "已保存" : "未保存"),
                             ok: model.identity?.savedKey == true)
                    infoChip("本机密钥", model.hasSavedKey ? "Keychain" : "无", ok: model.hasSavedKey)
                }

                if model.lastDeviceID != nil {
                    ActionButton(
                        title: "直连上次设备",
                        subtitle: model.lastDeviceName.isEmpty ? "绕过扫描直接连接" : model.lastDeviceName,
                        icon: "arrow.triangle.2.circlepath",
                        enabled: !model.connected && !model.busy
                    ) { model.reconnectLast() }
                }

                ActionButton(
                    title: "临时配对",
                    subtitle: "需要 60 秒内按下车辆按键确认",
                    icon: "key.horizontal",
                    enabled: model.identity != nil && !model.busy
                ) { model.pair() }

                ActionButton(
                    title: "使用本机密钥登录",
                    subtitle: model.hasSavedKey ? "Keychain 中已保存该车辆密钥" : "尚未保存密钥",
                    icon: "person.badge.key",
                    enabled: model.hasSavedKey && !model.busy
                ) { model.loginWithSavedKey() }

                HStack(spacing: 10) {
                    Button("重新读取身份") {
                        Task {
                            do { _ = try await model.client.readIdentity() }
                            catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                        }
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .disabled(model.busy || model.connected == false)

                    if model.hasSavedKey {
                        Button("删除本机密钥", role: .destructive) { model.forgetKey() }
                            .font(.system(size: 12, weight: .semibold))
                    }

                    Spacer()

                    Button("断开") { model.disconnect() }
                        .font(.system(size: 12, weight: .semibold))
                        .disabled(!model.connected)
                }
                .buttonStyle(.bordered)
                .tint(.nbStroke)
            }
        }
    }

    private func infoChip(_ title: String, _ value: String, ok: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(Color.nbTextDim)
            Text(value).font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(ok ? Color.nbAccent : Color.white)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.nbCardDeep))
    }

    // MARK: - 固件型号

    private var firmwareCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "固件型号", trailing: model.profile.hasTFT ? "支持 DIS/TFT" : "仅 DIS")

                Picker("固件型号", selection: $model.profile) {
                    ForEach(FirmwareProfile.allCases) { profile in
                        Text("\(profile.rawValue) · \(profile.subtitle)").tag(profile)
                    }
                }
                .pickerStyle(.menu)
                .tint(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onChange(of: model.profile) { _ in
                    model.persistProfile()
                    model.verifyProfile()
                }

                ForEach(firmwareRows, id: \.fileName) { asset in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(checkColor(asset).opacity(0.9))
                            .frame(width: 6, height: 6)
                        Text(asset.label)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.85))
                        Spacer()
                        Text(checkText(asset))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(checkColor(asset))
                            .lineLimit(1)
                    }
                }

                Button("重新校验内置固件") { model.verifyProfile() }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.bordered)
                    .tint(.nbStroke)
            }
        }
    }

    private var firmwareRows: [FirmwareAsset] {
        FirmwareCatalog.assets(for: model.profile)
    }

    private func checkText(_ asset: FirmwareAsset) -> String {
        guard let value = model.checks[asset.fileName] else { return "待校验" }
        return value == "OK" ? "SHA-256 OK" : "校验失败"
    }

    private func checkColor(_ asset: FirmwareAsset) -> Color {
        guard let value = model.checks[asset.fileName] else { return .nbTextDim }
        return value == "OK" ? .nbAccent : .nbDanger
    }

    // MARK: - DIS

    private var disCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "DIS 固件操作", trailing: "板 ID 0x01")

                ActionButton(
                    title: "写入 DIS 原厂",
                    subtitle: FirmwareCatalog.stock(for: model.profile).fileName,
                    icon: "arrow.down.doc",
                    enabled: canWrite
                ) { model.requestWrite(.disStock) }

                ActionButton(
                    title: "写入 DIS 显示解锁",
                    subtitle: model.profile.isThirdPartySpeed
                        ? "第三方用户上传固件 · 仅改显示限速"
                        : "只解除速度显示上限，不含时间电压/灯条修改",
                    icon: "speedometer",
                    style: .danger,
                    enabled: canWrite
                ) { model.requestWrite(.disSpeed) }

                if let rescue = FirmwareCatalog.rescue(for: model.profile) {
                    ActionButton(title: "F2z DIS 兼容救砖",
                                 subtitle: rescue.fileName,
                                 icon: "exclamationmark.triangle",
                                 style: .danger,
                                 enabled: canWrite) {
                        model.requestWrite(.disRescue)
                    }
                }

                if model.profile.hasVoltageOptions {
                    Divider().overlay(Color.nbStroke)
                    Text("时间电压（V1 0xB1 / V2 0x33）")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.nbTextDim)
                    ActionButton(title: "原厂 + 时间电压",
                                 subtitle: FirmwareCatalog.voltage(for: model.profile, stock: true)?.fileName,
                                 icon: "clock", enabled: canWrite) {
                        model.requestWrite(.disVoltageStock)
                    }
                    ActionButton(title: "显示解锁 + 时间电压",
                                 subtitle: FirmwareCatalog.voltage(for: model.profile, stock: false)?.fileName,
                                 icon: "clock.badge.checkmark", style: .danger, enabled: canWrite) {
                        model.requestWrite(.disVoltageUnlock)
                    }
                }

                Divider().overlay(Color.nbStroke)

                Text("自定义 DIS 固件")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.nbTextDim)
                Button {
                    importingDIS = true
                } label: {
                    Label(model.customDIS.map { "\($0.name) · \($0.size) B" } ?? "选择系统文件…",
                          systemImage: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(.nbStroke)

                ActionButton(title: "写入自定义 DIS",
                             subtitle: "不经哈希白名单，写入前请再次核对来源",
                             icon: "exclamationmark.triangle",
                             style: .danger,
                             enabled: canWrite && model.customDIS != nil) {
                    model.requestWrite(.customDIS)
                }
            }
        }
    }

    // MARK: - TFT

    private var tftCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "TFT 固件操作", trailing: "板 ID 0x23")

                ActionButton(
                    title: "写入 TFT 原厂",
                    subtitle: FirmwareCatalog.tft(for: model.profile)?.fileName ?? "当前型号无内置 TFT 固件",
                    icon: "rectangle.on.rectangle",
                    enabled: canWrite && FirmwareCatalog.tft(for: model.profile) != nil
                ) { model.requestWrite(.tftStock) }

                Button {
                    importingTFT = true
                } label: {
                    Label(model.customTFT.map { "\($0.name) · \($0.size) B" } ?? "选择自定义 TFT 文件…",
                          systemImage: "folder")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.bordered)
                .tint(.nbStroke)

                ActionButton(title: "写入自定义 TFT",
                             subtitle: "TFT 写错可能导致仪表无法启动",
                             icon: "exclamationmark.octagon",
                             style: .danger,
                             enabled: canWrite && model.customTFT != nil) {
                    model.requestWrite(.customTFT)
                }
            }
        }
    }

    // MARK: - 灯条

    private var lightCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "灯条颜色", trailing: "DIS handle 142/157")
                HStack(spacing: 12) {
                    ColorPicker("颜色", selection: $model.lastRGB, supportsOpacity: false)
                        .labelsHidden()
                    Text("两侧 RGB 灯条")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.nbTextDim)
                    Spacer()
                    Button("发送") { model.setHandleLight(model.lastRGB) }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(.nbAccent)
                        .foregroundStyle(.black)
                        .disabled(!model.authenticated)
                }
            }
        }
    }

    // MARK: - 进度

    private var progressCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "写入进度", trailing: model.progressDetail)
                ProgressView(value: model.progress)
                    .tint(.nbAccent)
                Text(model.stage)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.nbAccent)
            }
        }
    }

    // MARK: - 日志

    private var logCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionTitle(text: "运行日志", trailing: "\(model.logLines.count) 行")
                    Button("清空") { model.clearLog() }
                        .font(.system(size: 11))
                        .buttonStyle(.borderless)
                        .foregroundStyle(Color.nbTextDim)
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(model.logLines.indices, id: \.self) { index in
                                Text(model.logLines[index])
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(Color.white.opacity(0.72))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .id(index)
                            }
                        }
                    }
                    .frame(maxHeight: 190)
                    .onChange(of: model.logLines.count) { count in
                        withAnimation(.linear(duration: 0.15)) {
                            proxy.scrollTo(max(0, count - 1), anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private var aboutCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                SectionTitle(text: "关于")
                Text("Ninebot Debug 的 iOS 原生移植：Encryption2 认证、DIS/TFT IAP 写入与回滚、灯条颜色。协议与固件资源来自上游 Android 项目，逻辑逐函数对应。")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.nbTextDim)
                HStack(spacing: 10) {
                    Button("查看写入免责声明") { model.showDisclaimer = true }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.bordered)
                        .tint(.nbStroke)
                    Button("协议自检") { model.runSelfTest() }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.bordered)
                        .tint(.nbStroke)
                }

                if !model.selfTestLines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.selfTestLines.indices, id: \.self) { index in
                            Text(model.selfTestLines[index])
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                        }
                        if model.selfTestOK != true {
                    Text("⚠️ 自检未通过前，写入按钮会被拒绝")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.nbWarn)
                }
                if let ok = model.selfTestOK {
                            Text(ok ? "自检通过：可以继续操作" : "自检失败：请勿执行固件写入")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(ok ? Color.nbAccent : Color.nbDanger)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.nbCardDeep))
                }
                Text("固件写入会影响车辆设备。请确认目标板 ID、车型和固件包匹配，电量充足且过程中不要断电。")
                    .font(.system(size: 10))
                    .foregroundStyle(Color.nbDanger.opacity(0.85))
            }
        }
    }

    private var canWrite: Bool {
        model.authenticated && !model.busy
    }
}
