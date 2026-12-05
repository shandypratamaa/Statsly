import SwiftUI
import StatslyCore

/// Popover shown when the menu bar item is clicked.
struct MenuBarView: View {
    let snapshot: Snapshot?
    var topSuggestion: Suggestion? = nil
    var recordingSince: Date? = nil
    var toggleRecording: () -> Void = {}
    var isSampleData = false
    /// For the 3D MacBook: model and chip decide the fan layout and the chip label.
    var hardware: HardwareReport? = nil

    @AppStorage(SettingsKey.temperatureUnit) private var temperatureUnit = SettingsDefaults.temperatureUnit
    @AppStorage(SettingsKey.visualStyle) private var style = SettingsDefaults.visualStyle

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Statsly").font(.headline)
                Spacer()
                if isSampleData { SampleBadge() }
                VisualStylePicker().controlSize(.small)
            }
            UpdateBanner(compact: true)
            HangBanner(compact: true)

            if let snapshot {
                switch style {
                case .gauges:
                    CompactGaugeCluster(snapshot: snapshot)
                case .chip3D where snapshot.battery == nil && !(hardware?.modelName?.contains("MacBook") ?? false):
                    // Mac desktops: no laptop to cut away; the chip stands in.
                    if let cpu = snapshot.cpu {
                        ChipSceneView(cpu: cpu, gpu: snapshot.gpu).frame(height: 180)
                    }
                case .chip3D:
                    // The same live cutaway as Overview: fans spin at the real rpm, airflow and
                    // chip colour follow the CPU temperature.
                    MacCutawayView(snapshot: snapshot,
                                   fanCount: FanLayout.fanCount(reported: snapshot.thermal?.fans, model: hardware?.modelName,
                                                                chipName: hardware?.chipName),
                                   chip: ChipBadge.parse(hardware?.chipName), unit: temperatureUnit, compact: true)
                        .frame(height: 190)
                }
                StatRow(title: "CPU", systemImage: "cpu",
                        value: snapshot.cpu.map { Format.percent($0.totalLoad) })
                StatRow(title: "Memory", systemImage: "memorychip",
                        value: snapshot.memory.map { Format.percent($0.usedFraction) })
                StatRow(title: "Memory pressure", systemImage: "gauge.with.dots.needle.67percent",
                        value: snapshot.memory.flatMap { $0.pressure == .normal ? nil : $0.pressure.rawValue.capitalized })
                StatRow(title: "Network", systemImage: "arrow.up.arrow.down",
                        value: snapshot.network.flatMap { n in
                            guard let down = n.downloadBytesPerSecond, let up = n.uploadBytesPerSecond else { return nil }
                            return "↓ \(Format.rate(bytesPerSecond: down))  ↑ \(Format.rate(bytesPerSecond: up))"
                        })
                StatRow(title: "Temperature", systemImage: "thermometer.medium",
                        value: snapshot.thermal?.cpuCelsius.map { Format.temperature($0, unit: temperatureUnit) })
                StatRow(title: "Battery", systemImage: snapshot.battery?.symbolName ?? "battery.75percent",
                        value: snapshot.battery.map { b in
                            switch b.state {
                            case .discharging:
                                "\(Format.percent(b.level)) · \(Format.minutes(b.minutesRemaining))"
                            case .charging: "\(Format.percent(b.level)) · charging"
                            case .acNotCharging: Format.percent(b.level)
                            }
                        })
            } else {
                ProgressView().controlSize(.small)
            }

            if let topSuggestion {
                SuggestionRow(suggestion: topSuggestion, compact: true)
                    .padding(8)
                    .background(topSuggestion.severity.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }

            Divider()

            HStack {
                Button("Dashboard") { AppActions.openDashboard() }
                .keyboardShortcut("d")
                Button(action: toggleRecording) {
                    if let recordingSince {
                        Label { Text(recordingSince, style: .timer).monospacedDigit() } icon: {
                            Image(systemName: "stop.circle.fill").foregroundStyle(.red)
                        }
                    } else {
                        Image(systemName: "record.circle")
                    }
                }
                .help(recordingSince == nil ? "Record a session to replay later" : "Stop recording")
                .accessibilityLabel(recordingSince == nil ? "Start recording session" : "Stop recording session")
                Button {
                    AppActions.openMini()
                } label: {
                    Image(systemName: "pip")
                }
                .help("Floating mini panel (always on top, live)")
                .accessibilityLabel("Open floating mini panel")
                Button {
                    AppActions.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                .accessibilityLabel("Settings")
                .keyboardShortcut(",")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding()
        .frame(width: 320)
    }
}

#Preview("Normal") {
    MenuBarView(snapshot: .mock, isSampleData: true)
}

#Preview("Desktop") {
    MenuBarView(snapshot: .desktop, isSampleData: true)
}

#Preview("Loading") {
    MenuBarView(snapshot: nil)
}
