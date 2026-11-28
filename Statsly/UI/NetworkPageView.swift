import Charts
import SwiftUI
import StatslyCore

/// "Network" page: live download/upload with history, data usage, and connection details.
struct NetworkPageView: View {
    let snapshot: Snapshot
    var history: [RatePoint]
    /// Hourly traffic totals (Settings › Network › Data usage); nil in previews.
    var usage: NetworkUsage? = nil

    @AppStorage(Pref.trafficHistory) private var trafficHistory = true
    @AppStorage(Pref.trafficHistoryHours) private var historyHours = 24 * 7

    var body: some View {
        if let network = snapshot.network {
            VStack(alignment: .leading, spacing: 18) {
                RateHistoryCard(
                    title: "Live throughput",
                    subtitle: "Download and upload across all network interfaces.",
                    symbol: "arrow.up.arrow.down.circle",
                    points: history,
                    first: ("Download", "arrow.down.circle", network.downloadBytesPerSecond),
                    second: ("Upload", "arrow.up.circle", network.uploadBytesPerSecond),
                    layout: .inline, chartHeight: 300)
                if trafficHistory, let usage {
                    usageCard(usage)
                }
                NetworkDetailsView(network: network)
            }
        } else {
            DashCard {
                Label("Network readings aren't available.", systemImage: "network.slash")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
    }

    // MARK: Data usage

    private func usageCard(_ usage: NetworkUsage) -> some View {
        let periods: [(String, Int)] = [("Last hour", 1), ("Last 24 hours", 24), ("Last 7 days", 24 * 7), ("Last 30 days", 24 * 30)]
            .filter { $0.1 <= max(historyHours, 1) }
        let days = min(max(historyHours / 24, 1), 30)
        let daily = usage.daily(days: days)
        return DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "chart.bar.xaxis").font(.system(size: 26)).foregroundStyle(.white.opacity(0.85))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Data usage").font(.title2.weight(.bold))
                        Text("Measured on this Mac from the live rates since tracking started. Kept for \(Format.duration(Double(historyHours) * 3600)).")
                            .foregroundStyle(Theme.secondaryText)
                    }
                }
                HStack(spacing: 12) {
                    ForEach(periods, id: \.0) { title, hours in
                        let total = usage.total(lastHours: hours)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(title).font(.callout).foregroundStyle(Theme.secondaryText)
                            Label(Format.storageBytes(UInt64(total.downloaded)), systemImage: "arrow.down")
                                .font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(Theme.accent)
                            Label(Format.storageBytes(UInt64(total.uploaded)), systemImage: "arrow.up")
                                .font(.callout.weight(.semibold)).monospacedDigit()
                                .foregroundStyle(Color(red: 0.55, green: 0.85, blue: 0.95))
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
                    }
                }
                if days > 1 {
                    Chart {
                        ForEach(daily, id: \.day) { d in
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Bytes", d.downloaded))
                                .foregroundStyle(by: .value("Direction", "Download"))
                            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Bytes", d.uploaded))
                                .foregroundStyle(by: .value("Direction", "Upload"))
                        }
                    }
                    .chartForegroundStyleScale(["Download": Theme.accent, "Upload": Color(red: 0.55, green: 0.85, blue: 0.95)])
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                            AxisGridLine().foregroundStyle(.white.opacity(0.06))
                            AxisValueLabel {
                                if let v = value.as(Double.self) { Text(Format.storageBytes(UInt64(max(v, 0)))) }
                            }
                        }
                    }
                    .frame(height: 140)
                }
            }
        }
    }
}
