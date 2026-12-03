import Charts
import SwiftUI
import StatslyCore

/// Dashboard "Battery" page: status and estimate, health trend, energy by app, charger.
struct BatteryPageView: View {
    let battery: BatteryStats
    var lowPowerMode = false
    var processes: [ProcessUsage] = []
    /// Power per app from macOS energy accounting (preferred over CPU time).
    var appEnergy: [AppEnergy]? = nil
    /// Whole-Mac power (SMC), to put app power in context.
    var systemWatts: Double? = nil
    /// Time of the current reading.
    var now: Date = .now
    /// Level about once a minute over the last day.
    var chargeLog = ChargeLog()
    var charger: ChargerInfo? = nil
    var model: String? = nil
    /// Long-term records (nil in previews without them).
    var energyToday: EnergyDay? = nil
    var loadEnergyDays: (Int) -> [EnergyDay] = { _ in [] }
    var healthHistory: HealthHistory? = nil
    /// Which days Statsly ran, for the forecast's charging habits.
    var dayLog = DayLog()

    @AppStorage(Pref.batteryHealth) private var showHealth = true
    @AppStorage(Pref.chargingStatus) private var showCharging = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                statusCard
                    .layoutPriority(1)
                if showHealth {
                    HealthTrendCard(history: healthHistory ?? HealthHistory(), current: battery.health, cycles: battery.cycleCount)
                        .frame(minWidth: 380, idealWidth: 400, maxWidth: 440)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if showHealth {
                BatteryForecastCard(history: healthHistory ?? HealthHistory(), dayLog: dayLog, cycles: battery.cycleCount, now: now)
            }
            AppEnergyCard(live: appEnergy, processes: processes, systemWatts: systemWatts,
                          today: energyToday, loadDays: loadEnergyDays)
            if showCharging {
                ChargerCard(charger: charger, level: battery.level, model: model)
            }
        }
    }

    // MARK: Status card

    private var statusCard: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Battery status").font(.title2.weight(.bold))
                HStack(alignment: .center, spacing: 26) {
                    BatteryGlyph(level: battery.level, charging: battery.state == .charging)
                        .frame(width: 150, height: 70)
                    Text(Format.percent(battery.level))
                        .font(.system(size: 72, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                HStack(spacing: 12) {
                    Text(battery.stateText).font(.title3).foregroundStyle(.white.opacity(0.85))
                    if lowPowerMode {
                        Rectangle().fill(Theme.border).frame(width: 1, height: 22)
                        StatusPill(text: "Low Power Mode ON", systemImage: "leaf")
                    }
                }
                estimateBox
                HStack(spacing: 10) {
                    batteryPowerTile
                    tile("System use", systemWatts.map { Format.watts($0) } ?? "–", "Mac consumption")
                    adapterTile
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Charge history").font(.headline)
                    ChargeHistoryChart(log: chargeLog, now: now, current: battery)
                        .frame(height: 120)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    // MARK: Estimate

    private var estimateBox: some View {
        HStack(spacing: 16) {
            Image(systemName: battery.state == .discharging ? "clock" : "bolt.badge.clock")
                .font(.system(size: 30))
                .foregroundStyle(Theme.accent)
                .frame(width: 44)
            Rectangle().fill(Theme.border).frame(width: 1, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text("Estimate").font(.callout).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 10) {
                    Text(headline)
                        .font(.system(size: 24, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    if measuring {
                        ProgressView().controlSize(.small)
                    }
                }
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            if let source {
                Rectangle().fill(Theme.border).frame(width: 1, height: 52)
                Text(source)
                    .font(.caption.italic())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 128, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
        .accessibilityElement(children: .combine)
    }

    private var headline: String {
        switch battery.state {
        case .discharging:
            if let mins = Format.longMinutes(battery.minutesRemaining) {
                return "About \(mins) remaining"
            }
            return "Calculating time remaining…"
        case .charging:
            if let full = Format.longMinutes(battery.minutesToFull) { return "About \(full) to full" }
            if let to80 = Format.longMinutes(minutesTo80) { return "About \(to80) to 80%" }
            return "Measuring charge rate…"
        case .acNotCharging:
            return battery.level >= 0.99 ? "Fully charged" : "Connected to power"
        }
    }

    /// Live figure from the charging current first, then the recorded charging history.
    private var minutesTo80: Int? {
        guard battery.level < 0.8 else { return nil }
        return battery.minutesTo80 ?? chargeLog.minutesToReach(0.8, now: now)
    }

    /// True while charging with no time estimate yet (just after plugging in).
    private var measuring: Bool {
        battery.state == .charging && battery.minutesToFull == nil && minutesTo80 == nil
    }

    /// Second line: time to 80% while charging, Statsly's "at current draw" figure on battery.
    private var detail: String? {
        switch battery.state {
        case .charging:
            if measuring { return "Times to 80% and full appear within a minute or two." }
            if battery.level >= 0.8 { return "Above 80%, charging slows down to protect the battery." }
            guard battery.minutesToFull != nil, let to80 = Format.longMinutes(minutesTo80) else { return nil }
            return "About \(to80) to 80%"
        case .discharging:
            if battery.systemMinutesRemaining != nil {
                guard let own = Format.longMinutes(battery.estimatedMinutesRemaining) else { return nil }
                return "At the current draw: \(own)"
            }
            return battery.estimatedMinutesRemaining != nil ? "macOS is still calculating" : nil
        case .acNotCharging:
            return nil
        }
    }

    /// Where the headline comes from.
    private var source: String? {
        switch battery.state {
        case .charging:
            measuring ? "Waiting for the charging current to settle."
                : (battery.minutesToFull != nil ? "Full: from macOS. 80%: from the live charging current."
                   : "From the live charging current.")
        case .discharging:
            battery.systemMinutesRemaining != nil
                ? "From macOS, same as the menu bar battery."
                : (battery.estimatedMinutesRemaining != nil ? "Statsly's estimate from the last few minutes." : nil)
        case .acNotCharging:
            "Running on the adapter."
        }
    }

    // MARK: Tiles

    @ViewBuilder
    private var batteryPowerTile: some View {
        if battery.state == .charging {
            tile("Battery charging power",
                 charger?.chargingWatts.map { Format.watts($0) } ?? "–",
                 "Power going into the battery", highlighted: true)
        } else if battery.state == .discharging {
            tile("Battery draw", battery.drawWatts.map { Format.watts($0) } ?? "–",
                 "Power taken from the battery", highlighted: true)
        } else {
            tile("Battery power", "0 W", "Not charging", highlighted: true)
        }
    }

    @ViewBuilder
    private var adapterTile: some View {
        if let charger, charger.connected {
            let title = charger.watts.map { "Adapter · \(Int($0)) W" } ?? "Adapter"
            if let input = charger.inputWatts {
                tile(title, Format.watts(input), "Drawn from the charger")
            } else {
                tile("Adapter", charger.watts.map { "\(Int($0)) W" } ?? "–", "Maximum adapter output")
            }
        } else {
            tile("Adapter", "None", "Not plugged in")
        }
    }

    private func tile(_ title: String, _ value: String, _ caption: String, highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(value)
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(highlighted ? Theme.accentDim : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12)
            .strokeBorder(highlighted ? Theme.accent.opacity(0.8) : Theme.border, lineWidth: highlighted ? 1.5 : 1))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Charge history chart

/// Battery level over the last 12 hours, with gaps where Statsly wasn't running or the Mac slept.
struct ChargeHistoryChart: View {
    let log: ChargeLog
    let now: Date
    var current: BatteryStats? = nil

    private static let span: TimeInterval = 12 * 3600

    var body: some View {
        let start = now.addingTimeInterval(-Self.span)
        var segments = log.segments(since: start)
        if let current {
            let point = ChargeLog.Point(time: now, level: current.level, charging: current.state == .charging)
            if let last = segments.last?.last, now.timeIntervalSince(last.time) <= 5 * 60 {
                segments[segments.count - 1].append(point)
            } else {
                segments.append([point])
            }
        }
        let levels = segments.flatMap { $0 }.map { $0.level * 100 }
        let top = min(100, max(20, ((levels.max() ?? 0) + 5) / 10).rounded(.up) * 10)
        return Group {
            if levels.count >= 2 {
                Chart {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, run in
                        ForEach(run, id: \.time) { p in
                            AreaMark(x: .value("Time", p.time), y: .value("Level", p.level * 100),
                                     series: .value("Run", index))
                                .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.3), Theme.accent.opacity(0)],
                                                                startPoint: .top, endPoint: .bottom))
                            LineMark(x: .value("Time", p.time), y: .value("Level", p.level * 100),
                                     series: .value("Run", index))
                                .foregroundStyle(Theme.accent)
                                .lineStyle(StrokeStyle(lineWidth: 2))
                        }
                    }
                }
                .chartXScale(domain: start...now)
                .chartYScale(domain: 0...top)
                .chartXAxis {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisGridLine().foregroundStyle(Theme.border)
                        AxisValueLabel(format: .dateTime.hour()).foregroundStyle(Theme.secondaryText)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                        AxisGridLine().foregroundStyle(Theme.border)
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").foregroundStyle(Theme.secondaryText) }
                    }
                }
                .accessibilityLabel("Battery level over the last 12 hours")
            } else {
                Text("Statsly records the level once a minute; the chart fills in over time.")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.white.opacity(0.02), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}

/// Battery outline with a fill that follows the level: red when nearly empty, green when well charged.
/// While charging, the bolt fades in and out.
struct BatteryGlyph: View {
    let level: Double
    var charging = false

    /// 0–10% red, 10–20% orange, 20–40% yellow, 40–70% yellow-green, 70–100% green.
    static func color(for level: Double) -> Color {
        switch level {
        case ..<0.10: .red
        case ..<0.20: .orange
        case ..<0.40: .yellow
        case ..<0.70: Color(red: 0.62, green: 0.88, blue: 0.35)
        default: Theme.accent
        }
    }

    var body: some View {
        GeometryReader { geo in
            let nub = geo.size.width * 0.07
            let body = CGSize(width: geo.size.width - nub - 4, height: geo.size.height)
            let inset = body.height * 0.14
            HStack(spacing: 4) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: body.height * 0.28)
                        .strokeBorder(.white.opacity(0.9), lineWidth: body.height * 0.08)
                    RoundedRectangle(cornerRadius: body.height * 0.16)
                        .fill(Self.color(for: level))
                        .frame(width: max(body.height * 0.3, (body.width - inset * 2) * min(max(level, 0), 1)),
                               height: body.height - inset * 2)
                        .padding(.leading, inset)
                        .animation(.easeInOut(duration: 0.4), value: level)
                    if charging {
                        HeartbeatBolt(size: body.height * 0.5)
                            .frame(maxWidth: .infinity)
                    }
                }
                .frame(width: body.width, height: body.height)
                RoundedRectangle(cornerRadius: nub * 0.5)
                    .fill(.white.opacity(0.9))
                    .frame(width: nub, height: body.height * 0.36)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Lightning bolt that slowly fades out and back in while charging. Only opacity animates.
private struct HeartbeatBolt: View {
    let size: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false

    var body: some View {
        Image(systemName: "bolt.fill")
            .font(.system(size: size))
            .foregroundStyle(.white)
            .opacity(dim ? 0.25 : 1)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { dim = true }
            }
    }
}

// MARK: - Samples

enum BatterySamples {
    /// A day of readings: discharging through the afternoon, then charging.
    static func chargeLog(now: Date = .now, charging: Bool = true) -> ChargeLog {
        var log = ChargeLog()
        let start = now.addingTimeInterval(-12 * 3600)
        var level = 0.62
        for minute in stride(from: 0, through: 12 * 60, by: 2) {
            let t = start.addingTimeInterval(Double(minute) * 60)
            if minute > 300 && minute < 360 { continue } // asleep
            let isCharging = charging && minute > 11 * 60
            level += isCharging ? 0.012 : -0.0015
            log.record(.init(time: t, level: min(max(level, 0.05), 1), charging: isCharging))
        }
        return log
    }

    static let charger = ChargerInfo(connected: true, watts: 70, name: "70W USB-C Power Adapter",
                                     manufacturer: "Apple Inc.", voltageMV: 20_000, currentMA: 3_500,
                                     isCharging: true, chargingWatts: 33.5, inputWatts: 41.0,
                                     inputVoltageMV: 19_640, inputCurrentMA: 2_088)

    static let appEnergy = [
        AppEnergy(name: "Google Chrome", watts: 3.1), AppEnergy(name: "Xcode", watts: 1.4),
        AppEnergy(name: "WindowServer (display)", watts: 0.6), AppEnergy(name: "Music", watts: 0.2),
        AppEnergy(name: "Mail", watts: 0.1),
    ]
}

#Preview("Charging") {
    let now = Date.now
    var battery = Snapshot.charging.battery!
    battery.level = 0.58
    return ScrollView {
        BatteryPageView(battery: battery, lowPowerMode: true, appEnergy: BatterySamples.appEnergy, systemWatts: 7.8,
                        now: now, chargeLog: BatterySamples.chargeLog(now: now), charger: BatterySamples.charger,
                        model: "MacBook Pro", energyToday: BatteryHistorySamples.energyDay(),
                        healthHistory: HealthHistory())
            .padding(28)
    }
    .frame(width: 1010, height: 1300)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}

#Preview("On battery") {
    ScrollView {
        BatteryPageView(battery: Snapshot.lowBattery.battery!, appEnergy: BatterySamples.appEnergy, systemWatts: 11.2,
                        chargeLog: BatterySamples.chargeLog(charging: false), charger: ChargerInfo(connected: false),
                        healthHistory: BatteryHistorySamples.health())
            .padding(28)
    }
    .frame(width: 1010, height: 1300)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}
