import Foundation
import StatslyCore

/// Temperatures, fans and system power from the SMC (IOHID fallback for temperatures),
/// plus the public thermal state. Read-only.
nonisolated final class SMCProvider: MetricProvider {
    static let keysPerKind = 8

    private let smc: SMCKit?
    private let sensorKeys: [(key: String, kind: SensorKind)]
    private let fanCount: Int
    private let fanLimits: [(min: Double?, max: Double?)]
    private let hasSystemPower: Bool
    private let hid: HIDTemperatures?

    init() {
        let smc = SMCKit()
        self.smc = smc

        // One-time key scan (a few thousand keys, ~0.1 s), then only known keys are read.
        let keys = smc?.allKeys() ?? []
        let all: [(key: String, kind: SensorKind)] = keys.compactMap { key in
            guard let kind = SMCKeys.sensorKind(for: key),
                  let type = smc?.keyInfo(key)?.type, ChipFamily.current.temperatureTypes.contains(type)
            else { return nil }
            return (key, kind)
        }
        // Each SMC read costs ~150 µs of kernel time. Read an evenly spaced sample of at most
        // `keysPerKind` sensors per kind (M4: 80 keys -> 24), which keeps averages representative.
        sensorKeys = SensorKind.allCases.flatMap { kind -> [(key: String, kind: SensorKind)] in
            let ofKind = all.filter { $0.kind == kind }
            guard ofKind.count > Self.keysPerKind else { return ofKind }
            let step = Double(ofKind.count) / Double(Self.keysPerKind)
            return (0..<Self.keysPerKind).map { ofKind[Int(Double($0) * step)] }
        }
        let fans = Int(smc?.number(SMCKeys.fanCount) ?? 0)
        fanCount = max(0, min(fans, 4))
        fanLimits = (0..<fanCount).map { i in
            (smc?.number(SMCKeys.fanMin(i)), smc?.number(SMCKeys.fanMax(i)))
        }
        hasSystemPower = smc?.keyInfo(SMCKeys.systemPower) != nil

        // Only fall back to IOHID when the SMC has no CPU temperature keys.
        hid = sensorKeys.contains { [.performanceCores, .efficiencyCores].contains($0.kind) } ? nil : HIDTemperatures()
    }

    func update(_ snapshot: inout Snapshot) {
        var readings: [(kind: SensorKind, celsius: Double)] = []
        if let smc {
            for (key, kind) in sensorKeys {
                if let value = smc.number(key) { readings.append((kind, value)) }
            }
        }
        if let hid {
            readings += hid.readings()
        }

        let groups = ThermalMath.summarize(readings)
        let fans: [Fan] = (0..<fanCount).compactMap { i in
            guard let rpm = smc?.number(SMCKeys.fanActual(i)), rpm >= 0, rpm < 20_000 else { return nil }
            return Fan(id: i, rpm: rpm, minRPM: fanLimits[i].min, maxRPM: fanLimits[i].max)
        }

        snapshot.thermal = ThermalStats(
            state: Self.thermalState(),
            cpuCelsius: ThermalMath.cpuAverage(readings),
            gpuCelsius: groups.first { $0.kind == .gpu }?.averageCelsius,
            ssdCelsius: groups.first { $0.kind == .ssd }?.averageCelsius,
            batteryCelsius: groups.first { $0.kind == .battery }?.averageCelsius,
            fans: fans,
            groups: groups
        )

        if hasSystemPower, let watts = smc?.number(SMCKeys.systemPower), watts >= 0, watts < 1_000 {
            var power = snapshot.power ?? PowerStats()
            power.systemWatts = watts
            snapshot.power = power
        }
    }

    private static func thermalState() -> ThermalState {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .nominal
        }
    }
}
