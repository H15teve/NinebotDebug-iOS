import Foundation
import NetworkExtension

@MainActor
enum TftWiFiNetwork {
    /// 让 iPhone 连上仪表的热点，然后执行 perform。
    ///
    /// 签名带 Hotspot Configuration 和 Access WiFi Information 时，由 App 加入并确认已连上（和之前一样）。
    /// 没有这两项能力（免费账号签名、第三方重签）或系统不让自动加入时不在这里失败：MMAX2 110P 的原厂固件
    /// 在蓝牙上拒绝 TFT 写入（status 11），Wi-Fi 是唯一的通道。提示用户在「设置」里手动加入热点，
    /// 然后直接去连——连得上仪表的地址就说明手机在它的热点上。
    static func withHotspot(
        _ hotspot: TftWiFiInfo,
        onStage: (String) -> Void,
        perform: () async throws -> Void
    ) async throws {
        if await NEHotspotNetwork.fetchCurrent()?.ssid == hotspot.ssid {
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
        var applied = false
        do {
            try await manager.apply(configuration)
            addedConfiguration = true
            applied = true
        } catch {
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else { throw error }
            switch failure.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                try await perform()
                return
            case NEHotspotConfigurationError.userDenied.rawValue:
                throw BLEError.message("未允许加入仪表 Wi-Fi。这次未开始写入")
            default:
                // 多半是签名里没有 Hotspot Configuration 能力：走手动加入
                break
            }
        }

        if applied {
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(15)
            repeat {
                try Task.checkCancellation()
                if await NEHotspotNetwork.fetchCurrent()?.ssid == hotspot.ssid {
                    try await perform()
                    return
                }
                try await Task.sleep(for: .milliseconds(400))
            } while clock.now < deadline
        }

        onStage("TFT Wi-Fi：没有自动加入或确认仪表热点。请确认 iPhone 已在「设置」里加入 \(hotspot.ssid)，正在尝试连接")
        do {
            try await perform()
        } catch let error as CancellationError {
            throw error
        } catch {
            throw BLEError.message("\(error.localizedDescription)\n请确认 iPhone 已在「设置」里加入仪表热点「\(hotspot.ssid)」，并且没有开着 VPN。")
        }
    }
}
