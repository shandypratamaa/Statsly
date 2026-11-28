import Charts
import SwiftUI
import StatslyCore

/// Overview chart: CPU, memory and GPU use over the last two minutes, on one 0–100% scale.
struct SystemActivityCard: View {
    /// Recent snapshots, oldest first.
    let history: [Snapshot]
    var window: TimeInterval = 120

    private struct Point: Identifiable {
        let series: String
        let secondsAgo: Double
        let value: Double
        var id: String { "\(series)\(secondsAgo)" }
    }

    private static let series: [(name: String, color: Color)] = [
        ("CPU", Theme.accent),
        ("Memory", Color(red: 1.0, green: 0.62, blue: 0.2)),
        ("GPU", Color(red: 0.72, green: 0.52, blue: 1.0)),
    ]

    private var points: [Point] {
        guard let now = history.last?.timestamp else { return [] }
        return history.filter { now.timeIntervalSince($0.timestamp) <= window }.flatMap { s -> [Point] in
            let ago = now.timeIntervalSince(s.timestamp)
            return [
                s.cpu.map { Point(series: "CPU", secondsAgo: ago, value: $0.totalLoad * 100) },
                s.memory.map { Point(series: "Memory", secondsAgo: ago, value: $0.usedFraction * 100) },
                s.gpu.map { Point(series: "GPU", secondsAgo: ago, value: $0.utilization * 100) },
            ].compactMap { $0 }
        }
    }

    var body: some View {
        let points = points
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    Label("System activity", systemImage: "waveform.path.ecg").font(.title2.weight(.semibold))
                    Spacer()
                    ForEach(Self.series, id: \.name) { item in
                        HStack(spacing: 6) {
                            Circle().fill(item.color).frame(width: 9, height: 9)
                            Text(item.name).font(.callout).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                }
                if points.count >= 4 {
                    Chart(points) { p in
                        LineMark(x: .value("Seconds ago", -p.secondsAgo), y: .value("Use", p.value),
                                 series: .value("Series", p.series))
                            .foregroundStyle(by: .value("Series", p.series))
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .interpolationMethod(.monotone)
                    }
                    .chartForegroundStyleScale(domain: Self.series.map(\.name), range: Self.series.map(\.color))
                    .chartLegend(.hidden)
                    .chartXScale(domain: -window...0)
                    .chartYScale(domain: 0...100)
                    .chartXAxis {
                        AxisMarks(values: stride(from: -window, through: 0, by: window / 4).map { $0 }) { v in
                            AxisGridLine().foregroundStyle(Theme.border)
                            AxisValueLabel {
                                Text(Self.label(-(v.as(Double.self) ?? 0))).foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    .chartYAxis {
                        AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                            AxisGridLine().foregroundStyle(Theme.border)
                            AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%").foregroundStyle(Theme.secondaryText) }
                        }
                    }
                    .accessibilityLabel("CPU, memory and GPU use over the last two minutes")
                } else {
                    Text("Collecting readings…")
                        .foregroundStyle(Theme.tertiaryText)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private static func label(_ secondsAgo: Double) -> String {
        if secondsAgo < 1 { return "now" }
        if secondsAgo >= 120, secondsAgo.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(secondsAgo / 60)) min ago" }
        return "\(Int(secondsAgo)) s ago"
    }
}

#Preview("System activity") {
    SystemActivityCard(history: sampleHistory())
        .frame(width: 560, height: 330)
        .padding()
        .background(Theme.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
}
