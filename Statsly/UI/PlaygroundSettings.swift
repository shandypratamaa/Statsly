import SwiftUI
import StatslyCore

/// Settings › Playground: pretend to be another MacBook and drive every reading by hand.
/// Only the dashboard shows the simulated values; the real Mac keeps being sampled underneath.
struct PlaygroundSettings: View {
    var snapshot: Snapshot?
    @Environment(\.playground) private var playground

    var body: some View {
        if let playground {
            Content(store: playground, snapshot: snapshot)
        } else {
            DashCard { Text("Playground is available in the main window.").foregroundStyle(Theme.secondaryText) }
        }
    }

    private struct Content: View {
        @Bindable var store: PlaygroundStore
        var snapshot: Snapshot?

        private var simulated: Snapshot { store.config.apply(to: snapshot ?? .mock) }

        var body: some View {
            VStack(spacing: 18) {
                SettingsGroup(icon: "gamecontroller", title: "Playground",
                              subtitle: "Try Statsly as a different MacBook with sample data. Nothing on your Mac changes.") {
                    ToggleRow(icon: "play.circle", title: "Playground mode",
                              detail: "Every page shows the sample data below with a banner. Your Mac is still monitored in the background.",
                              isOn: $store.enabled, last: true)
                }
                modelPicker
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 18) {
                        controls.frame(minWidth: 420)
                        preview.frame(minWidth: 380)
                    }
                    VStack(spacing: 18) { preview; controls }
                }
            }
        }

        // MARK: Model

        private var modelPicker: some View {
            DashCard(padding: 22) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Mac model").font(.title3.weight(.bold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                        ForEach(PlaygroundMac.allCases) { mac in
                            let selected = mac == store.config.mac
                            Button {
                                store.config.mac = mac
                                if mac.fans == 0 { store.config.fanRPM = 0 }
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(systemName: "laptopcomputer").font(.system(size: 22))
                                        .foregroundStyle(selected ? Theme.accent : .white.opacity(0.7))
                                    Text(mac.model).font(.headline)
                                    Text(mac.chip.replacingOccurrences(of: "Apple ", with: "")).font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Theme.accent)
                                    Text(mac.fans == 0 ? "Fanless" : "\(mac.fans) fan\(mac.fans == 1 ? "" : "s") · \(mac.memoryGB) GB")
                                        .font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(selected ? Theme.accentDim : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
                                .overlay(RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(selected ? Theme.accent.opacity(0.8) : Theme.border, lineWidth: selected ? 1.5 : 1))
                                .contentShape(RoundedRectangle(cornerRadius: 14))
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }

        // MARK: Controls

        private var controls: some View {
            VStack(spacing: 18) {
                DashCard(padding: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Scenarios").font(.title3.weight(.bold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 10)], spacing: 10) {
                            ForEach(PlaygroundConfig.presets) { preset in
                                Button {
                                    withAnimation(.snappy) {
                                        preset.apply(&store.config)
                                        if store.config.mac.fans == 0 { store.config.fanRPM = 0 }
                                    }
                                } label: {
                                    Label(preset.name, systemImage: preset.symbol)
                                        .frame(maxWidth: .infinity)
                                }
                                .controlSize(.large)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                SettingsGroup(icon: "cpu", title: "Performance", subtitle: "Load, memory and temperatures.") {
                    slider("cpu", "CPU load", $store.config.cpuLoad, 0...1, percent)
                    slider("cpu.fill", "GPU load", $store.config.gpuLoad, 0...1, percent)
                    slider("memorychip", "Memory used", $store.config.memoryUsed, 0...1, percent)
                    picker("gauge.with.dots.needle.50percent", "Memory pressure", $store.config.memoryPressure,
                           [.normal, .warning, .critical])
                    slider("arrow.left.arrow.right", "Swap", $store.config.swapGB, 0...16) { String(format: "%.1f GB", $0) }
                    slider("thermometer.medium", "CPU temperature", $store.config.cpuCelsius, 30...110) { "\(Int($0)) °C" }
                    slider("thermometer.low", "GPU temperature", $store.config.gpuCelsius, 30...110) { "\(Int($0)) °C" }
                    if store.config.mac.fans > 0 {
                        slider("fan", "Fan speed", $store.config.fanRPM, 0...store.config.mac.fanRange.max, step: 50) {
                            $0 < 1 ? "Off" : "\(Int($0)) rpm"
                        }
                    }
                    picker("flame", "Thermal state", $store.config.thermalState, [.nominal, .fair, .serious, .critical], last: true)
                }
                SettingsGroup(icon: "bolt", title: "Power & network", subtitle: "Whole-Mac power use and traffic.") {
                    slider("bolt", "System power", $store.config.systemWatts, 2...120) { "\(Int($0)) W" }
                    slider("arrow.down", "Download", $store.config.downloadMBs, 0...100) { String(format: "%.1f MB/s", $0) }
                    slider("arrow.up", "Upload", $store.config.uploadMBs, 0...50, last: true) { String(format: "%.1f MB/s", $0) }
                }
                HStack {
                    Label("Battery, storage and widgets always show your real Mac. The full sensor list and processes are unavailable.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Theme.tertiaryText)
                    Spacer()
                    Button("Reset values") { withAnimation(.snappy) { store.config = PlaygroundConfig() } }
                }
            }
        }

        // MARK: Preview

        private var preview: some View {
            DashCard(padding: 18) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Preview").font(.title3.weight(.bold))
                        Spacer()
                        Text(store.config.mac.title).font(.callout).foregroundStyle(Theme.secondaryText)
                    }
                    MacCutawayView(snapshot: simulated, fanCount: store.config.mac.fans,
                                   chip: ChipBadge.parse(store.config.mac.chip))
                        .frame(height: 380)
                        .id(store.config.mac)
                    if !store.enabled {
                        Text("Turn on Playground mode to see these values across the app.")
                            .font(.footnote).foregroundStyle(Theme.tertiaryText)
                    }
                }
            }
        }

        // MARK: Rows

        private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

        private func slider(_ icon: String, _ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
                            step: Double? = nil, last: Bool = false, _ text: @escaping (Double) -> String) -> some View {
            SettingRow(icon: icon, title: title, last: last) {
                HStack(spacing: 12) {
                    Group {
                        if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
                    }
                    .frame(width: 180)
                    .tint(Theme.accent)
                    Text(text(value.wrappedValue)).monospacedDigit().frame(width: 84, alignment: .trailing)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }

        private func picker<T: Hashable & RawRepresentable>(_ icon: String, _ title: String, _ value: Binding<T>,
                                                            _ options: [T], last: Bool = false) -> some View
            where T.RawValue == String {
            SettingRow(icon: icon, title: title, last: last) {
                Picker("", selection: value) {
                    ForEach(options, id: \.self) { Text(label($0.rawValue)).tag($0) }
                }
                .labelsHidden()
                .frame(width: 180)
            }
        }

        private func label(_ raw: String) -> String {
            raw == "acNotCharging" ? "Plugged in, not charging" : raw.prefix(1).uppercased() + raw.dropFirst()
        }
    }
}
