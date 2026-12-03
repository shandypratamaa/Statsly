import AppIntents
import SwiftUI
import WidgetKit
import StatslyCore

// Control Center and menu bar controls (macOS 26). Each shows a live value from the snapshot
// Statsly shares with its widgets, and opens Statsly at the matching page when clicked.
// Add them from Control Center › Edit Controls › Statsly.

/// The value a control shows.
struct StatValue: Sendable {
    var text: String
    var symbol: String
}

enum StatKind: String, Sendable {
    case thermal, cpu, memory, battery, network, storage

    var page: String {
        switch self {
        case .thermal: "temperatures"
        case .cpu, .memory: "performance"
        case .battery: "battery"
        case .network: "network"
        case .storage: "storage"
        }
    }

    var title: String {
        switch self {
        case .thermal: "Temperature"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .battery: "Battery"
        case .network: "Network"
        case .storage: "Storage"
        }
    }

    var symbol: String {
        switch self {
        case .thermal: "thermometer.medium"
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .battery: "battery.75percent"
        case .network: "arrow.up.arrow.down"
        case .storage: "internaldrive"
        }
    }

    var placeholder: String {
        switch self {
        case .thermal: "52°C · fan idle"
        case .cpu: "17%"
        case .memory: "65% used"
        case .battery: "76% · 97% health"
        case .network: "↓ 2 MB/s"
        case .storage: "152 GB free"
        }
    }

    /// Text from the shared snapshot. Older than 10 minutes: Statsly probably isn't running.
    func value(now: Date = .now) -> StatValue {
        guard let s = SharedStore.appGroup()?.read(), now.timeIntervalSince(s.timestamp) < 600 else {
            return StatValue(text: "Open Statsly", symbol: symbol)
        }
        let text: String
        switch self {
        case .thermal:
            let temp = s.thermal?.cpuCelsius.map { Format.temperature($0) } ?? "–"
            let fans = s.thermal?.fans ?? []
            let fan = fans.isEmpty ? "fanless" : (fans.map(\.rpm).max() ?? 0) < 1 ? "fan idle" : "\(Int(fans.map(\.rpm).max() ?? 0).formatted()) rpm"
            text = "\(temp) · \(fan)"
        case .cpu:
            text = s.cpu.map { Format.percent($0.totalLoad) } ?? "–"
        case .memory:
            text = s.memory.map { "\(Format.percent($0.usedFraction)) used" } ?? "–"
        case .battery:
            text = s.battery.map { b in "\(Format.percent(b.level))\(b.health.map { " · \(Format.percent($0)) health" } ?? "")" } ?? "No battery"
        case .network:
            text = s.network?.downloadBytesPerSecond.map { "↓ \(Format.rate(bytesPerSecond: $0))" } ?? "–"
        case .storage:
            text = s.storage.map { "\(Format.storageBytes($0.availableBytes)) free" } ?? "–"
        }
        return StatValue(text: text, symbol: symbol)
    }
}

@available(macOS 26.0, *)
struct StatValueProvider: ControlValueProvider {
    let kind: StatKind

    var previewValue: StatValue { StatValue(text: kind.placeholder, symbol: kind.symbol) }

    func currentValue() async throws -> StatValue { kind.value() }
}

@available(macOS 26.0, *)
private func link(_ path: String) -> OpenURLIntent {
    OpenURLIntent(URL(string: "statsly://\(path)")!)
}

@available(macOS 26.0, *)
/// Shared configuration for the value controls below.
@MainActor
struct StatControl {
    let kind: StatKind
    let name: String
    let detail: String

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "StatslyControl.\(kind.rawValue)", provider: StatValueProvider(kind: kind)) { value in
            ControlWidgetButton(action: link("page/\(kind.page)")) {
                Label {
                    Text(kind.title)
                    Text(value.text)
                } icon: {
                    Image(systemName: value.symbol)
                }
            }
        }
        .displayName(LocalizedStringResource(stringLiteral: name))
        .description(LocalizedStringResource(stringLiteral: detail))
    }
}

// ControlWidget needs init(), so each control is its own type.
@available(macOS 26.0, *)
struct ThermalControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .thermal, name: "Temperature & fan", detail: "CPU temperature and fan speed. Opens Temperatures.").body
    }
}

@available(macOS 26.0, *)
struct CPUControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .cpu, name: "CPU load", detail: "How busy the CPU is. Opens Performance.").body
    }
}

@available(macOS 26.0, *)
struct MemoryControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .memory, name: "Memory", detail: "Memory in use. Opens Performance.").body
    }
}

@available(macOS 26.0, *)
struct BatteryControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .battery, name: "Battery & health", detail: "Charge level and battery health. Opens Battery.").body
    }
}

@available(macOS 26.0, *)
struct NetworkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .network, name: "Network speed", detail: "Current download speed. Opens Network.").body
    }
}

@available(macOS 26.0, *)
struct StorageControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StatControl(kind: .storage, name: "Free space", detail: "Free space on your startup disk. Opens Storage.").body
    }
}

@available(macOS 26.0, *)
struct RecordSessionControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "StatslyControl.record") {
            ControlWidgetButton(action: link("record")) {
                Label("Record session", systemImage: "record.circle")
            }
        }
        .displayName("Record session")
        .description("Start or stop a Statsly session recording.")
    }
}

@available(macOS 26.0, *)
struct WeeklyReportControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "StatslyControl.weekly") {
            ControlWidgetButton(action: link("page/weekly")) {
                Label("Weekly report", systemImage: "calendar")
            }
        }
        .displayName("Weekly report")
        .description("Open this week's Statsly report.")
    }
}

@available(macOS 26.0, *)
struct StatslyControls: WidgetBundle {
    var body: some Widget {
        ThermalControl()
        CPUControl()
        MemoryControl()
        BatteryControl()
        NetworkControl()
        StorageControl()
        RecordSessionControl()
        WeeklyReportControl()
    }
}
