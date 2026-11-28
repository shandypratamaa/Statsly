import AppKit
import Foundation
import IOKit
import Metal
import Observation
import StatslyCore

/// Loads the static hardware report once and caches it for the app's lifetime.
/// `system_profiler` is slow, so it runs once, off the main actor.
@MainActor
@Observable
final class HardwareStore {
    private(set) var report: HardwareReport?
    @ObservationIgnored private var loading: Task<Void, Never>?

    func loadIfNeeded() {
        guard report == nil, loading == nil else { return }
        let displays = DisplayInfo.read()
        loading = Task {
            var report = await Task.detached(priority: .utility) { HardwareInfoProvider.read() }.value
            report.displays = displays
            self.report = report
        }
    }
}

/// Reads every static spec. Each source is independent; a failure leaves its fields nil.
nonisolated enum HardwareInfoProvider {
    static func read() -> HardwareReport {
        var r = HardwareReport()

        // sysctl (fast, public)
        r.chipName = string("machdep.cpu.brand_string")
        r.architecture = string("hw.machine")
        r.modelIdentifier = string("hw.model")
        r.totalCores = Sysctl.integer("hw.ncpu").map(Int.init)
        r.performanceCores = Sysctl.integer("hw.perflevel0.physicalcpu").map(Int.init)
        r.efficiencyCores = Sysctl.integer("hw.perflevel1.physicalcpu").map(Int.init)
        r.memoryBytes = Sysctl.integer("hw.memsize").map(UInt64.init)
        r.caches = caches()

        // Device tree: max clocks per cluster (best effort).
        r.efficiencyMaxMHz = maxClock(key: "voltage-states1-sram")
        r.performanceMaxMHz = maxClock(key: "voltage-states5-sram")

        // IORegistry: GPU core count, serial number.
        r.gpuCores = gpuCoreCount()
        r.serialNumber = platformString("IOPlatformSerialNumber")

        // OS
        let os = ProcessInfo.processInfo.operatingSystemVersion
        r.osVersion = os.patchVersion > 0
            ? "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
            : "\(os.majorVersion).\(os.minorVersion)"
        r.osBuild = string("kern.osversion")

        // system_profiler (slow): model name, firmware, memory type, GPU name, Metal.
        let profile = SystemProfiler.read()
        r.modelName = profile.modelName
        r.firmwareVersion = profile.firmware
        r.memoryType = profile.memoryType
        r.memoryManufacturer = profile.memoryManufacturer
        r.gpuName = profile.gpuName ?? r.chipName
        r.gpuCores = r.gpuCores ?? profile.gpuCores
        r.metalSupport = profile.metal ?? metalFallback()
        r.storageModel = profile.storageModel
        r.storageCapacity = profile.storageCapacity
        r.storageHealth = profile.storageHealth

        if let chip = r.chipName {
            r.memoryBandwidthGBps = ChipSpecs.memoryBandwidthGBps(chip: chip, gpuCores: r.gpuCores)
        }
        return r
    }

    private static func string(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let value = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return value.isEmpty ? nil : value
    }

    private static func caches() -> [HardwareReport.Cache] {
        func add(_ label: String, _ key: String, to list: inout [HardwareReport.Cache]) {
            if let bytes = Sysctl.integer(key), bytes > 0 {
                list.append(.init(label: label, bytes: UInt64(bytes)))
            }
        }
        var list: [HardwareReport.Cache] = []
        if (Sysctl.integer("hw.nperflevels") ?? 1) > 1 {
            add("L1 instruction (P core)", "hw.perflevel0.l1icachesize", to: &list)
            add("L1 data (P core)", "hw.perflevel0.l1dcachesize", to: &list)
            add("L2 (P cluster)", "hw.perflevel0.l2cachesize", to: &list)
            add("L1 instruction (E core)", "hw.perflevel1.l1icachesize", to: &list)
            add("L1 data (E core)", "hw.perflevel1.l1dcachesize", to: &list)
            add("L2 (E cluster)", "hw.perflevel1.l2cachesize", to: &list)
        } else {
            add("L1 instruction", "hw.l1icachesize", to: &list)
            add("L1 data", "hw.l1dcachesize", to: &list)
            add("L2", "hw.l2cachesize", to: &list)
            add("L3", "hw.l3cachesize", to: &list)
        }
        return list
    }

    private static func maxClock(key: String) -> Int? {
        ChipSpecs.maxMHz(fromFrequencyTable: FrequencyTables.raw(key))
    }

    private static func gpuCoreCount() -> Int? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return (IORegistryEntryCreateCFProperty(service, "gpu-core-count" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? NSNumber)?.intValue
    }

    private static func platformString(_ key: String) -> String? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? String
    }

    private static func metalFallback() -> String? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        return device.supportsFamily(.metal3) ? "Metal 3" : "Supported"
    }
}

/// Parsed `system_profiler -json` output. Only the fields Statsly shows are kept;
/// the serial number in that output is ignored (it is read from IORegistry instead).
nonisolated struct SystemProfiler {
    var modelName: String?
    var firmware: String?
    var memoryType: String?
    var memoryManufacturer: String?
    var gpuName: String?
    var gpuCores: Int?
    var metal: String?
    var storageModel: String?
    var storageCapacity: String?
    var storageHealth: String?

    static func read() -> SystemProfiler {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "-detailLevel", "mini", "SPHardwareDataType", "SPMemoryDataType", "SPDisplaysDataType", "SPNVMeDataType"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return SystemProfiler()
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return SystemProfiler() }
        return parse(data)
    }

    static func parse(_ data: Data) -> SystemProfiler {
        var p = SystemProfiler()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return p }

        if let hw = (root["SPHardwareDataType"] as? [[String: Any]])?.first {
            p.modelName = hw["machine_name"] as? String
            p.firmware = hw["boot_rom_version"] as? String
        }
        if let mem = (root["SPMemoryDataType"] as? [[String: Any]])?.first {
            p.memoryType = mem["dimm_type"] as? String
            p.memoryManufacturer = mem["dimm_manufacturer"] as? String
        }
        if let gpu = (root["SPDisplaysDataType"] as? [[String: Any]])?.first {
            p.gpuName = gpu["sppci_model"] as? String
            p.gpuCores = (gpu["sppci_cores"] as? String).flatMap(Int.init)
            if let family = gpu["spdisplays_mtlgpufamilysupport"] as? String {
                // "spdisplays_metal4" -> "Metal 4"
                let digits = family.drop { !$0.isNumber }
                p.metal = digits.isEmpty ? nil : "Metal \(digits)"
            }
        }
        // First NVMe drive; on Apple Silicon this is the internal SSD.
        if let controller = (root["SPNVMeDataType"] as? [[String: Any]])?.first,
           let drive = (controller["_items"] as? [[String: Any]])?.first {
            p.storageModel = (drive["device_model"] as? String) ?? (drive["_name"] as? String)
            p.storageCapacity = drive["size"] as? String
            p.storageHealth = drive["smart_status"] as? String
        }
        return p
    }
}

/// Connected displays from NSScreen (main actor).
@MainActor
enum DisplayInfo {
    static func read() -> [HardwareReport.Display] {
        NSScreen.screens.map { screen in
            let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
            let scale = screen.backingScaleFactor
            let size = screen.frame.size
            let fps = screen.maximumFramesPerSecond
            return HardwareReport.Display(
                name: screen.localizedName,
                isBuiltIn: CGDisplayIsBuiltin(id) != 0,
                isMain: screen == NSScreen.main,
                pointsWidth: Int(size.width), pointsHeight: Int(size.height),
                pixelsWidth: Int(size.width * scale), pixelsHeight: Int(size.height * scale),
                refreshHz: fps > 0 ? fps : nil,
                colorSpace: screen.colorSpace?.localizedName
            )
        }
    }
}

/// DVFS frequency tables from `IODeviceTree:/arm-io/pmgr`. Each `voltage-statesN-sram`
/// property is pairs of little-endian UInt32 (frequency, voltage).
/// Verified on M4: 1 = E cluster (8 states, kHz), 5 = P cluster (20 states, kHz),
/// 9 = GPU (leading 0 + 15 states, Hz).
nonisolated enum FrequencyTables {
    static let efficiencyKey = "voltage-states1-sram"
    static let performanceKey = "voltage-states5-sram"
    static let gpuKey = "voltage-states9-sram"

    static func raw(_ key: String) -> [UInt32] {
        let pmgr = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/arm-io/pmgr")
        guard pmgr != IO_OBJECT_NULL else { return [] }
        defer { IOObjectRelease(pmgr) }
        guard let data = IORegistryEntryCreateCFProperty(pmgr, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? Data, data.count >= 8
        else { return [] }
        return stride(from: 0, to: data.count - 7, by: 8).map { offset in
            data[data.startIndex + offset ..< data.startIndex + offset + 4]
                .enumerated().reduce(UInt32(0)) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
        }
    }

    static func mhz(_ key: String) -> [Int] {
        ChipSpecs.frequencyTableMHz(raw(key))
    }
}
