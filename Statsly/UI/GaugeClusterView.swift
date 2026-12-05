import SwiftUI
import StatslyCore

/// One dial: a value on a 270° arc with ticks, a needle and a readout.
struct GaugeSpec: Identifiable, Equatable {
    let id: String
    let title: String
    /// 0...1 position on the dial.
    let fraction: Double
    let valueText: String
    var subtitle: String? = nil
    /// Evenly spaced scale labels from start to end of the arc.
    var scaleLabels: [String] = ["0", "20", "40", "60", "80", "100"]
    /// Fraction from which the outer ring is marked as the red zone.
    var redline: Double? = nil
    /// How the value arc is colored along the dial.
    var colorScale: GaugeColorScale = .heat
    /// Color of the caption under the dial.
    var tone: Tone = .normal

    enum Tone: Equatable { case normal, good, warning, critical }
}

/// Colors along a dial, from its start (0) to its end (1). The arc is filled up to the needle,
/// so the color at the needle tells the state at a glance.
enum GaugeColorScale: Equatable {
    /// Low is good (green), high is bad (red): load, temperature, fan.
    case heat
    /// Low is bad (red), high is good (green): battery level.
    case charge
    /// Health score: red, then yellow, then green, matching the score's status bands.
    case health

    static let green = Color(red: 0.18, green: 0.90, blue: 0.55)
    static let lime = Color(red: 0.62, green: 0.90, blue: 0.30)
    static let yellow = Color(red: 0.98, green: 0.82, blue: 0.25)
    static let orange = Color(red: 1.0, green: 0.55, blue: 0.18)
    static let red = Color(red: 1.0, green: 0.27, blue: 0.22)

    var stops: [Gradient.Stop] {
        switch self {
        case .heat:
            [.init(color: Self.green, location: 0), .init(color: Self.green, location: 0.3),
             .init(color: Self.lime, location: 0.5), .init(color: Self.yellow, location: 0.65),
             .init(color: Self.orange, location: 0.82), .init(color: Self.red, location: 1)]
        case .charge:
            [.init(color: Self.red, location: 0), .init(color: Self.orange, location: 0.12),
             .init(color: Self.yellow, location: 0.25), .init(color: Self.lime, location: 0.45),
             .init(color: Self.green, location: 0.7), .init(color: Self.green, location: 1)]
        case .health:
            [.init(color: Self.red, location: 0), .init(color: Self.red, location: 0.12),
             .init(color: Self.orange, location: 0.4), .init(color: Self.yellow, location: 0.62),
             .init(color: Self.lime, location: 0.78), .init(color: Theme.accent, location: 0.9),
             .init(color: Theme.accent, location: 1)]
        }
    }

    /// The scale's color at `fraction`, blended between stops like the drawn gradient.
    func blended(at fraction: Double) -> Color {
        let f = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        let stops = stops
        guard let upper = stops.firstIndex(where: { $0.location >= f }), upper > 0 else { return stops[0].color }
        let a = stops[upper - 1], b = stops[upper]
        return a.color.mix(with: b.color, by: (f - a.location) / max(b.location - a.location, 0.0001))
    }

    /// The scale's color at `fraction` (for icons and captions that match the dial).
    func color(at fraction: Double) -> Color {
        let f = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        let stops = stops
        guard let upper = stops.firstIndex(where: { $0.location >= f }), upper > 0 else { return stops[0].color }
        let a = stops[upper - 1], b = stops[upper]
        let t = (f - a.location) / max(b.location - a.location, 0.0001)
        return t < 0.5 ? a.color : b.color
    }
}

extension GaugeSpec {
    static func cpu(_ cpu: CPUStats) -> GaugeSpec {
        GaugeSpec(id: "cpu", title: "CPU", fraction: cpu.totalLoad, valueText: Format.percent(cpu.totalLoad),
                  subtitle: "\(cpu.cores.count) cores")
    }

    static func cluster(_ title: String, id: String, _ cores: [CoreLoad], mhz: Double? = nil) -> GaugeSpec? {
        guard !cores.isEmpty else { return nil }
        let load = CPULoad.total(cores.map(\.load))
        return GaugeSpec(id: id, title: title, fraction: load, valueText: Format.percent(load),
                         subtitle: mhz.map { Format.clock(mhz: $0) } ?? "\(cores.count) cores")
    }

    static func memory(_ memory: MemoryStats) -> GaugeSpec {
        GaugeSpec(id: "memory", title: "Memory", fraction: memory.usedFraction,
                  valueText: Format.percent(memory.usedFraction),
                  subtitle: memory.pressure == .normal ? Format.bytes(memory.usedBytes) : "Pressure \(memory.pressure.rawValue)",
                  tone: memory.pressure == .critical ? .critical : (memory.pressure == .warning ? .warning : .normal))
    }

    static func gpu(_ gpu: GPUStats) -> GaugeSpec {
        GaugeSpec(id: "gpu", title: "GPU", fraction: gpu.utilization, valueText: Format.percent(gpu.utilization),
                  subtitle: gpu.frequencyMHz.map { Format.clock(mhz: $0) })
    }

    static func temperature(_ celsius: Double, unit: TemperatureUnit) -> GaugeSpec {
        // Dial spans 30-110 °C.
        let fraction = (celsius - 30) / 80
        let labels = stride(from: 30.0, through: 110, by: 20).map { Format.temperature($0, unit: unit).dropLast(2) }
        return GaugeSpec(id: "temp", title: "CPU temp", fraction: fraction,
                         valueText: Format.temperature(celsius, unit: unit),
                         scaleLabels: labels.map(String.init),
                         tone: celsius >= 95 ? .critical : (celsius >= 85 ? .warning : .normal))
    }

    /// Tachometer-style fan dial, scaled to the fan's max RPM.
    static func fan(_ fan: Fan) -> GaugeSpec {
        let max = fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000
        let labels = (0...5).map { i -> String in
            let rpm = max * Double(i) / 5
            return rpm == 0 ? "0" : String(format: "%.1fk", rpm / 1000)
        }
        return GaugeSpec(id: "fan\(fan.id)", title: fan.id == 0 ? "Fan" : "Fan \(fan.id + 1)",
                         fraction: fan.rpm / max, valueText: "\(Int(fan.rpm.rounded()))",
                         subtitle: "rpm", scaleLabels: labels)
    }

    static func battery(_ battery: BatteryStats) -> GaugeSpec {
        let subtitle: String = switch battery.state {
        case .charging: "Charging"
        case .acNotCharging: "On adapter"
        case .discharging: Format.minutes(battery.minutesRemaining)
        }
        return GaugeSpec(id: "battery", title: "Battery", fraction: battery.level,
                         valueText: Format.percent(battery.level), subtitle: subtitle, colorScale: .charge,
                         tone: battery.state == .charging ? .good : (battery.level < 0.1 && battery.state == .discharging ? .critical : .normal))
    }

    /// Every dial the snapshot has data for, in dashboard order: P cores, E cores, memory,
    /// CPU, GPU (the two big dials in the middle), temperature, fans, battery.
    static func all(for s: Snapshot, unit: TemperatureUnit) -> [GaugeSpec] {
        var specs: [GaugeSpec] = []
        if let cpu = s.cpu {
            if let p = cluster("P cores", id: "pcores", cpu.performanceCores, mhz: cpu.performanceMHz) { specs.append(p) }
            if let e = cluster("E cores", id: "ecores", cpu.efficiencyCores, mhz: cpu.efficiencyMHz) { specs.append(e) }
        }
        if let memory = s.memory { specs.append(.memory(memory)) }
        if let cpu = s.cpu { specs.append(.cpu(cpu)) }
        if let gpu = s.gpu, UserDefaults.standard.bool(forKey: Pref.gpuUtilization) { specs.append(.gpu(gpu)) }
        if let t = s.thermal?.cpuCelsius { specs.append(.temperature(t, unit: unit)) }
        for fan in s.thermal?.fans ?? [] { specs.append(.fan(fan)) }
        if let battery = s.battery { specs.append(.battery(battery)) }
        return specs
    }
}

/// Car-dashboard style dial. Always dark, like an instrument cluster.
struct SpeedGauge: View {
    let spec: GaugeSpec
    var diameter: CGFloat = 140
    /// true: the title and caption are drawn outside the dial (see `LabeledGauge`),
    /// so the window inside shows only the value.
    var valueOnly = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let start = Angle.degrees(135)
    private static let sweep = 270.0

    private var clamped: Double { min(max(spec.fraction.isFinite ? spec.fraction : 0, 0), 1) }
    private var scale: CGFloat { diameter / 140 }

    var body: some View {
        // Self-cost: only the arc and needle animate (short ease-out, no blur), and the
        // static dial face is rasterized once. Animating whole dials with blurred shadows
        // cost ~30% CPU with seven dials on screen.
        ZStack {
            ZStack {
                face
                ticks
                labels
            }
            .drawingGroup()
            ZStack {
                valueArc
                needle
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: clamped)
            readout
        }
        .frame(width: diameter, height: diameter)
        .accessibilityElement()
        .accessibilityLabel(spec.title)
        .accessibilityValue([spec.valueText, spec.subtitle].compactMap { $0 }.joined(separator: ", "))
    }

    private var face: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.16), Color(white: 0.05)],
                                     center: .center, startRadius: 0, endRadius: diameter / 2))
            Circle()
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 1.5 * scale
                )
            arc(from: 0, to: 1)
                .stroke(.white.opacity(0.06), style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round))
                .padding(7 * scale)
            if let redline = spec.redline {
                arc(from: redline, to: 1)
                    .stroke(Color(red: 1, green: 0.32, blue: 0.2).opacity(0.85),
                            style: StrokeStyle(lineWidth: 3 * scale, lineCap: .butt))
                    .padding(5 * scale)
            }
        }
    }

    private var ticks: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let outer = size.width / 2 - 10 * scale
            for i in 0...50 {
                let f = Double(i) / 50
                let angle = (Self.start.degrees + f * Self.sweep) * .pi / 180
                let major = i % 10 == 0
                let length = (major ? 9 : 4) * scale
                let from = CGPoint(x: center.x + cos(angle) * (outer - length), y: center.y + sin(angle) * (outer - length))
                let to = CGPoint(x: center.x + cos(angle) * outer, y: center.y + sin(angle) * outer)
                var path = Path()
                path.move(to: from)
                path.addLine(to: to)
                context.stroke(path, with: .color(.white.opacity(major ? 0.85 : 0.35)), lineWidth: (major ? 1.6 : 0.8) * scale)
            }
        }
    }

    private var valueArc: some View {
        // Colored along the whole dial, then trimmed to the needle: the arc's tip shows
        // the color for the current value (green when fine, red when high, or the reverse).
        arc(from: 0, to: max(clamped, 0.001))
            .stroke(
                AngularGradient(
                    gradient: Gradient(stops: spec.colorScale.stops),
                    center: .center,
                    startAngle: Self.start,
                    endAngle: Self.start + .degrees(Self.sweep)
                ),
                style: StrokeStyle(lineWidth: 5 * scale, lineCap: .round)
            )
            .shadow(color: spec.colorScale.color(at: clamped).opacity(0.55), radius: 3 * scale)
            .padding(7 * scale)
    }

    private var labels: some View {
        let count = spec.scaleLabels.count
        let radius = diameter / 2 - 30 * scale
        return ZStack {
            ForEach(Array(spec.scaleLabels.enumerated()).dropFirst().dropLast(), id: \.offset) { i, label in
                let f = count > 1 ? Double(i) / Double(count - 1) : 0
                let angle = (Self.start.degrees + f * Self.sweep) * .pi / 180
                Text(label)
                    .font(.system(size: 8.5 * scale, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.6))
                    .offset(x: cos(angle) * radius, y: sin(angle) * radius)
            }
        }
        .opacity(diameter >= 90 ? 1 : 0)
    }

    /// Digital window in the open bottom of the dial, drawn over the needle.
    @ViewBuilder
    private var readout: some View {
        if valueOnly {
            Text(spec.valueText)
                .font(.system(size: 20 * scale, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 12 * scale)
                .padding(.vertical, 3 * scale)
                .frame(minWidth: diameter * 0.44, maxWidth: diameter * 0.6)
                .background(
                    Capsule()
                        .fill(Color(white: 0.06).opacity(0.95))
                        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
                )
                .offset(y: diameter * 0.3)
        } else {
            classicReadout
        }
    }

    private var classicReadout: some View {
        VStack(spacing: 0) {
            Text(spec.valueText)
                .font(.system(size: 21 * scale, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(spec.title.uppercased())
                .font(.system(size: 8.5 * scale, weight: .bold))
                .tracking(1.2 * scale)
                .foregroundStyle(.white.opacity(0.55))
            if let subtitle = spec.subtitle {
                Text(subtitle)
                    .font(.system(size: 8.5 * scale))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 7 * scale)
        .padding(.vertical, 3 * scale)
        .frame(maxWidth: diameter * 0.52)
        .background(
            RoundedRectangle(cornerRadius: 7 * scale)
                .fill(Color(white: 0.04).opacity(0.92))
                .overlay(RoundedRectangle(cornerRadius: 7 * scale).strokeBorder(.white.opacity(0.08)))
        )
        .offset(y: diameter * 0.27)
    }

    private var needle: some View {
        ZStack {
            NeedleShape()
                .fill(LinearGradient(colors: [Color(red: 1, green: 0.45, blue: 0.25), Color(red: 1, green: 0.2, blue: 0.15)],
                                     startPoint: .leading, endPoint: .trailing))
                .frame(width: diameter / 2 - 18 * scale, height: 5 * scale)
                .offset(x: (diameter / 2 - 18 * scale) / 2)
                .rotationEffect(Self.start + .degrees(clamped * Self.sweep))
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.35), Color(white: 0.1)], center: .center,
                                     startRadius: 0, endRadius: 8 * scale))
                .frame(width: 10 * scale, height: 10 * scale)
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
        }
    }

    private func arc(from: Double, to: Double) -> some Shape {
        ArcShape(start: Self.start + .degrees(from * Self.sweep), end: Self.start + .degrees(to * Self.sweep))
    }
}

nonisolated private struct ArcShape: Shape {
    var start: Angle
    var end: Angle

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(start.degrees, end.degrees) }
        set { start = .degrees(newValue.first); end = .degrees(newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        Path { p in
            p.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                     startAngle: start, endAngle: end, clockwise: false)
        }
    }
}

/// Tapered needle pointing right; rotated into place.
nonisolated private struct NeedleShape: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY - rect.height * 0.12))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY + rect.height * 0.12))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
        }
    }
}

/// Dark instrument panel behind gauges and the 3D chip.
struct InstrumentPanel<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(
                LinearGradient(colors: [Color(red: 0.07, green: 0.08, blue: 0.12), Color(red: 0.02, green: 0.02, blue: 0.04)],
                               startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 14)
            )
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.08)))
            .environment(\.colorScheme, .dark)
    }
}

/// Popover cluster: big CPU dial flanked by two smaller ones, like a car's speedo and tach.
struct CompactGaugeCluster: View {
    let snapshot: Snapshot
    var framed = true
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    var body: some View {
        let specs = GaugeSpec.all(for: snapshot, unit: unit)
        let primary = specs.first { $0.id == "cpu" }
        let side = specs.filter { $0.id != "cpu" }
        // Prefer the most useful side dials: memory, then battery/temp/GPU, then clusters.
        let order = ["memory", "battery", "temp", "gpu", "ecores", "pcores"]
        let picks = Array(order.compactMap { id in side.first { $0.id == id } }.prefix(2))

        let dials = HStack(alignment: .center, spacing: -10) {
            if let left = picks.first { SpeedGauge(spec: left, diameter: 78) }
            if let primary { SpeedGauge(spec: primary, diameter: 124).zIndex(1) }
            if picks.count > 1 { SpeedGauge(spec: picks[1], diameter: 78) }
        }
        if framed {
            InstrumentPanel { dials }
        } else {
            dials
        }
    }
}

/// Dial with its title above and caption below, like an instrument panel.
struct LabeledGauge: View {
    let spec: GaugeSpec
    let diameter: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            Text(spec.title.uppercased())
                .font(.system(size: max(10, diameter * 0.1), weight: .bold))
                .tracking(0.8)
                .foregroundStyle(Theme.brand)
                .lineLimit(1)
            SpeedGauge(spec: spec, diameter: diameter, valueOnly: true)
            Text(spec.subtitle ?? " ")
                .font(.system(size: max(10, diameter * 0.1)))
                .foregroundStyle(captionColor)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: diameter * 1.1)
        }
    }

    private var captionColor: Color {
        switch spec.tone {
        case .normal: Theme.secondaryText
        case .good: Theme.brand
        case .warning: GaugeColorScale.yellow
        case .critical: GaugeColorScale.red
        }
    }
}

/// Dashboard cluster: every available dial in one row, CPU and GPU bigger in the middle.
struct GaugeClusterView: View {
    let snapshot: Snapshot
    /// false: no dark panel around the dials (the caller provides the background).
    var framed = true
    /// Fixed row height (never derived from width; see below).
    var height: CGFloat = 240
    var spacing: CGFloat = 14
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private static let bigIDs: Set<String> = ["cpu", "gpu"]
    private static let bigWeight: CGFloat = 1.28

    var body: some View {
        let row = GaugeSpec.all(for: snapshot, unit: unit)
        let spacing = spacing

        // Fixed panel height, dials scaled to fit. The height must never depend on the width:
        // otherwise a scroll bar appearing changes the width, which changes the layout, which
        // removes the scroll bar again — a layout loop that ran every frame (~80% CPU).
        let dials = GeometryReader { geo in
            let bigCount = CGFloat(row.filter { Self.bigIDs.contains($0.id) }.count)
            let units = CGFloat(row.count) - bigCount + bigCount * Self.bigWeight
            let byWidth = (geo.size.width - spacing * CGFloat(max(row.count - 1, 0))) / max(units, 1)
            // Title and caption take about 0.28 of a dial's diameter each, plus spacing.
            let byHeight = (geo.size.height - 12) / (Self.bigWeight + 0.28)
            let unit = max(40, min(byWidth, byHeight, 170))
            HStack(alignment: .center, spacing: spacing) {
                ForEach(row) { spec in
                    LabeledGauge(spec: spec, diameter: Self.bigIDs.contains(spec.id) ? unit * Self.bigWeight : unit)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: height)
        if framed {
            InstrumentPanel { dials }
        } else {
            dials.environment(\.colorScheme, .dark)
        }
    }
}

#Preview("Single gauge") {
    SpeedGauge(spec: .cpu(Snapshot.hot.cpu!), diameter: 200)
        .padding()
        .background(.black)
}

#Preview("Compact cluster") {
    CompactGaugeCluster(snapshot: .mock)
        .frame(width: 300)
        .padding()
}

#Preview("Dashboard cluster") {
    GaugeClusterView(snapshot: .hot)
        .frame(width: 720)
        .padding()
}

#Preview("Desktop, low data") {
    GaugeClusterView(snapshot: .desktop)
        .frame(width: 720)
        .padding()
}
