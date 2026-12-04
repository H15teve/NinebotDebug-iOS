import Foundation

// Model and digest catalog adapted from EVWD1337/NinebotDebug v2.6.8 (MIT).
enum NinebotCatalog {
    static let models: [String: String] = [
        "2PDE": "MzMIX 2025",
        "2PDA": "MzMAX 2025 / MMAX2 110P",
        "0WDA": "MzMIX 2024",
        "2PDD": "Mz110",
        "2VDA": "MMAX110 Mk2",
        "1RDA": "MMAX2 110P",
        "1RDF": "MMAX2 110P EVA",
        "N4DE": "Dz110P",
        "N4DI": "Dz110P Mk2",
        "1PDB": "Kz110",
        "0KDK": "F2z110 MAX",
        "0MDA": "Cz90",
        "26DA": "Fz1 60",
        "36DC": "Fz3 30",
        "36DB": "Fz3 110",
        "3QDB": "Fz5 110",
        "4LDA": "Mz3 30",
        "4LDB": "Mz3 30闪骑",
        "2HDC": "N3 70c",
    ]

    static func model(for name: String) -> String? {
        let serial = name.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard serial.range(of: "^[0-9A-Z]{14,15}$", options: .regularExpression) != nil else { return nil }
        return models[String(serial.prefix(4))]
    }
}

struct KnownFirmware {
    let name: String
    let model: String
    let board: String
    let digest: String

    static let catalog: [Self] = [
        .init(name: "DIS_WMDLB25FKA0960_v601_blueEncrypt.bin", model: "MzMIX 2024", board: "DIS", digest: "7b1fe3e991e46bd17ae0f5bfd817efcaa00b94a4c895b58752c1e3742321e6f5"),
        .init(name: "DIS_WMDLB25FKA0960_v601_speed.bin", model: "MzMIX 2024", board: "DIS", digest: "896707acff852ba2c8902ad6c9b424690130e72b3b2f5094ea0f0b3939b99973"),
        .init(name: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v1_blueEncrypt.bin", model: "MzMIX 2024", board: "DIS", digest: "aa3f4c55aab061a9b5f76fc685369572c4e5a19d352325501c93997c66763260"),
        .init(name: "DIS_WMDLB25FKA0960_v601_display_full_v4_time_voltage_v2_index33_blueEncrypt.bin", model: "MzMIX 2024", board: "DIS", digest: "eefcb3c7a4a13f295e041a79b0ff09ac0cc434e37a0f8db7102446c5ae1c74dc"),
        .init(name: "DIS_WMDLB25FKA0960_v601_time_voltage_v1_blueEncrypt.bin", model: "MzMIX 2024", board: "DIS", digest: "406b2d3bc67ca73159d2308975d3db827d80671427859fbf133c3147034d803a"),
        .init(name: "DIS_WMDLB25FKA0960_v601_time_voltage_v2_index33_blueEncrypt.bin", model: "MzMIX 2024", board: "DIS", digest: "9374be930b5c176270a3c2e0001a9fbfe8b1ac5095c890a1db170822beaf23e5"),
        .init(name: "MZ3_30_original.bin", model: "Mz3 30", board: "DIS", digest: "05ce8df3d7e987291254e627da1e5dcac31f27fdbb03bb125ce5d23c099cd1ac"),
        .init(name: "MZ3_30_speed.bin", model: "Mz3 30", board: "DIS", digest: "120cae28f60ea52fcf0f595800867916f84127822aebfc741eb09438649a6d24"),
        .init(name: "MMAX2_110P_stock.bin", model: "MMAX2 110P", board: "DIS", digest: "412b037f2ddc043316cfb90625535be7cca685c630ff4b65d0d29f38c536d28c"),
        .init(name: "MMAX2_110P_speed.bin", model: "MMAX2 110P", board: "DIS", digest: "0e463517e5e06d547525681e459807b21bc81496dd5c38d7d322e5e330a82641"),
        .init(name: "MZMIX25_stock.bin", model: "MzMIX 2025", board: "DIS", digest: "10c06f9fb2fafeeefa9d6b5b5f2a23a571afa5b0392d961de9343c7299b835fe"),
        .init(name: "MZMIX25_speed.bin", model: "MzMIX 2025", board: "DIS", digest: "c0023c8fbddc0ad9cc258203511becc8228633adf437f8a322c0b1369bc519bc"),
        .init(name: "TFT_Z019CYX25E8C8297_v341_blueEncrypt.bin", model: "MzMIX 2024", board: "TFT", digest: "6610f143cc2c11b0ede7815db923e775f0751aea42653995b7eb063c02583bfa"),
    ]
}
