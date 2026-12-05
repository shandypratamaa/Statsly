import AppKit
import Foundation
import Observation
import StatslyCore

/// Long-term records, stored locally in ~/Library/Application Support/Statsly:
/// - Energy/<yyyy-MM-dd>.json — watt-hours per app per day (kept 30 days)
/// - Impact/<yyyy-MM-dd>.json — CPU, memory, wake-ups, energy and active time per app per day
/// - BatteryHealth.json — daily maximum capacity and charging habits
/// - ChargeHistory.json — battery level once a minute over the last day
/// - DailyLog.json — per-day heat, load, battery and storage (weekly report; kept ~1 year)
///
/// Fed from every sample; saved once a minute, on day change and at quit.
@MainActor
@Observable
final class UsageLogs {
    static let keepDays = 30
    /// Gaps longer than this (sleep, a stalled sampler) are not counted as energy use.
    static let maxGap: TimeInterval = 30

    private(set) var today: EnergyDay
    /// App Impact: per-app CPU, memory, wake-ups, energy and active time today.
    private(set) var impactToday: ImpactDay
    private(set) var health: HealthHistory
    private(set) var charge: ChargeLog
    /// Bytes downloaded/uploaded per hour (Settings › Network › Data usage).
    private(set) var network: NetworkUsage
    /// One record per day Statsly ran (Weekly report). A missing day = Statsly wasn't running.
    private(set) var dayLog: DayLog

    @ObservationIgnored private var lastSample: Date?
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var terminationObserver: NSObjectProtocol?

    nonisolated static var directory: URL {
        URL.applicationSupportDirectory.appending(path: "Statsly", directoryHint: .isDirectory)
    }
    private static var energyDirectory: URL { directory.appending(path: "Energy", directoryHint: .isDirectory) }
    private static var impactDirectory: URL { directory.appending(path: "Impact", directoryHint: .isDirectory) }
    private static var healthFile: URL { directory.appending(path: "BatteryHealth.json") }
    private static var chargeFile: URL { directory.appending(path: "ChargeHistory.json") }
    private static var networkFile: URL { directory.appending(path: "NetworkUsage.json") }
    private static var dayLogFile: URL { directory.appending(path: "DailyLog.json") }

    /// Days of energy history to keep: "Monitoring history duration" when automatic cleanup is on.
    static var keepDaysSetting: Int {
        let d = UserDefaults.standard
        guard d.bool(forKey: Pref.autoCleanup) else { return 365 }
        return max(1, d.integer(forKey: Pref.historyRetentionHours) / 24)
    }

    init() {
        let key = EnergyDay.key(for: .now)
        today = Self.loadDay(key) ?? EnergyDay(day: key)
        impactToday = Self.loadImpact(key) ?? ImpactDay(day: key)
        health = Self.load(HealthHistory.self, from: Self.healthFile) ?? HealthHistory()
        charge = Self.load(ChargeLog.self, from: Self.chargeFile) ?? ChargeLog()
        network = Self.load(NetworkUsage.self, from: Self.networkFile) ?? NetworkUsage()
        dayLog = Self.load(DayLog.self, from: Self.dayLogFile) ?? DayLog()
        Self.pruneOldDays()
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.save() }
        }
    }

    func ingest(_ s: Snapshot) {
        let now = s.timestamp
        defer { lastSample = now }
        let key = EnergyDay.key(for: now)
        if let b = s.battery {
            charge.record(.init(time: now, level: b.level, charging: b.state == .charging))
        }
        if key != today.day {
            save()
            today = Self.loadDay(key) ?? EnergyDay(day: key)
            impactToday = Self.loadImpact(key) ?? ImpactDay(day: key)
        }
        // App Impact: one batch per process scan, over the scan's own interval.
        if let batch = ImpactFeed.shared.take(), batch.interval > 0, batch.interval <= Self.maxGap {
            let onBattery = s.battery?.state == .discharging
            impactToday.add(batch.samples, seconds: batch.interval, onBattery: onBattery,
                            systemWatts: onBattery ? s.battery?.drawWatts : nil)
        }
        guard let last = lastSample else {
            // First sample since launch: note battery and storage, count no time yet.
            dayLog.add(s, seconds: 0, day: key)
            return
        }
        let seconds = now.timeIntervalSince(last)
        guard seconds > 0, seconds <= Self.maxGap else {
            dayLog.add(s, seconds: 0, day: key)
            return
        }
        dayLog.add(s, seconds: seconds, day: key)

        let d = UserDefaults.standard
        if d.bool(forKey: Pref.trafficHistory), let n = s.network {
            network.add(download: d.bool(forKey: Pref.trackDownload) ? n.downloadBytesPerSecond : nil,
                        upload: d.bool(forKey: Pref.trackUpload) ? n.uploadBytesPerSecond : nil,
                        seconds: seconds, at: now)
        }

        if let energy = s.appEnergy {
            let hour = Calendar.current.component(.hour, from: now)
            today.add(energy, seconds: seconds, onBattery: s.battery?.state == .discharging, hour: hour)
        }
        if let b = s.battery {
            if let capacity = b.health, health.records.last?.day != key || health.records.last?.maximumCapacity != capacity {
                health.record(day: key, maximumCapacity: capacity, cycleCount: b.cycleCount)
            }
            let onPower = b.state != .discharging
            let hot = b.state == .charging && (s.thermal?.batteryCelsius ?? 0) >= 35
            health.addHabits(day: key, seconds: seconds, atFullOnPower: onPower && b.level >= 0.99, chargingHot: hot)
        }
        if now.timeIntervalSince(lastSave) >= 60 { save() }
    }

    /// Energy for the given days ("yyyy-MM-dd"), where recorded.
    func energy(for keys: [String]) -> [String: EnergyDay] {
        var result: [String: EnergyDay] = [:]
        for key in keys {
            if key == today.day { result[key] = today } else if let d = Self.loadDay(key) { result[key] = d }
        }
        return result
    }

    /// The last `count` days including today, oldest first. Missing days are skipped.
    func days(_ count: Int) -> [EnergyDay] {
        let calendar = Calendar.current
        return (0..<count).reversed().compactMap { offset -> EnergyDay? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: .now) else { return nil }
            let key = EnergyDay.key(for: date)
            return key == today.day ? today : Self.loadDay(key)
        }
    }

    /// App Impact for the last `count` days including today, oldest first. Missing days are skipped.
    func impactDays(_ count: Int) -> [ImpactDay] {
        let calendar = Calendar.current
        return (0..<count).reversed().compactMap { offset -> ImpactDay? in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: .now) else { return nil }
            let key = EnergyDay.key(for: date)
            return key == impactToday.day ? impactToday : Self.loadImpact(key)
        }
    }

    func save() {
        lastSave = .now
        Self.write(today, to: Self.energyDirectory.appending(path: "\(today.day).json"))
        impactToday.compact()
        Self.write(impactToday, to: Self.impactDirectory.appending(path: "\(impactToday.day).json"))
        Self.write(health, to: Self.healthFile)
        Self.write(charge, to: Self.chargeFile)
        network.prune(keepHours: max(1, UserDefaults.standard.integer(forKey: Pref.trafficHistoryHours)))
        Self.write(network, to: Self.networkFile)
        dayLog.prune()
        Self.write(dayLog, to: Self.dayLogFile)
    }

    /// After "Clear monitoring history": start fresh in memory too.
    func resetAfterClear(includingBatteryHealth: Bool) {
        today = EnergyDay(day: EnergyDay.key(for: .now))
        impactToday = ImpactDay(day: today.day)
        charge = ChargeLog()
        network = NetworkUsage()
        dayLog = DayLog()
        if includingBatteryHealth { health = HealthHistory() }
    }

    // MARK: Files

    private static func loadDay(_ key: String) -> EnergyDay? {
        load(EnergyDay.self, from: energyDirectory.appending(path: "\(key).json"))
    }

    private static func loadImpact(_ key: String) -> ImpactDay? {
        load(ImpactDay.self, from: impactDirectory.appending(path: "\(key).json"))
    }

    private static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    private static func write<T: Encodable>(_ value: T, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(value).write(to: url, options: .atomic)
        } catch {
            // Logs are optional; the live app keeps working.
        }
    }

    private static func pruneOldDays() {
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -keepDaysSetting, to: .now) else { return }
        let oldest = EnergyDay.key(for: cutoff)
        let files = [energyDirectory, impactDirectory].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }
        for file in files where file.pathExtension == "json" && file.deletingPathExtension().lastPathComponent < oldest {
            try? FileManager.default.removeItem(at: file)
        }
    }
}
