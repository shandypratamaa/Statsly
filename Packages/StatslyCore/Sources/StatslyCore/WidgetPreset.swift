import Foundation

/// One block in a custom widget.
public enum WidgetSlot: String, Codable, CaseIterable, Sendable, Identifiable {
    case cpuGauge, gpuGauge, memoryGauge, batteryGauge
    case cpuTemp, gpuTemp, ssdTemp, batteryTemp, fan
    case battery, batteryDraw, chargingPower, usbInput, systemPower, health
    case network
    case cpuChart, tempChart, powerChart

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cpuGauge: "CPU gauge"
        case .gpuGauge: "GPU gauge"
        case .memoryGauge: "Memory gauge"
        case .batteryGauge: "Battery gauge"
        case .cpuTemp: "CPU temperature"
        case .gpuTemp: "GPU temperature"
        case .ssdTemp: "SSD temperature"
        case .batteryTemp: "Battery temperature"
        case .fan: "Fan speed"
        case .battery: "Battery level"
        case .batteryDraw: "Battery draw"
        case .chargingPower: "Charging power"
        case .usbInput: "USB-C input"
        case .systemPower: "System power"
        case .health: "Battery health"
        case .network: "Network"
        case .cpuChart: "CPU chart (10 min)"
        case .tempChart: "Temperature chart (10 min)"
        case .powerChart: "Power chart (10 min)"
        }
    }

    public var symbol: String {
        switch self {
        case .cpuGauge: "gauge.with.dots.needle.67percent"
        case .gpuGauge: "rectangle.3.group"
        case .memoryGauge: "memorychip"
        case .batteryGauge, .battery: "battery.75percent"
        case .cpuTemp: "thermometer.medium"
        case .gpuTemp: "rectangle.3.group"
        case .ssdTemp: "internaldrive"
        case .batteryTemp: "thermometer.low"
        case .fan: "fan"
        case .batteryDraw: "bolt"
        case .chargingPower: "bolt.fill"
        case .usbInput: "powerplug"
        case .systemPower: "desktopcomputer"
        case .health: "heart"
        case .network: "arrow.up.arrow.down"
        case .cpuChart, .tempChart, .powerChart: "chart.xyaxis.line"
        }
    }

    public enum Group: String, CaseIterable, Sendable {
        case gauges = "Gauges", temperatures = "Temperatures", power = "Battery & power", other = "Other", charts = "Charts"
    }

    public var group: Group {
        switch self {
        case .cpuGauge, .gpuGauge, .memoryGauge, .batteryGauge: .gauges
        case .cpuTemp, .gpuTemp, .ssdTemp, .batteryTemp, .fan: .temperatures
        case .battery, .batteryDraw, .chargingPower, .usbInput, .systemPower, .health: .power
        case .network: .other
        case .cpuChart, .tempChart, .powerChart: .charts
        }
    }

    /// Charts take a whole row.
    public var isChart: Bool { group == .charts }
}

/// A user-designed widget: a size and an ordered list of blocks. Stored in the App Group
/// so the "Custom" widget can show it.
public struct WidgetPreset: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var size: WidgetSize
    public var slots: [WidgetSlot]

    public init(id: String = UUID().uuidString, name: String, size: WidgetSize, slots: [WidgetSlot]) {
        self.id = id
        self.name = name
        self.size = size
        self.slots = slots
    }

    public static func columns(for size: WidgetSize) -> Int { size == .small ? 2 : 3 }
    public static func maxRows(for size: WidgetSize) -> Int {
        switch size {
        case .small: 2
        case .medium: 2
        case .large: 4
        }
    }

    /// Blocks laid out in rows: each chart is its own row, other blocks fill rows left to right.
    public static func rows(_ slots: [WidgetSlot], size: WidgetSize) -> [[WidgetSlot]] {
        let columns = Self.columns(for: size)
        var rows: [[WidgetSlot]] = []
        var current: [WidgetSlot] = []
        for slot in slots {
            if slot.isChart {
                if !current.isEmpty { rows.append(current); current = [] }
                rows.append([slot])
            } else {
                current.append(slot)
                if current.count == columns { rows.append(current); current = [] }
            }
        }
        if !current.isEmpty { rows.append(current) }
        return rows
    }

    public var rows: [[WidgetSlot]] { Self.rows(slots, size: size) }

    /// True when the blocks fit the size (and small widgets have no charts).
    public static func fits(_ slots: [WidgetSlot], size: WidgetSize) -> Bool {
        if size == .small, slots.contains(where: \.isChart) { return false }
        return !slots.isEmpty && rows(slots, size: size).count <= maxRows(for: size)
    }

    public var fits: Bool { Self.fits(slots, size: size) }
}

/// Ready-made sets of custom widgets to add together.
/// Ready-made designs. Each one is its own widget in the macOS widget gallery (Edit Widgets ›
/// Statsly), so there is nothing to set up in the app. Every design fills its whole widget:
/// rows are full, or a single row stretches to the full height.
public enum WidgetTemplates {
    public static let all: [WidgetPreset] = [
        // Small
        .template("cpu", "CPU", .small, [.cpuGauge]),
        .template("cpu-heat", "CPU & heat", .small, [.cpuGauge, .memoryGauge, .cpuTemp, .fan]),
        .template("network", "Network & load", .small, [.cpuGauge, .memoryGauge, .network, .systemPower]),
        .template("gaming-heat", "Gaming · heat", .small, [.cpuTemp, .gpuTemp, .fan, .systemPower]),
        .template("battery", "Battery stats", .small, [.battery, .batteryDraw, .health, .systemPower]),
        .template("fan-watch", "Fan & temps", .small, [.fan, .cpuTemp, .gpuTemp, .ssdTemp]),
        // Medium
        .template("load-trio", "Load trio", .medium, [.cpuGauge, .gpuGauge, .memoryGauge]),
        .template("thermals", "Thermals", .medium, [.cpuTemp, .gpuTemp, .fan, .tempChart]),
        .template("gaming-gauges", "Gaming · gauges", .medium, [.cpuGauge, .gpuGauge, .memoryGauge, .cpuTemp, .gpuTemp, .fan]),
        .template("power-detail", "Power detail", .medium, [.battery, .batteryDraw, .health, .powerChart]),
        .template("charging", "Charging", .medium, [.batteryGauge, .usbInput, .chargingPower, .systemPower, .batteryTemp, .health]),
        // Large
        .template("creator", "Creator", .large, [.cpuGauge, .gpuGauge, .memoryGauge, .cpuChart, .cpuTemp, .fan, .systemPower, .tempChart]),
        .template("everything", "Everything", .large,
                  [.cpuGauge, .gpuGauge, .memoryGauge, .cpuTemp, .gpuTemp, .fan, .battery, .systemPower, .network, .cpuChart]),
    ]

    public static func template(_ slug: String) -> WidgetPreset? { all.first { $0.id == "template.\(slug)" } }

    /// True when every row is full, or there is only one row (which then fills the height).
    public static func isTidy(_ preset: WidgetPreset) -> Bool {
        let rows = preset.rows
        guard rows.count > 1 else { return preset.fits }
        let columns = WidgetPreset.columns(for: preset.size)
        return preset.fits && rows.count == WidgetPreset.maxRows(for: preset.size)
            && rows.allSatisfy { $0.first?.isChart == true || $0.count == columns }
    }
}

extension WidgetPreset {
    static func template(_ slug: String, _ name: String, _ size: WidgetSize, _ slots: [WidgetSlot]) -> WidgetPreset {
        WidgetPreset(id: "template.\(slug)", name: name, size: size, slots: slots)
    }
}
