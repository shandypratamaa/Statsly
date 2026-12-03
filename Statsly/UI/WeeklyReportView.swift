import Charts
import SwiftUI
import StatslyCore

/// Health › Weekly report: Monday to Sunday at a glance. Days Statsly wasn't running are shown
/// as such ("nothing recorded"), never as zero.
struct WeeklyReportView: View {
    let log: DayLog
    let energy: ([String]) -> [String: EnergyDay]
    let health: HealthHistory
    var now: Date = .now
    var onShare: ((WeeklyReport) -> Void)? = nil

    /// 0 = this week, 1 = last week, …
    @State private var weeksBack = 0
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private var report: WeeklyReport {
        let thisWeek = WeeklyReport.weekStart(containing: now)
        let start = Calendar.current.date(byAdding: .day, value: -7 * weeksBack, to: thisWeek) ?? thisWeek
        let keys = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }.map { EnergyDay.key(for: $0) }
        return WeeklyReport.build(weekStarting: start, log: log, energy: energy(keys), health: health, now: now)
    }

    var body: some View {
        let r = report
        VStack(alignment: .leading, spacing: 18) {
            header(r)
            if r.isEmpty {
                DashCard(padding: 28) {
                    VStack(spacing: 10) {
                        Image(systemName: "moon.zzz").font(.system(size: 34)).foregroundStyle(Theme.secondaryText)
                        Text("Nothing recorded this week").font(.title3.weight(.bold))
                        Text(r.days.allSatisfy(\.isFuture)
                             ? "This week hasn't started yet."
                             : "Statsly wasn't running on any day of this week, so there's nothing to report. Keep Statsly open (it can run in the menu bar) to fill in the week.")
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                }
            } else {
                highlights(r)
                peakChart(r)
            }
            dayList(r)
        }
    }

    // MARK: Header

    private func header(_ r: WeeklyReport) -> some View {
        DashCard(padding: 20) {
            HStack(spacing: 16) {
                Image(systemName: "calendar")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 54, height: 54)
                    .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text(weeksBack == 0 ? "This week" : weeksBack == 1 ? "Last week" : "\(weeksBack) weeks ago")
                        .font(.title2.weight(.bold))
                    Text("\(r.start.formatted(.dateTime.month(.abbreviated).day())) – \(r.end.formatted(.dateTime.month(.abbreviated).day().year())) · recorded on \(r.recordedDays.count) of \(r.days.filter { !$0.isFuture }.count) days · \(hours(r.monitoredHours)) monitored")
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                if let onShare, !r.isEmpty {
                    Button { onShare(r) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                }
                HStack(spacing: 6) {
                    Button { withAnimation(.snappy) { weeksBack += 1 } } label: { Image(systemName: "chevron.left") }
                        .help("Previous week")
                        .disabled(weeksBack >= 52)
                    Button { withAnimation(.snappy) { weeksBack -= 1 } } label: { Image(systemName: "chevron.right") }
                        .help("Next week")
                        .disabled(weeksBack == 0)
                }
                .controlSize(.large)
            }
        }
    }

    // MARK: Highlights

    private func highlights(_ r: WeeklyReport) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 14)], spacing: 14) {
            if let hot = r.hottestDay {
                tile("flame", "Hottest day", hot.day.date.formatted(.dateTime.weekday(.wide)),
                     "Peak \(Format.temperature(hot.celsius, unit: unit))\(hot.at.map { " at \($0.formatted(date: .omitted, time: .shortened))" } ?? "")",
                     tint: GaugeColorScale.heat.color(at: (hot.celsius - 30) / 80))
            }
            if let app = r.heatApp {
                tile("thermometer.sun", app.whileHot ? "Behind the heat" : "Busiest app", app.name,
                     app.whileHot ? "\(Format.percent(app.share)) of CPU use while the Mac was hot" : "\(Format.percent(app.share)) of CPU use; the Mac never got hot")
            }
            if let drain = r.drainApp, drain.wh > 0.05 {
                tile("battery.25percent", "Most battery drain", drain.name,
                     "\(String(format: "%.1f", drain.wh)) Wh of \(String(format: "%.1f", r.batteryWh)) Wh on battery")
            }
            if let cycles = r.cyclesUsed {
                tile("arrow.triangle.2.circlepath", "Battery cycles", cycles == 1 ? "1 cycle" : "\(cycles) cycles",
                     cycles == 0 ? "Less than one full cycle used" : "Used this week")
            }
            if let growth = r.storageGrowth {
                tile("internaldrive", "Storage", growth >= 0 ? "+\(Format.storageBytes(UInt64(growth)))" : "−\(Format.storageBytes(UInt64(-growth)))",
                     growth >= 0 ? "More space used than at the start of the week" : "Space freed since the start of the week")
            }
            if let full = r.hoursAtFull {
                tile("powerplug", "At 100% on power", hours(full) + " a day",
                     full >= 4 ? "Long stretches at full charge wear the battery" : "Looks healthy")
            }
        }
    }

    private func tile(_ icon: String, _ title: String, _ value: String, _ detail: String, tint: Color = .white) -> some View {
        DashCard(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon).font(.callout).foregroundStyle(Theme.secondaryText)
                Text(value).font(.title2.weight(.bold)).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.7)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        }
    }

    // MARK: Chart

    private func peakChart(_ r: WeeklyReport) -> some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Peak CPU temperature by day").font(.title3.weight(.bold))
                Chart(r.days) { d in
                    let label = d.date.formatted(.dateTime.weekday(.abbreviated))
                    if let t = d.record?.maxCPUCelsius, d.wasRecorded {
                        BarMark(x: .value("Day", label), y: .value("°C", t))
                            .foregroundStyle(GaugeColorScale.heat.color(at: (t - 30) / 80).gradient)
                            .cornerRadius(6)
                            .annotation(position: .top) {
                                Text(Format.temperature(t, unit: unit)).font(.caption2.weight(.semibold)).foregroundStyle(Theme.secondaryText)
                            }
                    } else {
                        BarMark(x: .value("Day", label), y: .value("°C", 0))
                            .annotation(position: .top) {
                                Text(d.isFuture ? "" : "Not running").font(.caption2).foregroundStyle(Theme.tertiaryText)
                            }
                    }
                }
                .chartYScale(domain: 0...110)
                .chartYAxis {
                    AxisMarks(values: [0, 40, 70, 100]) { v in
                        AxisGridLine().foregroundStyle(Theme.border)
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)°").foregroundStyle(Theme.secondaryText) }
                    }
                }
                .chartXAxis {
                    AxisMarks { _ in AxisValueLabel().foregroundStyle(Theme.secondaryText) }
                }
                .frame(height: 200)
            }
        }
    }

    // MARK: Days

    private func dayList(_ r: WeeklyReport) -> some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Day by day").font(.title3.weight(.bold)).padding(.bottom, 10)
                ForEach(r.days) { d in
                    dayRow(d)
                    if d.id != r.days.last?.id { Divider().overlay(Theme.border) }
                }
            }
        }
    }

    private func dayRow(_ d: WeeklyReport.Day) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 1) {
                Text(d.date.formatted(.dateTime.weekday(.wide))).font(.body.weight(.semibold))
                Text(d.date.formatted(.dateTime.month(.abbreviated).day())).font(.caption).foregroundStyle(Theme.secondaryText)
            }
            .frame(width: 110, alignment: .leading)
            if d.isFuture {
                Text("Upcoming").foregroundStyle(Theme.tertiaryText)
                Spacer()
            } else if let rec = d.record, d.wasRecorded {
                stat("Monitored", hours(rec.monitoredSeconds / 3600))
                stat("Avg CPU temp", rec.averageCPUCelsius.map { Format.temperature($0, unit: unit) } ?? "–")
                stat("Peak", rec.maxCPUCelsius.map { Format.temperature($0, unit: unit) } ?? "–")
                stat("Avg load", rec.averageLoad.map { Format.percent($0) } ?? "–")
                stat("Hot (85°+)", minutes(rec.hotSeconds))
                stat("Battery used", d.energy.map { String(format: "%.1f Wh", $0.totalBatteryWh) } ?? "–")
                Spacer(minLength: 0)
            } else {
                Label("Statsly wasn't running — nothing recorded", systemImage: "moon.zzz")
                    .foregroundStyle(Theme.tertiaryText)
                Spacer()
            }
        }
        .padding(.vertical, 10)
        .opacity(d.isFuture ? 0.5 : 1)
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
            Text(value).font(.callout.weight(.semibold)).monospacedDigit()
        }
        .frame(minWidth: 92, alignment: .leading)
    }

    private func hours(_ h: Double) -> String {
        h < 1 ? "\(Int((h * 60).rounded())) min" : String(format: "%.1f h", h)
    }

    private func minutes(_ seconds: Double) -> String {
        seconds < 60 ? "0 min" : "\(Int((seconds / 60).rounded())) min"
    }
}
