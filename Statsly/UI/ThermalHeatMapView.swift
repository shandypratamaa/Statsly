import SwiftUI
import StatslyCore

/// Heat map of sensor groups: one tile per kind, colored by average temperature
/// (colorblind-safe scale, 30-100 °C), with max and sensor count.
struct ThermalHeatMapView: View {
    let thermal: ThermalStats
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private let columns = [GridItem(.adaptive(minimum: 120), spacing: 8)]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if thermal.groups.isEmpty {
                    Text("No temperature sensors found on this Mac.")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(thermal.groups) { group in
                            tile(group)
                        }
                    }
                }
                HStack(spacing: 6) {
                    Text("30°")
                    LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 0.25).map { Color(load: $0) },
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: 100, height: 6)
                        .clipShape(Capsule())
                    Text("100°")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            .padding(8)
        } label: {
            HStack {
                Text("Temperatures")
                Spacer()
                ThermalStateBadge(state: thermal.state)
            }
        }
    }

    private func tile(_ group: SensorGroup) -> some View {
        let heat = (group.averageCelsius - 30) / 70
        let dark = heat > 0.55
        return VStack(alignment: .leading, spacing: 2) {
            Text(group.kind.title)
                .font(.caption.weight(.semibold))
            Text(Format.temperature(group.averageCelsius, unit: unit))
                .font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
            Text("max \(Format.temperature(group.maxCelsius, unit: unit)) · \(group.count) sensor\(group.count == 1 ? "" : "s")")
                .font(.caption2)
                .opacity(0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(dark ? .black : .white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(load: heat), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

/// Small colored capsule for `ProcessInfo.thermalState`.
struct ThermalStateBadge: View {
    let state: ThermalState

    var body: some View {
        Label(title, systemImage: state >= .serious ? "thermometer.high" : "thermometer.medium")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
            .help("macOS thermal state. Serious or critical means the Mac is slowing down to cool off.")
    }

    private var title: String {
        switch state {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Throttling"
        case .critical: "Critical"
        }
    }

    private var color: Color {
        switch state {
        case .nominal: .green
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }
}

#Preview("Normal") {
    ThermalHeatMapView(thermal: Snapshot.mock.thermal!).padding().frame(width: 640)
}

#Preview("Hot") {
    ThermalHeatMapView(thermal: Snapshot.hot.thermal!).padding().frame(width: 640)
}

#Preview("No sensors") {
    ThermalHeatMapView(thermal: ThermalStats(state: .fair)).padding().frame(width: 640)
}
