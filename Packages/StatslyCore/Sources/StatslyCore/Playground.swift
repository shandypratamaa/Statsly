import Foundation

/// Mac models Playground can pretend to be. Specs are Apple's published ones; fan ranges are
/// typical values (only the base 14" M4 range is measured, on a real Mac16,1).
public enum PlaygroundMac: String, CaseIterable, Sendable, Identifiable {
    case pro14M4, pro14M4Pro, pro16M4Max, air13M3, air15M4

    public var id: String { rawValue }

    public var model: String {
        switch self {
        case .pro14M4, .pro14M4Pro: "MacBook Pro 14″"
        case .pro16M4Max: "MacBook Pro 16″"
        case .air13M3: "MacBook Air 13″"
        case .air15M4: "MacBook Air 15″"
        }
    }

    public var chip: String {
        switch self {
        case .pro14M4: "Apple M4"
        case .pro14M4Pro: "Apple M4 Pro"
        case .pro16M4Max: "Apple M4 Max"
        case .air13M3: "Apple M3"
        case .air15M4: "Apple M4"
        }
    }

    public var title: String { "\(model) · \(chip.replacingOccurrences(of: "Apple ", with: ""))" }

    public var fans: Int {
        switch self {
        case .pro14M4: 1
        case .pro14M4Pro, .pro16M4Max: 2
        case .air13M3, .air15M4: 0
        }
    }

    public var cores: (performance: Int, efficiency: Int) {
        switch self {
        case .pro14M4, .air15M4: (4, 6)
        case .pro14M4Pro: (10, 4)
        case .pro16M4Max: (12, 4)
        case .air13M3: (4, 4)
        }
    }

    public var gpuCores: Int {
        switch self {
        case .pro14M4, .air15M4, .air13M3: 10
        case .pro14M4Pro: 20
        case .pro16M4Max: 40
        }
    }

    public var memoryGB: Int {
        switch self {
        case .pro14M4, .air13M3, .air15M4: 16
        case .pro14M4Pro: 24
        case .pro16M4Max: 48
        }
    }

    public var fanRange: (min: Double, max: Double) {
        switch self {
        case .pro14M4: (2_317, 6_550)
        default: (1_200, 5_800)
        }
    }
}

/// Values set in Settings › Playground. Applied over the live snapshot while Playground is on.
/// Battery, charger and storage are never simulated: they always show the real Mac.
public struct PlaygroundConfig: Sendable, Equatable {
    public var mac: PlaygroundMac = .pro16M4Max
    public var cpuLoad = 0.45
    public var gpuLoad = 0.3
    public var memoryUsed = 0.6
    public var memoryPressure: MemoryPressure = .normal
    public var swapGB = 0.5
    public var cpuCelsius = 62.0
    public var gpuCelsius = 55.0
    public var fanRPM = 3_000.0
    public var thermalState: ThermalState = .nominal
    public var systemWatts = 18.0
    public var downloadMBs = 2.0
    public var uploadMBs = 0.3

    public init() {}

    public struct Preset: Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        public let symbol: String
        public let apply: @Sendable (inout PlaygroundConfig) -> Void
    }

    /// Quick scenarios. They keep the chosen Mac and set the readings.
    public static let presets: [Preset] = [
        Preset(name: "Idle", symbol: "moon.zzz") {
            $0.cpuLoad = 0.06; $0.gpuLoad = 0.03; $0.cpuCelsius = 42; $0.gpuCelsius = 38; $0.fanRPM = 0
            $0.thermalState = .nominal; $0.systemWatts = 5; $0.memoryPressure = .normal; $0.memoryUsed = 0.45
        },
        Preset(name: "Browsing", symbol: "safari") {
            $0.cpuLoad = 0.22; $0.gpuLoad = 0.12; $0.cpuCelsius = 55; $0.gpuCelsius = 48; $0.fanRPM = 0
            $0.thermalState = .nominal; $0.systemWatts = 11; $0.memoryUsed = 0.68
        },
        Preset(name: "Gaming", symbol: "gamecontroller") {
            $0.cpuLoad = 0.7; $0.gpuLoad = 0.95; $0.cpuCelsius = 88; $0.gpuCelsius = 84; $0.fanRPM = 4_800
            $0.thermalState = .fair; $0.systemWatts = 55; $0.memoryUsed = 0.75
        },
        Preset(name: "Heavy render", symbol: "flame") {
            $0.cpuLoad = 0.98; $0.gpuLoad = 0.9; $0.cpuCelsius = 101; $0.gpuCelsius = 95; $0.fanRPM = 5_800
            $0.thermalState = .serious; $0.systemWatts = 90; $0.memoryUsed = 0.9; $0.memoryPressure = .warning; $0.swapGB = 6
        },
    ]

    /// Overrides the live snapshot with these values for the chosen Mac. Battery (including
    /// per-app energy), charger and storage stay real. Processes are cleared (they can't be
    /// simulated believably).
    /// `wobble` (0…1) adds a little movement so charts don't look frozen.
    public func apply(to real: Snapshot, wobble: Double = 0) -> Snapshot {
        var s = real
        let w = sin(wobble * .pi * 2)
        func jitter(_ v: Double, _ amount: Double) -> Double { min(max(v + w * amount, 0), 1) }

        // CPU: per-core loads spread around the chosen load.
        let (p, e) = mac.cores
        var cores: [CoreLoad] = []
        for i in 0..<(p + e) {
            let spread = sin(Double(i) * 1.7 + wobble * 6) * 0.12
            let load = min(max(cpuLoad + spread + (i < p ? 0.05 : -0.08), 0), 1)
            cores.append(CoreLoad(index: i, kind: i < p ? .performance : .efficiency, load: load))
        }
        s.cpu = CPUStats(totalLoad: jitter(cpuLoad, 0.03), cores: cores,
                         performanceMHz: 4_500 * (thermalState >= .serious ? 0.72 : 1) * (0.6 + 0.4 * cpuLoad),
                         efficiencyMHz: 2_900 * (0.5 + 0.5 * cpuLoad))
        s.gpu = GPUStats(utilization: jitter(gpuLoad, 0.03), frequencyMHz: 1_400 * (0.4 + 0.6 * gpuLoad), watts: 20 * gpuLoad)

        let total = UInt64(mac.memoryGB) * 1_073_741_824
        let used = UInt64(Double(total) * min(max(memoryUsed, 0), 1))
        s.memory = MemoryStats(totalBytes: total, usedBytes: used, wiredBytes: used / 5, compressedBytes: used / 8,
                               freeBytes: total - used, swapUsedBytes: UInt64(swapGB * 1_073_741_824), pressure: memoryPressure)

        let fans: [Fan] = (0..<mac.fans).map { i in
            Fan(id: i, rpm: fanRPM < 1 ? 0 : fanRPM + Double(i) * 40, minRPM: mac.fanRange.min, maxRPM: mac.fanRange.max)
        }
        // Battery and SSD temperatures stay real when this Mac reports them.
        let battery = real.thermal?.batteryCelsius ?? 30 + 8 * cpuLoad
        let ssd = 36 + 12 * cpuLoad
        let readings: [(kind: SensorKind, celsius: Double)] = [
            (.performanceCores, cpuCelsius + w), (.efficiencyCores, cpuCelsius - 6), (.gpu, gpuCelsius),
            (.ssd, ssd), (.battery, battery),
        ]
        s.thermal = ThermalStats(state: thermalState, cpuCelsius: cpuCelsius + w, gpuCelsius: gpuCelsius,
                                 ssdCelsius: ssd, batteryCelsius: battery, fans: fans, groups: ThermalMath.summarize(readings))

        var power = s.power ?? PowerStats()
        power.systemWatts = systemWatts * (1 + w * 0.04)
        s.power = power
        // s.battery, s.charger and s.storage are left as read from this Mac.
        if var n = s.network {
            n.downloadBytesPerSecond = downloadMBs * 1_000_000 * (1 + w * 0.1)
            n.uploadBytesPerSecond = uploadMBs * 1_000_000
            s.network = n
        }
        s.processes = []
        return s
    }

    /// Hardware report for the chosen Mac (storage and displays from the real one).
    public func hardware(base: HardwareReport?) -> HardwareReport {
        var r = base ?? HardwareReport()
        r.modelName = mac.model
        r.chipName = mac.chip
        r.performanceCores = mac.cores.performance
        r.efficiencyCores = mac.cores.efficiency
        r.totalCores = mac.cores.performance + mac.cores.efficiency
        r.gpuCores = mac.gpuCores
        r.memoryBytes = UInt64(mac.memoryGB) * 1_073_741_824
        r.serialNumber = nil
        return r
    }
}
