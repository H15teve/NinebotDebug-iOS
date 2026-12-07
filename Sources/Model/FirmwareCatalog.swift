import Foundation

enum FirmwareProfile: String, CaseIterable, Identifiable {
    case mzmix2024 = "MZMIX2024"
    case untested = "未测试固件"
    case mz3_30 = "MZ3 30"
    case mmax2 = "Mmax2 110P"
    case mzmix25 = "MZ MIX 25"
    case fz330 = "FZ330"
    case f2z110 = "F2z 110"
    case f2z110max2401 = "F2z 110 Max"

    var id: String { rawValue }

    var isMzMix: Bool { self == .mzmix2024 || self == .untested }
    var hasVoltageOptions: Bool { isMzMix }
    var hasTFT: Bool { isMzMix || self == .f2z110 }

    var subtitle: String {
        switch self {
        case .mzmix2024: return "原电压源 0xB1"
        case .untested: return "修正电压源 0x33"
        case .mz3_30: return "Mz3 30 v2.37.8412"
        case .mmax2: return "Mmax2 110P v6.4.1"
        case .mzmix25: return "MZ MIX 25 v3.1.5"
        case .fz330: return "FZ330 DIS 61358"
        case .f2z110: return "F2z 110 v865"
        case .f2z110max2401: return "F2z 110 Max DIS 2401"
        }
    }

    var isThirdPartySpeed: Bool {
        self == .mmax2 || self == .mzmix25 || self == .fz330
    }
}

struct FirmwareAsset {
    let fileName: String
    let sha256: String
    let size: Int
    let label: String
    let thirdParty: Bool

    var shortName: String { fileName.replacingOccurrences(of: "_blueEncrypt.bin", with: "") }
}

enum FirmwareCatalog {
    // MARK: DIS

    static let disStock = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_blueEncrypt.bin",
        sha256: "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5",
        size: 385_024, label: "DIS 原厂 MZMIX2024", thirdParty: false
    )

    static let disSpeed = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_speed.bin",
        sha256: "896707acff852ba2c8902ad6c9b424690130e72b3b2f5094ea0f0b3939b99973",
        size: 385_024, label: "DIS 显示解锁（仅速度显示）", thirdParty: false
    )

    static let disVoltageV1Stock = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_time_voltage_v1_blueEncrypt.bin",
        sha256: "406b2d3bc67ca73159d2308975d3db827d80671427859fbf133c3147034d803a",
        size: 385_024, label: "DIS 原厂 + 时间电压 V1 (0xB1)", thirdParty: false
    )

    static let disVoltageV1Unlock = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v1_blueEncrypt.bin",
        sha256: "aa3f4c55aab061a9b5f76fc685369572c4e5a19d352325501c93997c66763260",
        size: 385_024, label: "DIS 显示解锁 + 时间电压 V1 (0xB1)", thirdParty: false
    )

    static let disVoltageV2Stock = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_time_voltage_v2_index33_blueEncrypt.bin",
        sha256: "9374be930b5c176270a3c2e0001a9fbfe8b1ac5095c890a1db170822beaf23e5",
        size: 385_024, label: "DIS 原厂 + 时间电压 V2 (0x33)", thirdParty: false
    )

    static let disVoltageV2Unlock = FirmwareAsset(
        fileName: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v2_index33_blueEncrypt.bin",
        sha256: "eefcb3c7a4a13f295e041a79b0ff09ac0cc434e37a0f8db7102446c5ae1c74dc",
        size: 385_024, label: "DIS 显示解锁 + 时间电压 V2 (0x33)", thirdParty: false
    )

    // MARK: 其它车型

    static let mz3Original = FirmwareAsset(
        fileName: "MZ3_30_original.bin",
        sha256: "05ce8df3d7e987291254e627da1e5dcac31f27fdbb03bb125ce5d23c099cd1ac",
        size: 418_104, label: "MZ3 30 原厂", thirdParty: false
    )

    static let mz3Speed = FirmwareAsset(
        fileName: "MZ3_30_speed.bin",
        sha256: "120cae28f60ea52fcf0f595800867916f84127822aebfc741eb09438649a6d24",
        size: 418_104, label: "MZ3 30 解速（第三方上传）", thirdParty: true
    )

    static let mmax2Stock = FirmwareAsset(
        fileName: "MMAX2_110P_stock.bin",
        sha256: "412b037f2ddc043316cfb90625535be7cca685c630ff4b65d0d29f38c536d28c",
        size: 431_312, label: "Mmax2 110P 原厂", thirdParty: false
    )

    static let mmax2Speed = FirmwareAsset(
        fileName: "MMAX2_110P_speed.bin",
        sha256: "0e463517e5e06d547525681e459807b21bc81496dd5c38d7d322e5e330a82641",
        size: 431_312, label: "Mmax2 110P 解速（第三方上传）", thirdParty: true
    )

    static let mzmix25Stock = FirmwareAsset(
        fileName: "MZMIX25_stock.bin",
        sha256: "10c06f9fb2fafeeefa9d6b5b5f2a23a571afa5b0392d961de9343c7299b835fe",
        size: 412_736, label: "MZ MIX 25 原厂", thirdParty: false
    )

    static let mzmix25Speed = FirmwareAsset(
        fileName: "MZMIX25_speed.bin",
        sha256: "c0023c8fbddc0ad9cc258203511becc8228633adf437f8a322c0b1369bc519bc",
        size: 412_736, label: "MZ MIX 25 解速（第三方上传）", thirdParty: true
    )

    // MARK: F2z 110（上游 2.7.0 / 2.7.1 新增）

    static let f2zStock = FirmwareAsset(
        fileName: "F2Z_DIS_v865_stock.bin",
        sha256: "67550fb0783ce6d202b0437d656d4a0c5049b34d567785166303061c66bea9d4",
        size: 412_840, label: "F2z 110 原厂 v865", thirdParty: false
    )

    static let f2zRescue = FirmwareAsset(
        fileName: "F2Z_DIS_v865_rescue.bin",
        sha256: "3737f0a709b95820035c4f44ec458784eaab8545e5068dded0aa653a5baf72c9",
        size: 412_840, label: "F2z 110 救砖固件（MZ2024 兼容层）", thirdParty: false
    )

    static let f2zSpeed = FirmwareAsset(
        fileName: "F2Z_DIS_v865_25.bin",
        sha256: "8ada27246f41818f41cc9333c0eff4798119b578fa7abb0e6c61165f21861672",
        size: 412_840, label: "F2z 110 显示解速 v865", thirdParty: false
    )

    // MARK: TFT

    static let tftStock = FirmwareAsset(
        fileName: "TFT_Z019CYX25E8C8297_v341_blueEncrypt.bin",
        sha256: "6610f143cc2c11b0ede7815db923e775f0751aea42653995b7eb063c02583bfa",
        size: 1_791_280, label: "TFT 原厂 Z019CYX25E8C8297 v341", thirdParty: false
    )

    // MARK: - 选择

    static let f2zTFT = FirmwareAsset(
        fileName: "F2Z_110MAX_TFT_v342.bin",
        sha256: "65973f1858607d63f0a0f2e98580fcb1f835e1afc5280c5bcfcae788775acfc1",
        size: 1_791_552, label: "F2z 110 TFT v342（临时固件）", thirdParty: false
    )

    static let f2zMaxStock = FirmwareAsset(
        fileName: "F2Z_110MAX_DIS_2401_stock.bin",
        sha256: "d75f06bab03a5d5c774066b00f5dfb3878c66dee5dfe8e1d795459dbad4740f2",
        size: 423_320, label: "F2z 110 Max 原厂 v2401", thirdParty: false
    )

    static let f2zMaxSpeed = FirmwareAsset(
        fileName: "F2Z_110MAX_DIS_2401_speed.bin",
        sha256: "30f8b20f906e0fbe3b8988970099cb7aa4873ebe4c53358f57671ee8e0fb37e0",
        size: 423_320, label: "F2z 110 Max 显示解速 v2401", thirdParty: false
    )

    static let fz330Stock = FirmwareAsset(
        fileName: "FZ330_DIS_61358_stock.bin",
        sha256: "87b9c481a582a1d8f7ee98728470778fda569b98ef75d44415e075ffdbc2d86d",
        size: 404_728, label: "FZ330 原厂 DIS 61358", thirdParty: true
    )

    static let fz330Speed = FirmwareAsset(
        fileName: "FZ330_DIS_61358_speed_v4.bin",
        sha256: "911364703f9833233b3b25f21ce02428cae53942d85f029fe1f1bcb85bf0f7f0",
        size: 404_728, label: "FZ330 DIS 61358 解速 v4", thirdParty: true
    )

    static func stock(for profile: FirmwareProfile) -> FirmwareAsset {
        switch profile {
        case .mzmix2024, .untested: return disStock
        case .mz3_30: return mz3Original
        case .mmax2: return mmax2Stock
        case .mzmix25: return mzmix25Stock
        case .fz330: return fz330Stock
        case .f2z110: return f2zStock
        case .f2z110max2401: return f2zMaxStock
        }
    }

    static func speed(for profile: FirmwareProfile) -> FirmwareAsset {
        switch profile {
        case .mzmix2024, .untested: return disSpeed
        case .mz3_30: return mz3Speed
        case .mmax2: return mmax2Speed
        case .mzmix25: return mzmix25Speed
        case .fz330: return fz330Speed
        case .f2z110: return f2zSpeed
        case .f2z110max2401: return f2zMaxSpeed
        }
    }

    static func voltage(for profile: FirmwareProfile, stock: Bool) -> FirmwareAsset? {
        switch profile {
        case .mzmix2024: return stock ? disVoltageV1Stock : disVoltageV1Unlock
        case .untested: return stock ? disVoltageV2Stock : disVoltageV2Unlock
        default: return nil
        }
    }

    static func tft(for profile: FirmwareProfile) -> FirmwareAsset? {
        if profile == .f2z110 { return f2zTFT }
        return profile.isMzMix ? tftStock : nil
    }

    /// 只有 F2z 有救砖包：用 MZ2024 引导头包住 F2Z v865 载荷，
    /// 给那些被原厂 MZ2024 DIS 引导层拒绝 raw F2ZVCU 的车用。
    static func rescue(for profile: FirmwareProfile) -> FirmwareAsset? {
        profile == .f2z110 ? f2zRescue : nil
    }

    // MARK: - 读取与校验

    static func load(_ asset: FirmwareAsset) throws -> Data {
        guard let data = readBundled(asset.fileName) else {
            throw BLEError.message("内置固件缺失：\(asset.fileName)")
        }
        guard data.count == asset.size else {
            throw BLEError.message("固件大小不符（\(data.count) ≠ \(asset.size)），已阻止写入")
        }
        let digest = sha256Hex(data)
        guard digest == asset.sha256 else {
            throw BLEError.message("固件 SHA-256 校验失败，已阻止写入\n期望 \(asset.sha256.prefix(16))…\n实际 \(digest.prefix(16))…")
        }
        return data
    }

    static func readBundled(_ fileName: String) -> Data? {
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        let candidates: [URL?] = [
            Bundle.main.url(forResource: fileName, withExtension: nil, subdirectory: "Firmware"),
            Bundle.main.url(forResource: base, withExtension: ext, subdirectory: "Firmware"),
            Bundle.main.url(forResource: fileName, withExtension: nil),
            Bundle.main.url(forResource: base, withExtension: ext),
        ]
        for case let url? in candidates {
            if let data = try? Data(contentsOf: url), !data.isEmpty { return data }
        }
        return nil
    }

    static func loadExternal(url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else { throw BLEError.message("固件文件为空") }
        guard data.count % 8 == 0 else {
            throw BLEError.message("固件大小必须是 8 的倍数（当前 \(data.count) 字节）")
        }
        return data
    }
}
