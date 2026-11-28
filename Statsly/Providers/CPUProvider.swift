import Darwin
import Foundation
import IOKit
import StatslyCore

/// Total and per-core CPU load from `host_processor_info` (public API).
nonisolated final class CPUProvider: MetricProvider {
    private let host = mach_host_self()
    private let kinds: [Int: CoreKind]
    private var previous: [CoreTicks]?

    init() {
        kinds = CoreTopology.read()
        previous = readTicks()
    }

    func update(_ snapshot: inout Snapshot) {
        guard let current = readTicks() else { return }
        defer { previous = current }
        guard let previous, let loads = CPULoad.loads(previous: previous, current: current) else { return }

        let cores = loads.enumerated().map { index, load in
            CoreLoad(index: index, kind: kinds[index] ?? .unknown, load: load)
        }
        snapshot.cpu = CPUStats(totalLoad: CPULoad.total(loads), cores: cores)
    }

    private func readTicks() -> [CoreTicks]? {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return nil }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(UInt(bitPattern: info)),
                vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride)
            )
        }

        let stride = Int(CPU_STATE_MAX)
        return (0..<Int(cpuCount)).map { cpu in
            let base = cpu * stride
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[base + Int(state)]) }
            return CoreTicks(
                user: ticks(CPU_STATE_USER),
                system: ticks(CPU_STATE_SYSTEM),
                idle: ticks(CPU_STATE_IDLE),
                nice: ticks(CPU_STATE_NICE)
            )
        }
    }
}

/// Maps logical CPU index to performance/efficiency, read from the device tree
/// (`IODeviceTree:/cpus/cpuN`, properties `logical-cpu-id` and `cluster-type`).
///
/// Verified on MacBook Pro Mac16,1 (M4, macOS 27.0): cpu0-5 = "E", cpu6-9 = "P".
/// Returns an empty map if the device tree is unreadable; cores then show as `.unknown`.
nonisolated enum CoreTopology {
    static func read() -> [Int: CoreKind] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != IO_OBJECT_NULL else { return [:] }
        defer { IOObjectRelease(cpus) }

        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }

        var result: [Int: CoreKind] = [:]
        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(entry) }

            guard let id = integer(property(entry, "logical-cpu-id")),
                  let cluster = property(entry, "cluster-type") as? Data,
                  let first = cluster.first
            else { continue }

            switch first {
            case UInt8(ascii: "P"): result[id] = .performance
            case UInt8(ascii: "E"): result[id] = .efficiency
            default: result[id] = .unknown
            }
        }
        return result
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The property is a number on M4; accept little-endian data too in case other chips differ.
    private static func integer(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let data = value as? Data, data.count >= 4 {
            return Int(data.prefix(4).enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) })
        }
        return nil
    }
}
