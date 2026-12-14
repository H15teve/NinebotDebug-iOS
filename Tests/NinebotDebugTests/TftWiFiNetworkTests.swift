import XCTest
@testable import NinebotDebug

/// 「当前 Wi-Fi 是不是仪表热点」的判断。NEHotspotNetwork 在测试里构造不出来，所以测的是那一段纯函数。
final class TftWiFiNetworkTests: XCTestCase {
    private let hotspot = TftWiFiInfo(ssid: "DIRECT-c7cOR3fw5", passphrase: "68379520", host: "192.168.1.1")

    func testMatchingNetworkIsConfirmed() {
        XCTAssertEqual(TftWiFiNetwork.compare(currentSSID: "DIRECT-c7cOR3fw5", hotspot: hotspot), .confirmed)
    }

    /// 签名里没有 Access WiFi Information 能力时系统不给名称。这是"无从核对"，不是"连错了"。
    func testMissingNameIsUnavailableNotADifferentNetwork() {
        XCTAssertEqual(TftWiFiNetwork.compare(currentSSID: nil, hotspot: hotspot), .unavailable)
    }

    func testOtherNetworkIsDifferent() {
        XCTAssertEqual(TftWiFiNetwork.compare(currentSSID: "DIRECT-c7cOR3fw6", hotspot: hotspot), .differentNetwork)
        XCTAssertEqual(TftWiFiNetwork.compare(currentSSID: "", hotspot: hotspot), .differentNetwork)
    }

    /// SSID 是字节串：Swift 的 == 做 Unicode 规范化，规范等价但字节不同的名称不能当成同一个热点。
    func testSsidIsComparedAsBytes() {
        let composed = TftWiFiInfo(ssid: "caf\u{E9}", passphrase: "", host: "192.168.1.1")
        let decomposed = "cafe\u{301}"
        XCTAssertEqual(composed.ssid, decomposed)
        XCTAssertEqual(TftWiFiNetwork.compare(currentSSID: decomposed, hotspot: composed), .differentNetwork)
    }
}
