import Foundation
import SwiftUI
import StatslyCore

/// UserDefaults keys. Views use them with `@AppStorage`; the Sampler reads them directly.
nonisolated enum SettingsKey {
    static let sampleInterval = "sampleInterval"
    static let menuBarLabel = "menuBarLabel"
    /// Comma-separated `MenuBarStat` raw values for the "Custom stats" label.
    static let menuBarStats = "menuBarStats"
    static let temperatureUnit = "temperatureUnit"
    static let chipSpin = "chipSpin"
    static let visualStyle = "visualStyle"
    static let allowPublicIPLookup = "allowPublicIPLookup"
}

nonisolated enum MenuBarLabelMode: String, CaseIterable, Identifiable {
    case icon
    case cpuPercent
    case sparkline
    case stats

    var id: String { rawValue }

    var title: String {
        switch self {
        case .icon: "Icon only"
        case .cpuPercent: "CPU %"
        case .sparkline: "CPU sparkline"
        case .stats: "Custom stats"
        }
    }
}

/// The hero visual at the top of the popover and dashboard.
enum VisualStyle: String, CaseIterable, Identifiable {
    case gauges
    case chip3D

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gauges: "Gauges"
        case .chip3D: "3D MacBook"
        }
    }

    var systemImage: String {
        switch self {
        case .gauges: "gauge.open.with.lines.needle.33percent"
        case .chip3D: "laptopcomputer"
        }
    }
}

/// Small segmented switch between visual styles, shown in the popover and dashboard headers.
struct VisualStylePicker: View {
    @AppStorage(SettingsKey.visualStyle) private var style = SettingsDefaults.visualStyle

    var body: some View {
        Picker("Visual style", selection: $style) {
            ForEach(VisualStyle.allCases) { style in
                Label(style.title, systemImage: style.systemImage).tag(style)
            }
        }
        .pickerStyle(.segmented)
        .labelStyle(.iconOnly)
        .labelsHidden()
        .fixedSize()
        .help("Gauges or 3D MacBook")
    }
}

nonisolated enum SettingsDefaults {
    static let visualStyle: VisualStyle = .gauges
    static let sampleInterval: Double = 2
    static let menuBarLabel: MenuBarLabelMode = .cpuPercent
    static let temperatureUnit: TemperatureUnit = .celsius
    /// Interval used when nothing live is on screen (icon-only label, no popover, no window).
    static let backgroundInterval: Double = 5
}

nonisolated extension UserDefaults {
    var sampleInterval: Double {
        let value = double(forKey: SettingsKey.sampleInterval)
        return value > 0 ? value : SettingsDefaults.sampleInterval
    }

    var menuBarStats: [MenuBarStat] {
        string(forKey: SettingsKey.menuBarStats).map(MenuBarStat.decode) ?? MenuBarStat.defaultSelection
    }

    var menuBarLabel: MenuBarLabelMode {
        string(forKey: SettingsKey.menuBarLabel).flatMap(MenuBarLabelMode.init(rawValue:))
            ?? SettingsDefaults.menuBarLabel
    }
}
