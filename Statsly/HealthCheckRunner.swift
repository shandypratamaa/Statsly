import Foundation
import IOKit
import Observation
import StatslyCore

/// One-Click Diagnose: gathers real readings category by category (off the main thread where
/// it's slow), scores them with `HealthScoring`, and keeps the history. Read-only.
@MainActor
@Observable
final class HealthCheckRunner {
    static let shared = HealthCheckRunner()

    enum StepState: Equatable {
        case pending, running, done(HealthStatus)
    }

    private(set) var running = false
    private(set) var steps: [HealthCategory: StepState] = [:]
    private(set) var current: HealthCategory?
    /// What the current step is doing, e.g. "Sampling CPU for 6 seconds…".
    private(set) var detail = ""
    private(set) var history: [HealthReport] = []
    private var task: Task<Void, Never>?

    /// Seconds of live readings for performance and thermals.
    static let sampleSeconds = 6.0

    private init() {
        history = Self.load()
    }

    var latest: HealthReport? { history.last }

    func previous(to report: HealthReport) -> HealthReport? {
        guard let i = history.firstIndex(where: { $0.id == report.id }), i > 0 else { return nil }
        return history[i - 1]
    }

    func start(sampler: Sampler, hardware: HardwareStore, includeFiles: Bool) {
        guard !running else { return }
        running = true
        steps = Dictionary(uniqueKeysWithValues: HealthCategory.allCases.map { ($0, .pending) })
        task = Task { await run(sampler: sampler, hardware: hardware, includeFiles: includeFiles) }
    }

    func cancel() {
        task?.cancel()
        FileDiscoveryStore.shared.cancel()
    }

    /// Screenshots only: show sample reports (not saved).
    func showSample(_ reports: [HealthReport]) { history = reports }

    func deleteHistory() {
        history = []
        save()
    }

    // MARK: Run

    private func run(sampler: Sampler, hardware: HardwareStore, includeFiles: Bool) async {
        defer {
            running = false
            current = nil
            detail = ""
            sampler.setLive("healthCheck", false)
        }
        sampler.setLive("healthCheck", true)
        hardware.loadIfNeeded()
        var inputs = HealthInputs()
        var noFolders = false
        let started = Date.now

        // Performance: live samples over a few seconds.
        await step(.performance, "Sampling CPU, GPU and memory for \(Int(Self.sampleSeconds)) seconds…") {
            try? await Task.sleep(for: .seconds(Self.sampleSeconds))
            inputs.performance = Self.performance(sampler.history.elements.filter { $0.timestamp >= started })
            return HealthScoring.performance(inputs.performance).status
        }
        if Task.isCancelled { return }

        await step(.storage, "Checking free space and drive health…") {
            // S.M.A.R.T. comes from the hardware report (system_profiler); give it a moment.
            for _ in 0..<20 where hardware.report == nil { try? await Task.sleep(for: .milliseconds(250)) }
            inputs.storage = await Task.detached(priority: .userInitiated) { [latest = sampler.latest, report = hardware.report] in
                Self.storage(latest, report: report)
            }.value
            return HealthScoring.storage(inputs.storage).status
        }
        if Task.isCancelled { return }

        await step(.battery, "Reading battery health and cycles…") {
            let snapshot = sampler.latest
            inputs.hasBattery = snapshot?.battery != nil
            inputs.battery = await Task.detached(priority: .userInitiated) { Self.battery(snapshot) }.value
            return HealthScoring.battery(inputs.battery, hasBattery: inputs.hasBattery).status
        }
        if Task.isCancelled { return }

        await step(.thermals, "Checking temperatures, thermal pressure and fans…") {
            inputs.thermals = Self.thermals(sampler.history.elements.filter { $0.timestamp >= started }, latest: sampler.latest)
            return HealthScoring.thermals(inputs.thermals).status
        }
        if Task.isCancelled { return }

        await step(.system, "Reading macOS, uptime and background items…") {
            inputs.system = await Task.detached(priority: .userInitiated) { Self.system() }.value
            return HealthScoring.system(inputs.system).status
        }
        if Task.isCancelled { return }

        await step(.files, includeFiles ? "Looking for large, old and duplicate files…" : "Skipped") {
            guard includeFiles else { return .unavailable }
            guard !FileDiscoveryStore.roots().isEmpty else {
                noFolders = true
                return .unavailable
            }
            let store = FileDiscoveryStore.shared
            // Reuse a recent Junk Finder scan; otherwise scan now.
            if let r = store.result, Date.now.timeIntervalSince(r.finishedAt) < 3_600 {
                inputs.files = HealthInputs.Files(r)
            } else {
                let result: DiscoveryResult? = await withCheckedContinuation { done in
                    store.scan { done.resume(returning: $0) }
                }
                inputs.files = result.map(HealthInputs.Files.init)
            }
            return HealthScoring.files(inputs.files, diskBytes: inputs.storage?.totalBytes).status
        }
        if Task.isCancelled { return }

        var report = HealthScoring.evaluate(inputs, modelName: hardware.report?.modelName)
        if noFolders, let i = report.categories.firstIndex(where: { $0.category == .files }) {
            report.categories[i].note = "No folders are switched on in Junk Finder › Look in, so files weren't checked."
        }
        history.append(report)
        if history.count > 60 { history.removeFirst(history.count - 60) }
        save()
    }

    /// Runs one category with its animation states. Each step shows for at least a moment.
    private func step(_ c: HealthCategory, _ text: String, _ body: () async -> HealthStatus) async {
        current = c
        detail = text
        steps[c] = .running
        let begin = Date.now
        let status = await body()
        let shown = Date.now.timeIntervalSince(begin)
        if shown < 0.7 { try? await Task.sleep(for: .seconds(0.7 - shown)) }
        steps[c] = .done(status)
    }

    // MARK: Readings

    nonisolated static func performance(_ samples: [Snapshot]) -> HealthInputs.Performance? {
        let cpu = samples.compactMap { $0.cpu?.totalLoad }
        guard !cpu.isEmpty, let last = samples.last, let memory = last.memory else { return nil }
        let gpu = samples.compactMap { $0.gpu?.utilization }
        // Per app: average across samples (CPU), latest (memory).
        var cpuByApp: [String: Double] = [:]
        for s in samples { for p in s.processes { cpuByApp[p.name, default: 0] += p.cpu } }
        let topCPU = cpuByApp.map { (name: $0.key, cpu: $0.value / Double(samples.count)) }.sorted { $0.cpu > $1.cpu }.prefix(5)
        let topMemory = last.processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(5).map { (name: $0.name, bytes: $0.memoryBytes) }
        let seconds = (samples.last?.timestamp.timeIntervalSince(samples.first?.timestamp ?? .now)) ?? 0
        return .init(averageCPU: cpu.reduce(0, +) / Double(cpu.count), peakCPU: cpu.max() ?? 0,
                     averageGPU: gpu.isEmpty ? nil : gpu.reduce(0, +) / Double(gpu.count),
                     memoryUsedFraction: memory.usedFraction, memoryTotalBytes: memory.totalBytes,
                     swapBytes: memory.swapUsedBytes, pressure: memory.pressure,
                     topCPU: Array(topCPU), topMemory: Array(topMemory), seconds: max(seconds, 1))
    }

    nonisolated static func storage(_ s: Snapshot?, report: HardwareReport?) -> HealthInputs.Storage? {
        let root = URL(fileURLWithPath: "/")
        let values = try? root.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                                        .volumeAvailableCapacityForImportantUsageKey])
        let total = s?.storage?.totalBytes ?? values?.volumeTotalCapacity.map(UInt64.init) ?? 0
        let free = s?.storage?.availableBytes ?? values?.volumeAvailableCapacity.map(UInt64.init) ?? 0
        guard total > 0 else { return nil }
        return .init(totalBytes: total, availableBytes: free,
                     importantAvailableBytes: values?.volumeAvailableCapacityForImportantUsage.map { UInt64(max($0, 0)) },
                     smartStatus: report?.storageHealth, driveModel: report?.storageModel)
    }

    nonisolated static func battery(_ s: Snapshot?) -> HealthInputs.Battery? {
        guard let b = s?.battery else { return nil }
        // Capacities in mAh and the rated cycle count, straight from the battery controller.
        var design: Int?, full: Int?, rated = 1_000
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            // Some keys are top-level, others only inside BatteryData.
            let data = IORegistryEntryCreateCFProperty(service, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any]
            func int(_ key: String) -> Int? {
                (IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber)?.intValue
                    ?? (data?[key] as? NSNumber)?.intValue
            }
            design = int("DesignCapacity")
            full = int("NominalChargeCapacity") ?? int("AppleRawMaxCapacity")
            rated = int("DesignCycleCount9C") ?? 1_000
        }
        return .init(health: b.health, cycles: b.cycleCount, ratedCycles: rated, level: b.level, state: b.state,
                     designCapacity: design, fullCapacity: full)
    }

    nonisolated static func thermals(_ samples: [Snapshot], latest: Snapshot?) -> HealthInputs.Thermals? {
        let state: ThermalState = latest?.thermal?.state ?? {
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: .nominal
            case .fair: .fair
            case .serious: .serious
            case .critical: .critical
            @unknown default: .nominal
            }
        }()
        let cpu = samples.compactMap { $0.thermal?.cpuCelsius }
        let gpu = samples.compactMap { $0.thermal?.gpuCelsius }
        let fans = latest?.thermal?.fans ?? []
        return .init(state: state, cpuAverage: cpu.isEmpty ? nil : cpu.reduce(0, +) / Double(cpu.count), cpuPeak: cpu.max(),
                     gpuPeak: gpu.max(), ssd: latest?.thermal?.ssdCelsius,
                     fanFractions: fans.compactMap { f in f.maxRPM.map { f.rpm / max($0, 1) } },
                     fanRPMs: fans.map(\.rpm))
    }

    nonisolated static func system() -> HealthInputs.System {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let version = "macOS \(v.majorVersion).\(v.minorVersion)\(v.patchVersion > 0 ? ".\(v.patchVersion)" : "")"
        // Wall-clock time since boot (sleep included), from kern.boottime.
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        let uptime: Double? = sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 && boot.tv_sec > 0
            ? Date.now.timeIntervalSince1970 - Double(boot.tv_sec) : nil
        let folders = [URL.homeDirectory.appending(path: "Library/LaunchAgents"),
                       URL(fileURLWithPath: "/Library/LaunchAgents"), URL(fileURLWithPath: "/Library/LaunchDaemons")]
        let items = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasSuffix(".plist") && !$0.hasPrefix("com.apple.") }
                .map { ($0 as NSString).deletingPathExtension }
        }
        return .init(osVersion: version, uptimeSeconds: uptime, backgroundItems: Array(Set(items)).sorted(),
                     lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)
    }

    // MARK: History (on this Mac only)

    private static var file: URL { UsageLogs.directory.appending(path: "Diagnostics.json") }

    private static func load() -> [HealthReport] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HealthReport].self, from: data)) ?? []
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(history) else { return }
        try? FileManager.default.createDirectory(at: UsageLogs.directory, withIntermediateDirectories: true)
        try? data.write(to: Self.file, options: .atomic)
    }
}
