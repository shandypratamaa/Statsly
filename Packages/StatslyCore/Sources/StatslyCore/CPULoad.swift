import Foundation

/// Raw per-core tick counters as reported by `host_processor_info`.
/// The kernel counters are 32-bit and wrap around; `CPULoad` handles that.
public struct CoreTicks: Sendable, Equatable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

public enum CPULoad {
    /// Per-core load (0...1) between two tick readings.
    /// Returns nil when the readings cannot be compared (different core counts, empty).
    public static func loads(previous: [CoreTicks], current: [CoreTicks]) -> [Double]? {
        guard !current.isEmpty, previous.count == current.count else { return nil }
        return zip(previous, current).map { p, c in
            // Wrapping subtraction: correct across a single counter overflow.
            let busy = Double(c.user &- p.user) + Double(c.system &- p.system) + Double(c.nice &- p.nice)
            let idle = Double(c.idle &- p.idle)
            let total = busy + idle
            return total > 0 ? busy / total : 0
        }
    }

    /// Overall load: mean of per-core loads, each core weighted equally.
    public static func total(_ loads: [Double]) -> Double {
        loads.isEmpty ? 0 : loads.reduce(0, +) / Double(loads.count)
    }
}
