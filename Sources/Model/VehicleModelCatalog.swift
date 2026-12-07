import Foundation

/// 可手动维护的车型表：BLE 广播名 / SN 前四位 → 车型名称。
enum VehicleModelCatalog {
    // ===== 手动维护区 =====
    private static let models: [(String, String)] = [
        ("2PDE", "MzMIX 2025"),
        ("2PDA", "MzMAX 2025"),
        ("0WDA", "MzMIX 2024"),
        ("2PDD", "Mz110"),
        ("2VDA", "MMAX110 Mk2"),
        ("2PDA", "MMAX2 110P"),
        ("1RDA", "MMAX2 110P"),
        ("1RDF", "MMAX2 110P EVA"),
        ("N4DE", "Dz110P"),
        ("N4DI", "Dz110P Mk2"),
        ("1PDB", "Kz110"),
        ("0KDK", "F2z 110"),
        ("0MDA", "Cz90"),
        ("26DA", "Fz1 60"),
        ("36DC", "Fz3 30"),
        ("36DB", "Fz3 110"),
        ("3QDB", "Fz5 110"),
        ("4LDA", "Mz3 30"),
        ("4LDB", "Mz3 30闪骑"),
        ("2HDC", "N3 70c"),
    ]
    // ===== 手动维护区结束 =====

    private static let grouped: [String: (code: String, names: [String])] = {
        var result: [String: (String, [String])] = [:]
        for (code, name) in models {
            let key = code.uppercased()
            if var existing = result[key] {
                if !existing.1.contains(name) { existing.1.append(name) }
                result[key] = existing
            } else {
                result[key] = (key, [name])
            }
        }
        return result
    }()

    struct Match {
        let code: String
        let displayName: String
    }

    static func normalize(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    static func find(_ serial: String?) -> Match? {
        let value = normalize(serial)
        guard value.count >= 4 else { return nil }
        let code = String(value.prefix(4))
        guard let entry = grouped[code] else { return nil }
        return Match(code: entry.code, displayName: entry.names.joined(separator: " / "))
    }

    static func compatibleFirmwareProfiles(for serial: String?) -> [FirmwareProfile] {
        switch find(serial)?.code {
        case "0WDA": return [.untested, .mzmix2024]
        case "4LDA", "4LDB": return [.mz3_30]
        case "2PDE": return [.mzmix25]
        case "1RDA", "1RDF": return [.mmax2]
        case "36DC": return [.fz330]
        case "0KDK": return [.f2z110]
        default: return []
        }
    }

    static func displayName(_ serial: String?) -> String? {
        find(serial)?.displayName
    }

    static func scanLabel(_ serial: String?) -> String? {
        guard let match = find(serial) else { return nil }
        return "\(match.displayName) (\(match.code))"
    }

    static func isKnownSerial(_ serial: String?) -> Bool {
        let value = normalize(serial)
        guard value.count == 15, value.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return grouped[String(value.prefix(4))] != nil
    }
}
