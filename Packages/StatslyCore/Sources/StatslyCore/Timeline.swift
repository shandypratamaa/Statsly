import Foundation

// MARK: - Throttling

/// A stretch of time when the Mac slowed itself down.
public struct ThrottleEvent: Sendable, Equatable, Identifiable {
    public enum Reason: String, Sendable {
        /// macOS thermal state was serious or critical.
        case thermal
        /// P-cluster clock dropped well below its recent peak while the CPU was busy.
        case clockDrop
    }

    public var id: Date { start }
    public var start: Date
    public var end: Date
    public var reason: Reason
    /// Busiest app at the start of the event, if known.
    public var topProcess: String?
    public var peakCelsius: Double?
}

public enum ThrottleDetector {
    /// Clock must fall below this fraction of the recent peak to count as a drop.
    public static let clockDropRatio = 0.75
    /// …while the CPU is at least this busy (an idle CPU clocks down on purpose).
    public static let busyLoad = 0.6
    /// Samples further apart than this end an event.
    public static let maxGap: TimeInterval = 15

    /// Finds slowdown events in a time-ordered list of snapshots.
    public static func events(in history: [Snapshot]) -> [ThrottleEvent] {
        var events: [ThrottleEvent] = []
        var current: ThrottleEvent?
        var peakMHz = 0.0
        var lastTime: Date?

        for s in history {
            if let last = lastTime, s.timestamp.timeIntervalSince(last) > maxGap, let open = current {
                events.append(open)
                current = nil
            }
            lastTime = s.timestamp

            let mhz = s.cpu?.performanceMHz
            if let mhz { peakMHz = max(peakMHz * 0.995, mhz) } // slow decay so the peak tracks reality

            let thermal = (s.thermal?.state ?? .nominal) >= .serious
            let clockDrop: Bool = {
                guard let mhz, let load = s.cpu?.totalLoad, peakMHz > 0 else { return false }
                return load >= busyLoad && mhz < peakMHz * clockDropRatio
            }()

            if thermal || clockDrop {
                let reason: ThrottleEvent.Reason = thermal ? .thermal : .clockDrop
                if var open = current {
                    open.end = s.timestamp
                    if reason == .thermal { open.reason = .thermal }
                    open.peakCelsius = maxOptional(open.peakCelsius, s.thermal?.cpuCelsius)
                    current = open
                } else {
                    current = ThrottleEvent(
                        start: s.timestamp, end: s.timestamp, reason: reason,
                        topProcess: s.processes.max { $0.cpu < $1.cpu }?.name,
                        peakCelsius: s.thermal?.cpuCelsius
                    )
                }
            } else if let open = current {
                events.append(open)
                current = nil
            }
        }
        if let open = current { events.append(open) }
        return events
    }

    private static func maxOptional(_ a: Double?, _ b: Double?) -> Double? {
        switch (a, b) {
        case let (a?, b?): Swift.max(a, b)
        default: a ?? b
        }
    }
}

// MARK: - Drain attribution

public struct DrainShare: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String
    /// 0...1 of the energy (or CPU time) used by apps Statsly can see.
    public var share: Double
    /// Average power, when measured from macOS energy accounting.
    public var watts: Double? = nil
}

public enum DrainAttribution {
    /// Each app's share of app-attributable power. Uses billed energy when macOS reports
    /// it for enough apps, otherwise CPU time as a proxy. Returns the top `limit` plus
    /// "Other". Shares are of what apps use, not of the whole battery draw (the display,
    /// radios and system processes also draw power).
    public static func shares(_ processes: [ProcessUsage], limit: Int = 3) -> (shares: [DrainShare], basis: Basis) {
        let energyTotal = processes.compactMap(\.watts).reduce(0, +)
        let useEnergy = energyTotal > 0.2
        // Merge entries with the same name (one app can appear more than once).
        var merged: [String: Double] = [:]
        var order: [String] = []
        for p in processes {
            if merged[p.name] == nil { order.append(p.name) }
            merged[p.name, default: 0] += useEnergy ? (p.watts ?? 0) : p.cpu
        }
        let values: [(String, Double)] = order.map { ($0, merged[$0] ?? 0) }
        let total = values.map(\.1).reduce(0, +)
        guard total > 0 else { return ([], useEnergy ? .energy : .cpu) }

        let sorted = values.sorted { $0.1 > $1.1 }
        var result = sorted.prefix(limit).filter { $0.1 > 0 }.map { DrainShare(name: $0.0, share: $0.1 / total) }
        let rest = sorted.dropFirst(limit).map(\.1).reduce(0, +)
        if rest > 0 { result.append(DrainShare(name: "Other apps", share: rest / total)) }
        return (result, useEnergy ? .energy : .cpu)
    }

    public enum Basis: Sendable { case energy, cpu }

    /// Shares from macOS per-app energy (preferred: real watts, includes system processes).
    /// Top `limit` apps plus "Other apps".
    public static func shares(energy: [AppEnergy], limit: Int = 3) -> [DrainShare] {
        let named = energy.filter { $0.watts > 0 && $0.name != "Other apps" }.sorted { $0.watts > $1.watts }
        let preOther = energy.filter { $0.name == "Other apps" }.map(\.watts).reduce(0, +)
        let total = named.map(\.watts).reduce(0, +) + preOther
        guard total > 0 else { return [] }
        var result = named.prefix(limit).map { DrainShare(name: $0.name, share: $0.watts / total, watts: $0.watts) }
        let rest = named.dropFirst(limit).map(\.watts).reduce(0, +) + preOther
        if rest > 0 { result.append(DrainShare(name: "Other apps", share: rest / total, watts: rest)) }
        return result
    }

    /// "Google Chrome and Xcode account for 62% of app energy use right now."
    public static func sentence(_ shares: [DrainShare], basis: Basis) -> String? {
        let named = shares.filter { $0.name != "Other apps" }.prefix(2)
        guard let first = named.first else { return nil }
        let total = named.map(\.share).reduce(0, +)
        let who = named.count == 2 ? "\(first.name) and \(named[named.index(after: named.startIndex)].name)" : first.name
        let what = basis == .energy ? "the power apps are using" : "app CPU time"
        return "\(who) account\(named.count == 1 ? "s" : "") for \(Format.percent(total)) of \(what) right now."
    }
}

// MARK: - Session recording

/// A recorded session: snapshots written as JSON Lines (one snapshot per line), so a
/// crash mid-recording loses at most the last line.
public enum SessionFile {
    public static let fileExtension = "statslysession"

    public static func encodeLine(_ snapshot: Snapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(snapshot.redactedForRecording)
        data.append(0x0A)
        return data
    }

    /// Decodes every valid line; corrupt or partial lines are skipped.
    public static func decode(_ data: Data) -> [Snapshot] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Snapshot.self, from: Data($0)) }
    }
}

extension Snapshot {
    /// Recordings keep app names (useful for replay) but drop network identifiers.
    public var redactedForRecording: Snapshot {
        var copy = self
        copy.network?.localIPv4 = nil
        copy.network?.interfaceName = nil
        return copy
    }
}
