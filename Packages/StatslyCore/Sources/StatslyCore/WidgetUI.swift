import Charts
import SwiftUI
import WidgetKit

// Widget designs, shared by the widget extension and the app's Widgets page so the
// in-app previews look exactly like the widgets on the desktop.

/// What a widget draws: the shared snapshot plus the last 10 minutes of history.
public struct WidgetData: Sendable {
    public var snapshot: Snapshot
    public var history: [WidgetPoint]
    /// True when no shared snapshot exists yet and the widget shows sample data.
    public var isSampleData: Bool

    public init(snapshot: Snapshot, history: [WidgetPoint], isSampleData: Bool) {
        self.snapshot = snapshot
        self.history = history
        self.isSampleData = isSampleData
    }

    public static let sample = WidgetData(
        snapshot: .mock,
        history: (0..<40).map { i in
            let x = Double(i)
            return WidgetPoint(date: .now.addingTimeInterval(-600 + x * 15), cpu: 0.3 + 0.15 * sin(x / 4),
                               gpu: 0.2 + 0.1 * sin(x / 5), celsius: 55 + 6 * sin(x / 6), watts: 12 + 4 * sin(x / 5))
        },
        isSampleData: true)
}

/// Widget sizes, mirroring WidgetKit's system families (kept here so the app can use them).
public enum WidgetSize: String, Codable, CaseIterable, Sendable, Identifiable {
    case small, medium, large

    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }

    /// Approximate desktop size in points, for in-app previews.
    public var previewSize: CGSize {
        switch self {
        case .small: CGSize(width: 170, height: 170)
        case .medium: CGSize(width: 364, height: 170)
        case .large: CGSize(width: 364, height: 382)
        }
    }
}

/// The built-in designs.
public enum BuiltInWidget: String, CaseIterable, Sendable, Identifiable {
    case overview, temperatures, power

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .overview: "Overview"
        case .temperatures: "Temperatures"
        case .power: "Battery & Power"
        }
    }

    public var sizes: [WidgetSize] { self == .overview ? [.small, .medium, .large] : [.small, .medium] }
}

/// Entry point for drawing any widget design at a size.
public struct StatslyWidgetContent: View {
    public enum Design: Sendable {
        case builtIn(BuiltInWidget)
        case custom(WidgetPreset)
    }

    let design: Design
    let size: WidgetSize
    let data: WidgetData

    public init(_ design: Design, size: WidgetSize, data: WidgetData) {
        self.design = design
        self.size = size
        self.data = data
    }

    public var body: some View {
        Group {
            switch design {
            case .builtIn(.overview): OverviewWidgetView(entry: data, size: size)
            case .builtIn(.temperatures): TemperaturesWidgetView(entry: data, size: size)
            case .builtIn(.power): PowerWidgetView(entry: data, size: size)
            case .custom(let preset): CustomWidgetView(entry: data, preset: preset)
            }
        }
        .foregroundStyle(.white)
    }
}

/// Background shared by every Statsly widget.
public struct StatslyWidgetBackground: View {
    public init() {}
    public var body: some View { W.background }
}

/// An in-app preview: the design at its desktop size, with the widget's rounded background.
public struct WidgetPreviewCard: View {
    let design: StatslyWidgetContent.Design
    let size: WidgetSize
    let data: WidgetData

    public init(_ design: StatslyWidgetContent.Design, size: WidgetSize, data: WidgetData) {
        self.design = design
        self.size = size
        self.data = data
    }

    public var body: some View {
        StatslyWidgetContent(design, size: size, data: data)
            .padding(15)
            .frame(width: size.previewSize.width, height: size.previewSize.height)
            .background(W.background)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
    }
}

// MARK: - Shared look

enum W {
    static let accent = Color(red: 0.40, green: 0.87, blue: 0.62)
    static let secondary = Color.white.opacity(0.6)
    static let tertiary = Color.white.opacity(0.42)
    static let tile = Color.white.opacity(0.06)

    static let green = Color(red: 0.35, green: 0.86, blue: 0.55)
    static let yellow = Color(red: 0.98, green: 0.82, blue: 0.25)
    static let orange = Color(red: 0.98, green: 0.58, blue: 0.24)
    static let red = Color(red: 0.94, green: 0.33, blue: 0.30)

    /// Low = green, middle = yellow, high = red (load, temperature).
    static let heatStops: [Gradient.Stop] = [.init(color: green, location: 0), .init(color: yellow, location: 0.55),
                                             .init(color: orange, location: 0.78), .init(color: red, location: 1)]
    /// Low = red, high = green (battery level).
    static let chargeStops: [Gradient.Stop] = [.init(color: red, location: 0), .init(color: orange, location: 0.2),
                                               .init(color: yellow, location: 0.45), .init(color: green, location: 0.75)]

    static func color(_ stops: [Gradient.Stop], at f: Double) -> Color {
        let f = min(max(f.isFinite ? f : 0, 0), 1)
        guard let upper = stops.firstIndex(where: { $0.location >= f }) else { return stops.last!.color }
        return upper == 0 ? stops[0].color : (f - stops[upper - 1].location < stops[upper].location - f
                                               ? stops[upper - 1].color : stops[upper].color)
    }

    /// "5.4k rpm" for tight tiles; under 1,000 shown exactly.
    static func rpm(_ rpm: Double) -> String {
        rpm >= 1000 ? String(format: "%.1fk rpm", rpm / 1000) : "\(Int(rpm.rounded())) rpm"
    }

    static func heat(_ celsius: Double) -> Color { color(heatStops, at: (celsius - 30) / 80) }

    static var background: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.12), Color(red: 0.03, green: 0.04, blue: 0.06)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [accent.opacity(0.16), .clear], center: .topLeading, startRadius: 0, endRadius: 220)
        }
    }
}

/// 270° speedometer with a gradient arc, a needle and the value in the middle.
/// Arc and number animate when the widget updates.
struct WidgetGauge: View {
    let fraction: Double?
    let value: String
    let title: String
    var stops: [Gradient.Stop] = W.heatStops
    var lineWidth: CGFloat = 8

    private var f: Double { min(max(fraction ?? 0, 0), 1) }

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(135))
                Circle()
                    .trim(from: 0, to: 0.75 * max(f, 0.01))
                    .stroke(AngularGradient(stops: stops.map { .init(color: $0.color, location: $0.location * 0.75) }
                                                + [.init(color: stops[0].color, location: 1)],
                                            center: .center, angle: .zero),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(135))
                    .shadow(color: W.color(stops, at: f).opacity(0.5), radius: 5)
                    // Glass/tinted desktop styles drop colours; the arc takes the accent tint instead.
                    .widgetAccentable()
                // Short needle: at 0% and 100% its tip stays above the value in the bottom gap.
                Capsule()
                    .fill(.white)
                    .frame(width: 2.5, height: side * 0.19)
                    .offset(y: -side * 0.095)
                    .rotationEffect(.degrees(-135 + 270 * f))
                Circle().fill(.white).frame(width: 6, height: 6)
                // Value and label sit in the open gap between the arc's ends.
                VStack(spacing: 0) {
                    Text(value)
                        .font(.system(size: side * 0.17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: f))
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                    Text(title.uppercased())
                        .font(.system(size: max(7, side * 0.08), weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(W.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(width: side * 0.66)
                .offset(y: side * 0.36)
            }
            .frame(width: side, height: side)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// Small rounded tile: icon, label, value.
/// Quarter-width tiles in small widgets drop the icon so the title fits.
private struct CompactTilesKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var compactWidgetTiles: Bool {
        get { self[CompactTilesKey.self] }
        set { self[CompactTilesKey.self] = newValue }
    }
}

struct WidgetTile: View {
    let icon: String
    let title: String
    let value: String
    var tint: Color = .white
    var detail: String? = nil
    @Environment(\.compactWidgetTiles) private var compact

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if compact { Text(title) } else { Label(title, systemImage: icon) }
            }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(W.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let detail {
                Text(detail).font(.system(size: 9)).foregroundStyle(W.tertiary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(W.tile, in: RoundedRectangle(cornerRadius: 10))
    }
}

/// "Updated 2 min ago" (ticks by itself) or the sample-data note.
struct WidgetFooter: View {
    let entry: WidgetData

    var body: some View {
        Group {
            if entry.isSampleData {
                Text("Sample data · open Statsly")
            } else {
                Text("Updated \(Text(entry.snapshot.timestamp, style: .relative)) ago")
            }
        }
        .font(.system(size: 9))
        .foregroundStyle(W.tertiary)
        .lineLimit(1)
    }
}

/// Line + soft area for one series of the shared history.
struct WidgetSparkline: View {
    let points: [WidgetPoint]
    let value: KeyPath<WidgetPoint, Double?>
    var domain: ClosedRange<Double>? = nil
    var color: Color = W.accent

    var body: some View {
        let data = points.compactMap { p in p[keyPath: value].map { (p.date, $0) } }
        let yDomain = domain ?? autoDomain(data.map(\.1))
        Chart {
            ForEach(data, id: \.0) { d in
                // Fill down to the bottom of the visible range, not to zero.
                AreaMark(x: .value("Time", d.0), yStart: .value("Base", yDomain.lowerBound), yEnd: .value("Value", d.1))
                    .foregroundStyle(LinearGradient(colors: [color.opacity(0.35), color.opacity(0)], startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", d.0), y: .value("Value", d.1))
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 1.6))
                    .interpolationMethod(.monotone)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .widgetAccentable()
        .chartYScale(domain: yDomain)
        .overlay {
            if data.count < 2 {
                Text("History builds while Statsly runs").font(.system(size: 9)).foregroundStyle(W.tertiary)
            }
        }
    }

    private func autoDomain(_ values: [Double]) -> ClosedRange<Double> {
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.2, 1)
        return (lo - pad)...(hi + pad)
    }
}

// MARK: - Overview widget

struct OverviewWidgetView: View {
    let entry: WidgetData
    let size: WidgetSize
    private var s: Snapshot { entry.snapshot }

    var body: some View {
        switch size {
        case .large: large
        case .medium: medium
        case .small: small
        }
    }

    private var cpuGauge: some View {
        WidgetGauge(fraction: s.cpu?.totalLoad, value: s.cpu.map { Format.percent($0.totalLoad) } ?? "–", title: "CPU")
    }
    private var gpuGauge: some View {
        WidgetGauge(fraction: s.gpu?.utilization, value: s.gpu.map { Format.percent($0.utilization) } ?? "–", title: "GPU")
    }
    private var memoryGauge: some View {
        WidgetGauge(fraction: s.memory?.usedFraction, value: s.memory.map { Format.percent($0.usedFraction) } ?? "–", title: "Memory")
    }

    private var small: some View {
        VStack(spacing: 4) {
            cpuGauge.padding(.horizontal, 6)
            HStack(spacing: 10) {
                if let t = s.thermal?.cpuCelsius {
                    Label(Format.temperature(t), systemImage: "thermometer.medium").foregroundStyle(W.heat(t))
                }
                if let g = s.gpu {
                    Label(Format.percent(g.utilization), systemImage: "rectangle.3.group")
                }
            }
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .labelStyle(TightLabel())
            WidgetFooter(entry: entry)
        }
    }

    private var medium: some View {
        HStack(spacing: 10) {
            cpuGauge
            gpuGauge
            VStack(spacing: 5) {
                WidgetTile(icon: "memorychip", title: "Memory", value: s.memory.map { Format.percent($0.usedFraction) } ?? "–")
                WidgetTile(icon: "thermometer.medium", title: "CPU temp",
                           value: s.thermal?.cpuCelsius.map { Format.temperature($0) } ?? "–",
                           tint: s.thermal?.cpuCelsius.map(W.heat) ?? .white)
                fanOrBatteryTile
                WidgetFooter(entry: entry)
            }
            .frame(width: 112)
        }
    }

    @ViewBuilder
    private var fanOrBatteryTile: some View {
        if let fan = s.thermal?.fans.max(by: { $0.rpm < $1.rpm }) {
            WidgetTile(icon: "fan", title: "Fan", value: fan.rpm < 1 ? "Off" : W.rpm(fan.rpm))
        } else if let b = s.battery {
            WidgetTile(icon: "battery.75percent", title: "Battery", value: Format.percent(b.level),
                       tint: W.color(W.chargeStops, at: b.level))
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Statsly", systemImage: "waveform.path.ecg").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(W.accent)
                Spacer()
                WidgetFooter(entry: entry)
            }
            HStack(spacing: 8) {
                cpuGauge
                gpuGauge
                memoryGauge
            }
            .frame(height: 112)
            VStack(alignment: .leading, spacing: 2) {
                Text("CPU · last 10 min").font(.system(size: 10, weight: .semibold)).foregroundStyle(W.secondary)
                WidgetSparkline(points: entry.history, value: \.cpu, domain: 0...1)
            }
            .frame(height: 64)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    WidgetTile(icon: "thermometer.medium", title: "CPU temp",
                               value: s.thermal?.cpuCelsius.map { Format.temperature($0) } ?? "–",
                               tint: s.thermal?.cpuCelsius.map(W.heat) ?? .white)
                    WidgetTile(icon: "rectangle.3.group", title: "GPU temp",
                               value: s.thermal?.gpuCelsius.map { Format.temperature($0) } ?? "–",
                               tint: s.thermal?.gpuCelsius.map(W.heat) ?? .white)
                    fanTile
                }
                GridRow {
                    batteryTile
                    WidgetTile(icon: "bolt", title: "System", value: s.power?.systemWatts.map { Format.watts($0) } ?? "–")
                    chargerTile
                }
            }
        }
    }

    private var fanTile: some View {
        let fan = s.thermal?.fans.max { $0.rpm < $1.rpm }
        return WidgetTile(icon: "fan", title: "Fan", value: fan.map { $0.rpm < 1 ? "Off" : W.rpm($0.rpm) } ?? "None",
                          detail: fan == nil ? "Fanless" : nil)
    }

    private var batteryTile: some View {
        WidgetTile(icon: s.battery?.state == .charging ? "battery.100percent.bolt" : "battery.75percent", title: "Battery",
                   value: s.battery.map { Format.percent($0.level) } ?? "–",
                   tint: s.battery.map { W.color(W.chargeStops, at: $0.level) } ?? .white,
                   detail: s.battery.map(batteryState))
    }

    private var chargerTile: some View {
        if let c = s.charger, c.connected {
            return WidgetTile(icon: "powerplug", title: "USB-C in", value: (c.inputWatts ?? c.watts).map { Format.watts($0) } ?? "–",
                              detail: c.watts.map { "\(Int($0)) W adapter" })
        }
        return WidgetTile(icon: "battery.50percent", title: "Battery draw",
                          value: s.battery?.drawWatts.map { Format.watts($0) } ?? "–", detail: "On battery")
    }
}

func batteryState(_ b: BatteryStats) -> String {
    switch b.state {
    case .charging: Format.longMinutes(b.minutesToFull).map { "\($0) to full" } ?? "Charging"
    case .discharging: Format.longMinutes(b.minutesRemaining).map { "\($0) left" } ?? "On battery"
    case .acNotCharging: "Plugged in"
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}


// MARK: - Temperatures widget

struct TemperaturesWidgetView: View {
    let entry: WidgetData
    let size: WidgetSize
    private var t: ThermalStats? { entry.snapshot.thermal }

    var body: some View {
        if size == .medium { medium } else { small }
    }

    private var rows: [(String, String, Double)] {
        [("CPU", "cpu", t?.cpuCelsius), ("GPU", "rectangle.3.group", t?.gpuCelsius),
         ("SSD", "internaldrive", t?.ssdCelsius), ("Battery", "battery.75percent", t?.batteryCelsius)]
            .compactMap { name, icon, value in value.map { (name, icon, $0) } }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: "thermometer.medium").foregroundStyle(t?.cpuCelsius.map(W.heat) ?? W.accent)
                Text("CPU").font(.system(size: 11, weight: .semibold)).foregroundStyle(W.secondary)
                Spacer()
                stateDot
            }
            Text(t?.cpuCelsius.map { Format.temperature($0) } ?? "–")
                .font(.system(size: 34, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(t?.cpuCelsius.map(W.heat) ?? .white)
                .contentTransition(.numericText(value: t?.cpuCelsius ?? 0))
            ForEach(rows.dropFirst().prefix(2), id: \.0) { row in bar(row) }
            Spacer(minLength: 0)
            WidgetFooter(entry: entry)
        }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Label("Temperatures", systemImage: "thermometer.medium")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(W.accent)
                    Spacer()
                    stateDot
                }
                ForEach(rows, id: \.0) { row in bar(row) }
                Spacer(minLength: 0)
                WidgetFooter(entry: entry)
            }
            VStack(spacing: 6) {
                fanBlock
                WidgetSparkline(points: entry.history, value: \.celsius, color: t?.cpuCelsius.map(W.heat) ?? W.accent)
                Text("CPU · 10 min").font(.system(size: 9)).foregroundStyle(W.tertiary)
            }
            .frame(width: 118)
        }
    }

    @ViewBuilder
    private var fanBlock: some View {
        if let fan = t?.fans.max(by: { $0.rpm < $1.rpm }) {
            let max = fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000
            HStack(spacing: 8) {
                // Turned to a speed-dependent angle so the blades look different as rpm changes.
                Image(systemName: "fan")
                    .font(.system(size: 26))
                    .foregroundStyle(fan.rpm < 1 ? W.secondary : W.color(W.heatStops, at: fan.rpm / max))
                    .rotationEffect(.degrees(fan.rpm.truncatingRemainder(dividingBy: 360)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(fan.rpm < 1 ? "Off" : W.rpm(fan.rpm))
                        .font(.system(size: 15, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText(value: fan.rpm))
                    Text(fan.rpm < 1 ? "Fan stopped" : "\(Format.percent(min(fan.rpm / max, 1))) of max")
                        .font(.system(size: 9)).foregroundStyle(W.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Label("Fanless", systemImage: "leaf").font(.system(size: 12, weight: .semibold)).foregroundStyle(W.accent)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func bar(_ row: (String, String, Double)) -> some View {
        let f = min(max((row.2 - 25) / 85, 0), 1)
        return HStack(spacing: 6) {
            Image(systemName: row.1).font(.system(size: 10)).foregroundStyle(W.secondary).frame(width: 14)
            Text(row.0).font(.system(size: 10)).foregroundStyle(W.secondary).frame(width: 44, alignment: .leading)
            GeometryReader { geo in
                Capsule().fill(.white.opacity(0.08))
                    .overlay(alignment: .leading) {
                        Capsule().fill(W.heat(row.2)).frame(width: max(4, geo.size.width * f)).widgetAccentable()
                    }
            }
            .frame(height: 6)
            Text(Format.temperature(row.2))
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .frame(width: 36, alignment: .trailing)
                .contentTransition(.numericText(value: row.2))
        }
    }

    private var stateDot: some View {
        let state = t?.state ?? .nominal
        let color: Color = switch state {
        case .nominal: W.green
        case .fair: W.yellow
        case .serious: W.orange
        case .critical: W.red
        }
        return HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(state == .nominal ? "Normal" : state.rawValue.capitalized)
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(color)
        }
    }
}


// MARK: - Battery & power widget

struct PowerWidgetView: View {
    let entry: WidgetData
    let size: WidgetSize
    private var s: Snapshot { entry.snapshot }

    var body: some View {
        if let b = s.battery {
            if size == .medium { medium(b) } else { small(b) }
        } else {
            desktop
        }
    }

    private func gauge(_ b: BatteryStats) -> some View {
        WidgetGauge(fraction: b.level, value: Format.percent(b.level),
                    title: b.state == .charging ? "Charging" : (b.state == .discharging ? "Battery" : "Plugged in"),
                    stops: W.chargeStops)

    }

    private func small(_ b: BatteryStats) -> some View {
        VStack(spacing: 2) {
            gauge(b).padding(.horizontal, 8)
            Text(powerLine(b)).font(.system(size: 11, weight: .semibold).monospacedDigit()).lineLimit(1)
            Text(batteryState(b)).font(.system(size: 9)).foregroundStyle(W.secondary).lineLimit(1)
        }
    }

    private func medium(_ b: BatteryStats) -> some View {
        HStack(spacing: 10) {
            VStack(spacing: 2) {
                gauge(b)
                Text(batteryState(b)).font(.system(size: 10)).foregroundStyle(W.secondary).lineLimit(1)
            }
            .frame(width: 118)
            VStack(spacing: 5) {
                HStack(spacing: 5) {
                    if b.state == .discharging {
                        WidgetTile(icon: "bolt", title: "Battery draw", value: b.drawWatts.map { Format.watts($0) } ?? "–")
                    } else {
                        WidgetTile(icon: "bolt.fill", title: "Into battery",
                                   value: s.charger?.chargingWatts.map { Format.watts($0) } ?? "–", tint: W.accent)
                    }
                    WidgetTile(icon: "desktopcomputer", title: "System", value: s.power?.systemWatts.map { Format.watts($0) } ?? "–")
                }
                HStack(spacing: 5) {
                    if let c = s.charger, c.connected {
                        WidgetTile(icon: "powerplug", title: "USB-C in", value: (c.inputWatts ?? c.watts).map { Format.watts($0) } ?? "–",
                                   detail: c.watts.map { "\(Int($0)) W adapter" })
                    } else {
                        WidgetTile(icon: "clock", title: "Time left", value: Format.longMinutes(b.minutesRemaining) ?? "–")
                    }
                    WidgetTile(icon: "heart", title: "Health", value: b.health.map { Format.percent($0) } ?? "–",
                               detail: b.cycleCount.map { "\($0) cycles" })
                }
                WidgetFooter(entry: entry)
            }
        }
    }

    private func powerLine(_ b: BatteryStats) -> String {
        switch b.state {
        case .discharging: b.drawWatts.map { "Using \(Format.watts($0))" } ?? "On battery"
        case .charging: s.charger?.chargingWatts.map { "+\(Format.watts($0)) in" } ?? "Charging"
        case .acNotCharging: s.power?.systemWatts.map { "System \(Format.watts($0))" } ?? "Plugged in"
        }
    }

    private var desktop: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Power", systemImage: "bolt").font(.system(size: 12, weight: .bold)).foregroundStyle(W.accent)
            Text(s.power?.systemWatts.map { Format.watts($0) } ?? "–")
                .font(.system(size: 32, weight: .bold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText(value: s.power?.systemWatts ?? 0))
            Text("Whole-Mac power use").font(.system(size: 10)).foregroundStyle(W.secondary)
            WidgetSparkline(points: entry.history, value: \.watts)
            WidgetFooter(entry: entry)
        }
    }
}



// MARK: - Custom widget

/// Draws a `WidgetPreset`: rows of blocks, each chart on its own row.
struct CustomWidgetView: View {
    let entry: WidgetData
    let preset: WidgetPreset
    private var s: Snapshot { entry.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if preset.size != .small {
                HStack {
                    Text(preset.name).font(.system(size: 11, weight: .bold)).foregroundStyle(W.accent).lineLimit(1)
                    Spacer()
                    WidgetFooter(entry: entry)
                }
            }
            ForEach(Array(preset.rows.enumerated()), id: \.offset) { _, row in
                // Blocks share the row's width, so a short row stretches instead of leaving a gap.
                HStack(spacing: 6) {
                    ForEach(row) { slot in block(slot) }
                }
                .frame(maxHeight: .infinity)
            }
            if preset.size == .small { WidgetFooter(entry: entry) }
        }
        .environment(\.compactWidgetTiles, preset.size == .small)
    }

    @ViewBuilder
    private func block(_ slot: WidgetSlot) -> some View {
        let fan = s.thermal?.fans.max { $0.rpm < $1.rpm }
        switch slot {
        case .cpuGauge:
            WidgetGauge(fraction: s.cpu?.totalLoad, value: s.cpu.map { Format.percent($0.totalLoad) } ?? "–", title: "CPU")
        case .gpuGauge:
            WidgetGauge(fraction: s.gpu?.utilization, value: s.gpu.map { Format.percent($0.utilization) } ?? "–", title: "GPU")
        case .memoryGauge:
            WidgetGauge(fraction: s.memory?.usedFraction, value: s.memory.map { Format.percent($0.usedFraction) } ?? "–", title: "Memory")
        case .batteryGauge:
            WidgetGauge(fraction: s.battery?.level, value: s.battery.map { Format.percent($0.level) } ?? "–",
                        title: s.battery?.state == .charging ? "Charging" : "Battery", stops: W.chargeStops)
        case .cpuTemp: tempTile("CPU", "thermometer.medium", s.thermal?.cpuCelsius)
        case .gpuTemp: tempTile("GPU", "rectangle.3.group", s.thermal?.gpuCelsius)
        case .ssdTemp: tempTile("SSD", "internaldrive", s.thermal?.ssdCelsius)
        case .batteryTemp: tempTile("Battery", "thermometer.low", s.thermal?.batteryCelsius)
        case .fan:
            WidgetTile(icon: "fan", title: "Fan", value: fan.map { $0.rpm < 1 ? "Off" : W.rpm($0.rpm) } ?? "None",
                       detail: fan == nil ? "Fanless" : fan.flatMap { f in f.maxRPM.map { "\(Format.percent(min(f.rpm / max($0, 1), 1))) of max" } })
        case .battery:
            WidgetTile(icon: "battery.75percent", title: "Battery", value: s.battery.map { Format.percent($0.level) } ?? "–",
                       tint: s.battery.map { W.color(W.chargeStops, at: $0.level) } ?? .white, detail: s.battery.map(batteryState))
        case .batteryDraw:
            WidgetTile(icon: "bolt", title: "Battery draw",
                       value: s.battery?.state == .discharging ? (s.battery?.drawWatts.map { Format.watts($0) } ?? "–") : "On power")
        case .chargingPower:
            WidgetTile(icon: "bolt.fill", title: "Into battery",
                       value: s.battery?.state == .charging ? (s.charger?.chargingWatts.map { Format.watts($0) } ?? "–") : "Not charging",
                       tint: W.accent)
        case .usbInput:
            WidgetTile(icon: "powerplug", title: "USB-C in",
                       value: s.charger?.connected == true ? ((s.charger?.inputWatts ?? s.charger?.watts).map { Format.watts($0) } ?? "–") : "Unplugged",
                       detail: s.charger?.watts.map { "\(Int($0)) W adapter" })
        case .systemPower:
            WidgetTile(icon: "desktopcomputer", title: "System", value: s.power?.systemWatts.map { Format.watts($0) } ?? "–")
        case .health:
            WidgetTile(icon: "heart", title: "Health", value: s.battery?.health.map { Format.percent($0) } ?? "–",
                       detail: s.battery?.cycleCount.map { "\($0) cycles" })
        case .network:
            // Short title and no arrow in the value, so it fits a quarter of a small widget.
            WidgetTile(icon: "arrow.down", title: "Download",
                       value: s.network?.downloadBytesPerSecond.map { Format.rate(bytesPerSecond: $0) } ?? "–",
                       detail: s.network?.uploadBytesPerSecond.map { "↑ " + Format.rate(bytesPerSecond: $0) })
        case .cpuChart: chart("CPU", \.cpu, domain: 0...1)
        case .tempChart: chart("CPU temperature", \.celsius, color: s.thermal?.cpuCelsius.map(W.heat) ?? W.accent)
        case .powerChart: chart("System power", \.watts)
        }
    }

    private func tempTile(_ name: String, _ icon: String, _ c: Double?) -> some View {
        WidgetTile(icon: icon, title: name, value: c.map { Format.temperature($0) } ?? "–", tint: c.map(W.heat) ?? .white)
    }

    private func chart(_ title: String, _ value: KeyPath<WidgetPoint, Double?>, domain: ClosedRange<Double>? = nil,
                       color: Color = W.accent) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("\(title) · 10 min").font(.system(size: 9, weight: .semibold)).foregroundStyle(W.secondary)
            WidgetSparkline(points: entry.history, value: value, domain: domain, color: color)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(W.tile, in: RoundedRectangle(cornerRadius: 10))
    }
}
