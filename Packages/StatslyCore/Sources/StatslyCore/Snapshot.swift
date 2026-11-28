import Foundation

/// One sample of everything Statsly measures. Sections are optional:
/// a provider that fails or a sensor that does not exist leaves its section nil.
public struct Snapshot: Codable, Sendable, Equatable {
    public var timestamp: Date
    public var cpu: CPUStats?
    public var memory: MemoryStats?
    public var gpu: GPUStats?
    public var thermal: ThermalStats?
    public var power: PowerStats?
    public var battery: BatteryStats?
    public var storage: StorageStats?
    /// Contains the local IP: private. Strip before sharing (see `Snapshot.redacted`).
    public var network: NetworkStats?
    /// Heaviest apps right now (by CPU, plus the biggest by memory). Empty if unavailable.
    public var processes: [ProcessUsage]
    /// Power per app as macOS accounts it (resource-coalition energy: helpers, XPC services
    /// and child processes are billed to their app, system daemons included). Highest first.
    public var appEnergy: [AppEnergy]?
    /// Power adapter and charging state. nil on Macs without a battery.
    public var charger: ChargerInfo?

    public init(
        timestamp: Date = .now,
        cpu: CPUStats? = nil,
        memory: MemoryStats? = nil,
        gpu: GPUStats? = nil,
        thermal: ThermalStats? = nil,
        power: PowerStats? = nil,
        battery: BatteryStats? = nil,
        storage: StorageStats? = nil,
        network: NetworkStats? = nil,
        processes: [ProcessUsage] = [],
        appEnergy: [AppEnergy]? = nil,
        charger: ChargerInfo? = nil
    ) {
        self.timestamp = timestamp
        self.cpu = cpu
        self.memory = memory
        self.gpu = gpu
        self.thermal = thermal
        self.power = power
        self.battery = battery
        self.storage = storage
        self.network = network
        self.processes = processes
        self.appEnergy = appEnergy
        self.charger = charger
    }

    /// Copy without private details (local IP, interface name), for the widget store and exports.
    public var redacted: Snapshot {
        var copy = self
        copy.network?.localIPv4 = nil
        copy.network?.interfaceName = nil
        copy.processes = []
        copy.appEnergy = nil
        return copy
    }
}

// MARK: - CPU

public enum CoreKind: String, Codable, Sendable {
    case performance
    case efficiency
    case unknown
}

public struct CoreLoad: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var kind: CoreKind
    /// 0...1
    public var load: Double

    public init(index: Int, kind: CoreKind, load: Double) {
        self.index = index
        self.kind = kind
        self.load = load
    }
}

public struct CPUStats: Codable, Sendable, Equatable {
    /// 0...1, across all cores.
    public var totalLoad: Double
    public var cores: [CoreLoad]
    /// Average active clock per cluster (IOReport residency, best effort). nil when unavailable.
    public var performanceMHz: Double?
    public var efficiencyMHz: Double?

    public init(totalLoad: Double, cores: [CoreLoad], performanceMHz: Double? = nil, efficiencyMHz: Double? = nil) {
        self.totalLoad = totalLoad
        self.cores = cores
        self.performanceMHz = performanceMHz
        self.efficiencyMHz = efficiencyMHz
    }

    public var performanceCores: [CoreLoad] { cores.filter { $0.kind == .performance } }
    public var efficiencyCores: [CoreLoad] { cores.filter { $0.kind == .efficiency } }
}

// MARK: - Memory

public enum MemoryPressure: String, Codable, Sendable {
    case normal
    case warning
    case critical
}

public struct MemoryStats: Codable, Sendable, Equatable {
    public var totalBytes: UInt64
    public var usedBytes: UInt64
    public var wiredBytes: UInt64
    public var compressedBytes: UInt64
    public var freeBytes: UInt64
    public var swapUsedBytes: UInt64
    public var pressure: MemoryPressure

    public init(
        totalBytes: UInt64,
        usedBytes: UInt64,
        wiredBytes: UInt64,
        compressedBytes: UInt64,
        freeBytes: UInt64,
        swapUsedBytes: UInt64,
        pressure: MemoryPressure
    ) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.wiredBytes = wiredBytes
        self.compressedBytes = compressedBytes
        self.freeBytes = freeBytes
        self.swapUsedBytes = swapUsedBytes
        self.pressure = pressure
    }

    /// 0...1
    public var usedFraction: Double {
        totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes)
    }
}

// MARK: - GPU

public struct GPUStats: Codable, Sendable, Equatable {
    /// 0...1, overall. macOS exposes no per-GPU-core load.
    public var utilization: Double
    /// Average active clock (IOReport, best effort).
    public var frequencyMHz: Double?
    /// GPU power (IOReport energy, best effort).
    public var watts: Double?

    public init(utilization: Double, frequencyMHz: Double? = nil, watts: Double? = nil) {
        self.utilization = utilization
        self.frequencyMHz = frequencyMHz
        self.watts = watts
    }
}

/// Average clock from DVFS state residency (how long each performance state was active).
public enum DVFS {
    /// States that mean "not running"; excluded from the average.
    public static let inactiveStates: Set<String> = ["IDLE", "OFF", "DOWN"]

    /// - Parameters:
    ///   - channels: per core (or per cluster), the states in order with their residency.
    ///   - tableMHz: frequency of each active state, lowest first (from the device tree).
    /// - Returns: residency-weighted average MHz over active time, or nil when the active
    ///   state count doesn't match the table or nothing was active.
    public static func averageMHz(channels: [[(state: String, residency: Int64)]], tableMHz: [Int]) -> Double? {
        guard !tableMHz.isEmpty else { return nil }
        var weighted = 0.0
        var active = 0.0
        for states in channels {
            let running = states.filter { !inactiveStates.contains($0.state) }
            guard running.count == tableMHz.count else { return nil }
            for (i, entry) in running.enumerated() where entry.residency > 0 {
                weighted += Double(entry.residency) * Double(tableMHz[i])
                active += Double(entry.residency)
            }
        }
        return active > 0 ? weighted / active : nil
    }
}

// MARK: - Thermal

/// Mirrors `ProcessInfo.ThermalState` in a Codable form.
public enum ThermalState: String, Codable, Sendable, Comparable {
    case nominal
    case fair
    case serious
    case critical

    private var rank: Int {
        switch self {
        case .nominal: 0
        case .fair: 1
        case .serious: 2
        case .critical: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

public struct Fan: Codable, Sendable, Equatable, Identifiable {
    public var id: Int
    public var rpm: Double
    public var minRPM: Double?
    public var maxRPM: Double?

    public init(id: Int, rpm: Double, minRPM: Double? = nil, maxRPM: Double? = nil) {
        self.id = id
        self.rpm = rpm
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }
}

public enum SensorKind: String, Codable, Sendable, CaseIterable {
    case performanceCores
    case efficiencyCores
    /// CPU die sensors from the IOHID fallback, when clusters can't be told apart.
    case cpuDie
    case gpu
    case ssd
    case battery

    public var title: String {
        switch self {
        case .performanceCores: "P cores"
        case .efficiencyCores: "E cores"
        case .cpuDie: "CPU die"
        case .gpu: "GPU"
        case .ssd: "SSD"
        case .battery: "Battery"
        }
    }
}

/// Summary of all sensors of one kind.
public struct SensorGroup: Codable, Sendable, Equatable, Identifiable {
    public var id: SensorKind { kind }
    public var kind: SensorKind
    public var averageCelsius: Double
    public var maxCelsius: Double
    public var count: Int

    public init(kind: SensorKind, averageCelsius: Double, maxCelsius: Double, count: Int) {
        self.kind = kind
        self.averageCelsius = averageCelsius
        self.maxCelsius = maxCelsius
        self.count = count
    }
}

public enum ThermalMath {
    /// Plausible sensor range. Readings outside it (unpowered sensors, garbage) are dropped.
    public static let validRange = 10.0...130.0

    /// Groups raw readings by kind, ignoring implausible values. Ordered by `SensorKind`.
    public static func summarize(_ readings: [(kind: SensorKind, celsius: Double)]) -> [SensorGroup] {
        let valid = readings.filter { validRange.contains($0.celsius) }
        return SensorKind.allCases.compactMap { kind in
            let values = valid.filter { $0.kind == kind }.map(\.celsius)
            guard !values.isEmpty, let max = values.max() else { return nil }
            return SensorGroup(kind: kind, averageCelsius: values.reduce(0, +) / Double(values.count),
                               maxCelsius: max, count: values.count)
        }
    }

    /// Overall CPU temperature: average across all CPU sensors (both clusters, or die sensors).
    public static func cpuAverage(_ readings: [(kind: SensorKind, celsius: Double)]) -> Double? {
        let cpu = readings.filter {
            [.performanceCores, .efficiencyCores, .cpuDie].contains($0.kind) && validRange.contains($0.celsius)
        }.map(\.celsius)
        return cpu.isEmpty ? nil : cpu.reduce(0, +) / Double(cpu.count)
    }
}

public struct ThermalStats: Codable, Sendable, Equatable {
    public var state: ThermalState
    /// Celsius. nil when no sensor was found.
    public var cpuCelsius: Double?
    public var gpuCelsius: Double?
    public var ssdCelsius: Double?
    public var batteryCelsius: Double?
    /// Empty on fanless Macs.
    public var fans: [Fan]
    /// Per-kind summaries for the heat map. Empty when no sensors were found.
    public var groups: [SensorGroup]

    public init(
        state: ThermalState,
        cpuCelsius: Double? = nil,
        gpuCelsius: Double? = nil,
        ssdCelsius: Double? = nil,
        batteryCelsius: Double? = nil,
        fans: [Fan] = [],
        groups: [SensorGroup] = []
    ) {
        self.state = state
        self.cpuCelsius = cpuCelsius
        self.gpuCelsius = gpuCelsius
        self.ssdCelsius = ssdCelsius
        self.batteryCelsius = batteryCelsius
        self.fans = fans
        self.groups = groups
    }
}

// MARK: - Power

public struct PowerStats: Codable, Sendable, Equatable {
    /// Whole-system draw in watts, if known.
    public var systemWatts: Double?
    public var lowPowerMode: Bool

    public init(systemWatts: Double? = nil, lowPowerMode: Bool = false) {
        self.systemWatts = systemWatts
        self.lowPowerMode = lowPowerMode
    }
}

// MARK: - Battery

public enum ChargeState: String, Codable, Sendable {
    case charging
    case discharging
    /// On AC, not charging (full or charge limit reached).
    case acNotCharging
}

public struct BatteryStats: Codable, Sendable, Equatable {
    /// 0...1
    public var level: Double
    public var state: ChargeState
    public var cycleCount: Int?
    /// 0...1. Full-charge capacity / design capacity (see BatteryProvider for the keys used).
    public var health: Double?
    /// Positive while discharging, in watts.
    public var drawWatts: Double?
    /// From IOPSGetTimeRemainingEstimate. nil while macOS is still calculating.
    public var systemMinutesRemaining: Int?
    /// From Statsly's own smoothed discharge rate. nil until enough history exists.
    public var estimatedMinutesRemaining: Int?
    /// While charging, from macOS. nil when unknown.
    public var minutesToFull: Int?
    /// While charging: minutes until 80%, from the live charging current and capacity.
    /// nil above 80% or when the current isn't known yet.
    public var minutesTo80: Int? = nil

    /// Time left to show: macOS's estimate first (long-term average, matches the menu bar
    /// battery icon), Statsly's short-window estimate only while macOS is still calculating.
    public var minutesRemaining: Int? { systemMinutesRemaining ?? estimatedMinutesRemaining }

    public init(
        level: Double,
        state: ChargeState,
        cycleCount: Int? = nil,
        health: Double? = nil,
        drawWatts: Double? = nil,
        systemMinutesRemaining: Int? = nil,
        estimatedMinutesRemaining: Int? = nil,
        minutesToFull: Int? = nil,
        minutesTo80: Int? = nil
    ) {
        self.level = level
        self.state = state
        self.cycleCount = cycleCount
        self.health = health
        self.drawWatts = drawWatts
        self.systemMinutesRemaining = systemMinutesRemaining
        self.estimatedMinutesRemaining = estimatedMinutesRemaining
        self.minutesToFull = minutesToFull
        self.minutesTo80 = minutesTo80
    }
}

// MARK: - Storage

public struct StorageStats: Codable, Sendable, Equatable {
    public var totalBytes: UInt64
    public var availableBytes: UInt64
    /// nil on the first sample (rates need two readings).
    public var readBytesPerSecond: Double?
    public var writeBytesPerSecond: Double?

    public init(totalBytes: UInt64, availableBytes: UInt64, readBytesPerSecond: Double? = nil, writeBytesPerSecond: Double? = nil) {
        self.totalBytes = totalBytes
        self.availableBytes = availableBytes
        self.readBytesPerSecond = readBytesPerSecond
        self.writeBytesPerSecond = writeBytesPerSecond
    }

    public var usedBytes: UInt64 { totalBytes > availableBytes ? totalBytes - availableBytes : 0 }
    public var usedFraction: Double { totalBytes == 0 ? 0 : Double(usedBytes) / Double(totalBytes) }
}

// MARK: - Network

public enum NetworkInterfaceKind: String, Codable, Sendable {
    case wifi
    case ethernet
    case cellular
    case other
    case offline

    public var title: String {
        switch self {
        case .wifi: "Wi-Fi"
        case .ethernet: "Ethernet"
        case .cellular: "Cellular"
        case .other: "Other"
        case .offline: "Offline"
        }
    }
}

public struct NetworkStats: Codable, Sendable, Equatable {
    public var downloadBytesPerSecond: Double?
    public var uploadBytesPerSecond: Double?
    public var kind: NetworkInterfaceKind
    /// Private, e.g. "en0".
    public var interfaceName: String?
    /// Private. Hidden in the UI until revealed; never exported.
    public var localIPv4: String?

    public init(downloadBytesPerSecond: Double? = nil, uploadBytesPerSecond: Double? = nil,
                kind: NetworkInterfaceKind, interfaceName: String? = nil, localIPv4: String? = nil) {
        self.downloadBytesPerSecond = downloadBytesPerSecond
        self.uploadBytesPerSecond = uploadBytesPerSecond
        self.kind = kind
        self.interfaceName = interfaceName
        self.localIPv4 = localIPv4
    }
}

/// Converts two readings of a growing byte counter into a per-second rate.
public enum Rate {
    /// nil when the interval is not positive or the counter went backwards (reset, interface change).
    public static func perSecond(previous: UInt64, current: UInt64, interval: TimeInterval) -> Double? {
        guard interval > 0, current >= previous else { return nil }
        return Double(current - previous) / interval
    }
}

// MARK: - Processes

/// One app (helper processes are grouped under their .app) or standalone process.
public struct ProcessUsage: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    /// Fraction of one core: 1.5 = 150% in Activity Monitor terms.
    public var cpu: Double
    /// Physical footprint (Activity Monitor's "Memory").
    public var memoryBytes: UInt64
    /// Average power billed to the app since the last sample, when macOS reports it.
    public var watts: Double?
    public var processCount: Int
    /// Path of the .app bundle, for its icon. nil for command-line tools and daemons.
    public var bundlePath: String?

    public init(name: String, cpu: Double, memoryBytes: UInt64, watts: Double? = nil, processCount: Int = 1,
                bundlePath: String? = nil) {
        self.name = name
        self.cpu = cpu
        self.memoryBytes = memoryBytes
        self.watts = watts
        self.processCount = processCount
        self.bundlePath = bundlePath
    }
}

/// Average power one app (with its helpers) drew since the last sample.
public struct AppEnergy: Codable, Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    public var watts: Double

    public init(name: String, watts: Double) {
        self.name = name
        self.watts = watts
    }
}

/// Charging-time arithmetic from the battery's own figures.
public enum ChargeMath {
    /// Minutes for `current` mAh to reach `target` (0...1) of `full` mAh at `chargingMA`.
    /// Up to ~80% Apple batteries charge at a near-constant current, so this is accurate
    /// there; above 80% the current tapers, so it's only used below the target.
    public static func minutesToReach(_ target: Double, currentMAh: Int, fullMAh: Int, chargingMA: Int) -> Int? {
        guard fullMAh > 0, chargingMA > 50 else { return nil }
        let needed = target * Double(fullMAh) - Double(currentMAh)
        guard needed > 0 else { return nil }
        let minutes = needed / Double(chargingMA) * 60
        return minutes < 1 ? 1 : Int(minutes.rounded())
    }
}
