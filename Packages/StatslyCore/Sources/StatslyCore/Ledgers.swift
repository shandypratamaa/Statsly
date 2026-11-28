import Foundation

// MARK: - Energy ledger

/// Energy used per app over one day, integrated from `Snapshot.appEnergy`.
/// Watt-hours, split into "all" and "while on battery".
public struct EnergyDay: Codable, Sendable, Equatable {
    public struct AppTotal: Codable, Sendable, Equatable {
        public var wh: Double = 0
        public var batteryWh: Double = 0
    }

    /// "yyyy-MM-dd" in the local calendar.
    public var day: String
    public var apps: [String: AppTotal] = [:]
    /// Total app energy per hour of the day (24 entries).
    public var hourlyWh: [Double] = Array(repeating: 0, count: 24)
    public var hourlyBatteryWh: [Double] = Array(repeating: 0, count: 24)

    public init(day: String) {
        self.day = day
    }

    /// Adds `seconds` worth of the given power readings.
    public mutating func add(_ energy: [AppEnergy], seconds: TimeInterval, onBattery: Bool, hour: Int) {
        guard seconds > 0, (0..<24).contains(hour) else { return }
        for app in energy where app.watts > 0 {
            let wh = app.watts * seconds / 3600
            apps[app.name, default: AppTotal()].wh += wh
            hourlyWh[hour] += wh
            if onBattery {
                apps[app.name, default: AppTotal()].batteryWh += wh
                hourlyBatteryWh[hour] += wh
            }
        }
    }

    /// Apps by energy used, highest first.
    public func ranked(batteryOnly: Bool) -> [(name: String, wh: Double)] {
        apps.map { ($0.key, batteryOnly ? $0.value.batteryWh : $0.value.wh) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
            .map { (name: $0.0, wh: $0.1) }
    }

    public var totalWh: Double { hourlyWh.reduce(0, +) }
    public var totalBatteryWh: Double { hourlyBatteryWh.reduce(0, +) }

    /// Merges several days (for a weekly view).
    public static func combined(_ days: [EnergyDay]) -> EnergyDay {
        var result = EnergyDay(day: days.map(\.day).sorted().last ?? "")
        for day in days {
            for (name, total) in day.apps {
                result.apps[name, default: AppTotal()].wh += total.wh
                result.apps[name, default: AppTotal()].batteryWh += total.batteryWh
            }
            for h in 0..<24 {
                result.hourlyWh[h] += day.hourlyWh[safe: h] ?? 0
                result.hourlyBatteryWh[h] += day.hourlyBatteryWh[safe: h] ?? 0
            }
        }
        return result
    }

    public static func key(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Battery health history

/// One reading per day of the battery's maximum capacity, plus daily charge habits.
public struct HealthHistory: Codable, Sendable, Equatable {
    public struct Record: Codable, Sendable, Equatable {
        public var day: String
        public var maximumCapacity: Double
        public var cycleCount: Int?
    }

    /// Time spent in conditions that wear lithium batteries faster.
    public struct Habits: Codable, Sendable, Equatable {
        /// On power at (nearly) 100%.
        public var minutesAtFull: Double = 0
        /// Charging with the battery at 35 °C or warmer.
        public var minutesChargingHot: Double = 0
    }

    public var records: [Record] = []
    public var habits: [String: Habits] = [:]

    public init() {}

    /// Stores today's reading (replacing an earlier one from the same day). Keeps 3 years.
    public mutating func record(day: String, maximumCapacity: Double, cycleCount: Int?) {
        records.removeAll { $0.day == day }
        records.append(Record(day: day, maximumCapacity: maximumCapacity, cycleCount: cycleCount))
        records.sort { $0.day < $1.day }
        if records.count > 1_100 { records.removeFirst(records.count - 1_100) }
    }

    public mutating func addHabits(day: String, seconds: TimeInterval, atFullOnPower: Bool, chargingHot: Bool) {
        guard seconds > 0 else { return }
        var h = habits[day] ?? Habits()
        if atFullOnPower { h.minutesAtFull += seconds / 60 }
        if chargingHot { h.minutesChargingHot += seconds / 60 }
        habits[day] = h
        if habits.count > 60 {
            for key in habits.keys.sorted().prefix(habits.count - 60) { habits[key] = nil }
        }
    }

    public struct Projection: Sendable, Equatable {
        /// Capacity change per year (negative = wearing).
        public var perYear: Double
        /// When capacity is expected to reach the threshold, if it is falling.
        public var reachesThreshold: Date?
    }

    /// Linear trend through the readings. Needs at least two readings `minimumSpanDays` apart.
    public func projection(threshold: Double = 0.8, minimumSpanDays: Int = 14, calendar: Calendar = .current) -> Projection? {
        let points: [(x: Double, y: Double)] = records.compactMap { r in
            guard let date = Self.date(r.day, calendar: calendar) else { return nil }
            return (date.timeIntervalSince1970 / 86_400, r.maximumCapacity)
        }
        guard points.count >= 2, let first = points.first, let last = points.last,
              last.x - first.x >= Double(minimumSpanDays)
        else { return nil }

        let n = Double(points.count)
        let meanX = points.map(\.x).reduce(0, +) / n
        let meanY = points.map(\.y).reduce(0, +) / n
        let sxx = points.map { ($0.x - meanX) * ($0.x - meanX) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let slope = points.map { ($0.x - meanX) * ($0.y - meanY) }.reduce(0, +) / sxx
        let intercept = meanY - slope * meanX

        var reaches: Date?
        if slope < 0 {
            let day = (threshold - intercept) / slope
            if day > last.x { reaches = Date(timeIntervalSince1970: day * 86_400) }
        }
        return Projection(perYear: slope * 365, reachesThreshold: reaches)
    }

    /// Average habits over the last `days` days that have data.
    public func recentHabits(days: Int = 7) -> Habits? {
        let recent = habits.keys.sorted().suffix(days).compactMap { habits[$0] }
        guard !recent.isEmpty else { return nil }
        let n = Double(recent.count)
        return Habits(minutesAtFull: recent.map(\.minutesAtFull).reduce(0, +) / n,
                      minutesChargingHot: recent.map(\.minutesChargingHot).reduce(0, +) / n)
    }

    /// Plain-language tips from recent habits. Empty when habits look fine.
    public func tips(days: Int = 7) -> [String] {
        guard let h = recentHabits(days: days) else { return [] }
        var tips: [String] = []
        if h.minutesAtFull >= 240 {
            tips.append("Your Mac sits plugged in at 100% for about \(Int((h.minutesAtFull / 60).rounded())) h a day. Keeping Optimized Battery Charging on (System Settings › Battery › ⓘ) lets macOS hold it lower and slows wear.")
        }
        if h.minutesChargingHot >= 30 {
            tips.append("The battery charges while warm (35 °C or more) about \(Int(h.minutesChargingHot.rounded())) min a day. Heat while charging wears batteries fastest; avoid heavy work on soft surfaces while plugged in.")
        }
        return tips
    }

    public static func date(_ day: String, calendar: Calendar) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}

// MARK: - Charger

/// Connected power adapter and charging state (public IOKit data).
public struct ChargerInfo: Codable, Sendable, Equatable {
    public var connected: Bool
    public var watts: Double?
    public var name: String?
    public var manufacturer: String?
    public var voltageMV: Int?
    public var currentMA: Int?
    public var isWireless: Bool?
    public var isCharging: Bool
    /// Power going into the battery, from the charger's reported current x voltage.
    public var chargingWatts: Double?
    /// Non-zero when macOS reports charging is slowed (raw code).
    public var slowChargingReason: Int?
    /// Non-zero when macOS is holding the charge (raw code), e.g. Optimized Battery Charging.
    public var notChargingReason: Int?
    /// Seconds charging was limited by temperature, if any.
    public var thermallyLimitedSeconds: Int?
    /// Power drawn from the charger right now (what a USB-C power meter shows), watts.
    public var inputWatts: Double?
    /// Live voltage and current at the charging port.
    public var inputVoltageMV: Int?
    public var inputCurrentMA: Int?

    public init(connected: Bool, watts: Double? = nil, name: String? = nil, manufacturer: String? = nil,
                voltageMV: Int? = nil, currentMA: Int? = nil, isWireless: Bool? = nil, isCharging: Bool = false,
                chargingWatts: Double? = nil, slowChargingReason: Int? = nil, notChargingReason: Int? = nil,
                thermallyLimitedSeconds: Int? = nil, inputWatts: Double? = nil,
                inputVoltageMV: Int? = nil, inputCurrentMA: Int? = nil) {
        self.connected = connected
        self.watts = watts
        self.name = name
        self.manufacturer = manufacturer
        self.voltageMV = voltageMV
        self.currentMA = currentMA
        self.isWireless = isWireless
        self.isCharging = isCharging
        self.chargingWatts = chargingWatts
        self.slowChargingReason = slowChargingReason
        self.notChargingReason = notChargingReason
        self.thermallyLimitedSeconds = thermallyLimitedSeconds
        self.inputWatts = inputWatts
        self.inputVoltageMV = inputVoltageMV
        self.inputCurrentMA = inputCurrentMA
    }

    /// Adapter wattage under which a laptop charges noticeably slower.
    public static func recommendedWatts(model: String?) -> Double {
        guard let model else { return 60 }
        if model.contains("MacBook Air") { return 30 }
        if model.contains("16") { return 96 }
        return 60
    }

    /// Plain-language verdict about charging speed.
    public func verdict(model: String?, level: Double?) -> (text: String, severity: Suggestion.Severity) {
        guard connected else { return ("No charger connected.", .info) }
        if let limited = thermallyLimitedSeconds, limited > 60, isCharging {
            return ("Charging is being slowed because the battery is warm.", .warning)
        }
        if !isCharging {
            if (level ?? 0) >= 0.99 { return ("Fully charged; running on the adapter.", .info) }
            if (notChargingReason ?? 0) != 0 {
                return ("macOS is holding the charge (for example Optimized Battery Charging or a charge limit).", .info)
            }
            return ("Connected, not charging.", .info)
        }
        if (slowChargingReason ?? 0) != 0 {
            return ("macOS reports slow charging (the adapter, cable or port may be limiting it).", .warning)
        }
        if let watts, watts < Self.recommendedWatts(model: model) {
            return ("Charging at full speed for a \(Int(watts)) W adapter. A higher-wattage adapter charges this Mac faster.", .info)
        }
        return ("Charging at full speed.", .info)
    }
}

// MARK: - Charge log

/// Battery level about once a minute over the last day, for the "Charge history" chart
/// and the time-to-80% estimate.
public struct ChargeLog: Codable, Sendable, Equatable {
    public struct Point: Codable, Sendable, Equatable {
        public var time: Date
        public var level: Double
        public var charging: Bool

        public init(time: Date, level: Double, charging: Bool) {
            self.time = time
            self.level = level
            self.charging = charging
        }
    }

    public static let interval: TimeInterval = 60
    public static let keep: TimeInterval = 24 * 3600

    public var points: [Point] = []

    public init(points: [Point] = []) {
        self.points = points
    }

    /// Adds a reading if a minute has passed since the last one (or the charging state changed).
    public mutating func record(_ point: Point) {
        if let last = points.last,
           point.time.timeIntervalSince(last.time) < Self.interval,
           last.charging == point.charging {
            return
        }
        points.append(point)
        let cutoff = point.time.addingTimeInterval(-Self.keep)
        if let first = points.firstIndex(where: { $0.time >= cutoff }), first > 0 {
            points.removeFirst(first)
        }
    }

    /// Points since `start`, split into runs wherever readings are more than `maxGap` apart (sleep, app not running).
    public func segments(since start: Date, maxGap: TimeInterval = 5 * 60) -> [[Point]] {
        var result: [[Point]] = []
        var current: [Point] = []
        for p in points where p.time >= start {
            if let last = current.last, p.time.timeIntervalSince(last.time) > maxGap {
                result.append(current)
                current = []
            }
            current.append(p)
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// Minutes until the level reaches `target` at the recent charging rate.
    /// Uses the latest unbroken charging run of the last `window` seconds; needs 5 minutes of it
    /// and a rising level. nil when not charging or already past the target.
    public func minutesToReach(_ target: Double, now: Date, window: TimeInterval = 20 * 60) -> Int? {
        guard let run = segments(since: now.addingTimeInterval(-window), maxGap: 3 * 60).last,
              let last = run.last, last.charging, last.level < target
        else { return nil }
        let charging = Array(run.reversed().prefix { $0.charging }.reversed())
        guard let first = charging.first else { return nil }
        let seconds = last.time.timeIntervalSince(first.time)
        let gained = last.level - first.level
        guard seconds >= 5 * 60, gained > 0 else { return nil }
        let perSecond = gained / seconds
        return Int(((target - last.level) / perSecond / 60).rounded())
    }
}
