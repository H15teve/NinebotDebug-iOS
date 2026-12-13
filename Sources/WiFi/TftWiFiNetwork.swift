import Foundation
import NetworkExtension

@MainActor
enum TftWiFiNetwork {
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
        do {
            try await manager.apply(configuration)
            addedConfiguration = true
        } catch {
            let failure = error as NSError
            guard failure.domain == NEHotspotConfigurationErrorDomain else { throw error }
            switch failure.code {
            case NEHotspotConfigurationError.alreadyAssociated.rawValue:
                break
            case NEHotspotConfigurationError.userDenied.rawValue:
                throw BLEError.message("未允许加入仪表 Wi-Fi。这次未开始写入")
            default:
                throw BLEError.message(
                    "无法加入仪表 Wi-Fi（\(failure.code)）。请检查仪表热点及签名的 Hotspot Configuration 权限"
                )
            }
        }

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

        throw BLEError.message("未确认连接到仪表 Wi-Fi。请检查仪表热点及签名的 Access WiFi Information 权限")
    }
}
