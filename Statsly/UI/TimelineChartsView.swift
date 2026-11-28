import Charts
import SwiftUI
import StatslyCore

/// Temperature, P-core clock and power over time, with slowdown (throttle) periods shaded
/// and labeled with the busiest app. Used live on the dashboard and for session replay.
struct TimelineChartsView: View {
    let history: [Snapshot]
    /// Replay scrubber position, if any.
    var cursor: Date? = nil

    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    /// Charts stay light: at most this many points per series.
    private static let maxPoints = 240

    private var points: [Snapshot] {
        guard history.count > Self.maxPoints else { return history }
        let step = Double(history.count) / Double(Self.maxPoints)
        return (0..<Self.maxPoints).map { history[Int(Double($0) * step)] }
    }

    private var events: [ThrottleEvent] { ThrottleDetector.events(in: history) }

    var body: some View {
        let points = points
        let events = events
        VStack(alignment: .leading, spacing: 14) {
            if points.count < 2 {
                Text("Collecting data…").foregroundStyle(.secondary)
            } else {
                chart("CPU temperature", points: points, events: events, unitLabel: unit == .celsius ? "°C" : "°F") {
                    $0.thermal?.cpuCelsius.map { unit == .celsius ? $0 : $0 * 9 / 5 + 32 }
                }
                chart("P-core clock", points: points, events: events, unitLabel: "GHz") {
                    $0.cpu?.performanceMHz.map { $0 / 1000 }
                }
                chart("System power", points: points, events: events, unitLabel: "W") {
                    $0.power?.systemWatts
                }
                eventList(events)
            }
        }
    }

    @ViewBuilder
    private func chart(_ title: String, points: [Snapshot], events: [ThrottleEvent], unitLabel: String,
                       value: @escaping (Snapshot) -> Double?) -> some View {
        let series = points.compactMap { s in value(s).map { (s.timestamp, $0) } }
        if series.count >= 2 {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title) (\(unitLabel))").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Chart {
                    ForEach(events) { e in
                        RectangleMark(xStart: .value("Start", e.start),
                                      xEnd: .value("End", max(e.end, e.start.addingTimeInterval(2))))
                            .foregroundStyle(.orange.opacity(0.18))
                    }
                    ForEach(series, id: \.0) { point in
                        LineMark(x: .value("Time", point.0), y: .value(title, point.1))
                            .interpolationMethod(.monotone)
                            .foregroundStyle(Color(load: 0.55))
                    }
                    if let cursor {
                        RuleMark(x: .value("Now", cursor))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.hour().minute())
                    }
                }
                .frame(height: 90)
                .accessibilityLabel(title)
            }
        }
    }

    @ViewBuilder
    private func eventList(_ events: [ThrottleEvent]) -> some View {
        if events.isEmpty {
            Label("No slowdowns in this period.", systemImage: "checkmark.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(events.suffix(5).reversed()) { e in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "tortoise")
                            .foregroundStyle(.orange)
                        Text(describe(e))
                            .font(.callout)
                    }
                }
            }
        }
    }

    private func describe(_ e: ThrottleEvent) -> String {
        let time = e.start.formatted(date: .omitted, time: .standard)
        let seconds = Int(max(e.end.timeIntervalSince(e.start), 2))
        let why = e.reason == .thermal ? "macOS reported high thermal pressure" : "the P-core clock dropped while busy"
        var text = "\(time): slowed down for \(seconds) s, \(why)"
        if let t = e.peakCelsius { text += ", peak \(Format.temperature(t, unit: unit))" }
        if let p = e.topProcess { text += ". Busiest app: \(p)" }
        return text + "."
    }
}

#Preview("Timeline with a slowdown") {
    let start = Date.now.addingTimeInterval(-300)
    let history: [Snapshot] = (0..<150).map { i in
        var s = Snapshot.hot
        s.timestamp = start.addingTimeInterval(Double(i) * 2)
        let slow = (60..<80).contains(i)
        s.cpu?.performanceMHz = slow ? 2900 : 4300 + Double(i % 5) * 20
        s.cpu?.totalLoad = 0.9
        s.thermal?.cpuCelsius = slow ? 101 : 85 + Double(i % 7)
        s.thermal?.state = slow ? .serious : .fair
        s.power?.systemWatts = slow ? 22 : 30
        return s
    }
    return TimelineChartsView(history: history).padding().frame(width: 700)
}

#Preview("Too little data") {
    TimelineChartsView(history: [.mock]).padding().frame(width: 700)
}
