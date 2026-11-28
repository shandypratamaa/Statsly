import AppKit
import Charts
import SwiftUI
import StatslyCore

/// Dashboard "Performance" page: CPU usage over time, P/E clusters with per-core bars,
/// temperature / power / thermal state, top processes, throttle timeline.
struct PerformancePageView: View {
    let snapshot: Snapshot
    /// Long CPU history (oldest first) for the usage chart.
    var cpuHistory: [CPUPoint] = []
    /// Recent full snapshots for the throttle timeline.
    var history: [Snapshot] = []
    var chipName: String? = nil

    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    @AppStorage(Pref.perCore) private var showPerCore = true
    @AppStorage(Pref.cpuFrequency) private var showFrequency = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let cpu = snapshot.cpu {
                usageCard(cpu)
                HStack(alignment: .top, spacing: 18) {
                    clusterCard(title: "Performance cores", tag: "P-CORES", icon: "cpu",
                                prefix: "P", cores: cpu.performanceCores, mhz: cpu.performanceMHz)
                    clusterCard(title: "Efficiency cores", tag: "E-CORES", icon: "leaf",
                                prefix: "E", cores: cpu.efficiencyCores, mhz: cpu.efficiencyMHz)
                }
                .frame(height: showPerCore ? 300 : 170)
                if !cpu.cores.isEmpty, cpu.performanceCores.isEmpty, cpu.efficiencyCores.isEmpty {
                    clusterCard(title: "Cores", tag: "CPU", icon: "cpu", prefix: "C", cores: cpu.cores, mhz: nil)
                        .frame(height: 300)
                }
            }
            statusTiles
            topProcesses
            DashCard {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Throttle timeline").font(.title3.weight(.bold))
                    TimelineChartsView(history: history)
                }
            }
        }
    }

    // MARK: Usage

    private func usageCard(_ cpu: CPUStats) -> some View {
        DashCard(padding: 22) {
            HStack(alignment: .center, spacing: 26) {
                UsageRing(fraction: cpu.totalLoad)
                    .frame(width: 170, height: 170)
                Rectangle().fill(Theme.border).frame(width: 1, height: 150)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("CPU usage").font(.title2.weight(.bold))
                            Text("\(cpu.cores.count) cores · \(chipName ?? "Apple silicon")")
                                .foregroundStyle(Theme.secondaryText)
                        }
                        Spacer()
                        Text(spanLabel).font(.callout).foregroundStyle(Theme.secondaryText)
                    }
                    usageChart.frame(height: 150)
                }
            }
        }
    }

    /// Chart points, thinned to at most 360.
    private var points: [CPUPoint] {
        guard cpuHistory.count > 360 else { return cpuHistory }
        let step = Double(cpuHistory.count) / 360
        return (0..<360).map { cpuHistory[Int(Double($0) * step)] }
    }

    private var spanLabel: String {
        guard let first = cpuHistory.first?.date, let last = cpuHistory.last?.date else { return "" }
        let minutes = Int((last.timeIntervalSince(first) / 60).rounded())
        return minutes < 1 ? "Last minute" : "Last \(minutes) minute\(minutes == 1 ? "" : "s")"
    }

    @ViewBuilder
    private var usageChart: some View {
        let points = points
        if points.count >= 2 {
            Chart(points, id: \.date) { point in
                AreaMark(x: .value("Time", point.date), y: .value("CPU", point.load * 100))
                    .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Time", point.date), y: .value("CPU", point.load * 100))
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                    .interpolationMethod(.monotone)
            }
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine().foregroundStyle(Theme.border)
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)%").foregroundStyle(Theme.secondaryText) }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 7)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Theme.secondaryText)
                }
            }
            .accessibilityLabel("CPU usage over time")
        } else {
            Text("Collecting CPU history…")
                .foregroundStyle(Theme.tertiaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Clusters

    private func clusterCard(title: String, tag: String, icon: String, prefix: String,
                             cores: [CoreLoad], mhz: Double?) -> some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: icon)
                        .font(.system(size: 30, weight: .light))
                        .foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.bold))
                        Text("\(cores.count) cores").foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Text(tag)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.accent.opacity(0.6)))
                }
                HStack(spacing: 22) {
                    figure(Format.percent(CPULoad.total(cores.map(\.load))), "Group usage")
                    if showFrequency {
                        Rectangle().fill(Theme.border).frame(width: 1, height: 44)
                        figure(mhz.map { Format.clock(mhz: $0) } ?? "–", "Average frequency")
                    }
                }
                if showPerCore {
                Text("Per-core activity (current)").font(.callout).foregroundStyle(Theme.secondaryText)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(cores.enumerated()), id: \.offset) { i, core in
                        VStack(spacing: 6) {
                            Text(Format.percent(core.load)).font(.callout.weight(.semibold)).monospacedDigit()
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.08))
                                RoundedRectangle(cornerRadius: 5)
                                    .fill(Theme.accent)
                                    .frame(height: max(4, 64 * min(max(core.load, 0), 1)))
                            }
                            .frame(width: cores.count > 6 ? 26 : 36, height: 64)
                            Text("\(prefix)\(i + 1)").font(.callout.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(prefix)\(i + 1): \(Format.percent(core.load))")
                    }
                }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(label).font(.callout).foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: Status tiles

    private var statusTiles: some View {
        HStack(spacing: 18) {
            statusTile("CPU temperature", "thermometer.medium",
                       snapshot.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) } ?? "n/a",
                       pill: snapshot.thermal?.cpuCelsius.map { $0 < 85 ? ("Normal", Theme.accent) : ($0 < 95 ? ("Hot", .orange) : ("Very hot", .red)) })
            statusTile("System power", "bolt",
                       snapshot.power?.systemWatts.map { Format.watts($0) } ?? "n/a",
                       pill: nil)
                .help("Whole-Mac power from the SMC. macOS doesn't report CPU-only power on this version.")
            statusTile("Thermal state", "water.waves",
                       (snapshot.thermal?.state.rawValue.capitalized) ?? "n/a",
                       pill: nil)
        }
    }

    private func statusTile(_ title: String, _ icon: String, _ value: String, pill: (String, Color)?) -> some View {
        DashCard(padding: 18) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.secondaryText)
                    Text(value)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 0)
                if let pill {
                    Text(pill.0)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(pill.1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(pill.1.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Top processes

    /// Each app as a share of the whole CPU (all cores), plus everything else the
    /// total CPU load includes (other apps and system processes).
    private var processRows: [(name: String, fraction: Double, bundlePath: String?)] {
        let coreCount = Double(max(snapshot.cpu?.cores.count ?? 1, 1))
        let top = snapshot.processes.sorted { $0.cpu > $1.cpu }.prefix(4)
            .map { (name: $0.name, fraction: $0.cpu / coreCount, bundlePath: $0.bundlePath) }
            .filter { $0.fraction >= 0.005 }
        let total = snapshot.cpu?.totalLoad ?? 0
        let other = max(0, total - top.map(\.fraction).reduce(0, +))
        return top + (other >= 0.005 ? [(name: "Other processes", fraction: other, bundlePath: nil)] : [])
    }

    private var topProcesses: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Top CPU processes").font(.title3.weight(.bold)).padding(.bottom, 8)
                let rows = processRows
                if rows.isEmpty {
                    Text("Nothing busy right now.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 52) }
                    HStack(spacing: 16) {
                        AppIcon(bundlePath: row.bundlePath, isOther: row.name == "Other processes")
                            .frame(width: 32, height: 32)
                        Text(row.name).font(.body.weight(.medium)).lineLimit(1)
                            .frame(width: 240, alignment: .leading)
                        Text(Format.percent(row.fraction))
                            .monospacedDigit()
                            .frame(width: 56, alignment: .trailing)
                        GeometryReader { geo in
                            Capsule().fill(.white.opacity(0.08))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Theme.accent)
                                        .frame(width: max(6, geo.size.width * min(row.fraction, 1)))
                                }
                        }
                        .frame(height: 12)
                    }
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
                Text("Share of total CPU capacity (all \(snapshot.cpu?.cores.count ?? 0) cores), averaged over the last few seconds. \"Other\" includes system processes.")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.top, 8)
            }
        }
    }
}

/// Ring with the current CPU load in the middle.
struct UsageRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.08), lineWidth: 14)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0.005), 1))
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.35), value: fraction)
            Text(Format.percent(fraction))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(7)
        .accessibilityElement()
        .accessibilityLabel("CPU usage")
        .accessibilityValue(Format.percent(fraction))
    }
}

/// App icon from its bundle; a generic symbol for command-line tools and "other".
struct AppIcon: View {
    let bundlePath: String?
    var isOther = false

    var body: some View {
        if let bundlePath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: bundlePath))
                .resizable()
                .interpolation(.high)
        } else {
            Image(systemName: isOther ? "square.stack.3d.up" : "terminal")
                .font(.system(size: 16))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// Sample long CPU history for previews and screenshots.
func sampleCPUHistory(minutes: Int = 60) -> [CPUPoint] {
    let end = Date(timeIntervalSince1970: 1_795_000_000)
    return (0..<(minutes * 30)).map { i in
        let x = Double(i)
        let load = 0.3 + 0.08 * sin(x / 40) + 0.05 * sin(x / 7) + (abs(x - 1250) < 30 ? 0.2 : 0)
        return CPUPoint(date: end.addingTimeInterval(Double(i - minutes * 30) * 2), load: load)
    }
}

#Preview("Performance") {
    ScrollView {
        PerformancePageView(snapshot: .mock, cpuHistory: sampleCPUHistory(), history: sampleHistory(),
                            chipName: "Apple M4")
            .padding(28)
    }
    .frame(width: 1010, height: 1400)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}
