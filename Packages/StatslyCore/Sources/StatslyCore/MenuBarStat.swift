import Foundation

/// A reading that can be shown in the menu bar item ("Custom stats" mode).
public enum MenuBarStat: String, CaseIterable, Sendable, Identifiable {
    case cpu, gpu, memory, temperature, fan, battery, power, network

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .temperature: "CPU temperature"
        case .fan: "Fan speed"
        case .battery: "Battery"
        case .power: "Power (battery draw or system)"
        case .network: "Network download"
        }
    }

    public var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .gpu: "rectangle.3.group"
        case .memory: "memorychip"
        case .temperature: "thermometer.medium"
        case .fan: "fan"
        case .battery: "battery.75percent"
        case .power: "bolt"
        case .network: "arrow.down"
        }
    }

    /// Widest text this stat produces, so the item doesn't jiggle as values change.
    public var widthTemplate: String {
        switch self {
        case .cpu, .gpu, .memory, .battery: "100%"
        case .temperature: "100°"
        case .fan: "6.5k"
        case .power: "99.9W"
        case .network: "999K"
        }
    }

    /// Short value, or nil when this Mac doesn't report it (e.g. fan on a MacBook Air).
    /// Short rate: "999K", "1.2M", "12M".
    public static func compactRate(_ b: Double) -> String {
        if b >= 1_000_000 { return String(format: b >= 10_000_000 ? "%.0fM" : "%.1fM", b / 1_000_000) }
        return "\(Int((b / 1000).rounded()))K"
    }

    /// `networkFormat`: "down", "up" or "both" (Settings › Network › Speed display format).
    public func text(_ s: Snapshot, fahrenheit: Bool = false, networkFormat: String = "down") -> String? {
        switch self {
        case .cpu: return s.cpu.map { Format.percent($0.totalLoad) }
        case .gpu: return s.gpu.map { Format.percent($0.utilization) }
        case .memory: return s.memory.map { Format.percent($0.usedFraction) }
        case .temperature:
            return s.thermal?.cpuCelsius.map { "\(Int((fahrenheit ? $0 * 9 / 5 + 32 : $0).rounded()))°" }
        case .fan:
            guard let rpm = s.thermal?.fans.map(\.rpm).max() else { return nil }
            return rpm < 1 ? "off" : (rpm >= 1000 ? String(format: "%.1fk", rpm / 1000) : "\(Int(rpm))")
        case .battery:
            return s.battery.map { Format.percent($0.level) }
        case .power:
            let w = s.battery?.state == .discharging ? (s.battery?.drawWatts ?? s.power?.systemWatts) : s.power?.systemWatts
            return w.map { $0 >= 10 ? "\(Int($0.rounded()))W" : String(format: "%.1fW", $0) }
        case .network:
            guard let n = s.network, let down = n.downloadBytesPerSecond else { return nil }
            let up = n.uploadBytesPerSecond ?? 0
            switch networkFormat {
            case "up": return Self.compactRate(up)
            case "both": return "↓\(Self.compactRate(down)) ↑\(Self.compactRate(up))"
            default: return Self.compactRate(down)
            }
        }
    }

    /// Stored selection: comma-separated raw values, in display order.
    public static func decode(_ string: String) -> [MenuBarStat] {
        string.split(separator: ",").compactMap { MenuBarStat(rawValue: String($0)) }
    }

    public static func encode(_ stats: [MenuBarStat]) -> String {
        stats.map(\.rawValue).joined(separator: ",")
    }

    public static let defaultSelection: [MenuBarStat] = [.cpu, .temperature, .battery]
}

/// One point of recent history shared with the widgets for their mini charts.
public struct WidgetPoint: Codable, Sendable, Equatable {
    public var date: Date
    public var cpu: Double?
    public var gpu: Double?
    public var celsius: Double?
    public var watts: Double?

    public init(date: Date, cpu: Double?, gpu: Double?, celsius: Double?, watts: Double?) {
        self.date = date
        self.cpu = cpu
        self.gpu = gpu
        self.celsius = celsius
        self.watts = watts
    }

    public init(_ s: Snapshot) {
        self.init(date: s.timestamp, cpu: s.cpu?.totalLoad, gpu: s.gpu?.utilization,
                  celsius: s.thermal?.cpuCelsius, watts: s.power?.systemWatts)
    }

    /// Evenly spaced points from a longer history (oldest first).
    public static func downsample(_ snapshots: [Snapshot], to count: Int = 40) -> [WidgetPoint] {
        guard snapshots.count > count, count > 1 else { return snapshots.map(WidgetPoint.init) }
        let step = Double(snapshots.count - 1) / Double(count - 1)
        return (0..<count).map { WidgetPoint(snapshots[Int((Double($0) * step).rounded())]) }
    }
}

/// Fan speed for animations, with a dead band: readings that wobble within `deadband` rpm of
/// the speed already in use (e.g. 5,068 ↔ 5,080) are ignored, so the spin never stutters
/// back and forth. Starting and stopping (0 rpm) always apply at once. The number shown to the
/// user is not filtered; only the motion is.
public final class SteadyRPM {
    private var value: Double?

    public init() {}

    public func filter(_ rpm: Double, deadband: Double = 150) -> Double {
        guard rpm >= 1 else {
            value = 0
            return 0
        }
        if let current = value, current >= 1, abs(rpm - current) < deadband { return current }
        value = rpm
        return rpm
    }
}
