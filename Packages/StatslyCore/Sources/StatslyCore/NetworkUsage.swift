import Foundation

/// Bytes downloaded and uploaded per hour, built from the live rates. Local only.
public struct NetworkUsage: Codable, Sendable, Equatable {
    public struct Hour: Codable, Sendable, Equatable {
        public var start: Date
        public var downloaded: Double
        public var uploaded: Double
    }

    /// Oldest first.
    public private(set) var hours: [Hour] = []

    public init() {}

    /// Adds `seconds` of traffic at the given rates (bytes per second) ending at `time`.
    public mutating func add(download: Double?, upload: Double?, seconds: Double, at time: Date) {
        guard seconds > 0, seconds <= 60 else { return }
        let start = Calendar.current.dateInterval(of: .hour, for: time)?.start ?? time
        if hours.last?.start != start { hours.append(Hour(start: start, downloaded: 0, uploaded: 0)) }
        hours[hours.count - 1].downloaded += max(download ?? 0, 0) * seconds
        hours[hours.count - 1].uploaded += max(upload ?? 0, 0) * seconds
    }

    /// Drops hours older than `maxHours` before `now`.
    public mutating func prune(keepHours maxHours: Int, now: Date = .now) {
        let cutoff = now.addingTimeInterval(-Double(maxHours) * 3600)
        hours.removeAll { $0.start < cutoff.addingTimeInterval(-3600) }
    }

    /// Totals over the last `hours` hours.
    public func total(lastHours count: Int, now: Date = .now) -> (downloaded: Double, uploaded: Double) {
        let cutoff = now.addingTimeInterval(-Double(count) * 3600)
        let recent = hours.filter { $0.start.addingTimeInterval(3600) > cutoff }
        return (recent.map(\.downloaded).reduce(0, +), recent.map(\.uploaded).reduce(0, +))
    }

    /// Per-day totals for the last `days` days, oldest first (missing days are zero).
    public func daily(days: Int, now: Date = .now) -> [(day: Date, downloaded: Double, uploaded: Double)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today),
                  let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let inDay = hours.filter { $0.start >= day && $0.start < next }
            return (day, inDay.map(\.downloaded).reduce(0, +), inDay.map(\.uploaded).reduce(0, +))
        }
    }
}
