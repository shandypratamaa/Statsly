import Foundation

/// One temperature sensor read by its SMC key.
public struct SensorReading: Sendable, Equatable, Identifiable {
    public var key: String
    public var celsius: Double
    public var id: String { key }

    public init(key: String, celsius: Double) {
        self.key = key
        self.celsius = celsius
    }
}

/// Which chip generation the SMC key layout follows. Apple renames temperature keys between
/// generations (M3 moved P cores and GPU to "Tf" keys; Intel uses "TC"/"TG"), so sensors
/// are grouped per family.
public enum ChipFamily: Sendable, Equatable {
    case intel
    /// Apple silicon generation: 1 for M1, 2 for M2, …
    case appleSilicon(generation: Int)

    /// "Apple M3 Pro" → .appleSilicon(3); anything mentioning Intel → .intel.
    /// Unknown Apple chips are treated as the newest known layout.
    public static func detect(brand: String) -> ChipFamily {
        if brand.localizedCaseInsensitiveContains("intel") { return .intel }
        let words = brand.split(separator: " ")
        if let m = words.first(where: { $0.count >= 2 && $0.first == "M" && $0.dropFirst().allSatisfy(\.isNumber) }),
           let n = Int(m.dropFirst()) {
            return .appleSilicon(generation: n)
        }
        return .appleSilicon(generation: 4)
    }

    /// This Mac, from `machdep.cpu.brand_string`.
    public static let current: ChipFamily = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        guard size > 0 else { return .appleSilicon(generation: 4) }
        var buffer = [CChar](repeating: 0, count: size)
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        return detect(brand: String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
    }()

    /// SMC data types that hold temperatures on this family.
    public var temperatureTypes: Set<String> {
        self == .intel ? ["sp78", "flt "] : ["flt "]
    }
}

/// Where a sensor sits, from its SMC key and the chip family. Apple doesn't document the keys.
/// Verified on M4; M1–M3 and Intel follow the key layouts documented by other open-source
/// monitors; groups other than CPU/GPU/SSD/battery are best guesses on every Mac.
public enum SensorCategory: String, CaseIterable, Sendable, Identifiable {
    case performanceCores, efficiencyCores, cpu, gpu, socDie, memory, ssd, battery, power, wireless, ambient, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .performanceCores: "CPU performance cores"
        case .efficiencyCores: "CPU efficiency cores"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .socDie: "Chip die & power manager"
        case .memory: "Memory"
        case .ssd: "SSD"
        case .battery: "Battery"
        case .power: "Power delivery"
        case .wireless: "Wi-Fi & Bluetooth"
        case .ambient: "Airflow & ambient"
        case .other: "Other sensors"
        }
    }

    public var symbol: String {
        switch self {
        case .performanceCores, .efficiencyCores, .cpu, .socDie: "cpu"
        case .gpu: "rectangle.3.group"
        case .memory: "memorychip"
        case .ssd: "internaldrive"
        case .battery: "battery.75percent"
        case .power: "bolt"
        case .wireless: "wifi"
        case .ambient: "wind"
        case .other: "thermometer.medium"
        }
    }

    /// E-core keys on M1/M2, where P and E cores share the "Tp" prefix.
    private static let m1EfficiencyKeys: Set<String> = ["Tp09", "Tp0T"]
    private static let m2EfficiencyKeys: Set<String> = ["Tp1h", "Tp1t", "Tp1p", "Tp1l"]

    public static func category(for key: String, family: ChipFamily = .current) -> SensorCategory {
        guard key.count == 4, key.hasPrefix("T") else { return .other }
        let prefix = key.prefix(2)
        switch family {
        case .intel:
            switch prefix {
            case "TC": return .cpu          // TC0P proximity, TC0D/TC0E/TC0F die, TCxC cores
            case "TG": return .gpu
            case "TH": return .ssd
            case "TB": return key.hasSuffix("T") ? .battery : .other
            case "TM": return .memory
            case "TP", "Tp": return .power  // TPCD platform controller hub, power supply
            case "TW": return .wireless
            case "TA", "Ta", "Ts": return .ambient
            default: return .other
            }
        case .appleSilicon(let generation) where generation <= 2:
            if prefix == "Tp" {
                let eKeys = generation == 1 ? m1EfficiencyKeys : m2EfficiencyKeys
                return eKeys.contains(key) ? .efficiencyCores : .performanceCores
            }
        case .appleSilicon(3):
            if prefix == "Tf" {
                // M3: Tf0x/Tf4x are P-core clusters, Tf1x/Tf2x the GPU.
                switch key.dropFirst(2).first {
                case "0", "4": return .performanceCores
                case "1", "2": return .gpu
                default: return .socDie
                }
            }
        default:
            break
        }
        switch prefix {
        case "Tp": return .performanceCores
        case "Te": return .efficiencyCores
        case "Tg": return .gpu
        case "TH": return .ssd
        case "TB": return .battery
        case "TD", "TP", "TR", "Ts", "Tf": return .socDie
        case "TM": return .memory
        case "TV", "TC": return .power
        case "TW": return .wireless
        case "TA", "Ta": return .ambient
        default: return .other
        }
    }
}

public struct SensorGroupReadings: Sendable, Equatable, Identifiable {
    public var category: SensorCategory
    public var sensors: [SensorReading]
    public var id: SensorCategory { category }

    public var average: Double { sensors.map(\.celsius).reduce(0, +) / Double(max(sensors.count, 1)) }
    public var hottest: SensorReading? { sensors.max { $0.celsius < $1.celsius } }
}

public enum SensorCatalog {
    /// Plausible temperatures. Some keys hold constants or placeholders (e.g. 6.2 °C).
    public static let validRange: ClosedRange<Double> = 10...130

    /// Valid readings grouped by category, in `SensorCategory` order; sensors sorted by key.
    public static func group(_ readings: [SensorReading]) -> [SensorGroupReadings] {
        let valid = readings.filter { validRange.contains($0.celsius) }
        let byCategory = Dictionary(grouping: valid) { SensorCategory.category(for: $0.key) }
        return SensorCategory.allCases.compactMap { category in
            guard let sensors = byCategory[category], !sensors.isEmpty else { return nil }
            return SensorGroupReadings(category: category, sensors: sensors.sorted { $0.key < $1.key })
        }
    }
}

/// Filter chips on the Temperatures page.
public enum SensorFilter: String, CaseIterable, Sendable, Identifiable {
    case all, cpu, gpu, memory, storage, power, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .storage: "Storage"
        case .power: "Power"
        case .other: "Other"
        }
    }

    public func includes(_ category: SensorCategory) -> Bool {
        switch self {
        case .all: true
        case .cpu: [.performanceCores, .efficiencyCores, .cpu, .socDie].contains(category)
        case .gpu: category == .gpu
        case .memory: category == .memory
        case .storage: category == .ssd
        case .power: [.battery, .power].contains(category)
        case .other: [.wireless, .ambient, .other].contains(category)
        }
    }
}

/// Group order on the Temperatures page.
public enum SensorSort: String, CaseIterable, Sendable, Identifiable {
    case hottest, category, count

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hottest: "Highest temperature"
        case .category: "Category"
        case .count: "Most sensors"
        }
    }
}

extension SensorCatalog {
    /// Applies the filter chip, the search text (matches key or group title) and the sort.
    /// Groups with no matching sensors are dropped.
    public static func browse(_ groups: [SensorGroupReadings], filter: SensorFilter = .all,
                              search: String = "", sort: SensorSort = .category) -> [SensorGroupReadings] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        let filtered: [SensorGroupReadings] = groups.compactMap { group in
            guard filter.includes(group.category) else { return nil }
            guard !query.isEmpty else { return group }
            if group.category.title.lowercased().contains(query) { return group }
            let sensors = group.sensors.filter { $0.key.lowercased().contains(query) }
            return sensors.isEmpty ? nil : SensorGroupReadings(category: group.category, sensors: sensors)
        }
        switch sort {
        case .category:
            return filtered
        case .hottest:
            return filtered.sorted { ($0.hottest?.celsius ?? 0) > ($1.hottest?.celsius ?? 0) }
        case .count:
            return filtered.sorted { $0.sensors.count > $1.sensors.count }
        }
    }

    /// The sensors worth showing when a group is collapsed to a preview: the hottest few.
    public static func highlights(_ group: SensorGroupReadings, limit: Int = 6) -> [SensorReading] {
        Array(group.sensors.sorted { $0.celsius > $1.celsius }.prefix(limit))
    }
}
