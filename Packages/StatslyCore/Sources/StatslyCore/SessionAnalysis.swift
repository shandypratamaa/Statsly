import Foundation

/// How the Mac handled a recorded session: duration, peaks and averages, slowdowns,
/// the busiest apps and plain-language notes. Everything is derived from the recording;
/// nothing here is a guess about hardware the snapshots don't show.
public struct SessionAnalysis: Sendable, Equatable {
    public struct Stat: Sendable, Equatable {
        public var average: Double
        public var minimum: Double
        public var maximum: Double
        public var first: Double
        public var last: Double
    }

    public enum Verdict: String, Sendable, Equatable {
        /// Stayed cool and at full speed.
        case comfortable
        /// Got hot or loud but kept its speed.
        case warmButSteady
        /// Slowed itself down at least once.
        case throttled
        /// Ran short of memory (pressure warning or heavy swapping).
        case memoryBound

        public var title: String {
            switch self {
            case .comfortable: "Handled it comfortably"
            case .warmButSteady: "Ran warm, kept full speed"
            case .throttled: "Slowed down under load"
            case .memoryBound: "Memory was tight"
            }
        }
    }

    public var start: Date
    public var end: Date
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var sampleCount: Int

    public var cpuLoad: Stat?
    public var cpuCelsius: Stat?
    public var pCoreGHz: Stat?
    public var fanRPM: Stat?
    /// Highest max RPM reported by any fan, for "% of max".
    public var fanMaxRPM: Double?
    public var hasFans: Bool
    public var systemWatts: Stat?
    public var gpuLoad: Stat?

    public var worstThermalState: ThermalState
    public var throttleEvents: [ThrottleEvent]
    /// Seconds spent in throttle events.
    public var throttledSeconds: TimeInterval
    public var worstMemoryPressure: MemoryPressure
    /// Swap growth across the session, in bytes (0 when it shrank or wasn't reported).
    public var swapGrowthBytes: UInt64

    /// Share of recorded app CPU time; top apps plus "Other apps".
    public var apps: [DrainShare]
    public var verdict: Verdict
    /// Short evidence-based observations, most telling first.
    public var notes: [String]

    /// nil for fewer than two samples.
    public static func analyze(_ snapshots: [Snapshot]) -> SessionAnalysis? {
        let s = snapshots.sorted { $0.timestamp < $1.timestamp }
        guard s.count >= 2, let first = s.first, let last = s.last else { return nil }

        let cpu = stat(s.compactMap { $0.cpu?.totalLoad })
        let temp = stat(s.compactMap { $0.thermal?.cpuCelsius })
        let clock = stat(s.compactMap { $0.cpu?.performanceMHz.map { $0 / 1000 } })
        let fanSamples = s.compactMap { snap -> Double? in
            guard let fans = snap.thermal?.fans, !fans.isEmpty else { return nil }
            return fans.map(\.rpm).max()
        }
        let fan = stat(fanSamples)
        let fanMax = s.flatMap { $0.thermal?.fans ?? [] }.compactMap(\.maxRPM).filter { $0 > 0 }.max()
        let power = stat(s.compactMap { $0.power?.systemWatts })
        let gpu = stat(s.compactMap { $0.gpu?.utilization })

        let worstState = s.compactMap { $0.thermal?.state }.max() ?? .nominal
        let events = ThrottleDetector.events(in: s)
        let throttled = events.map { max($0.end.timeIntervalSince($0.start), 2) }.reduce(0, +)
        let pressures = s.compactMap { $0.memory?.pressure }
        let worstPressure: MemoryPressure = pressures.contains(.critical) ? .critical
            : (pressures.contains(.warning) ? .warning : .normal)
        let swaps = s.compactMap { $0.memory?.swapUsedBytes }
        let swapGrowth: UInt64 = {
            guard let a = swaps.first, let b = swaps.max(), b > a else { return 0 }
            return b - a
        }()

        // App share: CPU time summed over the whole session.
        var totals: [String: Double] = [:]
        for snap in s { for p in snap.processes { totals[p.name, default: 0] += p.cpu } }
        let apps = DrainAttribution.shares(
            totals.map { ProcessUsage(name: $0.key, cpu: $0.value, memoryBytes: 0) }, limit: 3).shares

        let verdict: Verdict
        if !events.isEmpty || worstState >= .serious {
            verdict = .throttled
        } else if worstPressure != .normal || swapGrowth > 2_000_000_000 {
            verdict = .memoryBound
        } else if (temp?.maximum ?? 0) >= 90 || worstState == .fair
                    || (fan.map { f in fanMax.map { f.maximum >= $0 * 0.7 } ?? false } ?? false) {
            verdict = .warmButSteady
        } else {
            verdict = .comfortable
        }

        var analysis = SessionAnalysis(
            start: first.timestamp, end: last.timestamp, sampleCount: s.count,
            cpuLoad: cpu, cpuCelsius: temp, pCoreGHz: clock, fanRPM: fan, fanMaxRPM: fanMax,
            hasFans: !fanSamples.isEmpty, systemWatts: power, gpuLoad: gpu,
            worstThermalState: worstState, throttleEvents: events, throttledSeconds: throttled,
            worstMemoryPressure: worstPressure, swapGrowthBytes: swapGrowth,
            apps: apps, verdict: verdict, notes: [])
        analysis.notes = notes(analysis, temps: s.compactMap { $0.thermal?.cpuCelsius })
        return analysis
    }

    // MARK: Notes

    private static func notes(_ a: SessionAnalysis, temps: [Double]) -> [String] {
        var notes: [String] = []
        if let t = a.cpuCelsius { notes.append(temperatureNote(t, series: temps)) }
        if let c = a.pCoreGHz, c.average > 0 {
            let spread = (c.maximum - c.minimum) / c.average
            notes.append(spread > 0.25
                ? "P-core clock varied through the session (\(ghz(c.minimum))–\(ghz(c.maximum)))."
                : "P-core clock held steady near \(ghz(c.average)).")
        }
        if a.throttleEvents.isEmpty {
            notes.append(a.worstThermalState >= .serious
                ? "macOS reported heavy thermal pressure."
                : "No slowdown events recorded.")
        } else {
            let n = a.throttleEvents.count
            notes.append("Slowed down \(n) time\(n == 1 ? "" : "s"), \(Format.duration(a.throttledSeconds)) in total.")
        }
        if a.hasFans, let f = a.fanRPM {
            if f.maximum < 1 {
                notes.append("Fans stayed off the whole time.")
            } else if let max = a.fanMaxRPM {
                notes.append("Fans peaked at \(Int(f.maximum.rounded()).formatted()) rpm (\(Format.percent(min(f.maximum / max, 1))) of maximum).")
            } else {
                notes.append("Fans peaked at \(Int(f.maximum.rounded()).formatted()) rpm.")
            }
        }
        if let p = a.systemWatts {
            notes.append("Drew \(Format.watts(p.average)) on average, \(Format.watts(p.maximum)) at peak.")
        }
        if a.worstMemoryPressure != .normal {
            notes.append("Memory pressure reached \(a.worstMemoryPressure == .critical ? "critical" : "warning").")
        } else if a.swapGrowthBytes > 1_000_000_000 {
            notes.append("Swap grew by \(Format.bytes(a.swapGrowthBytes)).")
        }
        return notes
    }

    private static func temperatureNote(_ t: Stat, series: [Double]) -> String {
        let near = "\(Int(t.average.rounded()))°C"
        guard series.count >= 6 else { return "CPU temperature averaged \(near), peaking at \(Int(t.maximum.rounded()))°C." }
        let third = series.count / 3
        let early = series.prefix(third).reduce(0, +) / Double(third)
        let rest = Array(series.dropFirst(third))
        let restAvg = rest.reduce(0, +) / Double(rest.count)
        let lateAvg = series.suffix(third).reduce(0, +) / Double(third)
        let restSpread = (rest.max() ?? 0) - (rest.min() ?? 0)
        if lateAvg - restAvg > 4 {
            return "CPU temperature kept climbing, ending near \(Int(t.last.rounded()))°C."
        }
        if restAvg - early > 6 && restSpread < 15 {
            return "CPU temperature rose early, then stayed near \(Int(restAvg.rounded()))°C."
        }
        return "CPU temperature stayed around \(near), peaking at \(Int(t.maximum.rounded()))°C."
    }

    private static func ghz(_ v: Double) -> String { String(format: "%.2f GHz", v) }

    private static func stat(_ values: [Double]) -> Stat? {
        guard let first = values.first, let last = values.last else { return nil }
        return Stat(average: values.reduce(0, +) / Double(values.count),
                    minimum: values.min() ?? first, maximum: values.max() ?? first, first: first, last: last)
    }
}

extension SessionAnalysis {
    /// CSV of the recording's main metrics, one row per sample. App names are left out.
    public static func csv(_ snapshots: [Snapshot]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = ["time,cpu_percent,cpu_celsius,p_core_ghz,fan_rpm,system_watts,gpu_percent,thermal_state"]
        for s in snapshots {
            func f(_ v: Double?, _ digits: Int = 1) -> String { v.map { String(format: "%.\(digits)f", $0) } ?? "" }
            lines.append([
                iso.string(from: s.timestamp),
                f(s.cpu.map { $0.totalLoad * 100 }),
                f(s.thermal?.cpuCelsius),
                f(s.cpu?.performanceMHz.map { $0 / 1000 }, 2),
                f(s.thermal?.fans.map(\.rpm).max(), 0),
                f(s.power?.systemWatts),
                f(s.gpu.map { $0.utilization * 100 }),
                s.thermal?.state.rawValue ?? "",
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
