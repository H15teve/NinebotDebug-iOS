import CoreLocation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct TftManualHotspotView: View {
    let hotspot: TftWiFiInfo
    let failureMessage: String
    let localNetworkDenied: Bool
    /// `unverified` 为 true 表示系统不提供当前 Wi-Fi 名称，用户选择了不核对、直接连接仪表
    let onContinue: (_ unverified: Bool) -> Void
    let onUseBluetooth: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var location = TftHotspotLocationAuthorization()
    @State private var verification: Task<Void, Never>?
    @State private var verificationError: TftWiFiNetwork.JoinError?
    @State private var copiedPassword = false

    var body: some View {
        NavigationStack {
            Form {
                if !failureMessage.isEmpty {
                    Section {
                        Text(failureMessage).foregroundStyle(.secondary)
                        if localNetworkDenied {
                            Button("打开 App 权限设置", action: openAppSettings)
                        }
                    }
                }
                Section {
                    LabeledContent("热点名称") {
                        Text(verbatim: hotspot.ssid).textSelection(.enabled)
                    }
                    if !hotspot.passphrase.isEmpty {
                        Button(copiedPassword ? "再次复制热点密码" : "复制热点密码", action: copyPassword)
                        if copiedPassword {
                            Text("密码已复制到本机剪贴板，2 分钟后过期。")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } footer: {
                    Text("打开系统「设置」里的「无线局域网」，连接上面显示的仪表热点后返回。")
                }
                Section {
                    Button(verification == nil ? "已连接，检查热点" : "正在检查热点", action: verify)
                        .disabled(verification != nil)
                    if let verificationError {
                        Text(verificationError.localizedDescription)
                            .font(.footnote).foregroundStyle(.secondary)
                        if verificationError == .ssidUnavailable {
                            locationActions
                            // 免费 Apple ID 的签名带不了 Access WiFi Information，上面的授权帮不上忙。
                            // 用户确认已加入本页显示的热点后照常继续，由仪表对 IAP BEGIN 的应答把关。
                            Button("无法核对，直接连接仪表") { onContinue(true) }
                        }
                    }
                }
                if let onUseBluetooth {
                    Section {
                        Button("改用蓝牙", action: onUseBluetooth)
                            .disabled(verification != nil)
                    }
                }
            }
            .navigationTitle("手动连接仪表热点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { location.refresh() }
        }
        .onDisappear { verification?.cancel() }
    }

    @ViewBuilder
    private var locationActions: some View {
        switch location.access {
        case .notDetermined, .reduced:
            Button("允许精确位置以检查热点", action: location.request)
            Text("此权限用于让 iOS 提供当前 Wi-Fi 名称。App 不读取位置坐标。")
                .font(.footnote).foregroundStyle(.secondary)
        case .denied:
            Button("打开 App 权限设置", action: openAppSettings)
        case .precise:
            EmptyView()
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private func verify() {
        verificationError = nil
        verification = Task { @MainActor in
            defer { verification = nil }
            do {
                switch try await TftWiFiNetwork.checkCurrentHotspot(hotspot) {
                case .confirmed:
                    try Task.checkCancellation()
                    onContinue(false)
                case .differentNetwork:
                    verificationError = .differentNetwork
                case .unavailable:
                    // 留在本页：说明原因，由用户决定授权后再检查，还是不核对直接连接。
                    verificationError = .ssidUnavailable
                }
            } catch is CancellationError {
                return
            } catch let error as TftWiFiNetwork.JoinError {
                verificationError = error
            } catch {
                verificationError = .associationUnconfirmed
            }
        }
    }

    private func copyPassword() {
        UIPasteboard.general.setItems(
            [[UTType.utf8PlainText.identifier: hotspot.passphrase]],
            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
        )
        copiedPassword = true
    }
}

@MainActor
private final class TftHotspotLocationAuthorization: NSObject, ObservableObject, CLLocationManagerDelegate {
    enum Access {
        case notDetermined, reduced, precise, denied
    }

    @Published private(set) var access: Access = .notDetermined
    private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        refresh()
    }

    func refresh() {
        switch manager.authorizationStatus {
        case .notDetermined: access = .notDetermined
        case .authorizedAlways, .authorizedWhenInUse:
            access = manager.accuracyAuthorization == .fullAccuracy ? .precise : .reduced
        default: access = .denied
        }
    }

    func request() {
        switch access {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .reduced: manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "TftHotspotSSID")
        case .precise, .denied: break
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in self?.refresh() }
    }
}
