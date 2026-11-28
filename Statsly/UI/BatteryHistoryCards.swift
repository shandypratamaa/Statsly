import Charts
import SwiftUI
import StatslyCore

// MARK: - Charger

/// Adapter wattage, charging speed verdict and live charging figures.
struct ChargerCard: View {
    let charger: ChargerInfo?
    var level: Double?
    var model: String?

    var body: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label("Charger", systemImage: "powerplug").font(.title2.weight(.bold))
                    Spacer()
                    if charger?.connected == true {
                        StatusPill(text: charger?.isCharging == true ? "Charging" : "Connected",
                                   systemImage: "bolt.fill")
                    }
                }
                if let charger, charger.connected {
                    HStack(alignment: .center, spacing: 28) {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center, spacing: 18) {
                                Text(charger.watts.map { "\(Int($0)) W" } ?? "Adapter")
                                    .font(.system(size: 48, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                if let name = adapterName(charger) {
                                    Rectangle().fill(Theme.border).frame(width: 1, height: 30)
                                    Text(name)
                                        .font(.title3)
                                        .foregroundStyle(.white.opacity(0.85))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                }
                            }
                            let verdict = charger.verdict(model: model, level: level)
                            Label(verdict.text, systemImage: verdict.severity == .info ? "checkmark.circle" : "exclamationmark.triangle")
                                .font(.headline)
                                .foregroundStyle(verdict.severity == .info ? Theme.accent : .orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Rectangle().fill(Theme.border).frame(width: 1, height: 80)
                        Grid(alignment: .leading, horizontalSpacing: 28, verticalSpacing: 8) {
                            if let w = charger.inputWatts { row("Drawing now", Format.watts(w)) }
                            if let mV = charger.inputVoltageMV ?? charger.voltageMV {
                                row("Voltage", String(format: "%.1f V", Double(mV) / 1000))
                            }
                            if let mA = charger.inputCurrentMA ?? charger.currentMA {
                                row("Current", String(format: "%.2f A", Double(mA) / 1000))
                            }
                            if let w = charger.chargingWatts, charger.isCharging { row("Into battery", Format.watts(w)) }
                            if charger.isWireless == true { row("Type", "Wireless / MagSafe") }
                        }
                        .font(.title3)
                        .frame(width: 330, alignment: .leading)
                    }
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: "powerplug")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.tertiaryText)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("No charger connected").font(.title3.weight(.semibold))
                            Text("Plug in to see the adapter's wattage and whether your Mac is charging at full speed.")
                                .font(.callout)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
            }
        }
    }

    /// "Apple 70W USB-C Power Adapter"; skips the manufacturer when the name already says it.
    private func adapterName(_ c: ChargerInfo) -> String? {
        guard let name = c.name else { return c.manufacturer }
        guard let maker = c.manufacturer?.replacingOccurrences(of: " Inc.", with: ""),
              !name.localizedCaseInsensitiveContains(maker)
        else { return name }
        return "\(maker) \(name)"
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(Theme.secondaryText)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
    }
}

// MARK: - Battery health over time

struct HealthTrendCard: View {
    let history: HealthHistory
    var current: Double?
    var cycles: Int?

    private var points: [(date: Date, capacity: Double)] {
        history.records.compactMap { r in
            HealthHistory.date(r.day, calendar: .current).map { ($0, r.maximumCapacity * 100) }
        }
    }

    var body: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: "heart")
                            .font(.system(size: 30))
                            .foregroundStyle((current ?? 1) < 0.8 ? .orange : Theme.accent)
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Battery health").font(.callout).foregroundStyle(Theme.secondaryText)
                            Text(current.map { Format.percent($0) } ?? "n/a")
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                                .monospacedDigit()
                        }
                    }
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    Rectangle().fill(Theme.border).frame(width: 1, height: 52)
                    Spacer(minLength: 0)
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.accent)
                        (Text(cycles.map(String.init) ?? "–")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                         + Text(" cycles").font(.title3.weight(.semibold)))
                            .monospacedDigit()
                            .fixedSize()
                    }
                    .accessibilityElement(children: .combine)
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                Text("Capacity trend").font(.title3.weight(.bold))
                chart
                    .frame(height: 150)
                    .padding(12)
                    .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
                Text(summary)
                    .font(points.count >= 2 ? .callout : .callout.italic())
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(points.count >= 2 ? .leading : .center)
                    .frame(maxWidth: .infinity, alignment: points.count >= 2 ? .leading : .center)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(history.tips(), id: \.self) { tip in
                    Label(tip, systemImage: "lightbulb")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private var chart: some View {
        if points.count >= 2 {
            Chart(points, id: \.date) { p in
                LineMark(x: .value("Day", p.date), y: .value("Capacity", p.capacity))
                    .foregroundStyle(Theme.accent)
                    .interpolationMethod(.monotone)
                PointMark(x: .value("Day", p.date), y: .value("Capacity", p.capacity))
                    .foregroundStyle(Theme.accent)
                    .symbolSize(18)
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).day()).foregroundStyle(Theme.secondaryText)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel {
                        Text(String(format: "%.1f%%", v.as(Double.self) ?? 0)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .accessibilityLabel("Maximum capacity by day")
        } else {
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "chart.bar.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(.white.opacity(0.25))
                Line()
                    .stroke(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.white.opacity(0.15))
                    .frame(height: 1)
            }
            .accessibilityHidden(true)
        }
    }

    private var summary: String {
        let since = history.records.first.flatMap { HealthHistory.date($0.day, calendar: .current) }
        guard let p = history.projection() else {
            let start = (since ?? .now).formatted(.dateTime.month(.abbreviated).day())
            return "Daily tracking started \(start); trend builds over time."
        }
        let perYear = abs(p.perYear * 100)
        var text = perYear < 0.5
            ? "Holding steady."
            : "Losing about \(String(format: "%.1f", perYear)) points a year."
        if let date = p.reachesThreshold {
            text += " At this rate it reaches 80% (Apple's service level) around \(date.formatted(.dateTime.month(.wide).year()))."
        }
        return text
    }
}

private nonisolated struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

// MARK: - Energy by app

/// "What drained my battery?" — live watts per app, or watt-hours for today, yesterday or the last 7 days.
struct AppEnergyCard: View {
    /// Live per-app power from macOS (nil when unavailable).
    var live: [AppEnergy]?
    /// CPU-time fallback when macOS energy data isn't available.
    var processes: [ProcessUsage] = []
    var systemWatts: Double?
    /// nil when long-term records aren't available (previews).
    var today: EnergyDay?
    /// Loads the last N days (oldest first), including today.
    var loadDays: (Int) -> [EnergyDay] = { _ in [] }

    enum Range: String, CaseIterable, Identifiable {
        case now = "Now", today = "Today", yesterday = "Yesterday", week = "Last 7 days"
        var id: String { rawValue }
    }

    @State private var range: Range = .now
    @State private var batteryOnly = false
    @State private var loaded: [EnergyDay] = []

    private struct Row: Identifiable {
        var name: String
        var value: String
        var share: Double
        var id: String { name }
    }

    var body: some View {
        let (rows, subtitle, footnote) = content
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    Label("Energy use by app", systemImage: "chart.bar.xaxis").font(.title2.weight(.bold))
                    Spacer()
                    if range != .now {
                        Toggle("On battery only", isOn: $batteryOnly).toggleStyle(.checkbox)
                    }
                    Picker("Range", selection: $range) {
                        ForEach(availableRanges) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
                if let subtitle {
                    Text(subtitle).font(.title3).foregroundStyle(.white.opacity(0.75)).monospacedDigit()
                }
                if rows.isEmpty {
                    Text(range == .now || range == .today
                         ? "Collecting… Statsly adds up each app's energy while it runs."
                         : "No data for this period yet.")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 110)
                } else {
                    VStack(spacing: 10) {
                        ForEach(rows) { row in
                            HStack(spacing: 18) {
                                Text(row.name)
                                    .font(.title3)
                                    .lineLimit(1)
                                    .frame(width: 230, alignment: .leading)
                                GeometryReader { geo in
                                    Capsule().fill(.white.opacity(0.08))
                                        .overlay(alignment: .leading) {
                                            Capsule().fill(Theme.accent)
                                                .frame(width: max(10, geo.size.width * row.share))
                                        }
                                }
                                .frame(height: 12)
                                Text(row.value)
                                    .font(.title3)
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.75))
                                    .frame(width: 90, alignment: .trailing)
                                Text(Format.percent(row.share))
                                    .font(.title3.weight(.bold))
                                    .monospacedDigit()
                                    .frame(width: 60, alignment: .trailing)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                Text(footnote)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: range) {
            if range == .yesterday || range == .week { loaded = loadDays(7) }
        }
    }

    private var availableRanges: [Range] {
        today == nil ? [.now] : Range.allCases
    }

    private var content: (rows: [Row], subtitle: String?, footnote: String) {
        switch range {
        case .now:
            return liveContent
        case .today, .yesterday, .week:
            let day: EnergyDay = switch range {
            case .yesterday: loaded.count >= 2 ? loaded[loaded.count - 2] : EnergyDay(day: "")
            case .week: EnergyDay.combined(loaded.dropLast() + [today].compactMap { $0 })
            default: today ?? EnergyDay(day: "")
            }
            let ranked = day.ranked(batteryOnly: batteryOnly)
            let total = batteryOnly ? day.totalBatteryWh : day.totalWh
            var rows = ranked.prefix(5).map {
                Row(name: displayName($0.name), value: Self.wh($0.wh), share: total > 0 ? $0.wh / total : 0)
            }
            let rest = ranked.dropFirst(5).map(\.wh).reduce(0, +)
            if rest > 0 { rows.append(Row(name: "Other apps", value: Self.wh(rest), share: rest / total)) }
            let period = switch range {
            case .yesterday: "yesterday"
            case .week: "in the last 7 days"
            default: "today"
            }
            let subtitle = total > 0 ? "Apps: \(Self.wh(total)) \(period)\(batteryOnly ? " on battery" : "")" : nil
            return (rows, subtitle,
                    "Measured by macOS (each app includes its helpers), added up while Statsly runs. Percentages are each app's share of app energy. Stored on this Mac for 30 days.")
        }
    }

    private var liveContent: (rows: [Row], subtitle: String?, footnote: String) {
        if let live {
            let shares = DrainAttribution.shares(energy: live, limit: 4)
            if !shares.isEmpty {
                let appWatts = shares.compactMap(\.watts).reduce(0, +)
                let rows = shares.map {
                    Row(name: displayName($0.name), value: $0.watts.map { Format.watts($0) } ?? "", share: $0.share)
                }
                let subtitle = "Apps: \(Format.watts(appWatts))" + (systemWatts.map { " of \(Format.watts($0)) total" } ?? "")
                return (rows, subtitle,
                        "App-level energy is an estimate from macOS, averaged over the last few seconds. Percentages are each app's share of app energy. The display and other hardware use the remaining power.")
            }
        }
        let (shares, _) = DrainAttribution.shares(processes, limit: 4)
        let rows = shares.map { Row(name: displayName($0.name), value: "", share: $0.share) }
        return (rows, nil, "macOS energy data isn't available, so this uses CPU time, a rough signal. The display and system processes also use power.")
    }

    private func displayName(_ name: String) -> String {
        name == "Web pages (WebKit)" ? "Web pages" : name
    }

    private static func wh(_ value: Double) -> String {
        String(format: value >= 10 ? "%.1f Wh" : "%.2f Wh", value)
    }
}

// MARK: - Previews

private func sampleEnergyDay() -> EnergyDay {
    var day = EnergyDay(day: EnergyDay.key(for: .now))
    let apps = [("Google Chrome", 4.0), ("Xcode", 2.5), ("Web pages (WebKit)", 1.6), ("Music", 0.4),
                ("WindowServer (display)", 0.9), ("Mail", 0.2)]
    for hour in 8..<18 {
        day.add(apps.map { AppEnergy(name: $0.0, watts: $0.1 * (0.6 + 0.08 * Double(hour % 5))) },
                seconds: 3600, onBattery: hour >= 13, hour: hour)
    }
    return day
}

private func sampleHealth() -> HealthHistory {
    var h = HealthHistory()
    let calendar = Calendar.current
    for i in 0..<10 {
        let date = calendar.date(byAdding: .day, value: -90 + i * 10, to: .now)!
        h.record(day: EnergyDay.key(for: date), maximumCapacity: 0.915 - Double(i) * 0.0015, cycleCount: 300 + i * 4)
    }
    h.addHabits(day: EnergyDay.key(for: .now), seconds: 5 * 3600, atFullOnPower: true, chargingHot: false)
    return h
}

#Preview("Battery history cards") {
    ScrollView {
        VStack(spacing: 18) {
            HealthTrendCard(history: sampleHealth(), current: 0.90, cycles: 338)
                .frame(width: 420)
            ChargerCard(charger: BatterySamples.charger, level: 0.42, model: "MacBook Pro")
            AppEnergyCard(live: BatterySamples.appEnergy, systemWatts: 7.8,
                          today: sampleEnergyDay(), loadDays: { _ in [sampleEnergyDay()] })
        }
        .padding(28)
    }
    .frame(width: 1010, height: 760)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}

#Preview("Not connected, no history") {
    VStack(alignment: .leading, spacing: 18) {
        HealthTrendCard(history: HealthHistory(), current: 0.9, cycles: 338)
            .frame(width: 420)
        ChargerCard(charger: ChargerInfo(connected: false))
    }
    .padding(28)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}

/// Exposed for screenshots.
enum BatteryHistorySamples {
    static func energyDay() -> EnergyDay { sampleEnergyDay() }
    static func health() -> HealthHistory { sampleHealth() }
}
