import Foundation

// One-Click Diagnose: a whole-Mac health check. The app gathers real readings into
// `HealthInputs`; `HealthScoring` turns them into a report with a 0–100 score per category and
// overall. Scoring is plain and published (`HealthCategory.criteria`): each category starts at
// 100 and loses the points listed for each problem found. Nothing here changes the Mac.

public enum HealthCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case performance, storage, battery, thermals, system, files

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .performance: "Performance"
        case .storage: "Storage"
        case .battery: "Battery"
        case .thermals: "Thermals"
        case .system: "System"
        case .files: "File health"
        }
    }

    public var symbol: String {
        switch self {
        case .performance: "cpu"
        case .storage: "internaldrive"
        case .battery: "battery.75percent"
        case .thermals: "thermometer.medium"
        case .system: "macwindow"
        case .files: "doc.on.doc"
        }
    }

    /// Share of the overall score. Categories that can't be checked are left out and the
    /// others are re-weighted.
    public var weight: Double {
        switch self {
        case .performance: 0.22
        case .storage: 0.20
        case .battery: 0.16
        case .thermals: 0.16
        case .system: 0.10
        case .files: 0.16
        }
    }

    /// What lowers the score, as shown in "How the score works".
    public var criteria: [String] {
        switch self {
        case .performance: [
            "Average CPU load over the check: 50% or more −15, 80% or more −30",
            "Memory pressure: elevated −20, high −40",
            "Swap in use: over 5% of memory −5, over 25% −15",
            "Average GPU load 80% or more −10",
            "An app using more than 1.5 cores the whole time −10",
        ]
        case .storage: [
            "Free space under 20% −10, under 10% (or 20 GB) −25, under 5% (or 10 GB) −50",
            "Drive self-test (S.M.A.R.T.) not \"Verified\" −60",
        ]
        case .battery: [
            "Maximum capacity under 85% −15, under 80% −40",
            "Charge cycles: 800 or more −10, at or past the rated count −25",
        ]
        case .thermals: [
            "macOS thermal pressure: fair −15, serious −40, critical −60",
            "CPU average 85 °C or more −15; peak 95 °C or more −20",
            "Fans at 90% of their top speed or more −10",
        ]
        case .system: [
            "Running for over 14 days without a restart −10 (over 30 days −20)",
            "More than 15 third-party background items (launch agents and daemons) −10",
        ]
        case .files: [
            "Duplicate copies: 1 GB or more −10, 5 GB or more −20",
            "Old files (not modified in a year): 10 GB or more −10, 20% of the drive or more −20",
            "Leftover installers 2 GB or more −10",
            "Old screenshots 2 GB or more −5",
        ]
        }
    }
}

public enum HealthStatus: String, Codable, Sendable {
    case good, fair, attention, critical, unavailable

    public init(score: Int?) {
        guard let score else { self = .unavailable; return }
        switch score {
        case 85...: self = .good
        case 65..<85: self = .fair
        case 40..<65: self = .attention
        default: self = .critical
        }
    }

    public var title: String {
        switch self {
        case .good: "Good"
        case .fair: "Fair"
        case .attention: "Needs attention"
        case .critical: "Critical"
        case .unavailable: "Not available"
        }
    }
}

public struct HealthFinding: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var recommendation: String?
    public var severity: Suggestion.Severity
    /// Points taken off the category score (0 for information only).
    public var penalty: Int

    public init(id: String, title: String, detail: String, recommendation: String? = nil,
                severity: Suggestion.Severity, penalty: Int) {
        self.id = id
        self.title = title
        self.detail = detail
        self.recommendation = recommendation
        self.severity = severity
        self.penalty = penalty
    }
}

public struct HealthMetric: Codable, Sendable, Equatable, Identifiable {
    public var id: String { label }
    public var label: String
    /// nil = this Mac doesn't report it.
    public var value: String?

    public init(_ label: String, _ value: String?) {
        self.label = label
        self.value = value
    }
}

public struct CategoryReport: Codable, Sendable, Equatable, Identifiable {
    public var id: HealthCategory { category }
    public var category: HealthCategory
    /// nil when the category couldn't be checked (see `note`).
    public var score: Int?
    public var findings: [HealthFinding]
    public var metrics: [HealthMetric]
    /// Why it couldn't be checked, or what's missing.
    public var note: String?

    public var status: HealthStatus { HealthStatus(score: score) }

    public init(category: HealthCategory, score: Int?, findings: [HealthFinding], metrics: [HealthMetric], note: String? = nil) {
        self.category = category
        self.score = score
        self.findings = findings
        self.metrics = metrics
        self.note = note
    }
}

public struct HealthReport: Codable, Sendable, Equatable, Identifiable {
    public var id: UUID
    public var date: Date
    public var categories: [CategoryReport]
    public var modelName: String?
    public var osVersion: String?

    public init(id: UUID = UUID(), date: Date, categories: [CategoryReport], modelName: String? = nil, osVersion: String? = nil) {
        self.id = id
        self.date = date
        self.categories = categories
        self.modelName = modelName
        self.osVersion = osVersion
    }

    /// Weighted average of the categories that could be checked.
    public var score: Int? {
        let scored = categories.compactMap { c in c.score.map { (c.category.weight, Double($0)) } }
        let weight = scored.reduce(0) { $0 + $1.0 }
        guard weight > 0 else { return nil }
        return Int((scored.reduce(0) { $0 + $1.0 * $1.1 } / weight).rounded())
    }

    public var status: HealthStatus { HealthStatus(score: score) }

    public func category(_ c: HealthCategory) -> CategoryReport? { categories.first { $0.category == c } }

    /// Every finding that costs points, worst first.
    public var topFindings: [HealthFinding] {
        categories.flatMap(\.findings).filter { $0.penalty > 0 }.sorted { ($0.severity, $0.penalty) > ($1.severity, $1.penalty) }
    }

    /// Score changes since `previous` (overall, then per category), when both have scores.
    public func change(since previous: HealthReport) -> (overall: Int?, categories: [HealthCategory: Int]) {
        var per: [HealthCategory: Int] = [:]
        for c in categories {
            if let now = c.score, let before = previous.category(c.category)?.score { per[c.category] = now - before }
        }
        let overall = score.flatMap { s in previous.score.map { s - $0 } }
        return (overall, per)
    }
}

// MARK: - Inputs

public struct HealthInputs: Sendable {
    public struct Performance: Sendable {
        public var averageCPU: Double
        public var peakCPU: Double
        public var averageGPU: Double?
        public var memoryUsedFraction: Double
        public var memoryTotalBytes: UInt64
        public var swapBytes: UInt64
        public var pressure: MemoryPressure
        /// Busiest apps over the check: name and average load (1.0 = one core).
        public var topCPU: [(name: String, cpu: Double)]
        public var topMemory: [(name: String, bytes: UInt64)]
        public var seconds: Double
        public init(averageCPU: Double, peakCPU: Double, averageGPU: Double?, memoryUsedFraction: Double, memoryTotalBytes: UInt64,
                    swapBytes: UInt64, pressure: MemoryPressure, topCPU: [(name: String, cpu: Double)],
                    topMemory: [(name: String, bytes: UInt64)], seconds: Double) {
            self.averageCPU = averageCPU; self.peakCPU = peakCPU; self.averageGPU = averageGPU
            self.memoryUsedFraction = memoryUsedFraction; self.memoryTotalBytes = memoryTotalBytes
            self.swapBytes = swapBytes; self.pressure = pressure; self.topCPU = topCPU; self.topMemory = topMemory
            self.seconds = seconds
        }
    }

    public struct Storage: Sendable {
        public var totalBytes: UInt64
        public var availableBytes: UInt64
        /// What macOS can free for important use (includes purgeable space).
        public var importantAvailableBytes: UInt64?
        /// S.M.A.R.T. status as macOS reports it ("Verified", "Failing"); nil = not reported.
        public var smartStatus: String?
        public var driveModel: String?
        public init(totalBytes: UInt64, availableBytes: UInt64, importantAvailableBytes: UInt64?, smartStatus: String?, driveModel: String?) {
            self.totalBytes = totalBytes; self.availableBytes = availableBytes
            self.importantAvailableBytes = importantAvailableBytes; self.smartStatus = smartStatus; self.driveModel = driveModel
        }
    }

    public struct Battery: Sendable {
        public var health: Double?
        public var cycles: Int?
        public var ratedCycles: Int
        public var level: Double
        public var state: ChargeState
        public var designCapacity: Int?
        public var fullCapacity: Int?
        public init(health: Double?, cycles: Int?, ratedCycles: Int = 1_000, level: Double, state: ChargeState,
                    designCapacity: Int? = nil, fullCapacity: Int? = nil) {
            self.health = health; self.cycles = cycles; self.ratedCycles = ratedCycles; self.level = level
            self.state = state; self.designCapacity = designCapacity; self.fullCapacity = fullCapacity
        }
    }

    public struct Thermals: Sendable {
        public var state: ThermalState
        public var cpuAverage: Double?
        public var cpuPeak: Double?
        public var gpuPeak: Double?
        public var ssd: Double?
        /// Each fan's share of its top speed, at the end of the check.
        public var fanFractions: [Double]
        public var fanRPMs: [Double]
        public init(state: ThermalState, cpuAverage: Double?, cpuPeak: Double?, gpuPeak: Double?, ssd: Double?,
                    fanFractions: [Double], fanRPMs: [Double]) {
            self.state = state; self.cpuAverage = cpuAverage; self.cpuPeak = cpuPeak; self.gpuPeak = gpuPeak
            self.ssd = ssd; self.fanFractions = fanFractions; self.fanRPMs = fanRPMs
        }
    }

    public struct System: Sendable {
        public var osVersion: String
        public var uptimeSeconds: Double?
        /// Third-party launch agents and daemons (file names), from the LaunchAgents/Daemons folders.
        public var backgroundItems: [String]
        public var lowPowerMode: Bool
        public init(osVersion: String, uptimeSeconds: Double?, backgroundItems: [String], lowPowerMode: Bool) {
            self.osVersion = osVersion; self.uptimeSeconds = uptimeSeconds
            self.backgroundItems = backgroundItems; self.lowPowerMode = lowPowerMode
        }
    }

    public struct Files: Sendable {
        public var scannedFiles: Int
        public var largeFiles: (count: Int, bytes: UInt64)
        public var oldFiles: (count: Int, bytes: UInt64)
        public var duplicates: (count: Int, bytes: UInt64)
        public var screenshots: (count: Int, bytes: UInt64)
        public var installers: (count: Int, bytes: UInt64)
        public var largest: [(name: String, bytes: UInt64)]
        public init(scannedFiles: Int, largeFiles: (count: Int, bytes: UInt64), oldFiles: (count: Int, bytes: UInt64),
                    duplicates: (count: Int, bytes: UInt64), screenshots: (count: Int, bytes: UInt64),
                    installers: (count: Int, bytes: UInt64), largest: [(name: String, bytes: UInt64)]) {
            self.scannedFiles = scannedFiles; self.largeFiles = largeFiles; self.oldFiles = oldFiles
            self.duplicates = duplicates; self.screenshots = screenshots; self.installers = installers; self.largest = largest
        }

        public init(_ r: DiscoveryResult) {
            let top = r.files.sorted { $0.bytes > $1.bytes }.prefix(3).map { (name: $0.name, bytes: $0.bytes) }
            self.init(scannedFiles: r.scannedFiles, largeFiles: r.summary(.largeFiles), oldFiles: r.summary(.oldFiles),
                      duplicates: r.summary(.duplicates), screenshots: r.summary(.screenshots),
                      installers: r.summary(.installers), largest: Array(top))
        }
    }

    public var performance: Performance?
    public var storage: Storage?
    /// nil with `hasBattery` false: a desktop Mac.
    public var battery: Battery?
    public var hasBattery: Bool
    public var thermals: Thermals?
    public var system: System?
    /// nil when the file scan was skipped or stopped.
    public var files: Files?

    public init(performance: Performance? = nil, storage: Storage? = nil, battery: Battery? = nil, hasBattery: Bool = true,
                thermals: Thermals? = nil, system: System? = nil, files: Files? = nil) {
        self.performance = performance; self.storage = storage; self.battery = battery; self.hasBattery = hasBattery
        self.thermals = thermals; self.system = system; self.files = files
    }
}

// MARK: - Scoring

public enum HealthScoring {
    public static func evaluate(_ i: HealthInputs, date: Date = .now, modelName: String? = nil) -> HealthReport {
        HealthReport(date: date,
                     categories: [performance(i.performance), storage(i.storage), battery(i.battery, hasBattery: i.hasBattery),
                                  thermals(i.thermals), system(i.system), files(i.files, diskBytes: i.storage?.totalBytes)],
                     modelName: modelName, osVersion: i.system?.osVersion)
    }

    private static func report(_ c: HealthCategory, _ findings: [HealthFinding], _ metrics: [HealthMetric], note: String? = nil) -> CategoryReport {
        let score = max(0, 100 - findings.reduce(0) { $0 + $1.penalty })
        return CategoryReport(category: c, score: score, findings: findings.sorted { $0.penalty > $1.penalty }, metrics: metrics, note: note)
    }

    private static func unavailable(_ c: HealthCategory, _ note: String) -> CategoryReport {
        CategoryReport(category: c, score: nil, findings: [], metrics: [], note: note)
    }

    private static func pct(_ v: Double) -> String { Format.percent(v) }

    // MARK: Performance

    public static func performance(_ p: HealthInputs.Performance?) -> CategoryReport {
        guard let p else { return unavailable(.performance, "CPU and memory readings weren't available.") }
        var f: [HealthFinding] = []
        if p.averageCPU >= 0.8 {
            f.append(.init(id: "cpu.high", title: "CPU is very busy", detail: "The processor averaged \(pct(p.averageCPU)) during the check.",
                           recommendation: busiest(p).map { "\($0) is using the most. Quit it if you don't need it." } ?? "Check Performance for what's busy.",
                           severity: .critical, penalty: 30))
        } else if p.averageCPU >= 0.5 {
            f.append(.init(id: "cpu.busy", title: "CPU is busy", detail: "The processor averaged \(pct(p.averageCPU)) during the check.",
                           recommendation: busiest(p).map { "\($0) is the busiest app." }, severity: .warning, penalty: 15))
        }
        switch p.pressure {
        case .critical:
            f.append(.init(id: "mem.critical", title: "Memory pressure is high", detail: "macOS is short of memory and compressing or swapping heavily.",
                           recommendation: "Quit apps or browser tabs you aren't using.", severity: .critical, penalty: 40))
        case .warning:
            f.append(.init(id: "mem.warning", title: "Memory pressure is elevated", detail: "macOS is working to keep enough memory free.",
                           recommendation: "Closing unused apps or tabs will help.", severity: .warning, penalty: 20))
        case .normal: break
        }
        if p.memoryTotalBytes > 0 {
            let swap = Double(p.swapBytes) / Double(p.memoryTotalBytes)
            if swap > 0.25 {
                f.append(.init(id: "swap.high", title: "Heavy swap use", detail: "\(Format.bytes(p.swapBytes)) of memory is swapped to disk, which slows things down.",
                               recommendation: "A restart clears swap; using fewer apps at once avoids it.", severity: .warning, penalty: 15))
            } else if swap > 0.05 {
                f.append(.init(id: "swap.some", title: "Some swap in use", detail: "\(Format.bytes(p.swapBytes)) is swapped to disk.",
                               severity: .info, penalty: 5))
            }
        }
        if let gpu = p.averageGPU, gpu >= 0.8 {
            f.append(.init(id: "gpu.high", title: "GPU is very busy", detail: "The graphics processor averaged \(pct(gpu)).",
                           recommendation: "Games, video exports and some web pages do this. Close them if unexpected.", severity: .warning, penalty: 10))
        }
        if let top = p.topCPU.first, top.cpu >= 1.5 {
            f.append(.init(id: "app.hog", title: "\(top.name) is using a lot of CPU",
                           detail: "It averaged \(Int((top.cpu * 100).rounded()))% (about \(String(format: "%.1f", top.cpu)) cores) the whole time.",
                           recommendation: "If it isn't doing work you expect, quit and reopen it.", severity: .warning, penalty: 10))
        }
        let metrics = [
            HealthMetric("CPU average", pct(p.averageCPU)),
            HealthMetric("CPU peak", pct(p.peakCPU)),
            HealthMetric("GPU average", p.averageGPU.map(pct)),
            HealthMetric("Memory used", "\(pct(p.memoryUsedFraction)) of \(Format.bytes(p.memoryTotalBytes))"),
            HealthMetric("Memory pressure", p.pressure == .normal ? "Normal" : (p.pressure == .warning ? "Elevated" : "High")),
            HealthMetric("Swap", Format.bytes(p.swapBytes)),
            HealthMetric("Busiest apps", p.topCPU.isEmpty ? nil : p.topCPU.prefix(3).map { "\($0.name) \(Int(($0.cpu * 100).rounded()))%" }.joined(separator: ", ")),
            HealthMetric("Most memory", p.topMemory.isEmpty ? nil : p.topMemory.prefix(3).map { "\($0.name) \(Format.bytes($0.bytes))" }.joined(separator: ", ")),
            HealthMetric("Measured over", "\(Int(p.seconds.rounded())) seconds"),
        ]
        return report(.performance, f, metrics)
    }

    private static func busiest(_ p: HealthInputs.Performance) -> String? {
        p.topCPU.first.map(\.name)
    }

    // MARK: Storage

    public static func storage(_ s: HealthInputs.Storage?) -> CategoryReport {
        guard let s, s.totalBytes > 0 else { return unavailable(.storage, "Disk space couldn't be read.") }
        var f: [HealthFinding] = []
        let free = Double(s.availableBytes) / Double(s.totalBytes)
        let gb = Double(s.availableBytes) / 1_000_000_000
        let tips = "Junk Finder shows large, old and duplicate files; Storage shows what fills the drive."
        if free < 0.05 || gb < 10 {
            f.append(.init(id: "disk.critical", title: "Almost out of space", detail: "Only \(Format.storageBytes(s.availableBytes)) (\(pct(free))) is free. macOS needs room for updates, swap and caches.",
                           recommendation: tips, severity: .critical, penalty: 50))
        } else if free < 0.10 || gb < 20 {
            f.append(.init(id: "disk.low", title: "Space is running low", detail: "\(Format.storageBytes(s.availableBytes)) (\(pct(free))) is free.",
                           recommendation: tips, severity: .warning, penalty: 25))
        } else if free < 0.20 {
            f.append(.init(id: "disk.tight", title: "Getting full", detail: "\(pct(free)) of the drive is free.",
                           recommendation: tips, severity: .info, penalty: 10))
        }
        var note: String?
        if let smart = s.smartStatus {
            if smart.lowercased() != "verified" {
                f.append(.init(id: "smart.fail", title: "Drive self-test reports a problem", detail: "macOS reports the drive's S.M.A.R.T. status as \"\(smart)\".",
                               recommendation: "Back up now with Time Machine, then contact Apple Support.", severity: .critical, penalty: 60))
            }
        } else {
            note = "This drive doesn't report a S.M.A.R.T. status, so drive health isn't scored."
        }
        let metrics = [
            HealthMetric("Free", "\(Format.storageBytes(s.availableBytes)) of \(Format.storageBytes(s.totalBytes)) (\(pct(free)))"),
            HealthMetric("Available incl. purgeable", s.importantAvailableBytes.map { Format.storageBytes($0) }),
            HealthMetric("Drive self-test (S.M.A.R.T.)", s.smartStatus),
            HealthMetric("Drive", s.driveModel),
        ]
        return report(.storage, f, metrics, note: note)
    }

    // MARK: Battery

    public static func battery(_ b: HealthInputs.Battery?, hasBattery: Bool) -> CategoryReport {
        guard hasBattery else { return unavailable(.battery, "This Mac has no battery.") }
        guard let b else { return unavailable(.battery, "Battery readings weren't available.") }
        var f: [HealthFinding] = []
        if let h = b.health {
            if h < 0.8 {
                f.append(.init(id: "bat.service", title: "Battery capacity is below 80%", detail: "It holds \(pct(h)) of its original charge. Apple considers this the point for service.",
                               recommendation: "Check System Settings › Battery › Battery Health; Apple can replace it.", severity: .warning, penalty: 40))
            } else if h < 0.85 {
                f.append(.init(id: "bat.worn", title: "Battery is wearing", detail: "It holds \(pct(h)) of its original charge.",
                               recommendation: "Optimized Battery Charging (System Settings › Battery) slows further wear.", severity: .info, penalty: 15))
            }
        }
        if let c = b.cycles {
            if c >= b.ratedCycles {
                f.append(.init(id: "bat.cycles.max", title: "At or past its rated cycles", detail: "\(c) cycles; Apple rates it for \(b.ratedCycles).",
                               recommendation: "Expect shorter battery life; plan for a replacement.", severity: .warning, penalty: 25))
            } else if Double(c) >= Double(b.ratedCycles) * 0.8 {
                f.append(.init(id: "bat.cycles.high", title: "Many charge cycles", detail: "\(c) of \(b.ratedCycles) rated cycles used.",
                               severity: .info, penalty: 10))
            }
        }
        let note = b.health == nil ? "macOS didn't report maximum capacity, so it isn't scored." : nil
        let metrics = [
            HealthMetric("Maximum capacity", b.health.map(pct)),
            HealthMetric("Capacity (mAh)", b.fullCapacity.flatMap { full in b.designCapacity.map { "\(full.formatted()) of \($0.formatted()) design" } }),
            HealthMetric("Cycle count", b.cycles.map { "\($0) of \(b.ratedCycles)" }),
            HealthMetric("Charge", pct(b.level)),
            HealthMetric("State", b.state == .charging ? "Charging" : (b.state == .discharging ? "On battery" : "Plugged in")),
        ]
        return report(.battery, f, metrics, note: note)
    }

    // MARK: Thermals

    public static func thermals(_ t: HealthInputs.Thermals?) -> CategoryReport {
        guard let t else { return unavailable(.thermals, "Thermal readings weren't available.") }
        var f: [HealthFinding] = []
        switch t.state {
        case .critical:
            f.append(.init(id: "therm.critical", title: "macOS is throttling hard", detail: "Thermal pressure is critical: the Mac is slowing itself down to cool off.",
                           recommendation: "Close heavy apps, keep vents clear and use it on a hard surface.", severity: .critical, penalty: 60))
        case .serious:
            f.append(.init(id: "therm.serious", title: "macOS is throttling", detail: "Thermal pressure is serious: performance is being reduced.",
                           recommendation: "Ease the load or give it more airflow.", severity: .warning, penalty: 40))
        case .fair:
            f.append(.init(id: "therm.fair", title: "Running warm", detail: "Thermal pressure is fair. Normal under load.", severity: .info, penalty: 15))
        case .nominal: break
        }
        if let peak = t.cpuPeak, peak >= 95 {
            f.append(.init(id: "therm.peak", title: "CPU reached \(Int(peak)) °C", detail: "Apple silicon tolerates this briefly, but sustained heat means it's working hard.",
                           severity: .warning, penalty: 20))
        }
        if let avg = t.cpuAverage, avg >= 85 {
            f.append(.init(id: "therm.avg", title: "CPU is hot", detail: "It averaged \(Int(avg)) °C during the check.",
                           recommendation: "Check Performance for what's keeping it busy.", severity: .warning, penalty: 15))
        }
        if let top = t.fanFractions.max(), top >= 0.9 {
            f.append(.init(id: "therm.fans", title: "Fans near full speed", detail: "A fan is at \(pct(top)) of its top speed.",
                           severity: .info, penalty: 10))
        }
        let note = t.cpuAverage == nil ? "Temperature sensors couldn't be read; scored from macOS thermal pressure only." : nil
        let metrics = [
            HealthMetric("Thermal pressure", t.state.rawValue.capitalized),
            HealthMetric("CPU average", t.cpuAverage.map { "\(Int($0.rounded())) °C" }),
            HealthMetric("CPU peak", t.cpuPeak.map { "\(Int($0.rounded())) °C" }),
            HealthMetric("GPU peak", t.gpuPeak.map { "\(Int($0.rounded())) °C" }),
            HealthMetric("SSD", t.ssd.map { "\(Int($0.rounded())) °C" }),
            HealthMetric("Fans", t.fanRPMs.isEmpty ? "None reported" : t.fanRPMs.map { $0 < 1 ? "off" : "\(Int($0).formatted()) rpm" }.joined(separator: ", ")),
        ]
        return report(.thermals, f, metrics, note: note)
    }

    // MARK: System

    public static func system(_ s: HealthInputs.System?) -> CategoryReport {
        guard let s else { return unavailable(.system, "System information wasn't available.") }
        var f: [HealthFinding] = []
        if let up = s.uptimeSeconds {
            let days = up / 86_400
            if days > 30 {
                f.append(.init(id: "sys.uptime.long", title: "Not restarted in \(Int(days)) days", detail: "Long uptimes let memory leaks and stuck processes build up.",
                               recommendation: "Restart when convenient.", severity: .warning, penalty: 20))
            } else if days > 14 {
                f.append(.init(id: "sys.uptime", title: "Not restarted in \(Int(days)) days", detail: "An occasional restart keeps things fresh.",
                               recommendation: "Restart when convenient.", severity: .info, penalty: 10))
            }
        }
        if s.backgroundItems.count > 15 {
            f.append(.init(id: "sys.agents", title: "\(s.backgroundItems.count) background items", detail: "Third-party launch agents and daemons start with your Mac and run in the background.",
                           recommendation: "Review them in System Settings › General › Login Items & Extensions.", severity: .info, penalty: 10))
        }
        if s.lowPowerMode {
            f.append(.init(id: "sys.lowpower", title: "Low Power Mode is on", detail: "macOS is limiting performance to save energy. That's expected, not a problem.",
                           severity: .info, penalty: 0))
        }
        let metrics = [
            HealthMetric("macOS", s.osVersion),
            HealthMetric("Uptime", s.uptimeSeconds.map(uptimeText)),
            HealthMetric("Background items", s.backgroundItems.isEmpty ? "None" : "\(s.backgroundItems.count): " + s.backgroundItems.prefix(6).joined(separator: ", ") + (s.backgroundItems.count > 6 ? "…" : "")),
            HealthMetric("Low Power Mode", s.lowPowerMode ? "On" : "Off"),
        ]
        return report(.system, f, metrics,
                      note: "Login Items added in System Settings aren't readable by apps; background items are counted from the LaunchAgents and LaunchDaemons folders.")
    }

    public static func uptimeText(_ seconds: Double) -> String {
        let days = Int(seconds / 86_400)
        let hours = Int(seconds.truncatingRemainder(dividingBy: 86_400) / 3_600)
        return days > 0 ? "\(days) day\(days == 1 ? "" : "s"), \(hours) h" : "\(hours) h \(Int(seconds.truncatingRemainder(dividingBy: 3_600) / 60)) min"
    }

    // MARK: Files

    public static func files(_ x: HealthInputs.Files?, diskBytes: UInt64?) -> CategoryReport {
        guard let x else { return unavailable(.files, "The file scan was skipped. Turn on \"Include file scan\" to check files.") }
        var f: [HealthFinding] = []
        let tip = "Review them in Junk Finder. Nothing is removed unless you choose to."
        if x.duplicates.bytes >= 5_000_000_000 {
            f.append(.init(id: "files.dup.many", title: "\(Format.storageBytes(x.duplicates.bytes)) in duplicate copies", detail: "\(x.duplicates.count) files have identical copies.",
                           recommendation: tip, severity: .warning, penalty: 20))
        } else if x.duplicates.bytes >= 1_000_000_000 {
            f.append(.init(id: "files.dup", title: "\(Format.storageBytes(x.duplicates.bytes)) in duplicate copies", detail: "\(x.duplicates.count) files have identical copies.",
                           recommendation: tip, severity: .info, penalty: 10))
        }
        let oldShare = diskBytes.map { Double(x.oldFiles.bytes) / Double(max($0, 1)) } ?? 0
        if oldShare >= 0.2 {
            f.append(.init(id: "files.old.many", title: "\(Format.storageBytes(x.oldFiles.bytes)) in old files", detail: "Files not modified in over a year take \(pct(oldShare)) of the drive.",
                           recommendation: tip, severity: .warning, penalty: 20))
        } else if x.oldFiles.bytes >= 10_000_000_000 {
            f.append(.init(id: "files.old", title: "\(Format.storageBytes(x.oldFiles.bytes)) in old files", detail: "\(x.oldFiles.count) files not modified in over a year.",
                           recommendation: tip, severity: .info, penalty: 10))
        }
        if x.installers.bytes >= 2_000_000_000 {
            f.append(.init(id: "files.installers", title: "\(Format.storageBytes(x.installers.bytes)) in leftover installers", detail: "Disk images and packages you've likely already installed.",
                           recommendation: tip, severity: .info, penalty: 10))
        }
        if x.screenshots.bytes >= 2_000_000_000 {
            f.append(.init(id: "files.shots", title: "\(Format.storageBytes(x.screenshots.bytes)) in old screenshots", detail: "\(x.screenshots.count) screenshots and recordings over a month old.",
                           recommendation: tip, severity: .info, penalty: 5))
        }
        let metrics = [
            HealthMetric("Files checked", x.scannedFiles.formatted()),
            HealthMetric("Large files", "\(x.largeFiles.count) · \(Format.storageBytes(x.largeFiles.bytes))"),
            HealthMetric("Old files", "\(x.oldFiles.count) · \(Format.storageBytes(x.oldFiles.bytes))"),
            HealthMetric("Duplicate candidates", "\(x.duplicates.count) · \(Format.storageBytes(x.duplicates.bytes)) extra"),
            HealthMetric("Old screenshots", "\(x.screenshots.count) · \(Format.storageBytes(x.screenshots.bytes))"),
            HealthMetric("Leftover installers", "\(x.installers.count) · \(Format.storageBytes(x.installers.bytes))"),
            HealthMetric("Biggest files", x.largest.isEmpty ? nil : x.largest.map { "\($0.name) (\(Format.storageBytes($0.bytes)))" }.joined(separator: ", ")),
        ]
        return report(.files, f, metrics, note: "Only the folders chosen in Junk Finder are checked.")
    }
}
