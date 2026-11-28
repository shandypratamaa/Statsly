import Foundation
import IOKit
import StatslyCore

/// Startup-volume capacity (public URL resource values) and live read/write speed
/// from `IOBlockStorageDriver` byte counters (summed over all block devices).
nonisolated final class StorageProvider: MetricProvider {
    /// Capacity changes slowly; refresh it this often instead of every tick.
    private let capacityRefresh: TimeInterval = 30

    private var capacity: (total: UInt64, available: UInt64)?
    private var capacityDate: Date?
    private var previous: (read: UInt64, write: UInt64, date: Date)?

    init() {
        if let counters = Self.ioCounters() {
            previous = (counters.read, counters.write, .now)
        }
    }

    func update(_ snapshot: inout Snapshot) {
        let now = snapshot.timestamp
        if capacityDate.map({ now.timeIntervalSince($0) >= capacityRefresh }) ?? true {
            capacity = Self.readCapacity() ?? capacity
            capacityDate = now
        }
        guard let capacity else { return }

        var readRate: Double?
        var writeRate: Double?
        if let current = Self.ioCounters() {
            if let previous {
                let interval = now.timeIntervalSince(previous.date)
                readRate = Rate.perSecond(previous: previous.read, current: current.read, interval: interval)
                writeRate = Rate.perSecond(previous: previous.write, current: current.write, interval: interval)
            }
            previous = (current.read, current.write, now)
        }

        snapshot.storage = StorageStats(
            totalBytes: capacity.total,
            availableBytes: capacity.available,
            readBytesPerSecond: readRate,
            writeBytesPerSecond: writeRate
        )
    }

    private static func readCapacity() -> (total: UInt64, available: UInt64)? {
        // A fresh URL each time: URL caches resource values per instance.
        let url = URL(fileURLWithPath: "/")
        guard let values = try? url.resourceValues(forKeys: [
            .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
        ]),
            let total = values.volumeTotalCapacity, total > 0,
            let available = values.volumeAvailableCapacityForImportantUsage
        else { return nil }
        return (UInt64(total), UInt64(max(available, 0)))
    }

    private static func ioCounters() -> (read: UInt64, write: UInt64)? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        var read: UInt64 = 0
        var write: UInt64 = 0
        var found = false
        while true {
            let service = IOIteratorNext(iterator)
            guard service != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(service) }
            guard let stats = IORegistryEntryCreateCFProperty(service, "Statistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
            else { continue }
            read &+= (stats["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
            write &+= (stats["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            found = true
        }
        return found ? (read, write) : nil
    }
}
