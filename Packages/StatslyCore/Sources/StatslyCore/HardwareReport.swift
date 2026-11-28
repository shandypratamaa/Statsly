import Foundation

/// Static hardware summary (CPU-Z style). Every field the Mac does not expose is nil
/// and shown as "n/a"; nothing is guessed.
///
/// Privacy: `serialNumber` is excluded from text and JSON output unless the caller
/// explicitly passes `includeSerial: true`.
public struct HardwareReport: Codable, Sendable, Equatable {
    public struct Cache: Codable, Sendable, Equatable {
        public var label: String
        public var bytes: UInt64
        public init(label: String, bytes: UInt64) { self.label = label; self.bytes = bytes }
    }

    public struct Display: Codable, Sendable, Equatable {
        public var name: String
        public var isBuiltIn: Bool
        public var isMain: Bool
        public var pointsWidth: Int
        public var pointsHeight: Int
        public var pixelsWidth: Int
        public var pixelsHeight: Int
        public var refreshHz: Int?
        public var colorSpace: String?

        public init(name: String, isBuiltIn: Bool, isMain: Bool, pointsWidth: Int, pointsHeight: Int,
                    pixelsWidth: Int, pixelsHeight: Int, refreshHz: Int?, colorSpace: String?) {
            self.name = name
            self.isBuiltIn = isBuiltIn
            self.isMain = isMain
            self.pointsWidth = pointsWidth
            self.pointsHeight = pointsHeight
            self.pixelsWidth = pixelsWidth
            self.pixelsHeight = pixelsHeight
            self.refreshHz = refreshHz
            self.colorSpace = colorSpace
        }
    }

    // Chip
    public var chipName: String?
    public var architecture: String?
    public var totalCores: Int?
    public var performanceCores: Int?
    public var efficiencyCores: Int?
    public var caches: [Cache]
    /// Best effort, from the device-tree frequency tables. nil when not found.
    public var performanceMaxMHz: Int?
    public var efficiencyMaxMHz: Int?

    // Memory
    public var memoryBytes: UInt64?
    public var memoryType: String?
    public var memoryManufacturer: String?
    /// From `ChipSpecs` ("per Apple spec"), not measured.
    public var memoryBandwidthGBps: Double?

    // Graphics
    public var gpuName: String?
    public var gpuCores: Int?
    public var metalSupport: String?

    // Storage (internal drive)
    public var storageModel: String?
    public var storageCapacity: String?
    /// S.M.A.R.T. pass/fail from system_profiler, e.g. "Verified". No detailed attributes.
    public var storageHealth: String?

    // System
    public var modelName: String?
    public var modelIdentifier: String?
    public var firmwareVersion: String?
    public var osVersion: String?
    public var osBuild: String?
    public var displays: [Display]

    /// Private. Hidden in the UI by default and never exported unless opted in.
    public var serialNumber: String?

    public init(
        chipName: String? = nil, architecture: String? = nil, totalCores: Int? = nil,
        performanceCores: Int? = nil, efficiencyCores: Int? = nil, caches: [Cache] = [],
        performanceMaxMHz: Int? = nil, efficiencyMaxMHz: Int? = nil,
        memoryBytes: UInt64? = nil, memoryType: String? = nil, memoryManufacturer: String? = nil,
        memoryBandwidthGBps: Double? = nil, gpuName: String? = nil, gpuCores: Int? = nil,
        metalSupport: String? = nil, storageModel: String? = nil, storageCapacity: String? = nil,
        storageHealth: String? = nil, modelName: String? = nil, modelIdentifier: String? = nil,
        firmwareVersion: String? = nil, osVersion: String? = nil, osBuild: String? = nil,
        displays: [Display] = [], serialNumber: String? = nil
    ) {
        self.chipName = chipName
        self.architecture = architecture
        self.totalCores = totalCores
        self.performanceCores = performanceCores
        self.efficiencyCores = efficiencyCores
        self.caches = caches
        self.performanceMaxMHz = performanceMaxMHz
        self.efficiencyMaxMHz = efficiencyMaxMHz
        self.memoryBytes = memoryBytes
        self.memoryType = memoryType
        self.memoryManufacturer = memoryManufacturer
        self.memoryBandwidthGBps = memoryBandwidthGBps
        self.gpuName = gpuName
        self.gpuCores = gpuCores
        self.metalSupport = metalSupport
        self.storageModel = storageModel
        self.storageCapacity = storageCapacity
        self.storageHealth = storageHealth
        self.modelName = modelName
        self.modelIdentifier = modelIdentifier
        self.firmwareVersion = firmwareVersion
        self.osVersion = osVersion
        self.osBuild = osBuild
        self.displays = displays
        self.serialNumber = serialNumber
    }

    /// Short name for this Mac, e.g. "MacBook Pro M4" (model name + chip without "Apple").
    public var displayName: String? {
        let chip = chipName?.replacingOccurrences(of: "Apple ", with: "")
        let parts = [modelName, chip].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - Display strings

    public struct Row: Sendable, Equatable {
        public var label: String
        public var value: String
        /// Short provenance note, e.g. "per Apple spec".
        public var note: String?
    }

    public struct Section: Sendable, Equatable {
        public var title: String
        public var rows: [Row]
    }

    /// Rows for display and text export. The serial number row is included only when asked.
    public func sections(includeSerial: Bool) -> [Section] {
        func row(_ label: String, _ value: String?, note: String? = nil) -> Row {
            Row(label: label, value: value ?? "n/a", note: value == nil ? nil : note)
        }
        let cores: String? = totalCores.map { total in
            if let p = performanceCores, let e = efficiencyCores { return "\(total) (\(p) performance + \(e) efficiency)" }
            return "\(total)"
        }

        var chip = [
            row("Chip", chipName),
            row("Architecture", architecture),
            row("CPU cores", cores),
        ]
        chip += caches.map { row($0.label, Format.bytes($0.bytes)) }
        chip.append(row("P-core max clock", performanceMaxMHz.map(Self.ghz), note: "from device tree"))
        chip.append(row("E-core max clock", efficiencyMaxMHz.map(Self.ghz), note: "from device tree"))

        let memory = [
            row("Size", memoryBytes.map { Format.bytes($0) }),
            row("Type", memoryType),
            row("Manufacturer", memoryManufacturer),
            row("Bandwidth", memoryBandwidthGBps.map(Self.bandwidth), note: "per Apple spec"),
        ]

        let graphics = [
            row("GPU", gpuName),
            row("GPU cores", gpuCores.map(String.init)),
            row("Metal", metalSupport),
        ]

        let storage = [
            row("Drive", storageModel),
            row("Capacity", storageCapacity),
            row("S.M.A.R.T. status", storageHealth, note: "pass/fail only"),
        ]

        var system = [
            row("Model", modelName),
            row("Model identifier", modelIdentifier),
            row("Firmware", firmwareVersion),
            row("macOS", osVersion.map { v in osBuild.map { "\(v) (\($0))" } ?? v }),
        ]
        if includeSerial {
            system.append(row("Serial number", serialNumber))
        }

        var sections = [
            Section(title: "Chip", rows: chip),
            Section(title: "Memory", rows: memory),
            Section(title: "Graphics", rows: graphics),
            Section(title: "Storage", rows: storage),
            Section(title: "System", rows: system),
        ]
        for (i, d) in displays.enumerated() {
            var rows = [
                row("Name", d.name + (d.isBuiltIn && !d.name.localizedCaseInsensitiveContains("built-in") ? " (built-in)" : "")),
                row("Resolution", "\(d.pointsWidth) × \(d.pointsHeight) points, \(d.pixelsWidth) × \(d.pixelsHeight) pixels"),
                row("Refresh rate", d.refreshHz.map { "\($0) Hz" }),
                row("Color profile", d.colorSpace),
            ]
            if d.isMain { rows[0].value += ", main" }
            sections.append(Section(title: displays.count > 1 ? "Display \(i + 1)" : "Display", rows: rows))
        }
        return sections
    }

    /// Plain-text report for copying. Excludes the serial number unless `includeSerial`.
    public func text(includeSerial: Bool = false) -> String {
        var lines = ["Statsly hardware report"]
        for section in sections(includeSerial: includeSerial) {
            lines.append("")
            lines.append(section.title.uppercased())
            for row in section.rows {
                let note = row.note.map { " (\($0))" } ?? ""
                lines.append("  \(row.label): \(row.value)\(note)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Pretty JSON. The serial number key is omitted unless `includeSerial`.
    public func json(includeSerial: Bool = false) throws -> Data {
        var copy = self
        if !includeSerial { copy.serialNumber = nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(copy)
    }

    static func ghz(_ mhz: Int) -> String {
        String(format: "%.2f GHz", locale: Locale(identifier: "en_US_POSIX"), Double(mhz) / 1000)
    }

    static func bandwidth(_ gbps: Double) -> String {
        gbps.rounded() == gbps
            ? "\(Int(gbps)) GB/s"
            : String(format: "%.1f GB/s", locale: Locale(identifier: "en_US_POSIX"), gbps)
    }
}

/// Values macOS does not expose, from Apple's published specs. Shown as "per Apple spec".
public enum ChipSpecs {
    /// Unified memory bandwidth in GB/s. Some chips have two configurations told apart
    /// by GPU core count. Returns nil for unknown chips rather than guessing.
    public static func memoryBandwidthGBps(chip: String, gpuCores: Int?) -> Double? {
        let name = chip.replacingOccurrences(of: "Apple ", with: "").trimmingCharacters(in: .whitespaces)
        switch name {
        case "M1": return 68.25
        case "M1 Pro": return 200
        case "M1 Max": return 400
        case "M1 Ultra": return 800
        case "M2": return 100
        case "M2 Pro": return 200
        case "M2 Max": return 400
        case "M2 Ultra": return 800
        case "M3": return 100
        case "M3 Pro": return 150
        case "M3 Max":
            guard let gpuCores else { return nil }
            return gpuCores >= 40 ? 400 : 300
        case "M3 Ultra": return 819
        case "M4": return 120
        case "M4 Pro": return 273
        case "M4 Max":
            guard let gpuCores else { return nil }
            return gpuCores >= 40 ? 546 : 410
        case "M5": return 153
        default: return nil
        }
    }

    /// All non-zero entries of a device-tree frequency table, in MHz, lowest first.
    public static func frequencyTableMHz(_ values: [UInt32]) -> [Int] {
        guard let top = values.max(), top > 0 else { return [] }
        let divisor: UInt32 = top > 100_000_000 ? 1_000_000 : 1_000
        return values.filter { $0 > 0 }.map { Int($0 / divisor) }
    }

    /// Device-tree frequency tables store kHz on newer chips and Hz on older ones.
    /// Returns the highest entry in MHz, or nil when the table looks wrong.
    public static func maxMHz(fromFrequencyTable values: [UInt32]) -> Int? {
        guard let top = values.max(), top > 0 else { return nil }
        let mhz = top > 100_000_000 ? Int(top / 1_000_000) : Int(top / 1_000)
        return (300...6_000).contains(mhz) ? mhz : nil
    }
}

extension HardwareReport {
    /// Owner's test Mac, for previews. Serial is fake.
    public static let mock = HardwareReport(
        chipName: "Apple M4", architecture: "arm64", totalCores: 10, performanceCores: 4, efficiencyCores: 6,
        caches: [
            .init(label: "L1 instruction (P core)", bytes: 196_608),
            .init(label: "L1 data (P core)", bytes: 131_072),
            .init(label: "L2 (P cluster)", bytes: 16_777_216),
            .init(label: "L1 instruction (E core)", bytes: 131_072),
            .init(label: "L1 data (E core)", bytes: 65_536),
            .init(label: "L2 (E cluster)", bytes: 4_194_304),
        ],
        performanceMaxMHz: 4464, efficiencyMaxMHz: 2892,
        memoryBytes: 17_179_869_184, memoryType: "LPDDR5", memoryManufacturer: "Micron", memoryBandwidthGBps: 120,
        gpuName: "Apple M4", gpuCores: 10, metalSupport: "Metal 4",
        storageModel: "APPLE SSD AP0512Z", storageCapacity: "500.28 GB", storageHealth: "Verified",
        modelName: "MacBook Pro", modelIdentifier: "Mac16,1", firmwareVersion: "20457.1.29",
        osVersion: "27.0", osBuild: "26A428",
        displays: [.init(name: "Built-in Liquid Retina XDR Display", isBuiltIn: true, isMain: true,
                         pointsWidth: 1512, pointsHeight: 982, pixelsWidth: 3024, pixelsHeight: 1964,
                         refreshHz: 120, colorSpace: "Color LCD")],
        serialNumber: "XXXXXXXXXX"
    )
}

/// What goes on the chip badge: "Apple M4 Pro" gives family "M4" and tier "Pro".
public struct ChipBadge: Sendable, Equatable {
    public var family: String
    public var tier: String?
    /// Apple silicon (M-series) draws the Apple logo; anything else shows the vendor.
    public var isAppleSilicon: Bool

    public init(family: String, tier: String?, isAppleSilicon: Bool) {
        self.family = family
        self.tier = tier
        self.isAppleSilicon = isAppleSilicon
    }

    public static func parse(_ chipName: String?) -> ChipBadge {
        guard let name = chipName?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            return ChipBadge(family: "Mac", tier: nil, isAppleSilicon: false)
        }
        let words = name.split(separator: " ").map(String.init)
        if let i = words.firstIndex(where: { $0.count >= 2 && $0.first == "M" && $0.dropFirst().allSatisfy(\.isNumber) }) {
            let rest = words[(i + 1)...].joined(separator: " ")
            return ChipBadge(family: words[i], tier: rest.isEmpty ? nil : rest, isAppleSilicon: true)
        }
        if name.localizedCaseInsensitiveContains("intel") {
            return ChipBadge(family: "Intel", tier: nil, isAppleSilicon: false)
        }
        return ChipBadge(family: words.last ?? name, tier: nil, isAppleSilicon: false)
    }
}

/// How many fans a MacBook has, for drawing it. Prefer the count the SMC reports; this is
/// the fallback when it can't be read (temperature monitoring off, unknown SMC layout).
/// Apple silicon: MacBook Air has none; 13" MacBook Pro and 14" with a base chip have one;
/// 14"/16" with Pro or Max chips have two.
public enum FanLayout {
    public static func expectedFans(model: String?, chipName: String?) -> Int {
        let model = model ?? ""
        if model.localizedCaseInsensitiveContains("Air") { return 0 }
        guard model.localizedCaseInsensitiveContains("MacBook Pro") else { return model.isEmpty ? 0 : 1 }
        let tier = ChipBadge.parse(chipName).tier?.lowercased() ?? ""
        return tier.contains("pro") || tier.contains("max") ? 2 : 1
    }

    /// SMC count when available, else the model rule.
    public static func fanCount(reported: [Fan]?, model: String?, chipName: String?) -> Int {
        if let reported { return min(reported.count, 2) }
        return expectedFans(model: model, chipName: chipName)
    }
}
