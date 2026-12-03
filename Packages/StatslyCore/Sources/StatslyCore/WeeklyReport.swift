import Foundation

// MARK: - Daily record

/// What Statsly saw on one day, built from every sample while it was running. A day with no
/// record means Statsly wasn't running that day, so nothing was recorded.
public struct DayRecord: Codable, Sendable, Equatable {
    /// "yyyy-MM-dd" in the local calendar.
    public var day: String
    /// Time Statsly was sampling (gaps such as sleep are not counted).
    public var monitoredSeconds: Double = 0

    // CPU temperature, time-weighted.
    public var tempSeconds: Double = 0
    public var tempWeighted: Double = 0
    public var maxCPUCelsius: Double?
    public var maxCPUAt: Date?
    /// Time with the CPU at 85 °C or more.
    public var hotSeconds: Double = 0
    /// Time macOS reported a serious or critical thermal state (it slows the Mac down).
    public var throttledSeconds: Double = 0
    /// Time any fan was spinning.
    public var fanSeconds: Double = 0
    public var maxFanRPM: Double?

    // CPU load, time-weighted (0…1).
    public var loadSeconds: Double = 0
    public var loadWeighted: Double = 0

    /// Core-seconds of CPU per app while the CPU was at 70 °C or more: who made it hot.
    public var heatByApp: [String: Double] = [:]
    /// Core-seconds of CPU per app over the whole day.
    public var cpuByApp: [String: Double] = [:]

    // Battery and storage at the first and last sample of the day.
    public var cycleFirst: Int?
    public var cycleLast: Int?
    public var healthLast: Double?
    public var freeFirst: UInt64?
    public var freeLast: UInt64?

    public init(day: String) {
        self.day = day
    }

    public static let hotCelsius = 85.0
    public static let heatCelsius = 70.0

    /// Adds `seconds` of this sample. `seconds` is the time since the previous sample.
    public mutating func add(_ s: Snapshot, seconds: Double) {
        if let b = s.battery {
            if cycleFirst == nil { cycleFirst = b.cycleCount }
            if let c = b.cycleCount { cycleLast = c }
            if let h = b.health { healthLast = h }
        }
        if let st = s.storage {
            if freeFirst == nil { freeFirst = st.availableBytes }
            freeLast = st.availableBytes
        }
        guard seconds > 0 else { return }
        monitoredSeconds += seconds

        let temp = s.thermal?.cpuCelsius
        if let t = temp {
            tempSeconds += seconds
            tempWeighted += t * seconds
            if t > (maxCPUCelsius ?? -.infinity) {
                maxCPUCelsius = t
                maxCPUAt = s.timestamp
            }
            if t >= Self.hotCelsius { hotSeconds += seconds }
        }
        if let state = s.thermal?.state, state >= .serious { throttledSeconds += seconds }
        let fans = s.thermal?.fans ?? []
        if let top = fans.map(\.rpm).max() {
            if top >= 1 { fanSeconds += seconds }
            maxFanRPM = max(maxFanRPM ?? 0, top)
        }
        if let load = s.cpu?.totalLoad {
            loadSeconds += seconds
            loadWeighted += load * seconds
        }
        for p in s.processes where p.cpu > 0.01 {
            cpuByApp[p.name, default: 0] += p.cpu * seconds
            if let t = temp, t >= Self.heatCelsius { heatByApp[p.name, default: 0] += p.cpu * seconds }
        }
        // Keep the per-app tables small: the top 40 are plenty for a summary.
        if cpuByApp.count > 60 { cpuByApp = Self.top(cpuByApp, 40) }
        if heatByApp.count > 60 { heatByApp = Self.top(heatByApp, 40) }
    }

    public var averageCPUCelsius: Double? { tempSeconds > 0 ? tempWeighted / tempSeconds : nil }
    public var averageLoad: Double? { loadSeconds > 0 ? loadWeighted / loadSeconds : nil }

    private static func top(_ table: [String: Double], _ n: Int) -> [String: Double] {
        Dictionary(uniqueKeysWithValues: table.sorted { $0.value > $1.value }.prefix(n).map { ($0.key, $0.value) })
    }
}

/// Daily records, kept for about a year (Application Support/Statsly/DailyLog.json).
public struct DayLog: Codable, Sendable, Equatable {
    public var days: [String: DayRecord] = [:]

    public init() {}

    public mutating func add(_ s: Snapshot, seconds: Double, day: String) {
        days[day, default: DayRecord(day: day)].add(s, seconds: seconds)
    }

    public mutating func prune(keepDays: Int = 400) {
        guard days.count > keepDays else { return }
        for key in days.keys.sorted().prefix(days.count - keepDays) { days[key] = nil }
    }
}

// MARK: - Weekly report

/// A Monday-to-Sunday summary. Days Statsly wasn't running are reported as such.
public struct WeeklyReport: Sendable {
    public struct Day: Sendable, Identifiable {
        public var id: String { key }
        public let date: Date
        public let key: String
        /// nil: Statsly wasn't running that day, so nothing was recorded.
        public let record: DayRecord?
        public let energy: EnergyDay?
        public let habits: HealthHistory.Habits?
        /// Later than today.
        public let isFuture: Bool

        public var wasRecorded: Bool { (record?.monitoredSeconds ?? 0) >= 60 }
    }

    public let start: Date
    public let end: Date
    public let days: [Day]

    public var recordedDays: [Day] { days.filter(\.wasRecorded) }
    /// Days up to today that have no record.
    public var missedDays: [Day] { days.filter { !$0.isFuture && !$0.wasRecorded } }
    public var monitoredHours: Double { recordedDays.compactMap { $0.record?.monitoredSeconds }.reduce(0, +) / 3600 }
    public var isEmpty: Bool { recordedDays.isEmpty }

    /// The day with the highest CPU temperature.
    public var hottestDay: (day: Day, celsius: Double, at: Date?)? {
        recordedDays.compactMap { d -> (Day, Double, Date?)? in
            guard let t = d.record?.maxCPUCelsius else { return nil }
            return (d, t, d.record?.maxCPUAt)
        }
        .max { $0.1 < $1.1 }
        .map { (day: $0.0, celsius: $0.1, at: $0.2) }
    }

    /// The app that used the most CPU while the Mac was hot, and its share of that heat.
    /// Falls back to the busiest app when the Mac never got hot.
    public var heatApp: (name: String, share: Double, whileHot: Bool)? {
        func leader(_ tables: [[String: Double]]) -> (String, Double)? {
            var total: [String: Double] = [:]
            for t in tables { for (k, v) in t { total[k, default: 0] += v } }
            let sum = total.values.reduce(0, +)
            guard sum > 0, let top = total.max(by: { $0.value < $1.value }) else { return nil }
            return (top.key, top.value / sum)
        }
        let records = recordedDays.compactMap(\.record)
        if let hot = leader(records.map(\.heatByApp)) { return (hot.0, hot.1, true) }
        if let busy = leader(records.map(\.cpuByApp)) { return (busy.0, busy.1, false) }
        return nil
    }

    /// The app that used the most battery energy, in watt-hours.
    public var drainApp: (name: String, wh: Double)? {
        let combined = EnergyDay.combined(days.compactMap(\.energy))
        return combined.ranked(batteryOnly: true).first
    }

    public var batteryWh: Double { days.compactMap(\.energy).map(\.totalBatteryWh).reduce(0, +) }

    /// Battery cycles used over the week, from the first and last readings.
    public var cyclesUsed: Int? {
        let records = recordedDays.compactMap(\.record)
        guard let first = records.compactMap(\.cycleFirst).first, let last = records.compactMap(\.cycleLast).last else { return nil }
        return max(last - first, 0)
    }

    /// Change in used storage over the week (positive: more space used).
    public var storageGrowth: Int64? {
        let records = recordedDays.compactMap(\.record)
        guard let first = records.compactMap(\.freeFirst).first, let last = records.compactMap(\.freeLast).last else { return nil }
        return Int64(first) - Int64(last)
    }

    /// Average hours a day plugged in at 100%, over recorded days.
    public var hoursAtFull: Double? {
        let values = recordedDays.compactMap { $0.habits?.minutesAtFull }
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count) / 60
    }

    /// The Monday that starts the week containing `date`.
    public static func weekStart(containing date: Date, calendar: Calendar = .current) -> Date {
        var cal = calendar
        cal.firstWeekday = 2
        return cal.dateInterval(of: .weekOfYear, for: date)?.start ?? cal.startOfDay(for: date)
    }

    public static func build(weekStarting start: Date, log: DayLog, energy: [String: EnergyDay],
                             health: HealthHistory, now: Date = .now, calendar: Calendar = .current) -> WeeklyReport {
        let today = calendar.startOfDay(for: now)
        let days: [Day] = (0..<7).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset, to: start) else { return nil }
            let key = EnergyDay.key(for: date, calendar: calendar)
            return Day(date: date, key: key, record: log.days[key], energy: energy[key], habits: health.habits[key],
                       isFuture: calendar.startOfDay(for: date) > today)
        }
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        return WeeklyReport(start: start, end: end, days: days)
    }
}

// MARK: - Battery forecast

extension HealthHistory {
    /// Cycles used per week, from the cycle counts recorded over the last `days` days.
    public func cyclesPerWeek(days: Int = 28, calendar: Calendar = .current) -> Double? {
        let withCycles = records.filter { $0.cycleCount != nil }.suffix(days)
        guard let first = withCycles.first, let last = withCycles.last,
              let a = Self.date(first.day, calendar: calendar), let b = Self.date(last.day, calendar: calendar),
              let c0 = first.cycleCount, let c1 = last.cycleCount else { return nil }
        let span = b.timeIntervalSince(a) / 86_400
        guard span >= 7 else { return nil }
        return Double(max(c1 - c0, 0)) / span * 7
    }

    /// When the battery reaches `limit` cycles (Apple rates MacBook batteries for 1,000) at the
    /// recent pace.
    public func reachesCycles(_ limit: Int = 1_000, now: Date = .now, calendar: Calendar = .current) -> Date? {
        guard let perWeek = cyclesPerWeek(calendar: calendar), perWeek > 0,
              let current = records.last(where: { $0.cycleCount != nil })?.cycleCount, current < limit else { return nil }
        let weeks = Double(limit - current) / perWeek
        return now.addingTimeInterval(weeks * 7 * 86_400)
    }
}
