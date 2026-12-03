import Foundation

// iStat Menus-style menu bar: several items, each showing one reading in its own style, in an
// order the person chooses (Settings › Menu Bar). Stored as JSON in UserDefaults.

/// What a menu bar item shows.
public enum MenuBarModule: String, Codable, CaseIterable, Sendable, Identifiable {
    case statsly, cpu, gpu, memory, cpuTemp, gpuTemp, fan, network, disk, battery, power

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .statsly: "Statsly icon"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "Memory"
        case .cpuTemp: "CPU temperature"
        case .gpuTemp: "GPU temperature"
        case .fan: "Fans"
        case .network: "Network"
        case .disk: "Disk"
        case .battery: "Battery"
        case .power: "Power"
        }
    }

    /// Tiny label for the two-line style.
    public var shortLabel: String {
        switch self {
        case .statsly: "STATSLY"
        case .cpu: "CPU"
        case .gpu: "GPU"
        case .memory: "MEM"
        case .cpuTemp: "CPU°"
        case .gpuTemp: "GPU°"
        case .fan: "FAN"
        case .network: "NET"
        case .disk: "SSD"
        case .battery: "BAT"
        case .power: "PWR"
        }
    }

    public var symbol: String {
        switch self {
        case .statsly: "waveform.path.ecg"
        case .cpu: "cpu"
        case .gpu: "rectangle.3.group"
        case .memory: "memorychip"
        case .cpuTemp: "thermometer.medium"
        case .gpuTemp: "thermometer.low"
        case .fan: "fan"
        case .network: "arrow.up.arrow.down"
        case .disk: "internaldrive"
        case .battery: "battery.75percent"
        case .power: "bolt"
        }
    }

    /// Styles that make sense for this reading.
    public var styles: [MenuBarItemStyle] {
        switch self {
        case .statsly: [.icon]
        case .network: [.value, .iconValue, .twoLine, .graph]
        default: MenuBarItemStyle.allCases.filter { $0 != .icon }
        }
    }

    /// Widest text the value can be, so items keep their width as values change.
    public func widthTemplate(network: MenuBarNetworkDirection) -> String {
        switch self {
        case .statsly: ""
        case .cpu, .gpu, .memory, .battery: "100%"
        case .cpuTemp, .gpuTemp: "100°"
        case .fan: "6.5k"
        case .power: "99.9W"
        case .disk: "999G"
        case .network: network == .both ? "↓999K ↑999K" : "↓999K"
        }
    }
}

public enum MenuBarItemStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    /// "42%"
    case value
    /// icon + "42%"
    case iconValue
    /// tiny "CPU" over "42%"
    case twoLine
    /// a small filling bar
    case bar
    /// a sparkline of the last minute
    case graph
    /// a ring gauge
    case ring
    /// the icon alone
    case icon

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .value: "Value"
        case .iconValue: "Icon + value"
        case .twoLine: "Label over value"
        case .bar: "Bar"
        case .graph: "Graph"
        case .ring: "Ring"
        case .icon: "Icon"
        }
    }

    /// Bar, graph and ring can also show the number beside them.
    public var canShowValue: Bool { self == .bar || self == .graph || self == .ring }
}

public enum MenuBarNetworkDirection: String, Codable, CaseIterable, Sendable {
    case down, up, both

    public var title: String {
        switch self {
        case .down: "Download"
        case .up: "Upload"
        case .both: "Both"
        }
    }
}

/// What clicking a menu bar item opens.
public enum MenuBarClickAction: String, Codable, CaseIterable, Sendable {
    /// The item's own dropdown: graph, details, top apps.
    case details
    /// The full Statsly popover: the 3D MacBook or gauges, plus every reading.
    case statsly

    public var title: String {
        switch self {
        case .details: "Its details"
        case .statsly: "3D Mac / gauges"
        }
    }
}

/// One item in the menu bar.
public struct MenuBarItemConfig: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var module: MenuBarModule
    public var style: MenuBarItemStyle
    public var enabled: Bool
    /// Bar, graph, ring: also show the number.
    public var showValue: Bool
    /// Colour by level (green → yellow → red) instead of following the menu bar's text colour.
    public var colored: Bool
    public var network: MenuBarNetworkDirection
    /// What a click opens. The Statsly icon always opens the Statsly popover.
    public var opens: MenuBarClickAction

    public init(id: String = UUID().uuidString, module: MenuBarModule, style: MenuBarItemStyle, enabled: Bool = true,
                showValue: Bool = true, colored: Bool = false, network: MenuBarNetworkDirection = .both,
                opens: MenuBarClickAction = .details) {
        self.id = id
        self.module = module
        self.style = module.styles.contains(style) ? style : module.styles[0]
        self.enabled = enabled
        self.showValue = showValue
        self.colored = colored
        self.network = network
        self.opens = module == .statsly ? .statsly : opens
    }

    private enum CodingKeys: String, CodingKey { case id, module, style, enabled, showValue, colored, network, opens }

    // Lenient: settings saved by older versions (no "opens") still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let module = try c.decode(MenuBarModule.self, forKey: .module)
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
                  module: module,
                  style: (try? c.decodeIfPresent(MenuBarItemStyle.self, forKey: .style)) ?? module.styles[0],
                  enabled: try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true,
                  showValue: try c.decodeIfPresent(Bool.self, forKey: .showValue) ?? true,
                  colored: try c.decodeIfPresent(Bool.self, forKey: .colored) ?? false,
                  network: (try? c.decodeIfPresent(MenuBarNetworkDirection.self, forKey: .network)) ?? .both,
                  opens: (try? c.decodeIfPresent(MenuBarClickAction.self, forKey: .opens)) ?? .details)
    }
}

/// The whole menu bar setup.
public struct MenuBarLayout: Codable, Sendable, Equatable {
    public var items: [MenuBarItemConfig]
    /// All items drawn as one menu bar item (one click target) instead of one each.
    public var combined: Bool

    public static let maxItems = 8

    public init(items: [MenuBarItemConfig], combined: Bool = false) {
        self.items = Array(items.prefix(Self.maxItems))
        self.combined = combined
    }

    /// Items to show, in order. Never empty: with nothing switched on, the Statsly icon shows,
    /// so the app can always be reached.
    public var visibleItems: [MenuBarItemConfig] {
        let on = items.filter(\.enabled)
        return on.isEmpty ? [MenuBarItemConfig(id: "fallback", module: .statsly, style: .icon)] : on
    }

    public static let `default` = MenuBarLayout(items: [MenuBarItemConfig(module: .cpu, style: .iconValue)])

    public struct Preset: Identifiable, Sendable {
        public var id: String { name }
        public let name: String
        public let detail: String
        public let layout: MenuBarLayout
    }

    public static let presets: [Preset] = [
        Preset(name: "Minimal", detail: "CPU only", layout: .default),
        Preset(name: "Classic", detail: "CPU graph, memory, temperature, network, battery", layout: MenuBarLayout(items: [
            MenuBarItemConfig(module: .cpu, style: .graph),
            MenuBarItemConfig(module: .memory, style: .bar),
            MenuBarItemConfig(module: .cpuTemp, style: .iconValue),
            MenuBarItemConfig(module: .network, style: .twoLine, network: .both),
            MenuBarItemConfig(module: .battery, style: .iconValue),
        ])),
        Preset(name: "Gamer", detail: "Heat, GPU and fans, colour-coded", layout: MenuBarLayout(items: [
            MenuBarItemConfig(module: .cpuTemp, style: .twoLine, colored: true),
            MenuBarItemConfig(module: .gpu, style: .ring, colored: true),
            MenuBarItemConfig(module: .fan, style: .iconValue),
        ])),
        Preset(name: "On battery", detail: "Battery, power draw and CPU", layout: MenuBarLayout(items: [
            MenuBarItemConfig(module: .battery, style: .twoLine, colored: true),
            MenuBarItemConfig(module: .power, style: .iconValue),
            MenuBarItemConfig(module: .cpu, style: .bar),
        ])),
        Preset(name: "Compact", detail: "Everything in one item", layout: MenuBarLayout(items: [
            MenuBarItemConfig(module: .cpu, style: .iconValue),
            MenuBarItemConfig(module: .cpuTemp, style: .iconValue),
            MenuBarItemConfig(module: .battery, style: .iconValue),
        ], combined: true)),
    ]

    // MARK: Storage

    public static func decode(_ string: String?) -> MenuBarLayout? {
        guard let data = string?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(MenuBarLayout.self, from: data)
    }

    public func encoded() -> String {
        (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// The equivalent of the older single-item settings ("Menu bar shows" + network speed).
    public static func migrated(mode: String?, stats: [MenuBarStat], networkSpeed: Bool, networkFormat: String?) -> MenuBarLayout {
        let direction = MenuBarNetworkDirection(rawValue: networkFormat ?? "") ?? .both
        var items: [MenuBarItemConfig]
        var combined = false
        switch mode {
        case "icon": items = [MenuBarItemConfig(module: .statsly, style: .icon)]
        case "sparkline": items = [MenuBarItemConfig(module: .cpu, style: .graph, showValue: false)]
        case "stats":
            combined = true
            items = stats.map { stat in
                let module: MenuBarModule = switch stat {
                case .cpu: .cpu
                case .gpu: .gpu
                case .memory: .memory
                case .temperature: .cpuTemp
                case .fan: .fan
                case .battery: .battery
                case .power: .power
                case .network: .network
                }
                return MenuBarItemConfig(module: module, style: .iconValue, network: direction)
            }
        default: items = [MenuBarItemConfig(module: .cpu, style: .iconValue)]
        }
        if networkSpeed, !items.contains(where: { $0.module == .network }) {
            items.append(MenuBarItemConfig(module: .network, style: .iconValue, network: direction))
        }
        return MenuBarLayout(items: items, combined: combined)
    }
}

// MARK: - Readings

/// What one module shows right now.
public struct MenuBarReading: Sendable, Equatable {
    /// Short text ("42%", "68°", "3.1k", "↓1.2M ↑80K"); nil when this Mac doesn't report it.
    public var text: String?
    /// 0…1 for bars, rings, graphs and colour.
    public var fraction: Double?
    /// When true, high is good (battery level): colours run red → green.
    public var highIsGood: Bool

    public init(text: String?, fraction: Double?, highIsGood: Bool = false) {
        self.text = text
        self.fraction = fraction.map { min(max($0, 0), 1) }
        self.highIsGood = highIsGood
    }
}

extension MenuBarModule {
    public func reading(_ s: Snapshot, fahrenheit: Bool = false, network: MenuBarNetworkDirection = .both) -> MenuBarReading {
        func temp(_ c: Double?) -> MenuBarReading {
            MenuBarReading(text: c.map { "\(Int((fahrenheit ? $0 * 9 / 5 + 32 : $0).rounded()))°" },
                           fraction: c.map { ($0 - 30) / 80 })
        }
        switch self {
        case .statsly:
            return MenuBarReading(text: nil, fraction: nil)
        case .cpu:
            return MenuBarReading(text: s.cpu.map { Format.percent($0.totalLoad) }, fraction: s.cpu?.totalLoad)
        case .gpu:
            return MenuBarReading(text: s.gpu.map { Format.percent($0.utilization) }, fraction: s.gpu?.utilization)
        case .memory:
            return MenuBarReading(text: s.memory.map { Format.percent($0.usedFraction) }, fraction: s.memory?.usedFraction)
        case .cpuTemp:
            return temp(s.thermal?.cpuCelsius)
        case .gpuTemp:
            return temp(s.thermal?.gpuCelsius)
        case .fan:
            guard let fan = s.thermal?.fans.max(by: { $0.rpm < $1.rpm }) else { return MenuBarReading(text: nil, fraction: nil) }
            let text = fan.rpm < 1 ? "off" : (fan.rpm >= 1000 ? String(format: "%.1fk", fan.rpm / 1000) : "\(Int(fan.rpm))")
            return MenuBarReading(text: text, fraction: fan.rpm / max(fan.maxRPM ?? 6_000, 1))
        case .network:
            guard let n = s.network, let down = n.downloadBytesPerSecond else { return MenuBarReading(text: nil, fraction: nil) }
            let up = n.uploadBytesPerSecond ?? 0
            let text: String = switch network {
            case .down: "↓\(MenuBarStat.compactRate(down))"
            case .up: "↑\(MenuBarStat.compactRate(up))"
            case .both: "↓\(MenuBarStat.compactRate(down)) ↑\(MenuBarStat.compactRate(up))"
            }
            let rate = network == .up ? up : (network == .down ? down : down + up)
            // Log scale: 10 KB/s ≈ 0.25, 1 MB/s ≈ 0.6, 100 MB/s = 1.
            let fraction = rate <= 1_000 ? 0 : log10(rate / 1_000) / 5
            return MenuBarReading(text: text, fraction: fraction)
        case .disk:
            guard let st = s.storage, st.totalBytes > 0 else { return MenuBarReading(text: nil, fraction: nil) }
            let gb = Double(st.availableBytes) / 1_000_000_000
            let text = gb >= 1_000 ? String(format: "%.1fT", gb / 1_000) : "\(Int(gb))G"
            return MenuBarReading(text: text, fraction: 1 - Double(st.availableBytes) / Double(st.totalBytes))
        case .battery:
            return MenuBarReading(text: s.battery.map { Format.percent($0.level) }, fraction: s.battery?.level, highIsGood: true)
        case .power:
            let w = s.battery?.state == .discharging ? (s.battery?.drawWatts ?? s.power?.systemWatts) : s.power?.systemWatts
            return MenuBarReading(text: w.map { $0 >= 10 ? "\(Int($0.rounded()))W" : String(format: "%.1fW", $0) },
                                  fraction: w.map { $0 / 60 })
        }
    }
}
