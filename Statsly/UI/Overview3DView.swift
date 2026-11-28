import AppKit
import CoreGraphics
import SwiftUI
import StatslyCore

/// Hero of the Overview in the "3D" visual style: device identity on the left, the live
/// cutaway in the middle, a system health summary on the right. Clicking a part of the
/// cutaway shows its readings.
struct Overview3DHero: View {
    let snapshot: Snapshot
    var hardware: HardwareReport?
    var modelName: String?
    var navigate: (DashboardPage) -> Void

    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    @State private var selected: MacComponent?
    /// Where the clicked part is in the cutaway, so its popover opens next to it.
    @State private var selectedRect: CGRect = .zero
    @State private var cutawayHeight: CGFloat = 470

    private var model: String { hardware?.modelName ?? modelName ?? "Mac" }
    private var chip: ChipBadge { ChipBadge.parse(hardware?.chipName) }
    private var isLaptop: Bool { model.contains("MacBook") || snapshot.battery != nil }
    private var fanCount: Int {
        FanLayout.fanCount(reported: snapshot.thermal.map(\.fans), model: model, chipName: hardware?.chipName)
    }

    var body: some View {
        DashCard(padding: 0) {
            // Wide: identity | cutaway | health. Narrow windows: cutaway full width, cards below.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 0) {
                    identity
                        .frame(width: 250)
                        .padding(.leading, 26)
                    visual
                        .frame(minWidth: 520, maxWidth: .infinity)
                        .frame(height: 470)
                    SystemHealthCard(snapshot: snapshot, unit: unit)
                        .frame(width: 290)
                        .padding(.trailing, 22)
                }
                VStack(spacing: 16) {
                    visual
                        .frame(maxWidth: .infinity)
                        .frame(height: 440)
                    HStack(alignment: .top, spacing: 18) {
                        identity.frame(maxWidth: .infinity, alignment: .leading)
                        SystemHealthCard(snapshot: snapshot, unit: unit).frame(width: 300)
                    }
                    .padding(.horizontal, 24)
                }
            }
            .padding(.vertical, 18)
        }
    }

    @ViewBuilder
    private var visual: some View {
        if isLaptop {
            MacCutawayView(snapshot: snapshot, fanCount: fanCount, chip: chip, unit: unit,
                           storageUsed: snapshot.storage?.usedBytes, storageTotal: snapshot.storage?.totalBytes) { component, rect in
                selectedRect = rect
                selected = component
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cutawayHeight = $0 }
            // Opens beside the clicked part: below it for parts in the top half, above it otherwise.
            .popover(item: $selected, attachmentAnchor: .rect(.rect(selectedRect)),
                     arrowEdge: selectedRect.midY < cutawayHeight / 2 ? .bottom : .top) {
                ComponentDetail(component: $0, snapshot: snapshot, unit: unit, chip: chip, navigate: navigate)
            }
        } else if let cpu = snapshot.cpu {
            // Desktops: no laptop to cut away; the chip view stands in.
            ChipSceneView(cpu: cpu, gpu: snapshot.gpu)
        }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: isLaptop ? "laptopcomputer" : "desktopcomputer")
                .font(.system(size: 60, weight: .thin))
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.4, green: 0.7, blue: 1), Theme.accent],
                                                startPoint: .topLeading, endPoint: .bottomTrailing))
            Text(Self.title(model: model))
                .font(.system(size: 26, weight: .bold))
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            HStack(spacing: 6) {
                if chip.isAppleSilicon { Image(systemName: "apple.logo") }
                Text(chip.family + (chip.tier.map { " \($0)" } ?? ""))
            }
            .font(.system(size: 20, weight: .semibold, design: .rounded))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border))
            VStack(alignment: .leading, spacing: 9) {
                if let h = hardware {
                    spec("cpu", h.totalCores.map { c in
                        "\(c)-core CPU" + ((h.performanceCores).flatMap { p in h.efficiencyCores.map { " (\(p)P + \($0)E)" } } ?? "")
                    })
                    spec("square.grid.2x2", h.gpuCores.map { "\($0)-core GPU" })
                    spec("memorychip", h.memoryBytes.map { "\(Format.bytes($0)) unified memory" })
                    spec("internaldrive", snapshot.storage.map { "\(Format.storageBytes($0.totalBytes)) SSD" })
                } else {
                    Text("Reading hardware…").foregroundStyle(Theme.secondaryText)
                }
            }
            Button { navigate(.device) } label: {
                Label("Device details", systemImage: "arrow.right")
                    .labelStyle(TrailingIcon())
                    .foregroundStyle(Theme.accent)
                    .font(.callout.weight(.semibold))
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func spec(_ icon: String, _ text: String?) -> some View {
        if let text {
            Label(text, systemImage: icon)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.8))
        }
    }

    /// "MacBook Pro 14″" using the built-in display's physical size; plain model otherwise.
    static func title(model: String) -> String {
        guard model.contains("MacBook"), !model.contains("″"), let inches = builtInDisplayInches else { return model }
        return "\(model) \(inches)″"
    }

    /// Diagonal of the built-in display in whole inches (14.2 → 14, 16.2 → 16, 13.6 → 13).
    static let builtInDisplayInches: Int? = {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(0, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(count, &ids, &count)
        guard let id = ids.first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        let mm = CGDisplayScreenSize(id)
        guard mm.width > 0 else { return nil }
        let inches = (mm.width * mm.width + mm.height * mm.height).squareRoot() / 25.4
        return Int(inches)
    }()

    private struct TrailingIcon: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 6) { configuration.title; configuration.icon }
        }
    }
}

// MARK: - System health

private struct SystemHealthCard: View {
    let snapshot: Snapshot
    let unit: TemperatureUnit
    @State private var showRating = false

    private var rating: HealthRating { HealthRating(snapshot) }
    private var status: (String, Color) { (rating.overall.title, rating.overall.color) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Label("System Health", systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                Button { showRating = true } label: {
                    HStack(spacing: 4) {
                        Text(status.0)
                        Image(systemName: "info.circle").font(.caption)
                    }
                    .font(.callout.weight(.bold))
                    .foregroundStyle(status.1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(status.1.opacity(0.7)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("How this rating is worked out")
                .popover(isPresented: $showRating, arrowEdge: .bottom) { HealthRatingView(rating: rating) }
            }
            .padding(.bottom, 10)
            if let c = snapshot.thermal?.cpuCelsius {
                row("thermometer.medium", "Temperature", Format.temperature(c, unit: unit),
                    status: stateText(snapshot.thermal?.state ?? .nominal))
            }
            if let fan = snapshot.thermal?.fans.max(by: { $0.rpm < $1.rpm }) {
                row("fan", "Fan", fan.rpm < 1 ? "Off" : "\(Int(fan.rpm.rounded()).formatted()) rpm",
                    status: fan.rpm < 1 ? "Idle" : "Active")
            }
            if let b = snapshot.battery {
                row("battery.75percent", "Battery", Format.percent(b.level),
                    status: b.state == .charging ? "Charging" : (b.state == .discharging ? "On battery" : "On power"))
            }
            if let st = snapshot.storage {
                VStack(alignment: .leading, spacing: 6) {
                    row("internaldrive", "Storage", "\(Format.storageBytes(st.availableBytes)) free",
                        status: Format.percent(st.usedFraction), divider: false)
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(st.usedFraction >= 0.9 ? GaugeColorScale.red : Theme.accent)
                                    .frame(width: max(6, geo.size.width * st.usedFraction))
                            }
                    }
                    .frame(height: 6)
                    .padding(.leading, 40)
                }
            }
        }
        .padding(18)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border))
    }

    private func row(_ icon: String, _ title: String, _ value: String, status: String, divider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title3).foregroundStyle(.white.opacity(0.85)).frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
                    Text(value).font(.system(size: 16, weight: .bold)).monospacedDigit()
                }
                Spacer()
                Text(status).font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
            }
            .padding(.vertical, 9)
            if divider { Rectangle().fill(Theme.border).frame(height: 1) }
        }
    }

    private func stateText(_ s: ThermalState) -> String {
        switch s {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Throttling"
        case .critical: "Critical"
        }
    }
}

// MARK: - Component details

private struct ComponentDetail: View {
    let component: MacComponent
    let snapshot: Snapshot
    let unit: TemperatureUnit
    let chip: ChipBadge
    let navigate: (DashboardPage) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.title3.weight(.bold))
            ForEach(rows, id: \.0) { label, value in
                HStack {
                    Text(label).foregroundStyle(.secondary)
                    Spacer(minLength: 24)
                    Text(value).monospacedDigit().fontWeight(.semibold)
                }
            }
            Divider()
            Button("Open \(page.title)") { navigate(page) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
        }
        .padding(18)
        .frame(width: 300)
    }

    private var title: String {
        switch component {
        case .fan(let i): snapshot.thermal.map { $0.fans.count > 1 } == true ? (i == 0 ? "Left fan" : "Right fan") : "Fan"
        case .soc: "Apple \(chip.family)\(chip.tier.map { " \($0)" } ?? "") chip"
        case .memory: "Unified memory"
        case .battery: "Battery"
        case .ssd: "SSD"
        }
    }

    private var icon: String {
        switch component {
        case .fan: "fan"
        case .soc: "cpu"
        case .memory: "memorychip"
        case .battery: "battery.75percent"
        case .ssd: "internaldrive"
        }
    }

    private var page: DashboardPage {
        switch component {
        case .fan: .temperatures
        case .soc, .memory: .performance
        case .battery: .battery
        case .ssd: .storage
        }
    }

    private var rows: [(String, String)] {
        let s = snapshot
        func temp(_ c: Double?) -> String { c.map { Format.temperature($0, unit: unit) } ?? "n/a" }
        switch component {
        case .fan(let i):
            guard let fans = s.thermal?.fans, i < fans.count else { return [("Speed", "n/a")] }
            let f = fans[i]
            return [("Speed", f.rpm < 1 ? "Off" : "\(Int(f.rpm.rounded()).formatted()) rpm"),
                    ("Of maximum", f.maxRPM.map { Format.percent(min(f.rpm / max($0, 1), 1)) } ?? "n/a"),
                    ("Range", [f.minRPM, f.maxRPM].compactMap { $0 }.map { "\(Int($0).formatted())" }.joined(separator: "–") + " rpm"),
                    ("CPU temperature", temp(s.thermal?.cpuCelsius))]
        case .soc:
            return [("CPU load", s.cpu.map { Format.percent($0.totalLoad) } ?? "n/a"),
                    ("CPU temperature", temp(s.thermal?.cpuCelsius)),
                    ("GPU load", s.gpu.map { Format.percent($0.utilization) } ?? "n/a"),
                    ("GPU temperature", temp(s.thermal?.gpuCelsius)),
                    ("P-cluster clock", s.cpu?.performanceMHz.map { Format.clock(mhz: $0) } ?? "n/a"),
                    ("Thermal state", s.thermal?.state.rawValue.capitalized ?? "n/a")]
        case .memory:
            guard let m = s.memory else { return [("Memory", "n/a")] }
            return [("Used", "\(Format.bytes(m.usedBytes)) of \(Format.bytes(m.totalBytes))"),
                    ("Pressure", m.pressure.rawValue.capitalized), ("Compressed", Format.bytes(m.compressedBytes)),
                    ("Swap", Format.bytes(m.swapUsedBytes))]
        case .battery:
            guard let b = s.battery else { return [("Battery", "None")] }
            return [("Charge", Format.percent(b.level)),
                    ("State", b.state == .charging ? "Charging" : (b.state == .discharging ? "On battery" : "On power")),
                    ("Health", b.health.map { Format.percent($0) } ?? "n/a"), ("Cycles", b.cycleCount.map(String.init) ?? "n/a"),
                    ("Temperature", temp(s.thermal?.batteryCelsius))]
        case .ssd:
            guard let st = s.storage else { return [("Storage", "n/a")] }
            return [("Free", Format.storageBytes(st.availableBytes)), ("Capacity", Format.storageBytes(st.totalBytes)),
                    ("Read", st.readBytesPerSecond.map { Format.rate(bytesPerSecond: $0) } ?? "–"),
                    ("Write", st.writeBytesPerSecond.map { Format.rate(bytesPerSecond: $0) } ?? "–"),
                    ("Temperature", temp(s.thermal?.ssdCelsius))]
        }
    }
}

// MARK: - Health rating

/// System Health rating: the worst of thermal state, memory pressure and free disk space.
struct HealthRating {
    enum Level: Int, Comparable {
        case good, fair, strained
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
        var title: String { ["Good", "Fair", "Strained"][rawValue] }
        var color: Color { [Theme.accent, GaugeColorScale.yellow, GaugeColorScale.red][rawValue] }
    }

    struct Factor: Identifiable {
        var id: String { name }
        let name: String
        let icon: String
        let current: String
        let level: Level
        /// What counts as Good / Fair / Strained.
        let ranges: (good: String, fair: String, strained: String)
    }

    let factors: [Factor]
    var overall: Level { factors.map(\.level).max() ?? .good }

    init(_ s: Snapshot) {
        var list: [Factor] = []
        if let t = s.thermal {
            let level: Level = t.state >= .serious ? .strained : (t.state == .fair ? .fair : .good)
            list.append(Factor(name: "Thermal state", icon: "thermometer.medium",
                               current: t.state.rawValue.capitalized + (t.cpuCelsius.map { " (CPU \(Int($0.rounded()))°C)" } ?? ""),
                               level: level, ranges: ("Nominal: cool, full speed", "Fair: managing heat, no slowdown yet",
                                                      "Serious or critical: slowing down to cool")))
        }
        if let m = s.memory {
            let level: Level = m.pressure == .critical ? .strained : (m.pressure == .warning ? .fair : .good)
            list.append(Factor(name: "Memory pressure", icon: "memorychip",
                               current: m.pressure.rawValue.capitalized + " · \(Format.bytes(m.swapUsedBytes)) swap",
                               level: level, ranges: ("Normal: apps fit in memory", "Warning: compressing and swapping",
                                                      "Critical: memory is short, things wait")))
        }
        if let st = s.storage {
            let used = st.usedFraction
            let level: Level = used >= 0.95 ? .strained : (used >= 0.9 ? .fair : .good)
            list.append(Factor(name: "Startup disk", icon: "internaldrive",
                               current: "\(Format.percent(used)) used · \(Format.storageBytes(st.availableBytes)) free",
                               level: level, ranges: ("Under 90% used", "90–95% used", "Over 95% used: little room for swap")))
        }
        factors = list
    }
}

struct HealthRatingView: View {
    let rating: HealthRating

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("System Health").font(.title3.weight(.bold))
                Spacer()
                Text(rating.overall.title).font(.headline).foregroundStyle(rating.overall.color)
            }
            Text("The rating is the worst of these three, as macOS reports them.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(rating.factors) { f in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(f.name, systemImage: f.icon).font(.headline)
                        Spacer()
                        Text(f.level.title).font(.callout.weight(.semibold)).foregroundStyle(f.level.color)
                    }
                    Text("Now: \(f.current)").font(.callout)
                    ForEach([HealthRating.Level.good, .fair, .strained], id: \.self) { level in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle().fill(level.color).frame(width: 7, height: 7)
                            Text(level.title).font(.caption.weight(.semibold)).frame(width: 58, alignment: .leading)
                            Text([f.ranges.good, f.ranges.fair, f.ranges.strained][level.rawValue])
                                .font(.caption)
                                .foregroundStyle(level == f.level ? .primary : .secondary)
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 6)
                        .background(level == f.level ? level.color.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    }
                }
                .padding(12)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(18)
        .frame(width: 400)
    }
}
