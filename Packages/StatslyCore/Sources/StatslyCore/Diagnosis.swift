import Foundation

/// "Why is my Mac slow / hot / loud / draining?" — a plain-language answer built from one
/// snapshot plus recent history. Statsly only explains; it never changes anything.
public enum Symptom: String, CaseIterable, Identifiable, Sendable {
    case slow, hot, loud, draining

    public var id: String { rawValue }

    public var question: String {
        switch self {
        case .slow: "Why is my Mac slow?"
        case .hot: "Why is my Mac hot?"
        case .loud: "Why is my fan loud?"
        case .draining: "Why is my battery draining?"
        }
    }

    public var shortTitle: String {
        switch self {
        case .slow: "Slow"
        case .hot: "Hot"
        case .loud: "Loud"
        case .draining: "Draining battery"
        }
    }
}

public struct Finding: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var severity: Suggestion.Severity

    public init(id: String, title: String, detail: String, severity: Suggestion.Severity) {
        self.id = id
        self.title = title
        self.detail = detail
        self.severity = severity
    }
}

public struct DiagnosisResult: Sendable, Equatable {
    public var symptom: Symptom
    /// One-sentence answer.
    public var headline: String
    /// Causes, most important first. Empty when nothing stands out.
    public var findings: [Finding]

    public var allClear: Bool { findings.allSatisfy { $0.severity == .info } }
}

public enum Diagnosis {
    public static func diagnose(_ symptom: Symptom, snapshot s: Snapshot, recent: [Snapshot] = []) -> DiagnosisResult {
        switch symptom {
        case .slow: slow(s, recent: recent)
        case .hot: hot(s)
        case .loud: loud(s)
        case .draining: draining(s)
        }
    }

    // MARK: Helpers

    /// Biggest power user (macOS energy accounting), else busiest CPU user.
    public static func culprit(_ s: Snapshot) -> (name: String, text: String)? {
        if let top = s.appEnergy?.filter({ $0.name != "Other apps" }).max(by: { $0.watts < $1.watts }), top.watts >= 0.3 {
            return (top.name, "\(display(top.name)) is using the most power (\(Format.watts(top.watts)))")
        }
        if let top = s.processes.max(by: { $0.cpu < $1.cpu }), top.cpu >= 0.3 {
            return (top.name, "\(display(top.name)) is the busiest app (\(Format.processCPU(top.cpu)) CPU)")
        }
        return nil
    }

    /// Explains shared helpers people don't recognize.
    public static func display(_ name: String) -> String {
        name == "Web pages (WebKit)" ? "Web pages open in Safari or another app" : name
    }

    // MARK: Slow

    static func slow(_ s: Snapshot, recent: [Snapshot]) -> DiagnosisResult {
        var findings: [Finding] = []
        let culprit = culprit(s)

        if let cpu = s.cpu {
            let pLoad = CPULoad.total(cpu.performanceCores.map(\.load))
            if cpu.totalLoad >= 0.85 || pLoad >= 0.9 {
                findings.append(Finding(
                    id: "cpu", title: "The CPU is maxed out",
                    detail: "CPU at \(Format.percent(cpu.totalLoad))" + (culprit.map { ". \($0.text). Quitting or pausing it frees the CPU." } ?? "."),
                    severity: .warning))
            }
        }
        if let m = s.memory, m.pressure != .normal || m.swapUsedBytes >= 2 * 1_073_741_824 {
            let biggest = s.processes.max { $0.memoryBytes < $1.memoryBytes }
            findings.append(Finding(
                id: "memory", title: "Memory is full",
                detail: "Memory pressure is \(m.pressure.rawValue) and \(Format.bytes(m.swapUsedBytes)) is swapped to disk, which makes everything wait"
                    + (biggest.map { ". \(display($0.name)) uses the most memory (\(Format.bytes($0.memoryBytes))). Closing it or its tabs helps." } ?? "."),
                severity: m.pressure == .critical ? .critical : .warning))
        }
        let throttled = (s.thermal?.state ?? .nominal) >= .serious || !ThrottleDetector.events(in: recent).isEmpty
        if throttled {
            findings.append(Finding(
                id: "throttle", title: "The Mac slowed itself down to cool off",
                detail: "macOS lowered the clock speed because of heat" + (s.thermal?.cpuCelsius.map { " (CPU \(Format.temperature($0)))" } ?? "")
                    + ". Better airflow and fewer heavy apps keep it fast.",
                severity: .warning))
        }
        if let gpu = s.gpu, gpu.utilization >= 0.9 {
            findings.append(Finding(id: "gpu", title: "The GPU is maxed out",
                                    detail: "Graphics at \(Format.percent(gpu.utilization)). Games, video export or many animated windows can cause this.",
                                    severity: .warning))
        }
        if let st = s.storage, st.totalBytes > 0, Double(st.availableBytes) / Double(st.totalBytes) < 0.1 {
            findings.append(Finding(id: "disk", title: "The startup disk is almost full",
                                    detail: "Only \(Format.storageBytes(st.availableBytes)) free. macOS needs space for swap; when it runs out everything slows down.",
                                    severity: .warning))
        }

        let headline: String
        if findings.isEmpty {
            headline = "Nothing is slowing your Mac down right now."
            let cpu = s.cpu.map { "CPU \(Format.percent($0.totalLoad))" } ?? ""
            let mem = s.memory.map { "memory pressure \($0.pressure.rawValue)" } ?? ""
            findings.append(Finding(id: "ok", title: "Resources look fine",
                                    detail: [cpu, mem].filter { !$0.isEmpty }.joined(separator: ", ")
                                        + ". If one app feels slow, the problem is likely inside that app or its network connection.",
                                    severity: .info))
        } else {
            headline = findings.count == 1 ? findings[0].title + "." : "\(findings.count) things are slowing your Mac down."
        }
        return DiagnosisResult(symptom: .slow, headline: headline, findings: findings)
    }

    // MARK: Hot

    static func hot(_ s: Snapshot) -> DiagnosisResult {
        var findings: [Finding] = []
        let temp = s.thermal?.cpuCelsius
        let culprit = culprit(s)

        guard let temp else {
            return DiagnosisResult(symptom: .hot, headline: "Statsly can't read temperatures on this Mac.", findings: [])
        }
        let warm = temp >= 70 || (s.thermal?.state ?? .nominal) >= .fair

        if warm {
            findings.append(Finding(
                id: "load", title: "Heavy work is heating the chip",
                detail: "CPU at \(Format.temperature(temp))" + (culprit.map { ". \($0.text)." } ?? ". No single app stands out; several are busy."),
                severity: temp >= 90 ? .critical : .warning))
        }
        if let gpuTemp = s.thermal?.gpuCelsius, gpuTemp >= 75 {
            findings.append(Finding(id: "gpu", title: "The GPU is hot",
                                    detail: "GPU at \(Format.temperature(gpuTemp))" + (s.gpu.map { ", \(Format.percent($0.utilization)) busy" } ?? "") + ".",
                                    severity: .warning))
        }
        if let b = s.battery, b.state == .charging, let bt = s.thermal?.batteryCelsius, bt >= 35 {
            findings.append(Finding(id: "charging", title: "Charging adds heat",
                                    detail: "The battery is \(Format.temperature(bt)) while charging. Heavy use while charging makes the Mac warmer.",
                                    severity: .info))
        }
        if (s.thermal?.state ?? .nominal) >= .serious {
            findings.append(Finding(id: "throttle", title: "macOS is slowing the Mac down to cool it",
                                    detail: "Keep the vents clear and use a hard, flat surface.", severity: .warning))
        }
        if findings.isEmpty {
            findings.append(Finding(id: "ok", title: "Temperatures are normal",
                                    detail: "CPU at \(Format.temperature(temp)). A warm bottom case is normal; Apple silicon runs safely up to about 100 °C under load.",
                                    severity: .info))
        }
        let headline = warm
            ? "Your Mac is warm because " + (culprit.map { "\(display($0.name)) is working it hard." } ?? "several apps are busy.")
            : "Your Mac isn't running hot right now (\(Format.temperature(temp)))."
        return DiagnosisResult(symptom: .hot, headline: headline, findings: findings)
    }

    // MARK: Loud

    static func loud(_ s: Snapshot) -> DiagnosisResult {
        guard let fan = s.thermal?.fans.max(by: { $0.rpm < $1.rpm }) else {
            return DiagnosisResult(symptom: .loud, headline: "This Mac has no fan, so it can't be loud.",
                                   findings: [Finding(id: "fanless", title: "Fanless design",
                                                      detail: "It cools passively and slows down slightly under long heavy work instead.",
                                                      severity: .info)])
        }
        let max = fan.maxRPM ?? 6_000
        let min = fan.minRPM ?? 0
        let quiet = fan.rpm <= Swift.max(min * 1.15, 100)
        let share = fan.rpm / max
        var findings: [Finding] = []
        let culprit = culprit(s)

        if quiet {
            findings.append(Finding(id: "quiet", title: "The fan is at its quietest",
                                    detail: fan.rpm < 100 ? "The fan is off." : "\(Format.rpm(fan.rpm)), its minimum speed. Any noise is likely from somewhere else.",
                                    severity: .info))
        } else {
            findings.append(Finding(
                id: "fan", title: "The fan is at \(Format.percent(share)) of full speed",
                detail: "\(Format.rpm(fan.rpm)) to keep the CPU at \(s.thermal?.cpuCelsius.map { Format.temperature($0) } ?? "a safe temperature")"
                    + (culprit.map { ". \($0.text); that heat is what the fan is removing." } ?? "."),
                severity: share >= 0.7 ? .warning : .info))
        }
        let headline = quiet
            ? "The fan is quiet right now."
            : "The fan is spinning up because " + (culprit.map { "\(display($0.name)) is producing heat." } ?? "the Mac is under load.")
        return DiagnosisResult(symptom: .loud, headline: headline, findings: findings)
    }

    // MARK: Draining

    static func draining(_ s: Snapshot) -> DiagnosisResult {
        var findings: [Finding] = []
        guard let b = s.battery else {
            return DiagnosisResult(symptom: .draining, headline: "This Mac has no battery.", findings: [])
        }
        let onBattery = b.state == .discharging
        let draw = b.drawWatts ?? s.power?.systemWatts

        let energy = s.appEnergy ?? []
        let shares = DrainAttribution.shares(energy: energy, limit: 2)
        if let sentence = DrainAttribution.sentence(shares, basis: .energy) {
            findings.append(Finding(id: "apps", title: "Apps using the most power",
                                    detail: sentence.replacingOccurrences(of: "Web pages (WebKit)", with: "Web pages"),
                                    severity: (shares.first?.watts ?? 0) >= 3 ? .warning : .info))
        }
        if let system = s.power?.systemWatts {
            let apps = energy.map(\.watts).reduce(0, +)
            let rest = Swift.max(0, system - apps)
            if rest >= 2 {
                findings.append(Finding(id: "display", title: "The display and hardware use \(Format.watts(rest))",
                                        detail: "That's the part not billed to any app. Lowering screen brightness is the biggest single saving.",
                                        severity: .info))
            }
        }
        if onBattery, s.power?.lowPowerMode == false, (draw ?? 0) >= 10 {
            findings.append(Finding(id: "lpm", title: "Low Power Mode is off",
                                    detail: "Turning it on (System Settings › Battery) lowers clock speeds and background activity.",
                                    severity: .info))
        }
        if let health = b.health, health < 0.8 {
            findings.append(Finding(id: "health", title: "The battery is worn",
                                    detail: "It holds \(Format.percent(health)) of its original charge, so it runs out sooner.",
                                    severity: .warning))
        }

        let headline: String
        if !onBattery {
            headline = "You're on power now; here's what would drain the battery."
        } else if let draw, let left = Format.longMinutes(b.minutesRemaining) {
            headline = "Using \(Format.watts(draw)), about \(left) left" + ((draw >= 15) ? ". That's a heavy drain." : ".")
        } else if let draw {
            headline = "The battery is supplying \(Format.watts(draw))."
        } else {
            headline = "Here's what uses power right now."
        }
        return DiagnosisResult(symptom: .draining, headline: headline, findings: findings)
    }
}
