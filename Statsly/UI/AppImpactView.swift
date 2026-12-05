import SwiftUI
import StatslyCore

/// App Impact: which apps used the most energy, CPU, memory and wake-ups today, yesterday or
/// over the week, plus what used the battery. Built from Statsly's own samples, so only time
/// Statsly was running counts.
struct AppImpactPage: View {
    var logs: UsageLogs?
    /// Screenshots: sample days instead of saved ones (oldest first, today last).
    var sampleDays: [ImpactDay]? = nil

    enum Period: String, CaseIterable, Identifiable {
        case today = "Today", yesterday = "Yesterday", week = "Last 7 days"
        var id: String { rawValue }
        var phrase: String {
            switch self {
            case .today: "today"
            case .yesterday: "yesterday"
            case .week: "in the last 7 days"
            }
        }
    }

    @AppStorage("impact.period") private var period: Period = .today
    @AppStorage("impact.metric") private var metric: ImpactMetric = .energy
    @State private var loaded: [ImpactDay] = []
    @State private var showAll = false

    private var today: ImpactDay {
        sampleDays?.last ?? logs?.impactToday ?? ImpactDay(day: EnergyDay.key(for: .now))
    }

    private var day: ImpactDay {
        let days = sampleDays ?? loaded
        switch period {
        case .today: return today
        case .yesterday: return days.count >= 2 ? days[days.count - 2] : ImpactDay(day: "")
        case .week: return ImpactDay.combined(days.dropLast() + [today])
        }
    }

    var body: some View {
        let d = day
        VStack(alignment: .leading, spacing: 18) {
            ranking(d)
            battery(d)
            method
        }
        .task(id: period) {
            if sampleDays == nil, period != .today { loaded = logs?.impactDays(7) ?? [] }
        }
    }

    // MARK: Ranking

    private func ranking(_ d: ImpactDay) -> some View {
        let rows = d.ranked(metric)
        let limit = showAll ? 40 : 10
        return DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("App impact").font(.title3.weight(.bold))
                        Text(d.sampledSeconds > 0
                             ? "Measured for \(Self.hours(d.sampledSeconds)) \(period.phrase) while Statsly was running."
                             : "Nothing recorded \(period.phrase) yet.")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Picker("Period", selection: $period) {
                        ForEach(Period.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 300)
                }
                Picker("Sort by", selection: $metric) {
                    ForEach(ImpactMetric.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden()
                Text(metric.explanation).font(.caption).foregroundStyle(Theme.tertiaryText)

                if rows.isEmpty {
                    emptyRow(metric == .energy && d.sampledSeconds > 0
                             ? "macOS hasn't reported app energy on this Mac yet."
                             : "Leave Statsly running and apps will show up here.")
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(rows.prefix(limit).enumerated()), id: \.element.id) { index, row in
                            ImpactRowView(rank: index + 1, row: row, value: value(row), detail: detail(row))
                        }
                    }
                    if rows.count > 10 {
                        Button(showAll ? "Show fewer" : "Show \(min(rows.count, 40) - 10) more") {
                            withAnimation(.snappy) { showAll.toggle() }
                        }
                        .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.callout.weight(.medium))
                    }
                }
            }
        }
    }

    private func value(_ row: ImpactDay.Row) -> String {
        switch metric {
        case .energy: Self.wh(row.value)
        case .cpu: Self.cpuTime(row.value)
        case .memory: Format.bytes(UInt64(max(row.value, 0)))
        case .wakeups: "\(Int(row.value.rounded())) /s"
        }
    }

    private func detail(_ row: ImpactDay.Row) -> String {
        let t = row.totals
        var parts: [String] = []
        if t.activeSeconds >= 60 { parts.append("Active \(Self.hours(t.activeSeconds))") }
        else if t.runningSeconds >= 60 { parts.append("Running \(Self.hours(t.runningSeconds)), mostly idle") }
        if metric != .energy, t.wh > 0 { parts.append(Self.wh(t.wh)) }
        if metric != .cpu, t.cpuSeconds >= 1 { parts.append("CPU \(Self.cpuTime(t.cpuSeconds))") }
        return parts.joined(separator: " · ")
    }

    // MARK: Battery

    private func battery(_ d: ImpactDay) -> some View {
        let rows = d.batteryRanking()
        return DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What used the battery").font(.title3.weight(.bold))
                    Text(d.batterySeconds > 0
                         ? "\(Self.hours(d.batterySeconds)) on battery \(period.phrase)"
                            + (d.batteryDrainWh > 0 ? ", \(Self.wh(d.batteryDrainWh)) used by the whole Mac." : ".")
                         : "Not on battery \(period.phrase) while Statsly was running.")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                }
                if rows.isEmpty {
                    emptyRow(d.batterySeconds > 0 ? "No app energy was recorded on battery." : "Unplug your Mac and this fills in.")
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(rows.prefix(10).enumerated()), id: \.element.id) { index, row in
                            ImpactRowView(rank: index + 1, row: row, value: Self.wh(row.value),
                                          detail: row.totals.batteryActiveSeconds >= 60
                                              ? "Active \(Self.hours(row.totals.batteryActiveSeconds)) on battery"
                                              : "Active under a minute on battery")
                        }
                    }
                    Text("Percentages are each app's share of app energy on battery. The display, Wi-Fi and other hardware use the rest.")
                        .font(.caption).foregroundStyle(Theme.tertiaryText)
                }
            }
        }
    }

    private var method: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 8) {
                Label("How it's measured", systemImage: "info.circle").font(.headline)
                Text("Every few seconds Statsly reads each app's CPU time, memory and wake-ups (helpers count toward their app), and the energy macOS bills to it. \"Active\" means the app used at least 1% of a core or 0.1 W. Only time Statsly was running counts, and apps of other users or the system may show energy only. Kept on this Mac for as long as your monitoring history; nothing is sent anywhere.")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func emptyRow(_ text: String) -> some View {
        Label(text, systemImage: "clock")
            .font(.callout).foregroundStyle(Theme.secondaryText)
            .frame(maxWidth: .infinity, minHeight: 70)
    }

    // MARK: Formatting

    static func wh(_ wh: Double) -> String {
        if wh >= 10 { return String(format: "%.0f Wh", wh) }
        if wh >= 0.1 { return String(format: "%.1f Wh", wh) }
        return String(format: "%.0f mWh", wh * 1000)
    }

    /// Core-seconds as "2 h 10 min" / "4 min" / "12 s".
    static func cpuTime(_ seconds: Double) -> String {
        if seconds >= 3600 { return String(format: "%dh %02dm", Int(seconds) / 3600, (Int(seconds) % 3600) / 60) }
        if seconds >= 60 { return "\(Int(seconds / 60)) min" }
        return "\(Int(seconds.rounded())) s"
    }

    static func hours(_ seconds: Double) -> String {
        if seconds >= 3600 { return String(format: "%dh %02dm", Int(seconds) / 3600, (Int(seconds) % 3600) / 60) }
        return "\(max(Int(seconds / 60), 1)) min"
    }
}

private struct ImpactRowView: View {
    let rank: Int
    let row: ImpactDay.Row
    let value: String
    let detail: String

    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiaryText).frame(width: 18, alignment: .trailing)
            AppIcon(bundlePath: row.bundlePath).frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(row.name).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer()
                    Text(value).font(.callout.monospacedDigit().weight(.semibold))
                    Text(Format.percent(row.share)).font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText).frame(width: 38, alignment: .trailing)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.06))
                        Capsule().fill(Theme.accent.gradient).frame(width: max(g.size.width * row.share, 3))
                    }
                }
                .frame(height: 5)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .combine)
    }
}
