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
    @State private var showLog = false
    @State private var showHashes = false
    @State private var showDiff = false
    @State private var showSavedPairings = false

    var body: some View {
        NavigationStack {
            ZStack {
                GradientBackground()
                ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 16) {
                        if !model.busy, let update = availableUpdate, update.tagName != dismissedRelease,
                           let version = AppVersion(tag: update.tagName), let url = update.releaseURL {
                            updateBanner(update, version: version, url: url)
                        }
                        stageBar
                        heroCard
                        authCard
                        firmwareCard
                        writeCard
                        if model.profile.hasTFT { tftCard }
                        lightCard
                        if model.busy || !model.stage.isEmpty { progressCard }
                        logCard
                        aboutCard
                    }
                    .frame(maxWidth: 680)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 28)
                }
                .scrollIndicators(.hidden)
                .onChange(of: model.authenticated) { ok in
                    guard ok else { return }
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo("write", anchor: .top)
                    }
                }
                }
            }
            .navigationTitle("九号调试")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .alert(item: $model.alert) { state in
                Alert(title: Text(state.title), message: Text(state.message), dismissButton: .default(Text("好")))
            }
        }
        .tint(.nbAccent)
        .preferredColorScheme(model.appearance.colorScheme)
        .sheet(isPresented: $model.showScanSheet) {
            ScanSheet(model: model)
        }
        .sheet(isPresented: $showSavedPairings) {
            SavedPairingsView(model: model)
        }
        .sheet(isPresented: $showHashes) {
            FirmwareHashSheet(model: model)
        }
        .sheet(isPresented: $showDiff) {
            FirmwareDiffSheet(model: model)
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
        .fileImporter(
            isPresented: $importingDIS,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result, isTFT: false)
        }
        .fileImporter(
            isPresented: $importingTFT,
            allowedContentTypes: [.data],
            allowsMultipleSelection: false
        ) { result in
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
                    .foregroundStyle(Color.nbOnAccent)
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

    private var heroCard: some View {
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    StatusPill(text: connectionLabel, color: connectionColor)
                    Spacer()
                    Text("v\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-") · iOS")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.nbTextDim)
                }

                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color.nbAccent.opacity(0.22), Color.nbAccent.opacity(0.06)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 56, height: 56)
                        Image(systemName: model.connected ? "scooter" : "antenna.radiowaves.left.and.right")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(Color.nbAccent)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(model.deviceTitle)
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .lineLimit(1)
                        Text(model.deviceMeta)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.nbTextDim)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }

                HStack(alignment: .top, spacing: 7) {
                    Circle()
                        .fill(connectionColor)
                        .frame(width: 6, height: 6)
                        .padding(.top, 5)
                    Text(model.status)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.nbText.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !model.connected {
                    HStack(spacing: 10) {
                        Button {
                            model.startScan()
                        } label: {
                            Label(model.scanning ? "扫描中…" : "扫描车辆",
                                  systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 13)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.nbAccent)
                        .foregroundStyle(Color.nbOnAccent)
                        .disabled(model.scanning)

                        Button {
                            model.showScanner()
                        } label: {
                            Image(systemName: "list.bullet")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(width: 52, height: 46)
                        }
                        .buttonStyle(.bordered)
                        .tint(.nbStroke)
                        .disabled(model.scanning)
                    }
                } else {
                    HStack(spacing: 10) {
                        Image(systemName: model.authenticated ? "checkmark.seal.fill" : "key.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(model.authenticated ? Color.nbAccent : Color.nbWarn)
                        Text(model.authenticated ? "已认证，向下滚动选择固件并写入" : "下一步：完成认证后可写入固件")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.nbTextDim)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(Color.nbTextDim)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13).fill(Color.nbCardDeep))
                }

                HStack(spacing: 16) {
                    if model.connected {
                        InlineAction(title: "断开连接", icon: "bolt.slash") { model.disconnect() }
                    } else if model.lastDeviceID != nil {
                        InlineAction(title: "直连上次设备", icon: "arrow.triangle.2.circlepath") { model.reconnectLast() }
                    }
                    Spacer()
                    if let identity = model.identity {
                        Text(identity.savedKey ? "车辆已存密钥" : "车辆无密钥")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.nbTextDim)
                    }
                }
                if model.selfTestOK != true {
                    Text("协议自检未通过前，写入按钮不可用（在「关于」里运行）")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.nbWarn)
                }
            }
        }
    }

    private var stageIndex: Int {
        if model.authenticated { return 2 }
        if model.connected { return 1 }
        return 0
    }

    private var stageBar: some View {
        HStack(spacing: 6) {
            ForEach(0..<3, id: \.self) { index in
                let title = ["连接", "认证", "写入"][index]
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(index <= stageIndex ? Color.nbAccent : Color.nbCardDeep)
                            .frame(width: 20, height: 20)
                        if index < stageIndex {
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color.nbOnAccent)
                        } else {
                            Text("\(index + 1)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .foregroundStyle(index == stageIndex ? Color.nbOnAccent : Color.nbTextDim)
                        }
                    }
                    Text(title)
                        .font(.system(size: 11, weight: index == stageIndex ? .semibold : .regular))
                        .foregroundStyle(index == stageIndex ? Color.nbText : Color.nbTextDim)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.nbCard))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.nbStroke, lineWidth: 1))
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

    private var authCard: some View {
        Card {
            if model.authenticated {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(Color.nbAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Encryption2 已认证")
                            .font(.system(size: 13, weight: .semibold))
                        Text(model.identity?.maskedSerial ?? "")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(Color.nbTextDim)
                    }
                    Spacer()
                    InlineAction(title: "重新认证", icon: "arrow.clockwise") { model.loginWithSavedKey() }
                }
            } else {
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle(text: "连接与认证", trailing: model.identity?.maskedSerial)

                VStack(spacing: 12) {
                    StepRow(
                        index: 1,
                        title: "读取车辆身份",
                        detail: model.identity.map { "SN \($0.serial)" } ?? "连接后自动读取（precomm / 0x5B）",
                        state: model.identity == nil ? .current : .done
                    )
                    StepRow(
                        index: 2,
                        title: "Encryption2 认证",
                        detail: model.authenticated
                            ? "已认证，可以执行固件写入"
                            : (model.hasSavedKey ? "本机 Keychain 已保存密钥" : "需要临时配对，按车上按键确认"),
                        state: model.authenticated ? .done : (model.identity == nil ? .idle : .current)
                    )
                }

                Divider().overlay(Color.nbStroke)

                ActionButton(
                    title: model.authenticated ? "已认证" : "临时配对",
                    subtitle: model.identity == nil
                        ? "先连接车辆"
                        : "60 秒内按下车辆按键确认，成功后密钥存 Keychain",
                    icon: "key.horizontal",
                    style: model.authenticated ? .ghost : .secondary,
                    enabled: model.identity != nil && !model.busy && !model.authenticated
                ) { model.pair() }

                ActionButton(
                    title: "使用本机密钥登录",
                    subtitle: model.hasSavedKey ? "发送 0x5D 认证帧" : "本机还没有这台车的密钥",
                    icon: "person.badge.key",
                    enabled: model.hasSavedKey && !model.busy
                ) { model.loginWithSavedKey() }

                HStack(spacing: 14) {
                    InlineAction(title: "重新读取身份", icon: "arrow.clockwise") {
                        Task {
                            do { _ = try await model.client.readIdentity() }
                            catch { model.alert = AlertState(title: "读取失败", message: error.localizedDescription) }
                        }
                    }
                    if model.hasSavedKey {
                        InlineAction(title: "删除本机密钥", icon: "trash", destructive: true) { model.forgetKey() }
                    }
                    Spacer()
                    if model.lastDeviceID != nil {
                        InlineAction(title: "直连上次设备", icon: "link") { model.reconnectLast() }
                    }
                }
            }
            }
        }
    }

    // MARK: - 固件方案

    private var firmwareCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "固件方案", trailing: model.profile.hasTFT ? "DIS + TFT" : "仅 DIS")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(FirmwareProfile.allCases) { profile in
                            let available = model.canBrowseProfile(profile)
                            Chip(
                                title: profile.rawValue,
                                subtitle: profile.subtitle,
                                selected: available && model.profile == profile
                            ) {
                                model.selectProfile(profile)
                            }
                            .disabled(model.busy || !available)
                            .opacity(available ? 1 : 0.38)
                        }
                    }
                    .padding(.vertical, 2)
                }

                if !model.authenticated || model.compatibleProfiles.isEmpty {
                    Text(model.authenticated ? "当前车辆没有匹配的固件" : "可浏览所有固件，完成车辆认证后才能写入")
                        .font(.footnote)
                        .foregroundStyle(Color.nbTextDim)
                }

                VStack(spacing: 7) {
                    ForEach(model.canBrowseProfile(model.profile) ? firmwareRows : [], id: \.fileName) { asset in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(checkColor(asset).opacity(0.9))
                                .frame(width: 5, height: 5)
                            Text(asset.label)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.nbText.opacity(0.82))
                            Spacer(minLength: 6)
                            Text(checkText(asset))
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(checkColor(asset))
                                .lineLimit(1)
                        }
                    }
                }

                HStack(spacing: 14) {
                    InlineAction(title: "查看固件哈希", icon: "number") { showHashes = true }
                    InlineAction(title: "固件对比", icon: "arrow.left.arrow.right") { showDiff = true }
                    InlineAction(title: "重新校验", icon: "checkmark.shield") { model.verifyProfile() }
                    Spacer()
                }
            }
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

    private func checkText(_ asset: FirmwareAsset) -> String {
        guard let value = model.checks[asset.fileName] else { return "待校验" }
        return value == "OK" ? "SHA OK" : "校验失败"
    }

    private func checkColor(_ asset: FirmwareAsset) -> Color {
        guard let value = model.checks[asset.fileName] else { return .nbTextDim }
        return value == "OK" ? .nbAccent : .nbDanger
    }

    // MARK: - 写入

    private var writeCard: some View {
        Card {
            if !model.authenticated {
                HStack(spacing: 12) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.nbTextDim)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("写入操作已锁定")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.nbTextDim)
                        Text("完成上一步的 Encryption2 认证后解锁")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.nbTextDim)
                    }
                    Spacer()
                }
            } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "写入操作", trailing: "DIS 板 0x01")

                ActionButton(
                    title: "恢复原厂固件",
                    subtitle: FirmwareCatalog.stock(for: model.profile).label,
                    icon: "arrow.down.doc",
                    enabled: canWrite && model.profile != .f2z110max2401
                ) { model.requestWrite(.disStock) }

                ActionButton(
                    title: "写入显示解锁",
                    subtitle: FirmwareCatalog.speed(for: model.profile).label,
                    icon: "speedometer",
                    style: .danger,
                    enabled: canWrite && model.profile != .f2z110max2401
                ) { model.requestWrite(.disSpeed) }

                if model.profile == .f2z110max2401 {
                    Text("DIS 2401 目前仅供校验和比较。上游尚未提供独立的车型序列号前缀。")
                        .font(.footnote)
                        .foregroundStyle(Color.nbTextDim)
                }

                if model.profile == .f2z110 {
                    ActionButton(
                        title: "写入 F2Z 救砖固件",
                        subtitle: FirmwareCatalog.rescue(for: model.profile).map { "\($0.label) · 仅用于被引导层拒绝 raw F2ZVCU 时" },
                        icon: "bandage",
                        style: .danger,
                        enabled: canWrite
                    ) { model.requestWrite(.disRescue) }
                }

                if model.profile.hasVoltageOptions {
                    Divider().overlay(Color.nbStroke)
                    Text("时间电压变体")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(1)
                        .foregroundStyle(Color.nbTextDim)
                    ActionButton(
                        title: "原厂 + 时间电压",
                        subtitle: FirmwareCatalog.voltage(for: model.profile, stock: true)?.label,
                        icon: "clock", enabled: canWrite
                    ) { model.requestWrite(.disVoltageStock) }
                    ActionButton(
                        title: "显示解锁 + 时间电压",
                        subtitle: FirmwareCatalog.voltage(for: model.profile, stock: false)?.label,
                        icon: "clock.badge.checkmark", style: .danger, enabled: canWrite
                    ) { model.requestWrite(.disVoltageUnlock) }
                }

                Divider().overlay(Color.nbStroke)

                HStack(spacing: 10) {
                    Button {
                        importingDIS = true
                    } label: {
                        Label(model.customDIS.map { "\($0.name) · \($0.size) B" } ?? "选择自定义 DIS 文件…",
                              systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.bordered)
                    .tint(.nbStroke)
                    .disabled(!canWrite)

                    Button("写入") { model.requestWrite(.customDIS) }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.bordered)
                        .tint(.nbDanger)
                        .disabled(!canWrite || model.customDIS == nil)
                }
                Text("自定义文件不经哈希白名单，只校验 8 字节对齐。")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.nbTextDim)
            }
            }
        }
        .id("write")
    }

    private var tftCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "TFT 彩屏", trailing: "板 0x23")

                ActionButton(
                    title: model.profile == .f2z110 ? "写入临时 TFT 固件" : "恢复 TFT 原厂",
                    subtitle: FirmwareCatalog.tft(for: model.profile)?.label ?? "当前型号无内置 TFT 固件",
                    icon: "rectangle.on.rectangle",
                    enabled: canWrite && FirmwareCatalog.tft(for: model.profile) != nil
                ) { model.requestWrite(.tftStock) }

                HStack(spacing: 10) {
                    Button {
                        importingTFT = true
                    } label: {
                        Label(model.customTFT.map { "\($0.name) · \($0.size) B" } ?? "选择自定义 TFT 文件…",
                              systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.bordered)
                    .tint(.nbStroke)
                    .disabled(!canWrite)

                    Button("写入") { model.requestWrite(.customTFT) }
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.bordered)
                        .tint(.nbDanger)
                        .disabled(!canWrite || model.customTFT == nil)
                }
                Text("TFT 写错可能导致仪表无法启动。")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.nbDanger.opacity(0.8))
            }
        }
    }


    // MARK: - 灯条

    private var lightCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "灯条颜色", trailing: "handle 142 / 157")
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
                        .foregroundStyle(Color.nbOnAccent)
                        .disabled(!model.authenticated)
                }

                HStack(spacing: 16) {
                    Text("测试色")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.nbTextDim)
                    presetDot("白", .white)
                    presetDot("红", .red)
                    presetDot("绿", .green)
                    presetDot("蓝", .blue)
                    presetDot("关", .black)
                    Spacer()
                }

                DisclosureGroup("高级") {
                    VStack(spacing: 6) {
                        Toggle("第 4 字节固定 255（可能是开关位而非白通道）", isOn: $model.rgbForceWhiteChannel)
                            .font(.system(size: 11))
                            .tint(.nbAccent)
                        Toggle("使用无应答写（和安卓一致）", isOn: Binding(
                            get: { !model.rgbUseResponseWrite },
                            set: { model.rgbUseResponseWrite = !$0 }
                        ))
                        .font(.system(size: 11))
                        .tint(.nbAccent)
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.nbTextDim)
                Text("彩色不亮、白色能亮：把「第 4 字节固定 255」关掉再试。两种都不亮：先在仪表菜单里把灯效切到自定义/蓝牙模式。")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.nbTextDim)
            }
        }
    }

    private func presetDot(_ name: String, _ color: Color) -> some View {
        Button {
            model.lastRGB = color
            model.setHandleLight(color)
        } label: {
            VStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.nbStroke, lineWidth: 1))
                Text(name)
                    .font(.system(size: 9))
                    .foregroundStyle(Color.nbTextDim)
            }
        }
        .buttonStyle(.plain)
        .disabled(!model.authenticated)
    }

    // MARK: - 进度 / 日志

    private var progressCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Int(model.progress * 100))%")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.nbAccent)
                    Spacer()
                    Text(model.progressDetail)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.nbTextDim)
                }
                ProgressView(value: model.progress)
                    .tint(.nbAccent)
                Text(model.stage)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.nbText.opacity(0.7))
            }
        }
    }

    private var logCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionTitle(text: "运行日志", trailing: "\(model.logLines.count) 行")
                    Button(showLog ? "收起" : "展开") {
                        withAnimation(.easeInOut(duration: 0.2)) { showLog.toggle() }
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.nbAccent)
                }
                if showLog {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 4) {
                                ForEach(model.logLines.indices, id: \.self) { index in
                                    Text(model.logLines[index])
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(Color.nbText.opacity(0.7))
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(index)
                                }
                            }
                        }
                        .frame(height: 190)
                        .onChange(of: model.logLines.count) { count in
                            withAnimation(.linear(duration: 0.15)) {
                                proxy.scrollTo(max(0, count - 1), anchor: .bottom)
                            }
                        }
                    }
                    HStack(spacing: 16) {
                        InlineAction(title: "复制日志", icon: "doc.on.doc") {
                            UIPasteboard.general.string = model.logLines.joined(separator: "\n")
                        }
                        InlineAction(title: "清空日志", icon: "trash") { model.clearLog() }
                        Spacer()
                    }
                } else {
                    Text(model.logLines.last ?? "还没有日志")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.nbTextDim)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 关于

    private var aboutCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: "关于", trailing: "2.7.1")

                HStack(spacing: 10) {
                    Text("外观")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.nbTextDim)
                    Picker("外观", selection: Binding(
                        get: { model.appearance },
                        set: { model.appearance = $0; model.persistAppearance() }
                    )) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 170)
                    Spacer()
                }

                HStack(spacing: 10) {
                    InlineAction(title: "协议自检", icon: "checkmark.seal") { model.runSelfTest() }
                    InlineAction(title: "免责声明", icon: "exclamationmark.shield") { model.showDisclaimer = true }
                    Spacer()
                }

                InlineAction(title: "已保存配对记录", icon: "key") { showSavedPairings = true }

                if !model.selfTestLines.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(model.selfTestLines.indices, id: \.self) { index in
                            Text(model.selfTestLines[index])
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                        }
                        if let ok = model.selfTestOK {
                            Text(ok ? "自检通过 · 可以继续" : "自检失败 · 禁止写入")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(ok ? Color.nbAccent : Color.nbDanger)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.nbCardDeep))
                }

                Text("基于上游 Android 2.7.1 的 SwiftUI + CoreBluetooth 移植。固件写入有风险，请确认车型与包匹配。")
                    .font(.system(size: 9))
                    .foregroundStyle(Color.nbTextDim)
            }
        }
    }

    private var canWrite: Bool {
        model.authenticated && !model.busy && model.selfTestOK == true
            && model.compatibleProfiles.contains(model.profile)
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

// MARK: - 固件哈希

struct FirmwareHashSheet: View {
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
            ZStack {
                Color.nbBackground.ignoresSafeArea()
                List {
                    ForEach(assets, id: \.fileName) { asset in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(asset.label)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.nbText)
                            Text(asset.fileName)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                            Text("\(asset.size) B · \(asset.sha256)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                                .lineLimit(3)
                            Text(model.checks[asset.fileName] ?? "待校验")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(model.checks[asset.fileName] == "OK" ? Color.nbAccent : Color.nbWarn)
                        }
                        .listRowBackground(Color.nbCard)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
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


// MARK: - 固件对比

struct FirmwareDiffSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var comparisons: [FirmwareDiff.Comparison] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ZStack {
                Color.nbBackground.ignoresSafeArea()
                if loading {
                    VStack(spacing: 10) {
                        ProgressView().tint(.nbAccent)
                        Text("正在解密并逐字节对比…")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.nbTextDim)
                    }
                } else {
                    List {
                        Section {
                            Text("基线：\(FirmwareCatalog.stock(for: model.profile).fileName)")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(Color.nbTextDim)
                            Text("对比在手机本地完成：先用 TEA 解密，再逐字节比较，不上传任何数据。")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.nbTextDim)
                        }
                        .listRowBackground(Color.nbCard)

                        ForEach(comparisons) { item in
                            DisclosureGroup {
                                if item.samples.isEmpty {
                                    Text(item.failed ? "无法对比" : "无差异样本")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.nbTextDim)
                                } else {
                                    ForEach(item.samples) { sample in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(String(format: "偏移 0x%05X", sample.offset))
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundStyle(Color.nbWarn)
                                            Text("基线  \(sample.baseHex)")
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundStyle(Color.nbTextDim)
                                            Text("变体  \(sample.variantHex)")
                                                .font(.system(size: 9, design: .monospaced))
                                                .foregroundStyle(Color.nbAccent)
                                        }
                                        .padding(.vertical, 2)
                                    }
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(Color.nbText)
                                    Text(item.variantName)
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(Color.nbTextDim)
                                    Text(item.summary)
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(item.failed ? Color.nbDanger : Color.nbAccent.opacity(0.9))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 3)
                            }
                            .listRowBackground(Color.nbCard)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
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
