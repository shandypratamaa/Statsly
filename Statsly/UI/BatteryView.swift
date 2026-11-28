import SwiftUI
import StatslyCore

extension BatteryStats {
    /// SF Symbol that matches level and charging state.
    var symbolName: String {
        if state == .charging { return "battery.100percent.bolt" }
        switch level {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var stateText: String {
        switch state {
        case .charging: "Charging"
        case .discharging: "On battery"
        case .acNotCharging: "On power adapter, not charging"
        }
    }
}

/// Dashboard battery section: level, state, both time estimates, health, cycles, draw.
struct BatteryView: View {
    let battery: BatteryStats
    var lowPowerMode = false
    var processes: [ProcessUsage] = []

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                summary
                if battery.state == .discharging {
                    attribution
                }
            }
            .padding(8)
        } label: {
            Text("Battery")
        }
    }

    /// "Chrome and Xcode account for 60% of app energy use right now", with bars.
    @ViewBuilder
    private var attribution: some View {
        let (shares, basis) = DrainAttribution.shares(processes)
        if let sentence = DrainAttribution.sentence(shares, basis: basis) {
            VStack(alignment: .leading, spacing: 6) {
                Text(sentence).font(.callout.weight(.medium))
                ForEach(shares) { share in
                    HStack(spacing: 8) {
                        Text(share.name).font(.caption).frame(width: 140, alignment: .leading).lineLimit(1)
                        GeometryReader { geo in
                            Capsule().fill(.quaternary)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Color(load: 0.3 + 0.6 * share.share))
                                        .frame(width: max(4, geo.size.width * share.share))
                                }
                        }
                        .frame(height: 6)
                        Text(Format.percent(share.share)).font(.caption.monospacedDigit()).frame(width: 40, alignment: .trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
                Text(basis == .energy
                     ? "Share of the energy macOS bills to your apps. The display, radios and system processes also draw power."
                     : "Based on CPU time, because macOS hasn't reported per-app energy yet. The display and system processes also draw power.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var summary: some View {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: battery.symbolName)
                            .font(.title)
                            .foregroundStyle(battery.level < 0.2 && battery.state == .discharging ? .red : .primary)
                        Text(Format.percent(battery.level))
                            .font(.system(size: 40, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                    }
                    Text(battery.stateText)
                        .foregroundStyle(.secondary)
                    if lowPowerMode {
                        Label("Low Power Mode on", systemImage: "leaf")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 180, alignment: .leading)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    switch battery.state {
                    case .discharging:
                        row("Time left (macOS)", Format.minutes(battery.systemMinutesRemaining))
                        row("At current draw", Format.minutes(battery.estimatedMinutesRemaining),
                            help: "Statsly's estimate from the average drain over the last few minutes.")
                    case .charging:
                        row("Time to full", battery.minutesToFull.map { Format.minutes($0) } ?? "calculating...")
                    case .acNotCharging:
                        EmptyView()
                    }
                    if let drawWatts = battery.drawWatts {
                        row("Battery draw", Format.watts(drawWatts))
                    }
                    if let health = battery.health {
                        row("Health", Format.percent(health),
                            help: "Full-charge capacity compared with when the battery was new.")
                    }
                    if let cycles = battery.cycleCount {
                        row("Cycle count", "\(cycles)")
                    }
                }
                .font(.callout)
                Spacer(minLength: 0)
            }
    }

    private func row(_ title: String, _ value: String, help: String? = nil) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value).monospacedDigit()
        }
        .help(help ?? "")
    }
}

#Preview("Discharging") {
    BatteryView(battery: Snapshot.mock.battery!, processes: Snapshot.hot.processes + Snapshot.mock.processes)
        .padding().frame(width: 640)
}

#Preview("Charging") {
    BatteryView(battery: Snapshot.charging.battery!).padding().frame(width: 640)
}

#Preview("Low, Low Power Mode") {
    BatteryView(battery: Snapshot.lowBattery.battery!, lowPowerMode: true).padding().frame(width: 640)
}

#Preview("Calculating") {
    BatteryView(battery: BatteryStats(level: 0.8, state: .discharging, cycleCount: 10, health: 1.0))
        .padding().frame(width: 640)
}
