import Charts
import SwiftUI
import StatslyCore

/// Battery page: where health and cycles are heading, and the last 7 days of charging habits.
/// Days Statsly wasn't running are marked "not running" rather than counted as zero.
struct BatteryForecastCard: View {
    let history: HealthHistory
    /// Which days Statsly ran (from the daily log).
    let dayLog: DayLog
    var cycles: Int?
    var now: Date = .now

    private struct HabitDay: Identifiable {
        var id: String { key }
        let key: String
        let date: Date
        let recorded: Bool
        let hoursAtFull: Double
        let minutesHot: Double
    }

    private var habitDays: [HabitDay] {
        let cal = Calendar.current
        return (0..<7).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: cal.startOfDay(for: now)) else { return nil }
            let key = EnergyDay.key(for: date)
            let h = history.habits[key]
            let recorded = (dayLog.days[key]?.monitoredSeconds ?? 0) >= 60 || h != nil
            return HabitDay(key: key, date: date, recorded: recorded,
                            hoursAtFull: (h?.minutesAtFull ?? 0) / 60, minutesHot: h?.minutesChargingHot ?? 0)
        }
    }

    var body: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Label("Battery forecast", systemImage: "chart.line.downtrend.xyaxis").font(.title2.weight(.bold))
                    Spacer()
                }
                HStack(alignment: .top, spacing: 14) {
                    forecastTile(icon: "heart", title: "Health reaches 80%", value: healthForecast.value, detail: healthForecast.detail)
                    forecastTile(icon: "arrow.triangle.2.circlepath", title: "1,000 cycles", value: cycleForecast.value, detail: cycleForecast.detail)
                }
                capacityChart
                    .frame(height: 170)
                Rectangle().fill(Theme.border).frame(height: 1)
                habitsSection
            }
        }
    }

    // MARK: Forecasts

    private var healthForecast: (value: String, detail: String) {
        guard let p = history.projection() else {
            let days = history.records.count
            return ("Learning", days == 0
                    ? "Statsly records battery health once a day while it runs."
                    : "Needs about two weeks of daily readings (\(days) so far).")
        }
        let perYear = p.perYear * 100
        guard let date = p.reachesThreshold else {
            return ("Not soon", perYear > -0.5 ? "Health is holding steady." : "Wearing slowly; no 80% date in sight.")
        }
        return (date.formatted(.dateTime.month(.abbreviated).year()),
                "Losing about \(String(format: "%.1f", abs(perYear))) points a year at the current pace. 80% is Apple's service level.")
    }

    private var cycleForecast: (value: String, detail: String) {
        let current = cycles ?? history.records.last(where: { $0.cycleCount != nil })?.cycleCount
        guard let perWeek = history.cyclesPerWeek() else {
            return (current.map { "\($0) now" } ?? "–", "The pace appears after a week of readings.")
        }
        guard let date = history.reachesCycles(1_000, now: now) else {
            return ((current ?? 0) >= 1_000 ? "Reached" : "–", String(format: "About %.1f cycles a week.", perWeek))
        }
        return (date.formatted(.dateTime.month(.abbreviated).year()),
                String(format: "About %.1f cycles a week. Apple rates the battery for 1,000.", perWeek))
    }

    private func forecastTile(icon: String, title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.callout).foregroundStyle(Theme.secondaryText)
            Text(value).font(.system(size: 28, weight: .bold, design: .rounded))
            Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }

    // MARK: Capacity chart with projection

    private struct Point: Identifiable {
        var id: Date { date }
        let date: Date
        let capacity: Double
        let projected: Bool
    }

    private var points: [Point] {
        let recorded = history.records.compactMap { r in
            HealthHistory.date(r.day, calendar: .current).map { Point(date: $0, capacity: r.maximumCapacity * 100, projected: false) }
        }
        guard let last = recorded.last, let p = history.projection(), p.perYear < 0 else { return recorded }
        // Dashed line from today's reading to 80% (or 3 years ahead, whichever comes first).
        let horizon = min(p.reachesThreshold ?? .distantFuture, last.date.addingTimeInterval(3 * 365 * 86_400))
        let years = horizon.timeIntervalSince(last.date) / (365 * 86_400)
        let end = Point(date: horizon, capacity: max(last.capacity + p.perYear * 100 * years, 75), projected: true)
        return recorded + [Point(date: last.date, capacity: last.capacity, projected: true), end]
    }

    @ViewBuilder
    private var capacityChart: some View {
        let pts = points
        if pts.filter({ !$0.projected }).count >= 2 {
            Chart {
                ForEach(pts.filter { !$0.projected }) { p in
                    LineMark(x: .value("Day", p.date), y: .value("Capacity", p.capacity), series: .value("Line", "Recorded"))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
                ForEach(pts.filter(\.projected)) { p in
                    LineMark(x: .value("Day", p.date), y: .value("Capacity", p.capacity), series: .value("Line", "Forecast"))
                        .foregroundStyle(Theme.accent.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                }
                RuleMark(y: .value("Service level", 80))
                    .foregroundStyle(GaugeColorScale.orange.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .top, alignment: .trailing) {
                        Text("80%").font(.caption2).foregroundStyle(GaugeColorScale.orange)
                    }
            }
            .chartYScale(domain: .automatic(includesZero: false))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.month(.abbreviated).year(.twoDigits)).foregroundStyle(Theme.secondaryText)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").foregroundStyle(Theme.secondaryText) }
                }
            }
            .accessibilityLabel("Battery capacity, recorded and forecast")
        } else {
            Text("The capacity trend and forecast appear after a few days of readings.")
                .font(.callout.italic())
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    // MARK: Charging habits

    private var habitsSection: some View {
        let days = habitDays
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Charging habits · last 7 days").font(.title3.weight(.bold))
                Spacer()
                HStack(spacing: 12) {
                    legend(Theme.accent, "At 100% on power")
                    legend(GaugeColorScale.orange, "Charging while hot")
                }
                .font(.caption)
            }
            Chart(days) { d in
                let label = d.date.formatted(.dateTime.weekday(.abbreviated))
                if d.recorded {
                    BarMark(x: .value("Day", label), y: .value("Hours", d.hoursAtFull))
                        .foregroundStyle(Theme.accent.gradient)
                        .position(by: .value("Kind", "Full"))
                        .cornerRadius(4)
                    BarMark(x: .value("Day", label), y: .value("Hours", d.minutesHot / 60))
                        .foregroundStyle(GaugeColorScale.orange.gradient)
                        .position(by: .value("Kind", "Hot"))
                        .cornerRadius(4)
                } else {
                    BarMark(x: .value("Day", label), y: .value("Hours", 0))
                        .annotation(position: .top) {
                            Text("Not running").font(.caption2).foregroundStyle(Theme.tertiaryText)
                        }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel { Text("\(v.as(Double.self).map { String(format: "%.0f h", $0) } ?? "")").foregroundStyle(Theme.secondaryText) }
                }
            }
            .chartXAxis { AxisMarks { _ in AxisValueLabel().foregroundStyle(Theme.secondaryText) } }
            .frame(height: 140)
            let tips = history.tips()
            if tips.isEmpty {
                Label(days.contains(where: \.recorded) ? "Charging habits look healthy." : "Statsly wasn't running this week, so no habits were recorded.",
                      systemImage: days.contains(where: \.recorded) ? "checkmark.seal" : "moon.zzz")
                    .font(.callout)
                    .foregroundStyle(days.contains(where: \.recorded) ? Theme.accent : Theme.secondaryText)
            } else {
                ForEach(tips, id: \.self) { tip in
                    Label(tip, systemImage: "lightbulb")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(text).foregroundStyle(Theme.secondaryText)
        }
    }
}
