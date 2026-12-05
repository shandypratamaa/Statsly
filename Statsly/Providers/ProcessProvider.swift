import Darwin
import Foundation
import Synchronization
import StatslyCore

/// Heaviest apps by CPU and memory (`proc_pid_rusage`, public), plus power per app from
/// macOS's own energy accounting (resource coalitions).
///
/// - CPU / memory: helper processes are grouped under their `.app` (all "Google Chrome
///   Helper" processes count as "Google Chrome"). Only the current user's processes can be
///   read this way, so root daemons are not in this list.
/// - Power: every process belongs to a resource coalition, which macOS uses to bill energy
///   to the app responsible (helpers, XPC services and child processes included; web pages
///   are billed to the browser). `coalition_info_resource_usage` reports the coalition's
///   energy in nanojoules and works for all coalitions, system daemons included.
///   Verified on Mac16,1 / macOS 27.0: 465 coalitions readable; a busy `yes` loop read ~6 W
///   and the total tracked SMC system power.
nonisolated final class ProcessProvider: MetricProvider {
    static let topByCPU = 8
    static let topByMemory = 3
    /// Apps kept by name; the rest are summed into "Other apps" so totals stay complete.
    static let topByEnergy = 20
    /// Scanning every process is the most expensive read, so it runs at most this often;
    /// samples in between reuse the last result (averaged over the longer window).
    static let minimumInterval: TimeInterval = 6

    private struct Sample {
        var cpuTicks: UInt64
        /// Wake-ups from idle so far (Activity Monitor's "Idle Wake Ups").
        var wakeups: UInt64
    }

    private struct ProcessName {
        let name: String
        /// True when the name comes from an .app bundle (a real app, not a daemon).
        let isApp: Bool
        /// ".../Google Chrome.app" for apps, for the icon.
        let bundlePath: String?
    }

    private var previous: [pid_t: Sample] = [:]
    private var previousEnergy: [UInt64: UInt64] = [:]
    private var previousDate: Date?
    private var names: [pid_t: ProcessName] = [:]
    private var lastProcesses: [ProcessUsage] = []
    private var lastEnergy: [AppEnergy]?
    private let ticksToNanos: Double

    init() {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        ticksToNanos = timebase.denom == 0 ? 1 : Double(timebase.numer) / Double(timebase.denom)
        let first = scan()
        previous = first.samples
        previousEnergy = first.coalitionEnergy
        previousDate = .now
    }

    func update(_ snapshot: inout Snapshot) {
        let now = snapshot.timestamp
        if let previousDate, now.timeIntervalSince(previousDate) < Self.minimumInterval {
            snapshot.processes = lastProcesses
            snapshot.appEnergy = lastEnergy
            return
        }
        let before = previous
        let energyBefore = previousEnergy
        let current = scan()
        defer {
            previous = current.samples
            previousEnergy = current.coalitionEnergy
            previousDate = now
        }
        guard let previousDate else { return }
        let interval = now.timeIntervalSince(previousDate)
        guard interval > 0 else { return }

        // Power per app from coalition energy.
        var wattsByApp: [String: Double] = [:]
        if Coalitions.isAvailable {
            for (cid, energy) in current.coalitionEnergy {
                guard let old = energyBefore[cid], energy >= old,
                      let members = current.members[cid],
                      let label = label(for: members)
                else { continue }
                wattsByApp[label, default: 0] += Double(energy - old) / 1e9 / interval
            }
            let sorted = wattsByApp
                .map { AppEnergy(name: $0.key, watts: $0.value) }
                .filter { $0.watts > 0 }
                .sorted { $0.watts > $1.watts }
            var kept = Array(sorted.prefix(Self.topByEnergy))
            let rest = sorted.dropFirst(Self.topByEnergy).map(\.watts).reduce(0, +)
            if rest > 0 { kept.append(AppEnergy(name: "Other apps", watts: rest)) }
            lastEnergy = kept
        } else {
            lastEnergy = nil
        }

        // CPU and memory per app.
        var apps: [String: ProcessUsage] = [:]
        var wakeupsByApp: [String: Double] = [:]
        for (pid, sample) in current.samples {
            guard let info = names[pid] else { continue }
            let name = info.name
            var cpu = 0.0
            if let old = before[pid], sample.cpuTicks >= old.cpuTicks {
                cpu = Double(sample.cpuTicks - old.cpuTicks) * ticksToNanos / 1e9 / interval
            }
            if let old = before[pid], sample.wakeups >= old.wakeups {
                wakeupsByApp[name, default: 0] += Double(sample.wakeups - old.wakeups) / interval
            }
            var app = apps[name] ?? ProcessUsage(name: name, cpu: 0, memoryBytes: 0, watts: wattsByApp[name], processCount: 0,
                                                 bundlePath: info.bundlePath)
            if app.bundlePath == nil { app.bundlePath = info.bundlePath }
            app.cpu += cpu
            app.memoryBytes += current.footprints[pid] ?? 0
            app.processCount += 1
            apps[name] = app
        }

        let byCPU = apps.values.sorted { $0.cpu > $1.cpu }.prefix(Self.topByCPU)
        let byMemory = apps.values.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(Self.topByMemory)
        var seen = Set<String>()
        lastProcesses = (Array(byCPU) + Array(byMemory))
            .filter { seen.insert($0.name).inserted }
            .sorted { $0.cpu > $1.cpu }

        snapshot.processes = lastProcesses
        snapshot.appEnergy = lastEnergy

        // Every app (not just the top few) for the App Impact ledger. Apps that only show up in
        // energy accounting (root daemons) get energy only.
        var impact: [AppImpactSample] = apps.values.compactMap { app in
            let wake = wakeupsByApp[app.name] ?? 0
            let watts = wattsByApp[app.name]
            guard app.bundlePath != nil || app.cpu >= 0.001 || (watts ?? 0) >= 0.01 || wake >= 1
                    || app.memoryBytes >= 20_000_000 else { return nil }
            return AppImpactSample(name: app.name, bundlePath: app.bundlePath, cpu: app.cpu, memoryBytes: app.memoryBytes,
                                   wakeupsPerSecond: wake, watts: watts)
        }
        for (name, watts) in wattsByApp where apps[name] == nil && watts >= 0.01 {
            impact.append(AppImpactSample(name: name, cpu: 0, memoryBytes: 0, wakeupsPerSecond: 0, watts: watts))
        }
        ImpactFeed.shared.publish(impact, interval: interval, at: now)
    }

    /// Name for a coalition: the app among its members (not an Apple helper if possible),
    /// otherwise the oldest process (lowest pid).
    private func label(for members: [pid_t]) -> String? {
        let named = members.sorted().compactMap { names[$0] }
        return named.first { $0.isApp && !$0.name.hasPrefix("com.apple.") }?.name
            ?? named.first { $0.isApp }?.name
            ?? named.first?.name
    }

    private func scan() -> (samples: [pid_t: Sample], footprints: [pid_t: UInt64],
                            members: [UInt64: [pid_t]], coalitionEnergy: [UInt64: UInt64]) {
        let pids = Self.allPIDs()
        var samples: [pid_t: Sample] = [:]
        var footprints: [pid_t: UInt64] = [:]
        var members: [UInt64: [pid_t]] = [:]
        samples.reserveCapacity(pids.count)

        for pid in pids where pid > 0 {
            if names[pid] == nil, let name = Self.processName(pid: pid) {
                names[pid] = name
            }
            if Coalitions.isAvailable, let cid = Coalitions.id(of: pid) {
                members[cid, default: []].append(pid)
            }

            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
                }
            }
            guard result == 0 else { continue }
            samples[pid] = Sample(cpuTicks: usage.ri_user_time &+ usage.ri_system_time,
                                  wakeups: usage.ri_pkg_idle_wkups)
            footprints[pid] = usage.ri_phys_footprint
        }

        var energy: [UInt64: UInt64] = [:]
        for cid in members.keys {
            if let value = Coalitions.energy(cid) { energy[cid] = value }
        }
        // Forget names of processes that exited (pids get reused).
        let alive = Set(pids)
        names = names.filter { alive.contains($0.key) }
        return (samples, footprints, members, energy)
    }

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        return filled > 0 ? Array(pids.prefix(Int(filled))) : []
    }

    private static func processName(pid: pid_t) -> ProcessName? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        let path = String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let bundle = path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
        return ProcessName(name: name(fromPath: path), isApp: bundle != nil, bundlePath: bundle)
    }

    /// Used by the `--print-processes` debug flag.
    static func appName(pid: pid_t) -> String? {
        processName(pid: pid)?.name
    }

    /// "/Applications/Google Chrome.app/Contents/Frameworks/…/Google Chrome Helper" → "Google Chrome".
    static func name(fromPath path: String) -> String {
        let components = path.split(separator: "/")
        if let app = components.first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        let last = components.last.map(String.init) ?? path
        return friendlyNames[last] ?? last
    }

    /// Shared system helpers that serve several apps; named so people know what they are.
    static let friendlyNames: [String: String] = [
        "com.apple.WebKit.WebContent": "Web pages (WebKit)",
        "com.apple.WebKit.GPU": "Web graphics (WebKit)",
        "com.apple.WebKit.Networking": "Web networking (WebKit)",
        "kernel_task": "macOS kernel",
        "WindowServer": "WindowServer (display)",
    ]
}

/// Resource coalitions: macOS's grouping of an app with its helpers for energy billing.
/// `coalition_info_resource_usage` is exported by libsystem_kernel but not in the public
/// SDK headers, so it is loaded with `dlsym`; everything degrades to "unavailable".
nonisolated enum Coalitions {
    private typealias ResourceUsageFn = @convention(c) (UInt64, UnsafeMutableRawPointer, Int) -> Int32

    private static let resourceUsage: ResourceUsageFn? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "coalition_info_resource_usage") else { return nil }
        return unsafeBitCast(symbol, to: ResourceUsageFn.self)
    }()

    static var isAvailable: Bool { resourceUsage != nil }

    /// `struct coalition_resource_usage` (xnu sys/coalition.h): `energy` is the 12th
    /// UInt64 field, in nanojoules. The buffer is oversized so newer, longer structs fit.
    private static let energyOffset = 11 * MemoryLayout<UInt64>.size
    private static let bufferSize = 2048

    /// PROC_PIDCOALITIONINFO = 20; the first UInt64 is the resource coalition id.
    static func id(of pid: pid_t) -> UInt64? {
        var info = [UInt64](repeating: 0, count: 5)
        let result = info.withUnsafeMutableBytes {
            proc_pidinfo(pid, 20, 0, $0.baseAddress, Int32($0.count))
        }
        return result > 0 && info[0] != 0 ? info[0] : nil
    }

    static func energy(_ coalition: UInt64) -> UInt64? {
        guard let resourceUsage else { return nil }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 8)
        defer { buffer.deallocate() }
        buffer.initializeMemory(as: UInt8.self, repeating: 0, count: bufferSize)
        guard resourceUsage(coalition, buffer, bufferSize) == 0 else { return nil }
        return buffer.load(fromByteOffset: energyOffset, as: UInt64.self)
    }
}

/// Hands each process scan's per-app figures to the App Impact ledger. A scan runs every
/// ~6 s; the ledger takes the latest one once per scan, so nothing is counted twice.
nonisolated final class ImpactFeed: Sendable {
    static let shared = ImpactFeed()

    struct Batch: Sendable {
        var samples: [AppImpactSample]
        var interval: TimeInterval
        var date: Date
    }

    private let pending = Mutex<Batch?>(nil)

    func publish(_ samples: [AppImpactSample], interval: TimeInterval, at date: Date) {
        pending.withLock { $0 = Batch(samples: samples, interval: interval, date: date) }
    }

    /// The scan since the last call, if any.
    func take() -> Batch? {
        pending.withLock { value in
            defer { value = nil }
            return value
        }
    }
}
