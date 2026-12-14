import Foundation
import NetworkExtension
import UIKit

@MainActor
enum TftWiFiNetwork {
    enum JoinMode {
        case automatic
        /// 用户已经在「手动连接仪表热点」里选择了继续。系统不提供当前 Wi-Fi 名称时也往下走，
        /// 由仪表对 IAP BEGIN 的应答把关。
        case manual
    }

    /// 系统报告的当前 Wi-Fi 与仪表热点的关系。
    enum CurrentHotspot: Equatable {
        /// iPhone 连着的正是仪表热点
        case confirmed
        /// 读得到当前 Wi-Fi 的名称，但不是仪表热点
        case differentNetwork
        /// 系统不提供当前 Wi-Fi 的名称：签名里没有 Access WiFi Information 能力，或没有精确位置授权。
        /// 免费 Apple ID 的签名带不了这项能力，所以这不是"连错了"，只是无从核对。
        case unavailable
    }

    enum JoinError: LocalizedError, Equatable {
        case userDenied
        case configurationFailed(Int)
        case associationUnconfirmed
        case notInForeground
        case ssidUnavailable
        case differentNetwork

        var errorDescription: String? {
            switch self {
            case .userDenied:
                return "未允许加入仪表 Wi-Fi。本次未开始写入。"
            case .configurationFailed(let code):
                return "系统未能加入仪表热点（错误 \(code)）。请检查仪表热点与签名的 Hotspot Configuration 权限。"
            case .associationUnconfirmed:
                return "未确认连接到仪表热点。请检查热点及签名的 Access WiFi Information 权限。"
            case .notInForeground:
                return "请回到 App 前台，再检查仪表热点。"
            case .ssidUnavailable:
                return "系统不提供当前 Wi-Fi 名称，App 无法核对是否已连接仪表热点。"
                    + "签名带 Access WiFi Information 权限并授权精确位置后才能核对（免费 Apple ID 的签名没有这项权限）；"
                    + "也可以不核对，直接连接仪表。"
            case .differentNetwork:
                return "当前 Wi-Fi 与仪表热点名称不一致。请在「设置」中连接本页显示的热点。"
            }
        }
    }

    static func withHotspot(
        _ hotspot: TftWiFiInfo,
        mode: JoinMode = .automatic,
        onStage: (String) -> Void,
        perform: () async throws -> Void
    ) async throws {
        try Task.checkCancellation()
        if mode == .manual {
            switch try await checkCurrentHotspot(hotspot) {
            case .confirmed:
                onStage("TFT Wi-Fi：已确认连接到仪表热点")
            case .unavailable:
                onStage("TFT Wi-Fi：系统不提供当前 Wi-Fi 名称，未核对热点，直接连接仪表")
            case .differentNetwork:
                throw JoinError.differentNetwork
            }
            try await perform()
            return
        }
        if matches(await NEHotspotNetwork.fetchCurrent(), hotspot) {
            try Task.checkCancellation()
            onStage("TFT Wi-Fi：已确认连接到仪表热点")
            try await perform()
            return
        }

        let manager = NEHotspotConfigurationManager.shared
        let configuration: NEHotspotConfiguration
        if hotspot.passphrase.isEmpty {
            configuration = NEHotspotConfiguration(ssid: hotspot.ssid)
        } else {
            configuration = NEHotspotConfiguration(
                ssid: hotspot.ssid, passphrase: hotspot.passphrase, isWEP: false
            )
        }
        configuration.joinOnce = true

        var addedConfiguration = false
        defer {
            if addedConfiguration {
                manager.removeConfiguration(forSSID: hotspot.ssid)
            }
        }

        onStage("TFT Wi-Fi：正在加入仪表热点，请允许系统连接")
        do {
            try await manager.apply(configuration)
            addedConfiguration = true
        } catch {
            try Task.checkCancellation()
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else {
                throw JoinError.configurationFailed(failure.code)
            }
            switch failure.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                break
            case NEHotspotConfigurationError.userDenied.rawValue:
                throw JoinError.userDenied
            default:
                throw JoinError.configurationFailed(failure.code)
            }
        }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(15)
        repeat {
            try Task.checkCancellation()
            if matches(await NEHotspotNetwork.fetchCurrent(), hotspot) {
                try Task.checkCancellation()
                onStage("TFT Wi-Fi：已确认连接到仪表热点")
                try await perform()
                return
            }
            try await Task.sleep(for: .milliseconds(400))
        } while clock.now < deadline

        throw JoinError.associationUnconfirmed
    }

    /// 读一次当前 Wi-Fi 并与仪表热点比较。只在 App 位于前台时有效。
    static func checkCurrentHotspot(_ hotspot: TftWiFiInfo) async throws -> CurrentHotspot {
        guard UIApplication.shared.applicationState == .active else { throw JoinError.notInForeground }
        let current = await NEHotspotNetwork.fetchCurrent()
        try Task.checkCancellation()
        guard UIApplication.shared.applicationState == .active else { throw JoinError.notInForeground }
        return compare(currentSSID: current?.ssid, hotspot: hotspot)
    }

    /// `currentSSID` 为 nil 表示系统不提供当前 Wi-Fi 的名称。
    nonisolated static func compare(currentSSID: String?, hotspot: TftWiFiInfo) -> CurrentHotspot {
        guard let currentSSID else { return .unavailable }
        // Wi-Fi SSIDs are byte identifiers. Swift String equality normalizes Unicode.
        return currentSSID.utf8.elementsEqual(hotspot.ssid.utf8) ? .confirmed : .differentNetwork
    }

    private static func matches(_ current: NEHotspotNetwork?, _ hotspot: TftWiFiInfo) -> Bool {
        compare(currentSSID: current?.ssid, hotspot: hotspot) == .confirmed
    }
}
