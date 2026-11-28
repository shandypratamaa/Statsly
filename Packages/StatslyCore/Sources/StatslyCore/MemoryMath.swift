import Foundation

public enum MemoryMath {
    /// Builds `MemoryStats` from raw `host_statistics64` page counts.
    ///
    /// "Used" follows Activity Monitor: app memory (internal minus purgeable pages)
    /// + wired + compressed. "Free" is the rest of physical memory.
    public static func stats(
        totalBytes: UInt64,
        pageSize: UInt64,
        internalPages: UInt64,
        purgeablePages: UInt64,
        wiredPages: UInt64,
        compressedPages: UInt64,
        swapUsedBytes: UInt64,
        pressureLevel: Int32
    ) -> MemoryStats {
        let app = internalPages > purgeablePages ? internalPages - purgeablePages : 0
        let wired = wiredPages * pageSize
        let compressed = compressedPages * pageSize
        let used = min(app * pageSize + wired + compressed, totalBytes)
        return MemoryStats(
            totalBytes: totalBytes,
            usedBytes: used,
            wiredBytes: wired,
            compressedBytes: compressed,
            freeBytes: totalBytes - used,
            swapUsedBytes: swapUsedBytes,
            pressure: pressure(fromKernelLevel: pressureLevel)
        )
    }

    /// `kern.memorystatus_vm_pressure_level`: 1 normal, 2 warning, 4 critical.
    public static func pressure(fromKernelLevel level: Int32) -> MemoryPressure {
        switch level {
        case 2: .warning
        case 4: .critical
        default: .normal
        }
    }
}
