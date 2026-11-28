import Darwin
import Foundation
import StatslyCore

/// Memory, swap and pressure from `host_statistics64` and sysctl (public APIs).
nonisolated final class MemoryProvider: MetricProvider {
    private let host = mach_host_self()
    private let totalBytes: UInt64
    private let pageSize: UInt64

    init() {
        totalBytes = Sysctl.value("hw.memsize", as: UInt64.self) ?? 0
        var size: vm_size_t = 0
        pageSize = host_page_size(host, &size) == KERN_SUCCESS ? UInt64(size) : 16_384
    }

    func update(_ snapshot: inout Snapshot) {
        guard totalBytes > 0 else { return }

        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }

        let swapUsed = Sysctl.value("vm.swapusage", as: xsw_usage.self)?.xsu_used ?? 0
        let pressure = Sysctl.value("kern.memorystatus_vm_pressure_level", as: Int32.self) ?? 1

        snapshot.memory = MemoryMath.stats(
            totalBytes: totalBytes,
            pageSize: pageSize,
            internalPages: UInt64(vm.internal_page_count),
            purgeablePages: UInt64(vm.purgeable_count),
            wiredPages: UInt64(vm.wire_count),
            compressedPages: UInt64(vm.compressor_page_count),
            swapUsedBytes: swapUsed,
            pressureLevel: pressure
        )
    }
}
