import Darwin
import Foundation
import IOKit
import StatslyCore

/// GPU utilization from the public IORegistry (`AGXAccelerator` → `PerformanceStatistics`
/// → `Device Utilization %`). No private API.
nonisolated final class GPUProvider: MetricProvider {
    private let service: io_service_t

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"))
    }

    deinit {
        if service != IO_OBJECT_NULL { IOObjectRelease(service) }
    }

    func update(_ snapshot: inout Snapshot) {
        guard service != IO_OBJECT_NULL,
              let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
              let percent = (stats["Device Utilization %"] as? NSNumber)?.doubleValue
        else { return }
        snapshot.gpu = GPUStats(utilization: min(max(percent / 100, 0), 1))
    }
}

/// CPU/GPU average clocks and GPU power from IOReport (private `libIOReport`, loaded with
/// `dlopen`; everything stays nil if any symbol or channel is missing).
///
/// Verified on Mac16,1 (M4) / macOS 27.0:
/// - "CPU Stats" / "CPU Core Performance States": channels ECPU0-5 (IDLE + 8 states),
///   PCPU0-3 (IDLE + 20 states), matching the device-tree tables.
/// - "GPU Stats" / "GPU Performance States": channel GPUPH (OFF + P1-P15).
/// - "Energy Model": "GPU Energy" in nJ works. "CPU Energy" reads 0 even under load on
///   this macOS build, so CPU power is not shown.
nonisolated final class IOReportProvider: MetricProvider {
    private typealias CopyChannelsFn = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias MergeFn = @convention(c) (CFMutableDictionary, CFDictionary, CFTypeRef?) -> Void
    private typealias CreateSubscriptionFn = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> OpaquePointer?
    private typealias CreateSamplesFn = @convention(c) (OpaquePointer, CFMutableDictionary?, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias DeltaFn = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias StringFn = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias IntegerFn = @convention(c) (CFDictionary, UnsafeMutablePointer<Int32>?) -> Int64
    private typealias StateCountFn = @convention(c) (CFDictionary) -> Int32
    private typealias StateNameFn = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias StateResidencyFn = @convention(c) (CFDictionary, Int32) -> Int64

    private struct API {
        let createSamples: CreateSamplesFn
        let delta: DeltaFn
        let group: StringFn
        let name: StringFn
        let unit: StringFn
        let integer: IntegerFn
        let stateCount: StateCountFn
        let stateName: StateNameFn
        let residency: StateResidencyFn
    }

    private let api: API
    private let subscription: OpaquePointer
    private let subscribed: CFMutableDictionary
    private var previous: (sample: CFDictionary, date: Date)?
    private let eTable = FrequencyTables.mhz(FrequencyTables.efficiencyKey)
    private let pTable = FrequencyTables.mhz(FrequencyTables.performanceKey)
    private let gpuTable = FrequencyTables.mhz(FrequencyTables.gpuKey)

    init?() {
        guard let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func symbol<T>(_ name: String, _: T.Type) -> T? {
            dlsym(lib, name).map { unsafeBitCast($0, to: T.self) }
        }
        guard let copyChannels = symbol("IOReportCopyChannelsInGroup", CopyChannelsFn.self),
              let merge = symbol("IOReportMergeChannels", MergeFn.self),
              let createSubscription = symbol("IOReportCreateSubscription", CreateSubscriptionFn.self),
              let createSamples = symbol("IOReportCreateSamples", CreateSamplesFn.self),
              let delta = symbol("IOReportCreateSamplesDelta", DeltaFn.self),
              let group = symbol("IOReportChannelGetGroup", StringFn.self),
              let name = symbol("IOReportChannelGetChannelName", StringFn.self),
              let unit = symbol("IOReportChannelGetUnitLabel", StringFn.self),
              let integer = symbol("IOReportSimpleGetIntegerValue", IntegerFn.self),
              let stateCount = symbol("IOReportStateGetCount", StateCountFn.self),
              let stateName = symbol("IOReportStateGetNameForIndex", StateNameFn.self),
              let residency = symbol("IOReportStateGetResidency", StateResidencyFn.self),
              let channels = copyChannels("Energy Model" as CFString, nil, 0, 0, 0)?.takeRetainedValue()
        else { return nil }

        for (group, subgroup) in [("CPU Stats", "CPU Core Performance States"), ("GPU Stats", "GPU Performance States")] {
            if let more = copyChannels(group as CFString, subgroup as CFString, 0, 0, 0)?.takeRetainedValue() {
                merge(channels, more, nil)
            }
        }
        var subscribed: Unmanaged<CFMutableDictionary>?
        guard let subscription = createSubscription(nil, channels, &subscribed, 0, nil),
              let subscribed = subscribed?.takeRetainedValue()
        else { return nil }

        self.api = API(createSamples: createSamples, delta: delta, group: group, name: name, unit: unit,
                       integer: integer, stateCount: stateCount, stateName: stateName, residency: residency)
        self.subscription = subscription
        self.subscribed = subscribed
        if let first = createSamples(subscription, subscribed, nil)?.takeRetainedValue() {
            previous = (first, .now)
        }
    }

    func update(_ snapshot: inout Snapshot) {
        guard let current = api.createSamples(subscription, subscribed, nil)?.takeRetainedValue() else { return }
        let now = snapshot.timestamp
        defer { previous = (current, now) }
        guard let previous,
              let delta = api.delta(previous.sample, current, nil)?.takeRetainedValue() as? [String: Any],
              let items = delta["IOReportChannels"] as? [CFDictionary]
        else { return }
        let seconds = now.timeIntervalSince(previous.date)
        guard seconds > 0 else { return }

        var eStates: [[(state: String, residency: Int64)]] = []
        var pStates: [[(state: String, residency: Int64)]] = []
        var gpuStates: [[(state: String, residency: Int64)]] = []
        var gpuJoules: Double?

        for item in items {
            let group = api.group(item)?.takeUnretainedValue() as String? ?? ""
            let name = api.name(item)?.takeUnretainedValue() as String? ?? ""
            switch group {
            case "Energy Model" where name == "GPU Energy":
                let value = Double(api.integer(item, nil))
                gpuJoules = Self.joules(value, unit: api.unit(item)?.takeUnretainedValue() as String? ?? "")
            case "CPU Stats" where name.hasPrefix("ECPU"):
                eStates.append(states(item))
            case "CPU Stats" where name.hasPrefix("PCPU"):
                pStates.append(states(item))
            case "GPU Stats" where name == "GPUPH":
                gpuStates.append(states(item))
            default:
                break
            }
        }

        if var cpu = snapshot.cpu {
            cpu.efficiencyMHz = DVFS.averageMHz(channels: eStates, tableMHz: eTable)
            cpu.performanceMHz = DVFS.averageMHz(channels: pStates, tableMHz: pTable)
            snapshot.cpu = cpu
        }
        if var gpu = snapshot.gpu {
            gpu.frequencyMHz = DVFS.averageMHz(channels: gpuStates, tableMHz: gpuTable)
            gpu.watts = gpuJoules.map { $0 / seconds }
            snapshot.gpu = gpu
        }
    }

    private func states(_ item: CFDictionary) -> [(state: String, residency: Int64)] {
        let count = api.stateCount(item)
        guard count > 0, count < 64 else { return [] }
        return (0..<count).map { i in
            (api.stateName(item, i)?.takeUnretainedValue() as String? ?? "", api.residency(item, i))
        }
    }

    private static func joules(_ value: Double, unit: String) -> Double? {
        switch unit.trimmingCharacters(in: .whitespaces) {
        case "nJ": value / 1e9
        case "uJ", "µJ": value / 1e6
        case "mJ": value / 1e3
        case "J": value
        default: nil
        }
    }
}
