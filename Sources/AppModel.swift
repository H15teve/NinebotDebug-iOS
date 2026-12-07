import Foundation
import SwiftUI
import UIKit
import CoreBluetooth

struct CustomFirmware {
    let name: String
    let data: Data
    var size: Int { data.count }
    var sha256: String { sha256Hex(data) }
}

struct ConfirmState: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let confirmLabel: String
    let destructive: Bool
    let onConfirm: () -> Void
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case light, dark, system

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        case .system: return "系统"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

struct AlertState: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor
final class AppModel: ObservableObject {
    // 连接状态
    @Published var status = "等待扫描"
    @Published var deviceTitle = "未连接"
    @Published var deviceMeta = "点击「扫描车辆」查找附近的九号仪表"
    @Published var connected = false
    @Published var authenticated = false
    @Published var bluetoothState: CBManagerState = .unknown

    // 扫描
    @Published var hits: [ScanHit] = []
    @Published var scanning = false
    @Published var showScanSheet = false
    @Published var showDisclaimer = false

    // 车辆
    @Published var identity: VehicleIdentity?
    @Published var hasSavedKey = false
    @Published var lastDeviceID: UUID?
    @Published var lastDeviceName = ""
    @Published private(set) var profile: FirmwareProfile = .untested

    // 固件
    @Published var customDIS: CustomFirmware?
    @Published var customTFT: CustomFirmware?
    @Published var checks: [String: String] = [:]

    // 操作
    @Published var busy = false
    @Published var stage = ""
    @Published var progress: Double = 0
    @Published var progressDetail = ""
    @Published var logLines: [String] = []
    @Published var confirm: ConfirmState?
    @Published var alert: AlertState?
    @Published var lastRGB = Color(red: 1.0, green: 0.25, blue: 0.63)
    @Published var rgbForceWhiteChannel = true
    @Published var rgbUseResponseWrite = true
    @Published var appearance: AppearanceMode = .light
    @Published var selfTestLines: [String] = []
    private var otaStartedAt = Date()
    private var otaLastAt: Date?
    private var otaLastPacket = 0
    private var otaMsPerPacket: Double = 0
    @Published var selfTestOK: Bool?

    let client = VehicleBLEClient()
    private let keyStore = PairingKeyStore()
    private var connectedDeviceID: UUID?

    private var firmwareSession = UUID()
    var compatibleProfiles: [FirmwareProfile] {
        guard connected else { return [] }
        return VehicleModelCatalog.compatibleFirmwareProfiles(for: identity?.serial)
    }

    private let disclaimerKey = "ninebot.disclaimer.accepted.v1"

    init() {
        showDisclaimer = !UserDefaults.standard.bool(forKey: disclaimerKey)
        client.onStatus = { [weak self] text in self?.status = text }
        client.onLog = { [weak self] text in self?.appendLog(text) }
        client.onIdentity = { [weak self] identity in self?.handleIdentity(identity) }
        client.onAuthenticated = { [weak self] in
            self?.finishAuthentication()
            self?.appendLog("[AUTH] Encryption2 认证成功")
        }
        client.onDisconnected = { [weak self] reason in
            self?.resetFirmwareSession()
            self?.status = reason
            self?.deviceMeta = "连接已断开"
            self?.appendLog("[BLE] \(reason)")
        }
        client.onScanUpdate = { [weak self] hits in
            self?.hits = hits
        }
        client.onScanFinished = { [weak self] in
            guard let self else { return }
            self.scanning = false
            if !self.hits.isEmpty { self.showScanSheet = true }
        }
        client.onBluetoothState = { [weak self] state in
            self?.bluetoothState = state
            if state == .poweredOn, !(self?.scanning ?? false) {
                self?.status = "蓝牙已就绪，可以扫描车辆"
            }
        }
        if let saved = UserDefaults.standard.string(forKey: "ninebot.appearance"),
           let mode = AppearanceMode(rawValue: saved) {
            appearance = mode
        }
        if let saved = UserDefaults.standard.string(forKey: "ninebot.profile"),
           let value = FirmwareProfile(rawValue: saved == "F2z 110 MAX" ? "F2z 110" : saved) {
            profile = value
        }
        if let saved = UserDefaults.standard.string(forKey: "ninebot.lastDeviceID"),
           let uuid = UUID(uuidString: saved) {
            lastDeviceID = uuid
            lastDeviceName = UserDefaults.standard.string(forKey: "ninebot.lastDeviceName") ?? ""
        }
        Task { self.runSelfTest() }
    }

    // MARK: - 扫描与连接

    func acceptDisclaimer() {
        UserDefaults.standard.set(true, forKey: disclaimerKey)
        showDisclaimer = false
    }

    func startScan(unfiltered: Bool = false) {
        guard !scanning else { return }
        scanning = true
        hits = []
        status = unfiltered ? "无过滤扫描中…" : "扫描中，请让车辆仪表保持通电…"
        client.startScan(unfiltered: unfiltered)
    }

    func showScanner() {
        showScanSheet = true
    }

    func reconnectLast() {
        guard let id = lastDeviceID, !lastDeviceName.isEmpty else {
            alert = AlertState(title: "没有可重连的设备", message: "先扫描连接一次，之后就可以绕过扫描直连。")
            return
        }
        showScanSheet = false
        resetFirmwareSession()
        connectedDeviceID = id
        deviceTitle = VehicleModelCatalog.displayName(lastDeviceName) ?? lastDeviceName
        deviceMeta = "\(lastDeviceName) · 正在直连"
        status = "正在直连上次的设备…"
        appendLog("[BLE] 直连 \(lastDeviceName) (\(id.uuidString.prefix(8)))")
        client.connectKnown(id: id, name: lastDeviceName)
    }

    func connect(_ hit: ScanHit) {
        showScanSheet = false
        resetFirmwareSession()
        connectedDeviceID = hit.id
        lastDeviceID = hit.id
        lastDeviceName = hit.name
        UserDefaults.standard.set(hit.id.uuidString, forKey: "ninebot.lastDeviceID")
        UserDefaults.standard.set(hit.name, forKey: "ninebot.lastDeviceName")
        deviceTitle = VehicleModelCatalog.displayName(hit.name) ?? (hit.name.isEmpty ? "Ninebot 车辆" : hit.name)
        deviceMeta = "\(hit.name) · 正在连接"
        status = "正在连接…"
        appendLog("[BLE] 连接 \(hit.name) (\(hit.shortIdentifier))")
        client.connect(hit)
    }

    func disconnect() {
        client.disconnect()
        resetFirmwareSession()
        deviceTitle = "未连接"
        deviceMeta = "点击「扫描车辆」查找附近的九号仪表"
        status = "已断开"
    }

    private func resetFirmwareSession() {
        firmwareSession = UUID()
        connected = false
        authenticated = false
        identity = nil
        hasSavedKey = false
        customDIS = nil
        customTFT = nil
        confirm = nil
    }

    private func handleIdentity(_ identity: VehicleIdentity) {
        self.identity = identity
        connected = true
        hasSavedKey = connectedDeviceID.flatMap { keyStore.load(for: $0) } != nil
        deviceMeta = "\(identity.serial) · \(identity.savedKey ? "车辆已保存密钥" : "车辆未保存密钥")"
        if let model = VehicleModelCatalog.displayName(identity.serial) {
            deviceTitle = model
        }
        if authenticated { matchAuthenticatedProfile() }
        appendLog("[ID] SN=\(identity.serial) savedKey=\(identity.savedKey) auth=\(Hex.string(Data(identity.authParameter)))")
        status = identity.savedKey ? "已读取车辆身份，可使用已保存密钥登录" : "已读取车辆身份，需要临时配对"
        if identity.savedKey, hasSavedKey {
            // 安卓是人点按钮才发认证帧；这里至少等 700ms，别跟初帧挤在一起。
            Task {
                try? await Task.sleep(nanoseconds: 700_000_000)
                guard self.connected, self.identity != nil else { return }
                self.loginWithSavedKey()
            }
        }
    }

    func canBrowseProfile(_ target: FirmwareProfile) -> Bool {
        !authenticated || compatibleProfiles.contains(target)
    }

    func selectProfile(_ target: FirmwareProfile) {
        guard !busy, canBrowseProfile(target) else { return }
        applyProfile(target)
    }

    private func finishAuthentication() {
        authenticated = true
        matchAuthenticatedProfile()
    }

    private func matchAuthenticatedProfile() {
        if let target = compatibleProfiles.first, !compatibleProfiles.contains(profile) {
            applyProfile(target)
        }
    }

    private func applyProfile(_ target: FirmwareProfile) {
        guard target != profile else { return }
        profile = target
        customDIS = nil
        customTFT = nil
        persistProfile()
        verifyProfile()
    }

    // MARK: - 认证

    func loginWithSavedKey() {
        guard let identity, let device = connectedDeviceID else { return }
        guard let key = keyStore.load(for: device) else {
            alert = AlertState(title: "没有本机密钥", message: "这台手机没有保存该车辆的 BLE 密钥，请先执行临时配对。")
            return
        }
        let name = deviceTitle
        status = "正在使用本机保存的密钥认证…"
        Task {
            do {
                try await client.login(key: key)
                keyStore.record(for: device, name: name, serial: identity.serial, used: true)
                finishAuthentication()
                status = "认证成功，可以执行固件操作"
                appendLog("[AUTH] 使用本机密钥完成认证")
            } catch {
                authenticated = false
                status = error.localizedDescription
                appendLog("[AUTH] 失败：\(error.localizedDescription)")
                alert = AlertState(
                    title: "认证失败",
                    message: error.localizedDescription + "\n\n如果反复失败：点「删除本机密钥」，再点「临时配对」，60 秒内按车上的按键。"
                )
            }
        }
    }

    func pair() {
        guard identity != nil, !busy else { return }
        confirm = ConfirmState(
            title: "确认临时配对",
            message: "配对会更新车辆保存的 BLE 密钥，需要在 60 秒内按下车辆按键确认。成功后密钥保存在本机 Keychain。",
            confirmLabel: "开始配对",
            destructive: false,
            onConfirm: { [weak self] in self?.executePairing() }
        )
    }

    private func executePairing() {
        guard let device = connectedDeviceID, let identity else { return }
        let name = deviceTitle
        busy = true
        status = "正在准备临时配对…"
        Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                busy = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let key = try await client.pair()
                hasSavedKey = keyStore.save(key, for: device)
                if hasSavedKey {
                    keyStore.record(for: device, name: name, serial: identity.serial, used: false)
                }
                finishAuthentication()
                guard hasSavedKey else {
                    status = "配对成功，但本机密钥保存失败"
                    alert = AlertState(title: "本机密钥保存失败", message: "下次连接时可能需要重新配对。")
                    return
                }
                status = "配对成功，密钥已保存到 Keychain"
                appendLog("[PAIR] 临时配对成功，密钥已写入 Keychain")
                alert = AlertState(title: "配对成功", message: "车辆密钥已保存。下次连接会自动使用本机密钥认证。")
            } catch {
                status = error.localizedDescription
                appendLog("[PAIR] 失败：\(error.localizedDescription)")
                alert = AlertState(title: "配对失败", message: error.localizedDescription)
            }
        }
    }

    func forgetKey() {
        guard let device = connectedDeviceID else { return }
        guard deleteSavedPairing(device) else { return }
        appendLog("[KEY] 已删除本机保存的配对密钥")
    }

    func savedPairings() -> [SavedPairing] {
        keyStore.records()
    }

    @discardableResult
    func deleteSavedPairing(_ id: UUID) -> Bool {
        guard !busy, keyStore.delete(for: id) else { return false }
        if id == connectedDeviceID { hasSavedKey = false }
        return true
    }

    // MARK: - 固件

    func persistAppearance() {
        UserDefaults.standard.set(appearance.rawValue, forKey: "ninebot.appearance")
    }

    func persistProfile() {
        UserDefaults.standard.set(profile.rawValue, forKey: "ninebot.profile")
    }

    func verifyProfile() {
        let requestedProfile = profile
        let assets = [
            FirmwareCatalog.stock(for: profile),
            FirmwareCatalog.speed(for: profile),
            FirmwareCatalog.voltage(for: profile, stock: true),
            FirmwareCatalog.voltage(for: profile, stock: false),
            FirmwareCatalog.rescue(for: profile),
            FirmwareCatalog.tft(for: profile),
        ].compactMap { $0 }

        checks = [:]
        for asset in assets { checks[asset.fileName] = "校验中…" }
        Task {
            let results = await Task.detached(priority: .utility) { () -> [String: String] in
                var output: [String: String] = [:]
                for asset in assets {
                    do {
                        _ = try FirmwareCatalog.load(asset)
                        output[asset.fileName] = "OK"
                    } catch {
                        output[asset.fileName] = error.localizedDescription
                    }
                }
                return output
            }.value
            guard self.profile == requestedProfile else { return }
            self.checks = results
        }
    }

    func requestWrite(_ kind: WriteKind) {
        guard selfTestOK == true else {
            alert = AlertState(
                title: "请先运行协议自检",
                message: "在「关于」卡片里点「协议自检」，TEA / 初帧 / 会话帧三项全部通过后才允许写入固件。\n\n没有通过就写入，等于拿仪表赌密码学移植是否正确。"
            )
            return
        }
        guard authenticated else {
            alert = AlertState(title: "尚未认证", message: "请先完成 Encryption2 认证，再执行固件写入。")
            return
        }
        guard !busy else { return }
        let selectedProfile = profile
        let selectedSession = firmwareSession
        guard compatibleProfiles.contains(selectedProfile) else {
            alert = AlertState(title: "没有匹配的固件", message: "请先连接车辆并读取可匹配的车辆身份。")
            return
        }
        guard validateF2zTarget(for: kind, profile: selectedProfile) else { return }
        let request = kind.describe(profile: selectedProfile,
                                    customDIS: customDIS,
                                    customTFT: customTFT)
        confirm = ConfirmState(
            title: "确认写入：\(request.title)",
            message: request.message,
            confirmLabel: "继续",
            destructive: true,
            onConfirm: { [weak self] in
                guard let self else { return }
                self.confirm = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    guard self.firmwareSession == selectedSession, self.profile == selectedProfile,
                          self.compatibleProfiles.contains(selectedProfile), self.authenticated, !self.busy else { return }
                    self.confirm = ConfirmState(
                        title: "二次确认",
                        message: "写入前请确认目标车型为【\(selectedProfile.rawValue)】，车辆电量充足且不要断电。写错板型或断电可能导致仪表无法启动。",
                        confirmLabel: "确认写入",
                        destructive: true,
                        onConfirm: { [weak self] in self?.executeWrite(kind, profile: selectedProfile, session: selectedSession) }
                    )
                }
            }
        )
    }

    private func validateF2zTarget(for kind: WriteKind, profile: FirmwareProfile) -> Bool {
        if profile == .f2z110max2401 && (kind == .disStock || kind == .disSpeed) {
            alert = AlertState(title: "尚无法核对车型", message: "F2z 110 Max DIS 2401 目前仅供校验和比较。上游尚未提供独立的车型序列号前缀。")
            return false
        }
        let rescue = kind == .disRescue
        let bundledF2z = profile == .f2z110 && (kind == .disStock || kind == .disSpeed || kind == .tftStock)
        if rescue || bundledF2z {
            guard profile == .f2z110, identity?.serial.uppercased().hasPrefix("0KDK") == true else {
                alert = AlertState(title: "目标车型不匹配", message: "F2z 内置固件仅用于已认证的 F2z 110（0KDK）。")
                return false
            }
        }
        return true
    }

    private func executeWrite(_ kind: WriteKind, profile: FirmwareProfile, session: UUID) {
        guard !busy, authenticated, selfTestOK == true, session == firmwareSession,
              profile == self.profile, compatibleProfiles.contains(profile),
              validateF2zTarget(for: kind, profile: profile) else { return }
        busy = true
        progress = 0
        otaStartedAt = Date()
        otaLastAt = nil
        otaLastPacket = 0
        otaMsPerPacket = 0
        progressDetail = "固件已校验，准备写入 · 剩余时间计算中"
        stage = "准备固件…"
        appendLog("===== 开始写入 \(kind.logTitle) =====")
        Task {
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                busy = false
                UIApplication.shared.isIdleTimerDisabled = false
            }
            do {
                let firmware = try kind.loadData(profile: profile,
                                                 customDIS: customDIS,
                                                 customTFT: customTFT)
                appendLog("[FW] \(kind.logTitle) size=\(firmware.count) sha256=\(sha256Hex(firmware).prefix(16))…")
                let onStage: (String) -> Void = { [weak self] text in
                    Task { @MainActor in
                        self?.stage = text
                        self?.appendLog("[OTA] \(text)")
                    }
                }
                let onProgress: (Int, Int, Int) -> Void = { [weak self] percent, index, total in
                    Task { @MainActor in
                        guard let self else { return }
                        self.progress = Double(percent) / 100
                        self.updateOTAETA(packetIndex: index, packetCount: total, percent: percent)
                    }
                }
                switch kind {
                case .tftStock, .customTFT:
                    try await client.writeTFT(firmware: firmware, onStage: onStage, onProgress: onProgress)
                default:
                    try await client.writeDIS(firmware: firmware, onStage: onStage, onProgress: onProgress)
                }
                progress = 1
                stage = "写入完成"
                status = "固件写入完成"
                appendLog("===== 写入完成 =====")
            } catch {
                stage = "写入失败"
                status = error.localizedDescription
                appendLog("===== 写入失败：\(error.localizedDescription) =====")
                alert = AlertState(title: "写入中断", message: error.localizedDescription)
            }
        }
    }

    func setHandleLight(_ color: Color) {
        guard authenticated, !busy else { return }
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let white: UInt8 = rgbForceWhiteChannel || (r > 0.99 && g > 0.99 && b > 0.99) ? 255 : 0
        let bytes = Data([UInt8(r * 255), UInt8(g * 255), UInt8(b * 255), white])
        Task {
            do {
                try await client.setHandleRGB(bytes, useResponseWrite: rgbUseResponseWrite)
                appendLog("[RGB] 灯条指令已发送：\(Hex.spaced(bytes))")
                status = "灯条指令已提交，请观察两侧灯条"
            } catch {
                status = error.localizedDescription
                alert = AlertState(title: "灯条写入失败", message: error.localizedDescription)
            }
        }
    }

    // MARK: - OTA 剩余时间（对应上游 updateOtaRemainingTime）

    private func updateOTAETA(packetIndex: Int, packetCount: Int, percent: Int) {
        let now = Date()
        if packetCount > 0, packetIndex < packetCount,
           let last = otaLastAt, packetIndex > otaLastPacket {
            let elapsed = now.timeIntervalSince(last) * 1000
            let completed = Double(packetIndex - otaLastPacket)
            if elapsed > 0, completed > 0 {
                let sample = elapsed / completed
                otaMsPerPacket = otaMsPerPacket <= 0 ? sample : otaMsPerPacket * 0.82 + sample * 0.18
            }
        }
        otaLastAt = now
        otaLastPacket = packetIndex

        if packetCount <= 0 || packetIndex >= packetCount {
            progressDetail = "\(packetIndex)/\(packetCount) 包 · 100% · 预计剩余 00:00"
            return
        }
        var msPerPacket = otaMsPerPacket
        if msPerPacket <= 0, packetIndex >= 3 {
            let total = now.timeIntervalSince(otaStartedAt) * 1000
            if total > 0 { msPerPacket = total / Double(packetIndex) }
        }
        let eta: String
        if msPerPacket <= 0 {
            eta = "计算中"
        } else {
            let remaining = max(0, msPerPacket * Double(packetCount - packetIndex))
            eta = Self.formatDuration(milliseconds: remaining)
        }
        progressDetail = "\(packetIndex)/\(packetCount) 包 · \(percent)% · 预计剩余 \(eta)"
    }

    private static func formatDuration(milliseconds: Double) -> String {
        let totalSeconds = max(1, Int((milliseconds + 999) / 1000))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - 自检

    func runSelfTest() {
        selfTestLines = ["正在运行…"]
        selfTestOK = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ProtocolSelfTest.run()
            }.value
            selfTestLines = result.lines
            selfTestOK = result.passed
            appendLog("[SELFTEST] \(result.passed ? "PASS" : "FAIL") · " + result.lines.joined(separator: " | "))
        }
    }

    // MARK: - 日志

    func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logLines.append("[\(formatter.string(from: Date()))] \(text)")
        if logLines.count > 400 {
            logLines.removeFirst(logLines.count - 400)
        }
    }

    func clearLog() { logLines.removeAll() }
}

// MARK: - 写入类型

enum WriteKind {
    case disStock
    case disSpeed
    case disVoltageStock
    case disVoltageUnlock
    case disRescue
    case tftStock
    case customDIS
    case customTFT

    var logTitle: String {
        switch self {
        case .disStock: return "DIS 原厂"
        case .disSpeed: return "DIS 显示解锁"
        case .disVoltageStock: return "DIS 原厂 + 时间电压"
        case .disVoltageUnlock: return "DIS 显示解锁 + 时间电压"
        case .disRescue: return "DIS F2Z 救砖"
        case .tftStock: return "TFT 原厂"
        case .customDIS: return "自定义 DIS 固件"
        case .customTFT: return "自定义 TFT 固件"
        }
    }

    struct Description {
        let title: String
        let message: String
    }

    func describe(profile: FirmwareProfile, customDIS: CustomFirmware?, customTFT: CustomFirmware?) -> Description {
        switch self {
        case .disStock:
            let asset = FirmwareCatalog.stock(for: profile)
            return Description(title: asset.label,
                               message: "\(asset.fileName)\nsize \(asset.size)\n\n将写入 DIS 板（0x01）。")
        case .disSpeed:
            let asset = FirmwareCatalog.speed(for: profile)
            return Description(
                title: asset.label,
                message: "\(asset.fileName)\nsize \(asset.size)\n\(asset.thirdParty ? "⚠️ 第三方用户上传固件，请自行确认来源。\n" : "")"
                    + "只改写显示/限速相关数据，需自行承担合规与安全风险。"
            )
        case .disVoltageStock, .disVoltageUnlock:
            let stock = (self == .disVoltageStock)
            let asset = FirmwareCatalog.voltage(for: profile, stock: stock)
            return Description(title: asset?.label ?? "时间电压固件",
                               message: "\(asset?.fileName ?? "")\n\nV1 使用原电压源 0xB1；V2 使用与保护板一致的 0x33。")
        case .disRescue:
            let asset = FirmwareCatalog.rescue(for: profile) ?? FirmwareCatalog.f2zRescue
            return Description(
                title: asset.label,
                message: "\(asset.fileName)\nsize \(asset.size)\n\n仅用于 F2Z 被 MZ2024 DIS 引导层拒绝 raw F2ZVCU 的情况。\n外层是 RAW MZMIXVC1，内部 F2Z v865 载荷不变。"
            )
        case .tftStock:
            let asset = FirmwareCatalog.tft(for: profile) ?? FirmwareCatalog.tftStock
            return Description(title: asset.label,
                               message: "\(asset.fileName)\nsize \(asset.size)\n\n将写入 TFT 板（0x23），耗时较长，请保持仪表供电。")
        case .customDIS:
            return Description(title: "自定义 DIS：\(customDIS?.name ?? "")",
                               message: "\(customDIS?.size ?? 0) 字节\nSHA-256 \(customDIS?.sha256.prefix(16) ?? "")…")
        case .customTFT:
            return Description(title: "自定义 TFT：\(customTFT?.name ?? "")",
                               message: "\(customTFT?.size ?? 0) 字节\nSHA-256 \(customTFT?.sha256.prefix(16) ?? "")…")
        }
    }

    func loadData(profile: FirmwareProfile, customDIS: CustomFirmware?, customTFT: CustomFirmware?) throws -> Data {
        switch self {
        case .disStock: return try FirmwareCatalog.load(FirmwareCatalog.stock(for: profile))
        case .disSpeed: return try FirmwareCatalog.load(FirmwareCatalog.speed(for: profile))
        case .disVoltageStock:
            guard let asset = FirmwareCatalog.voltage(for: profile, stock: true) else {
                throw BLEError.message("当前型号没有时间电压固件")
            }
            return try FirmwareCatalog.load(asset)
        case .disVoltageUnlock:
            guard let asset = FirmwareCatalog.voltage(for: profile, stock: false) else {
                throw BLEError.message("当前型号没有时间电压固件")
            }
            return try FirmwareCatalog.load(asset)
        case .disRescue:
            guard let asset = FirmwareCatalog.rescue(for: profile) else {
                throw BLEError.message("当前型号没有救砖固件")
            }
            return try FirmwareCatalog.load(asset)
        case .tftStock:
            guard let asset = FirmwareCatalog.tft(for: profile) else {
                throw BLEError.message("当前型号没有 TFT 内置固件")
            }
            return try FirmwareCatalog.load(asset)
        case .customDIS:
            guard let customDIS else { throw BLEError.message("尚未选择自定义 DIS 文件") }
            return customDIS.data
        case .customTFT:
            guard let customTFT else { throw BLEError.message("尚未选择自定义 TFT 文件") }
            return customTFT.data
        }
    }
}
