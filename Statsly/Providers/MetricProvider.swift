import Foundation
import StatslyCore

/// One source of metrics. Each provider fills its own section of the snapshot.
///
/// Rules: never crash, never block for long. On any failure, leave the section nil.
/// Providers are owned by `SensorReader` and only touched from that actor.
nonisolated protocol MetricProvider: AnyObject {
    func update(_ snapshot: inout Snapshot)
}

/// Typed `sysctlbyname` reads. Returns nil on failure or size mismatch.
nonisolated enum Sysctl {
    static func value<T>(_ name: String, as type: T.Type = T.self) -> T? {
        var size = MemoryLayout<T>.size
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: MemoryLayout<T>.alignment)
        defer { buffer.deallocate() }
        guard sysctlbyname(name, buffer, &size, nil, 0) == 0, size == MemoryLayout<T>.size else { return nil }
        return buffer.load(as: T.self)
    }

    /// Integer sysctl of either width (some are `int`, some `int64`).
    static func integer(_ name: String) -> Int64? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return nil }
        switch size {
        case 4: return value(name, as: Int32.self).map(Int64.init)
        case 8: return value(name, as: Int64.self)
        default: return nil
        }
    }
}
