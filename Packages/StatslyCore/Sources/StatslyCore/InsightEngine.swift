import Foundation

/// A plain-language hint. Statsly only suggests; it never acts.
public struct Suggestion: Codable, Sendable, Equatable, Identifiable {
    public enum Severity: Int, Codable, Sendable, Comparable {
        case info, warning, critical
        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: String
    public var title: String
    public var reason: String
    public var severity: Severity

    public init(id: String, title: String, reason: String, severity: Severity) {
        self.id = id
        self.title = title
        self.reason = reason
        self.severity = severity
    }
}

/// Rule-based suggestions from live snapshots.
///
/// Each rule has a trigger condition that must hold for a while before it shows, and a
/// looser clear condition (hysteresis), so suggestions don't flicker on and off.
/// Time comes from `Snapshot.timestamp`, so tests can fast-forward.
public struct InsightEngine: Sendable {
    public struct Thresholds: Sendable {
        public var hotCelsius = 90.0
        public var hotClearCelsius = 85.0
        public var hotFor: TimeInterval = 60
        public var memoryFor: TimeInterval = 30
        public var swapWarningBytes: UInt64 = 4 * 1_073_741_824
        public var drainWatts = 15.0
        public var drainClearWatts = 12.0
        public var drainFor: TimeInterval = 120
        public var poorHealth = 0.80
        public var lowBatteryLevel = 0.20
        public var diskFreeFraction = 0.10
        public var heavyProcessCPU = 0.5
        public init() {}
    }

    public var thresholds: Thresholds
    private var trackers: [String: Tracker] = [:]

    private struct Tracker: Sendable {
        var since: Date?
        var active = false
    }

    public init(thresholds: Thresholds = Thresholds()) {
        self.thresholds = thresholds
    }

    /// Evaluates all rules for one snapshot. Most severe first.
    public mutating func evaluate(_ s: Snapshot) -> [Suggestion] {
        let t = thresholds
        let now = s.timestamp
        var out: [Suggestion] = []
        let topCPU = s.processes.max { $0.cpu < $1.cpu }
        let heavy = topCPU.flatMap { $0.cpu >= t.heavyProcessCPU ? $0 : nil }

        // 1. Hot Mac, ideally with a culprit.
        let cpuTemp = s.thermal?.cpuCelsius
        let state = s.thermal?.state ?? .nominal
        if sustained("hot", now: now, for: t.hotFor,
                     trigger: (cpuTemp ?? 0) >= t.hotCelsius || state >= .serious,
                     clear: (cpuTemp ?? 0) < t.hotClearCelsius && state < .serious) {
            var reason = cpuTemp.map { "The CPU is at \(Format.temperature($0))" } ?? "macOS reports the Mac is \(state.rawValue)"
            if state >= .serious { reason += " and macOS is slowing it down to cool off" }
            if let heavy {
                reason += ". \(heavy.name) is using \(Format.processCPU(heavy.cpu)) CPU. Quitting or pausing it should cool things down."
            } else {
                reason += ". Closing heavy apps or improving airflow helps."
            }
            out.append(Suggestion(id: "hot", title: "Your Mac is running hot", reason: reason,
                                  severity: state >= .critical ? .critical : .warning))
        }

        // 2. Memory pressure / heavy swapping.
        if let memory = s.memory {
            let tight = memory.pressure != .normal
            if sustained("memory", now: now, for: t.memoryFor,
                         trigger: tight || memory.swapUsedBytes >= t.swapWarningBytes,
                         clear: !tight && memory.swapUsedBytes < t.swapWarningBytes / 2) {
                var reason = "Memory pressure is \(memory.pressure.rawValue) and \(Format.bytes(memory.swapUsedBytes)) is swapped to disk, which slows everything down."
                if let biggest = s.processes.max(by: { $0.memoryBytes < $1.memoryBytes }) {
                    reason += " \(biggest.name) uses the most memory (\(Format.bytes(biggest.memoryBytes)))."
                }
                out.append(Suggestion(id: "memory", title: "Memory is running low", reason: reason,
                                      severity: memory.pressure == .critical ? .critical : .warning))
            }
        }

        // 3. Fast battery drain with a known cause.
        if let b = s.battery {
            let draw = b.drawWatts ?? 0
            if sustained("drain", now: now, for: t.drainFor,
                         trigger: b.state == .discharging && draw >= t.drainWatts,
                         clear: b.state != .discharging || draw < t.drainClearWatts) {
                var reason = "The battery is supplying \(Format.watts(draw))"
                if let left = b.minutesRemaining {
                    reason += ", about \(Format.minutes(left)) left"
                }
                if let heavy {
                    reason += ". \(heavy.name) is the busiest app right now."
                } else {
                    reason += "."
                }
                out.append(Suggestion(id: "drain", title: "Battery is draining fast", reason: reason, severity: .warning))
            }

            // 4. Low battery without Low Power Mode.
            if b.state == .discharging, b.level <= t.lowBatteryLevel, s.power?.lowPowerMode == false {
                out.append(Suggestion(id: "lowpower", title: "Turn on Low Power Mode",
                                      reason: "The battery is at \(Format.percent(b.level)). Low Power Mode (System Settings › Battery) makes it last longer.",
                                      severity: .info))
            }

            // 5. Worn battery (static, no timing needed).
            if let health = b.health, health < t.poorHealth {
                out.append(Suggestion(id: "health", title: "Battery health is low",
                                      reason: "The battery holds \(Format.percent(health)) of its original charge after \(b.cycleCount.map { "\($0) cycles" } ?? "heavy use"). Apple recommends service below 80%.",
                                      severity: .info))
            }
        }

        // 6. Startup disk nearly full.
        if let storage = s.storage, storage.totalBytes > 0,
           Double(storage.availableBytes) / Double(storage.totalBytes) < t.diskFreeFraction {
            out.append(Suggestion(id: "disk", title: "Startup disk is almost full",
                                  reason: "Only \(Format.storageBytes(storage.availableBytes)) is free. macOS needs free space for swap and updates; System Settings › General › Storage shows what to remove.",
                                  severity: .warning))
        }

        return out.sorted { $0.severity > $1.severity }
    }

    /// True while a rule is active. It becomes active after `trigger` has held for `duration`,
    /// and stays active until `clear` holds.
    private mutating func sustained(_ id: String, now: Date, for duration: TimeInterval, trigger: Bool, clear: Bool) -> Bool {
        var tracker = trackers[id] ?? Tracker()
        defer { trackers[id] = tracker }
        if tracker.active {
            if clear {
                tracker.active = false
                tracker.since = nil
            }
            return tracker.active
        }
        guard trigger else {
            tracker.since = nil
            return false
        }
        let since = tracker.since ?? now
        tracker.since = since
        if now.timeIntervalSince(since) >= duration {
            tracker.active = true
        }
        return tracker.active
    }
}
