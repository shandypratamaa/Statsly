import SwiftUI
import StatslyCore

/// Dropdown for one menu bar item (iStat Menus style): the reading large, the last two minutes,
/// details, the busiest apps, and shortcuts into Statsly.
struct ModuleDropdown: View {
    let module: MenuBarModule
    let snapshot: Snapshot?
    var history: [Snapshot] = []
    var hardware: HardwareReport?
    /// Switches the popover to the Statsly view (3D Mac or gauges).
    var showStatsly: (() -> Void)?

    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            UpdateBanner(compact: true)
            HangBanner(compact: true)
            if let s = snapshot {
                header(s)
                graph
                details(s)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80)
            }
            Divider()
            HStack {
                Button("Open \(page.title)") { AppActions.openDashboard(page: page) }
                if let showStatsly {
                    Button { withAnimation(.snappy) { showStatsly() } } label: { Image(systemName: "macbook") }
                        .help("Show the 3D Mac or gauges")
                        .accessibilityLabel("Show the 3D Mac or gauges")
                }
                Spacer()
                Button { AppActions.openSettings(tab: .menuBar) } label: { Image(systemName: "gearshape") }
                    .help("Customize the menu bar")
                    .accessibilityLabel("Customize the menu bar")
                Button("Quit") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 300)
    }

    private var page: DashboardPage {
        switch module {
        case .statsly, .cpu, .gpu, .memory: .performance
        case .cpuTemp, .gpuTemp, .fan: .temperatures
        case .network: .network
        case .disk: .storage
        case .battery, .power: .battery
        }
    }

    // MARK: Header

    private func header(_ s: Snapshot) -> some View {
        let r = module.reading(s, fahrenheit: unit == .fahrenheit, network: .both)
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: module.symbol)
                .font(.system(size: 22))
                .foregroundStyle(Theme.brand)
                .frame(width: 40, height: 40)
                .background(Theme.brand.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 0) {
                Text(module.title).font(.callout).foregroundStyle(.secondary)
                Text(r.text ?? "Not available").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
            }
            Spacer()
            if let f = r.fraction {
                Gauge(value: f) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(GaugeColorScale.heat.color(at: r.highIsGood ? 1 - f : f))
                    .scaleEffect(0.7)
                    .frame(width: 40, height: 40)
            }
        }
    }

    // MARK: Graph (last 2 minutes)

    private var graph: some View {
        let values = history.suffix(60).compactMap { module.reading($0, network: .both).fraction }
        return VStack(alignment: .leading, spacing: 4) {
            Text("Last 2 minutes").font(.caption2).foregroundStyle(.secondary)
            ZStack {
                SparklineShape(values: values, capacity: 60, closed: true).fill(Theme.brand.opacity(0.2))
                SparklineShape(values: values, capacity: 60, closed: false)
                    .stroke(Theme.brand, style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(height: 44)
            .padding(6)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: Details

    @ViewBuilder
    private func details(_ s: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch module {
            case .statsly, .cpu:
                if let cpu = s.cpu {
                    row("Performance cores", Format.percent(cluster(cpu, .performance)))
                    row("Efficiency cores", Format.percent(cluster(cpu, .efficiency)))
                    coreBars(cpu)
                }
                // Activity Monitor style: 240% = two and a half cores.
                topApps(s.processes.sorted { $0.cpu > $1.cpu }) { "\(Int(($0.cpu * 100).rounded()))%" }
            case .gpu:
                row("Load", s.gpu.map { Format.percent($0.utilization) })
                row("Clock", s.gpu?.frequencyMHz.map { "\(Int($0)) MHz" })
                row("Power", s.gpu?.watts.map { Format.watts($0) })
                row("Temperature", s.thermal?.gpuCelsius.map { Format.temperature($0, unit: unit) })
            case .memory:
                if let m = s.memory {
                    row("Used", "\(Format.bytes(m.usedBytes)) of \(Format.bytes(m.totalBytes))")
                    row("Pressure", m.pressure.rawValue.capitalized)
                    row("Swap", Format.bytes(m.swapUsedBytes))
                }
                topApps(s.processes.sorted { $0.memoryBytes > $1.memoryBytes }) { Format.bytes($0.memoryBytes) }
            case .cpuTemp, .gpuTemp:
                row("CPU", s.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) })
                row("GPU", s.thermal?.gpuCelsius.map { Format.temperature($0, unit: unit) })
                row("SSD", s.thermal?.ssdCelsius.map { Format.temperature($0, unit: unit) })
                row("Battery", s.thermal?.batteryCelsius.map { Format.temperature($0, unit: unit) })
                row("macOS thermal state", s.thermal.map { $0.state.rawValue.capitalized })
            case .fan:
                let fans = s.thermal?.fans ?? []
                if fans.isEmpty {
                    Text("This Mac has no fans (or they can't be read).").font(.callout).foregroundStyle(.secondary)
                }
                ForEach(fans) { f in
                    row(fans.count > 1 ? (f.id == 0 ? "Left fan" : "Right fan") : "Fan",
                        f.rpm < 1 ? "Off" : "\(Int(f.rpm).formatted()) rpm\(f.maxRPM.map { " · \(Format.percent(f.rpm / max($0, 1))) of max" } ?? "")")
                }
                row("CPU temperature", s.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) })
            case .network:
                row("Download", s.network?.downloadBytesPerSecond.map { Format.rate(bytesPerSecond: $0) })
                row("Upload", s.network?.uploadBytesPerSecond.map { Format.rate(bytesPerSecond: $0) })
                row("Connection", s.network.map { $0.kind.title })
            case .disk:
                if let st = s.storage {
                    row("Free", "\(Format.storageBytes(st.availableBytes)) of \(Format.storageBytes(st.totalBytes))")
                    row("Read", st.readBytesPerSecond.map { Format.rate(bytesPerSecond: $0) })
                    row("Write", st.writeBytesPerSecond.map { Format.rate(bytesPerSecond: $0) })
                }
                row("SSD temperature", s.thermal?.ssdCelsius.map { Format.temperature($0, unit: unit) })
            case .battery, .power:
                if let b = s.battery {
                    row("Level", Format.percent(b.level))
                    row("State", b.state == .charging ? "Charging" : (b.state == .discharging ? "On battery" : "Plugged in"))
                    row(b.state == .charging ? "Time to full" : "Time left",
                        Format.longMinutes(b.state == .charging ? b.minutesToFull : b.minutesRemaining))
                    row("Health", b.health.map { Format.percent($0) })
                    row("Cycles", b.cycleCount.map(String.init))
                }
                row("System power", s.power?.systemWatts.map { Format.watts($0) })
                row("Charger", s.charger.flatMap { $0.connected ? $0.watts.map { "\(Int($0)) W" } : "Not connected" })
                if module == .power {
                    topApps(s.processes.filter { ($0.watts ?? 0) > 0 }.sorted { ($0.watts ?? 0) > ($1.watts ?? 0) }) {
                        Format.watts($0.watts ?? 0)
                    }
                }
            }
        }
        .font(.callout)
    }

    private func cluster(_ cpu: CPUStats, _ kind: CoreKind) -> Double {
        let cores = cpu.cores.filter { $0.kind == kind }
        return cores.isEmpty ? 0 : cores.map(\.load).reduce(0, +) / Double(cores.count)
    }

    private func coreBars(_ cpu: CPUStats) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(cpu.cores, id: \.index) { core in
                ZStack(alignment: .bottom) {
                    RoundedRectangle(cornerRadius: 1.5).fill(.quaternary)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(GaugeColorScale.heat.color(at: core.load))
                        .frame(height: 26 * core.load)
                }
                .frame(height: 26)
            }
        }
        .padding(.vertical, 2)
        .accessibilityLabel("Load per core")
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String?) -> some View {
        if let value {
            HStack {
                Text(title).foregroundStyle(.secondary)
                Spacer()
                Text(value).monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private func topApps(_ list: [ProcessUsage], value: @escaping (ProcessUsage) -> String) -> some View {
        let top = Array(list.prefix(5))
        if !top.isEmpty {
            Text("Top apps").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            ForEach(top) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text(value(p)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }
}
