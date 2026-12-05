import Foundation

// MARK: - App impact

/// One app's use over one sampling interval, measured by Statsly's process sampler.
public struct AppImpactSample: Sendable, Equatable {
    public var name: String
    /// ".../Google Chrome.app" for apps, for the icon. nil for daemons and tools.
    public var bundlePath: String?
    /// Average cores in use over the interval (1.0 = one full core).
    public var cpu: Double
    /// Physical footprint (Activity Monitor's "Memory").
    public var memoryBytes: UInt64
    /// Wake-ups from idle per second, Activity Monitor's "Idle Wake Ups".
    public var wakeupsPerSecond: Double
    /// Power macOS billed to the app, when available.
    public var watts: Double?

    public init(name: String, bundlePath: String? = nil, cpu: Double, memoryBytes: UInt64, wakeupsPerSecond: Double,
                watts: Double? = nil) {
        self.name = name
        self.bundlePath = bundlePath
        self.cpu = cpu
        self.memoryBytes = memoryBytes
        self.wakeupsPerSecond = wakeupsPerSecond
        self.watts = watts
    }
}

/// What the App Impact ranking is sorted by.
public enum ImpactMetric: String, CaseIterable, Identifiable, Sendable {
    case energy, cpu, memory, wakeups

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .energy: "Energy"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .wakeups: "Wake-ups"
        }
    }

    /// One line on what the number means.
    public var explanation: String {
        switch self {
        case .energy: "Energy macOS billed to each app, helpers included."
        case .cpu: "Processor time used. 1 hour = one core busy for an hour."
        case .memory: "Average memory while the app was running. Share is memory over time."
        case .wakeups: "How often the app woke the processor from idle. Frequent wake-ups cost battery even at low CPU."
        }
    }
}

/// Per-app use over one day, added up from every sample while Statsly runs.
public struct ImpactDay: Codable, Sendable, Equatable {
    public struct Totals: Codable, Sendable, Equatable {
        /// Core-seconds of CPU time.
        public var cpuSeconds = 0.0
        /// Memory footprint × seconds running (for the average and the share).
        public var memoryByteSeconds = 0.0
        public var wakeups = 0.0
        public var wh = 0.0
        public var batteryWh = 0.0
        /// Time the app was running while Statsly sampled.
        public var runningSeconds = 0.0
        /// Time it was doing something (at least 1% of a core or 0.1 W).
        public var activeSeconds = 0.0
        public var batteryActiveSeconds = 0.0
        public var bundlePath: String?

        public init() {}

        mutating func merge(_ o: Totals) {
            cpuSeconds += o.cpuSeconds
            memoryByteSeconds += o.memoryByteSeconds
            wakeups += o.wakeups
            wh += o.wh
            batteryWh += o.batteryWh
            runningSeconds += o.runningSeconds
            activeSeconds += o.activeSeconds
            batteryActiveSeconds += o.batteryActiveSeconds
            if bundlePath == nil { bundlePath = o.bundlePath }
        }
    }

    /// Thresholds for "active".
    public static let activeCPU = 0.01
    public static let activeWatts = 0.1

    /// "yyyy-MM-dd" in the local calendar (same keys as `EnergyDay`).
    public var day: String
    public var apps: [String: Totals] = [:]
    /// Time Statsly measured, all and on battery.
    public var sampledSeconds = 0.0
    public var batterySeconds = 0.0
    /// Battery energy used while measured, from the battery's own power reading (Wh).
    public var batteryDrainWh = 0.0

    public init(day: String) {
        self.day = day
    }

    /// Adds one sampling interval. `systemWatts` is the battery discharge power, when known.
    public mutating func add(_ samples: [AppImpactSample], seconds: TimeInterval, onBattery: Bool, systemWatts: Double? = nil) {
        guard seconds > 0 else { return }
        sampledSeconds += seconds
        if onBattery {
            batterySeconds += seconds
            if let systemWatts, systemWatts > 0 { batteryDrainWh += systemWatts * seconds / 3600 }
        }
        for s in samples {
            var t = apps[s.name] ?? Totals()
            if t.bundlePath == nil { t.bundlePath = s.bundlePath }
            t.cpuSeconds += max(s.cpu, 0) * seconds
            t.memoryByteSeconds += Double(s.memoryBytes) * seconds
            t.wakeups += max(s.wakeupsPerSecond, 0) * seconds
            t.runningSeconds += seconds
            let wh = max(s.watts ?? 0, 0) * seconds / 3600
            t.wh += wh
            let active = s.cpu >= Self.activeCPU || (s.watts ?? 0) >= Self.activeWatts
            if active { t.activeSeconds += seconds }
            if onBattery {
                t.batteryWh += wh
                if active { t.batteryActiveSeconds += seconds }
            }
            apps[s.name] = t
        }
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public var id: String { name }
        public var name: String
        public var bundlePath: String?
        /// In the metric's unit: Wh, core-seconds, average bytes, wake-ups per second.
        public var value: Double
        /// Share of all apps' total for the metric, 0...1.
        public var share: Double
        public var totals: Totals
    }

    /// Apps ranked by `metric`, highest first.
    public func ranked(_ metric: ImpactMetric) -> [Row] {
        func amount(_ t: Totals) -> Double {
            switch metric {
            case .energy: t.wh
            case .cpu: t.cpuSeconds
            case .memory: t.memoryByteSeconds
            case .wakeups: t.wakeups
            }
        }
        let total = apps.values.map(amount).reduce(0, +)
        guard total > 0 else { return [] }
        return apps.compactMap { name, t -> Row? in
            let a = amount(t)
            guard a > 0 else { return nil }
            let value: Double = switch metric {
            case .memory: t.runningSeconds > 0 ? t.memoryByteSeconds / t.runningSeconds : 0
            case .wakeups: t.runningSeconds > 0 ? t.wakeups / t.runningSeconds : 0
            default: a
            }
            return Row(name: name, bundlePath: t.bundlePath, value: value, share: a / total, totals: t)
        }
        .sorted { $0.share != $1.share ? $0.share > $1.share : $0.name < $1.name }
    }

    /// Apps that used the battery, by energy; `share` is the share of all app energy on battery.
    public func batteryRanking() -> [Row] {
        let total = apps.values.map(\.batteryWh).reduce(0, +)
        return apps.compactMap { name, t -> Row? in
            guard t.batteryWh > 0 || t.batteryActiveSeconds > 0 else { return nil }
            return Row(name: name, bundlePath: t.bundlePath, value: t.batteryWh,
                       share: total > 0 ? t.batteryWh / total : 0, totals: t)
        }
        .sorted { $0.value != $1.value ? $0.value > $1.value : $0.totals.batteryActiveSeconds > $1.totals.batteryActiveSeconds }
    }

    /// Several days merged (Yesterday + Today, last 7 days).
    public static func combined(_ days: [ImpactDay]) -> ImpactDay {
        var result = ImpactDay(day: days.map(\.day).sorted().last ?? "")
        for d in days {
            result.sampledSeconds += d.sampledSeconds
            result.batterySeconds += d.batterySeconds
            result.batteryDrainWh += d.batteryDrainWh
            for (name, t) in d.apps {
                var r = result.apps[name] ?? Totals()
                r.merge(t)
                result.apps[name] = r
            }
        }
        return result
    }

    /// Small daemons that barely ran are dropped before saving, so a day file stays small.
    public mutating func compact(keep: Int = 300) {
        guard apps.count > keep else { return }
        let scored = apps.map { ($0.key, $0.value.wh * 3600 + $0.value.cpuSeconds + $0.value.memoryByteSeconds / 1e9) }
            .sorted { $0.1 > $1.1 }
        let kept = Set(scored.prefix(keep).map(\.0))
        apps = apps.filter { kept.contains($0.key) }
    }
}

// MARK: - Startup time

/// One startup of the Mac, measured from process start times (no logs needed):
/// - power on → the login screen (WindowServer started),
/// - login → the desktop (Finder started for the user).
public struct StartupRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { bootDate }
    /// When the kernel started (`kern.boottime`).
    public var bootDate: Date
    /// Seconds from boot to the login screen.
    public var toLoginScreen: Double?
    /// When the user logged in on the console.
    public var loginDate: Date?
    /// Seconds from login to the desktop.
    public var loginToDesktop: Double?

    public init(bootDate: Date, toLoginScreen: Double?, loginDate: Date?, loginToDesktop: Double?) {
        self.bootDate = bootDate
        self.toLoginScreen = toLoginScreen
        self.loginDate = loginDate
        self.loginToDesktop = loginToDesktop
    }

    /// Builds a record from raw start times. Values outside sane bounds become nil.
    public static func measure(boot: Date, windowServerStart: Date?, login: Date?, desktopStart: Date?) -> StartupRecord {
        func span(_ a: Date?, _ b: Date?) -> Double? {
            guard let a, let b else { return nil }
            let s = b.timeIntervalSince(a)
            return (0...900).contains(s) ? s : nil
        }
        // With FileVault the password is typed before boot, so the console login can be
        // earlier than the login screen; desktop time then counts from the login screen.
        let loginStart: Date? = switch (login, windowServerStart) {
        case let (l?, w?): max(l, w)
        case let (l?, nil): l
        default: nil
        }
        return StartupRecord(bootDate: boot, toLoginScreen: span(boot, windowServerStart),
                             loginDate: login, loginToDesktop: span(loginStart, desktopStart))
    }
}

/// Startups recorded while Statsly was installed, newest last.
public struct StartupHistory: Codable, Sendable, Equatable {
    public static let keep = 60
    public var records: [StartupRecord] = []

    public init(records: [StartupRecord] = []) {
        self.records = records
    }

    /// Adds or replaces the record for the same boot.
    public mutating func record(_ r: StartupRecord) {
        if let i = records.firstIndex(where: { abs($0.bootDate.timeIntervalSince(r.bootDate)) < 2 }) {
            records[i] = r
        } else {
            records.append(r)
            records.sort { $0.bootDate < $1.bootDate }
        }
        if records.count > Self.keep { records.removeFirst(records.count - Self.keep) }
    }

    public var latest: StartupRecord? { records.last }

    /// Median of earlier startups (not the latest) for one measurement.
    public func usual(_ value: KeyPath<StartupRecord, Double?>) -> Double? {
        let earlier = records.dropLast().compactMap { $0[keyPath: value] }.sorted()
        guard earlier.count >= 3 else { return nil }
        let mid = earlier.count / 2
        return earlier.count % 2 == 1 ? earlier[mid] : (earlier[mid - 1] + earlier[mid]) / 2
    }

    /// "Slower than usual" when the latest is 30% and 10 s above the usual time.
    public func isSlower(_ value: KeyPath<StartupRecord, Double?>) -> Bool {
        guard let latest = latest?[keyPath: value], let usual = usual(value) else { return false }
        return latest > usual * 1.3 && latest - usual >= 10
    }
}

// MARK: - Crash reports

/// One crash report from ~/Library/Logs/DiagnosticReports (.ips), in plain words.
public struct CrashReport: Sendable, Equatable, Identifiable {
    public var id: String { path }
    public var path: String
    public var appName: String
    public var bundleID: String?
    public var version: String?
    public var date: Date
    public var exceptionType: String?
    public var signal: String?
    public var terminationNamespace: String?
    public var terminationIndicator: String?
    /// The developer's short reason, when the report has one.
    public var reason: String?

    public init(path: String, appName: String, bundleID: String?, version: String?, date: Date, exceptionType: String?,
                signal: String?, terminationNamespace: String?, terminationIndicator: String?, reason: String?) {
        self.path = path
        self.appName = appName
        self.bundleID = bundleID
        self.version = version
        self.date = date
        self.exceptionType = exceptionType
        self.signal = signal
        self.terminationNamespace = terminationNamespace
        self.terminationIndicator = terminationIndicator
        self.reason = reason
    }

    /// Crash report kinds: 309 (current) and 109 (older macOS).
    static let crashBugTypes: Set<String> = ["309", "109"]

    /// Parses an .ips file: a one-line JSON header, then the JSON report. nil for other report
    /// kinds (hangs, resource reports, diagnostics) or unreadable text.
    public static func parse(_ text: String, path: String) -> CrashReport? {
        let parts = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
        guard let headerLine = parts.first,
              let header = try? JSONSerialization.jsonObject(with: Data(headerLine.utf8)) as? [String: Any],
              let bugType = header["bug_type"] as? String, crashBugTypes.contains(bugType)
        else { return nil }
        let body = parts.count > 1 ? (try? JSONSerialization.jsonObject(with: Data(parts[1].utf8)) as? [String: Any]) : nil
        guard let name = (header["app_name"] as? String) ?? (header["name"] as? String) ?? (body?["procName"] as? String),
              let stamp = header["timestamp"] as? String, let date = Self.date(stamp)
        else { return nil }
        let exception = body?["exception"] as? [String: Any]
        let termination = body?["termination"] as? [String: Any]
        let reasons = (termination?["reasons"] as? [String]) ?? []
        let asi = (body?["asi"] as? [String: [String]])?.values.flatMap { $0 } ?? []
        return CrashReport(path: path, appName: name, bundleID: header["bundleID"] as? String,
                           version: header["app_version"] as? String, date: date,
                           exceptionType: exception?["type"] as? String, signal: exception?["signal"] as? String,
                           terminationNamespace: termination?["namespace"] as? String,
                           terminationIndicator: termination?["indicator"] as? String,
                           reason: (reasons.first ?? asi.first).map { String($0.prefix(240)) })
    }

    static func date(_ stamp: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss.SS Z", "yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss.SSSS Z"] {
            f.dateFormat = format
            if let d = f.date(from: stamp) { return d }
        }
        return nil
    }

    /// What happened, in plain words.
    public var explanation: String {
        switch terminationNamespace {
        case "DYLD": return "Couldn't start: a part it needs is missing or damaged."
        case "CODESIGNING": return "macOS stopped it because its code signature isn't valid."
        case "WATCHDOG": return "Stopped responding, so macOS ended it."
        case "JETSAM", "MEMORYSTATUS": return "macOS ended it to free up memory."
        default: break
        }
        switch exceptionType {
        case "EXC_BAD_ACCESS": return "Tried to use memory it shouldn't (a bug in the app)."
        case "EXC_BREAKPOINT": return "Stopped at a safety check in its own code (a bug in the app)."
        case "EXC_BAD_INSTRUCTION": return "Ran an instruction the processor can't run (a bug in the app)."
        case "EXC_RESOURCE": return "Went over a CPU or memory limit, so macOS stopped it."
        case "EXC_GUARD": return "Broke a system rule about files or connections (a bug in the app)."
        case "EXC_ARITHMETIC": return "Hit a math error, such as dividing by zero (a bug in the app)."
        case "EXC_CRASH":
            switch signal {
            case "SIGKILL": return "Was force quit or ended by macOS."
            case "SIGABRT": return "Stopped itself after an unexpected error."
            default: return "Quit unexpectedly."
            }
        default: return "Quit unexpectedly."
        }
    }
}

/// Crash reports for one app.
public struct CrashGroup: Sendable, Equatable, Identifiable {
    public var id: String { appName }
    public var appName: String
    public var bundleID: String?
    /// Newest first.
    public var reports: [CrashReport]
    public var latest: CrashReport { reports[0] }

    public func count(since date: Date) -> Int { reports.filter { $0.date >= date }.count }

    /// What to do, depending on how often it happens.
    public func advice(now: Date = .now) -> String {
        if latest.terminationNamespace == "DYLD" || latest.terminationNamespace == "CODESIGNING" {
            return "Reinstall the app from its developer or the App Store."
        }
        if count(since: now.addingTimeInterval(-7 * 86_400)) >= 3 {
            return "It keeps crashing. Check for an update, or tell the developer."
        }
        return "Happens once in a while. If it keeps happening, check for an update."
    }

    /// Reports grouped by app, the app with the newest crash first.
    public static func group(_ reports: [CrashReport]) -> [CrashGroup] {
        Dictionary(grouping: reports, by: \.appName)
            .map { name, list in
                let sorted = list.sorted { $0.date > $1.date }
                return CrashGroup(appName: name, bundleID: sorted.first?.bundleID, reports: sorted)
            }
            .sorted { $0.latest.date > $1.latest.date }
    }
}
