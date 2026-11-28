import Foundation

/// Fixed sample data for SwiftUI previews and tests. Never used at runtime with real sensors.
extension Snapshot {
    /// Owner's test Mac shape: M4, 4 performance + 6 efficiency cores, 16 GB, fans.
    public static let mock = Snapshot(
        timestamp: Date(timeIntervalSince1970: 1_795_000_000),
        cpu: .mock(pLoads: [0.42, 0.35, 0.18, 0.10], eLoads: [0.22, 0.15, 0.12, 0.08, 0.05, 0.04]),
        memory: .mock(usedGB: 10.4, pressure: .normal),
        gpu: GPUStats(utilization: 0.18),
        thermal: ThermalStats(
            state: .nominal,
            cpuCelsius: 52,
            gpuCelsius: 47,
            ssdCelsius: 38,
            batteryCelsius: 31,
            fans: [Fan(id: 0, rpm: 0, minRPM: 0, maxRPM: 5_900)],
            groups: [
                SensorGroup(kind: .performanceCores, averageCelsius: 55, maxCelsius: 61, count: 39),
                SensorGroup(kind: .efficiencyCores, averageCelsius: 48, maxCelsius: 52, count: 16),
                SensorGroup(kind: .gpu, averageCelsius: 47, maxCelsius: 50, count: 18),
                SensorGroup(kind: .ssd, averageCelsius: 38, maxCelsius: 39, count: 3),
                SensorGroup(kind: .battery, averageCelsius: 31, maxCelsius: 31, count: 3),
            ]
        ),
        power: PowerStats(systemWatts: 9.8),
        battery: BatteryStats(
            level: 0.76,
            state: .discharging,
            cycleCount: 112,
            health: 0.97,
            drawWatts: 9.8,
            systemMinutesRemaining: 412,
            estimatedMinutesRemaining: 395
        ),
        storage: StorageStats(totalBytes: 494_384_795_648, availableBytes: 152_000_000_000,
                              readBytesPerSecond: 1_850_000, writeBytesPerSecond: 420_000),
        network: NetworkStats(downloadBytesPerSecond: 245_000, uploadBytesPerSecond: 31_000,
                              kind: .wifi, interfaceName: "en0", localIPv4: "192.168.1.23"),
        processes: [
            ProcessUsage(name: "Xcode", cpu: 0.42, memoryBytes: 2_100_000_000, watts: 1.1, processCount: 4),
            ProcessUsage(name: "Safari", cpu: 0.18, memoryBytes: 1_400_000_000, watts: 0.6, processCount: 9),
            ProcessUsage(name: "Music", cpu: 0.05, memoryBytes: 310_000_000, watts: 0.1),
        ]
    )

    public static let idle: Snapshot = {
        var s = mock
        s.cpu = .mock(pLoads: [0.03, 0.02, 0.01, 0.01], eLoads: [0.06, 0.04, 0.03, 0.02, 0.02, 0.01])
        s.gpu = GPUStats(utilization: 0.02)
        s.thermal?.cpuCelsius = 38
        s.thermal?.gpuCelsius = 35
        s.power?.systemWatts = 3.1
        s.battery?.drawWatts = 3.1
        return s
    }()

    public static let hot: Snapshot = {
        var s = mock
        s.cpu = .mock(pLoads: [0.98, 0.97, 0.99, 0.96], eLoads: [0.88, 0.91, 0.85, 0.90, 0.87, 0.86])
        s.gpu = GPUStats(utilization: 0.71)
        s.thermal = ThermalStats(
            state: .serious,
            cpuCelsius: 99,
            gpuCelsius: 88,
            ssdCelsius: 51,
            batteryCelsius: 39,
            fans: [Fan(id: 0, rpm: 5_400, minRPM: 0, maxRPM: 5_900)],
            groups: [
                SensorGroup(kind: .performanceCores, averageCelsius: 99, maxCelsius: 105, count: 39),
                SensorGroup(kind: .efficiencyCores, averageCelsius: 86, maxCelsius: 90, count: 16),
                SensorGroup(kind: .gpu, averageCelsius: 88, maxCelsius: 92, count: 18),
                SensorGroup(kind: .ssd, averageCelsius: 51, maxCelsius: 52, count: 3),
                SensorGroup(kind: .battery, averageCelsius: 39, maxCelsius: 40, count: 3),
            ]
        )
        s.power = PowerStats(systemWatts: 38.5)
        s.battery?.drawWatts = 38.5
        s.processes = [
            ProcessUsage(name: "Google Chrome", cpu: 4.6, memoryBytes: 3_900_000_000, watts: 14.2, processCount: 23),
            ProcessUsage(name: "Xcode", cpu: 2.1, memoryBytes: 2_600_000_000, watts: 6.0, processCount: 5),
        ]
        s.battery?.systemMinutesRemaining = 74
        s.battery?.estimatedMinutesRemaining = 69
        return s
    }()

    /// MacBook Air style: no fans.
    public static let fanless: Snapshot = {
        var s = mock
        s.thermal?.fans = []
        return s
    }()

    /// GPU provider failed or is unavailable.
    public static let noGPU: Snapshot = {
        var s = mock
        s.gpu = nil
        return s
    }()

    public static let lowBattery: Snapshot = {
        var s = mock
        s.battery = BatteryStats(
            level: 0.07,
            state: .discharging,
            cycleCount: 640,
            health: 0.81,
            drawWatts: 11.2,
            systemMinutesRemaining: 22,
            estimatedMinutesRemaining: nil
        )
        return s
    }()

    public static let charging: Snapshot = {
        var s = mock
        s.battery = BatteryStats(
            level: 0.42,
            state: .charging,
            cycleCount: 112,
            health: 0.97,
            drawWatts: nil,
            minutesToFull: 58
        )
        return s
    }()

    /// Desktop Mac: no battery.
    public static let desktop: Snapshot = {
        var s = mock
        s.battery = nil
        return s
    }()

    public static let allMocks: [(name: String, snapshot: Snapshot)] = [
        ("mock", mock), ("idle", idle), ("hot", hot), ("fanless", fanless),
        ("noGPU", noGPU), ("lowBattery", lowBattery), ("charging", charging), ("desktop", desktop),
    ]
}

extension CPUStats {
    public static func mock(pLoads: [Double], eLoads: [Double]) -> CPUStats {
        // Order here is illustrative only; the real index-to-kind mapping must be verified on hardware.
        let cores = eLoads.enumerated().map { CoreLoad(index: $0.offset, kind: .efficiency, load: $0.element) }
            + pLoads.enumerated().map { CoreLoad(index: eLoads.count + $0.offset, kind: .performance, load: $0.element) }
        let total = cores.isEmpty ? 0 : cores.map(\.load).reduce(0, +) / Double(cores.count)
        return CPUStats(totalLoad: total, cores: cores)
    }
}

extension MemoryStats {
    public static func mock(usedGB: Double, pressure: MemoryPressure, totalGB: Double = 16) -> MemoryStats {
        let gb = 1_073_741_824.0
        let total = UInt64(totalGB * gb)
        let used = UInt64(usedGB * gb)
        return MemoryStats(
            totalBytes: total,
            usedBytes: used,
            wiredBytes: UInt64(2.1 * gb),
            compressedBytes: UInt64(1.3 * gb),
            freeBytes: total - used,
            swapUsedBytes: pressure == .normal ? 0 : UInt64(2.5 * gb),
            pressure: pressure
        )
    }
}
