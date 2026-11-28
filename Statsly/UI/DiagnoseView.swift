import Charts
import SwiftUI
import StatslyCore

/// "Diagnose" page: pick what's bothering you, get a plain-language answer from live data:
/// a hero card with the key reading and the analysis, a breakdown of what's behind it,
/// and shortcuts to the pages with more detail. Statsly reads and explains only.
struct DiagnoseView: View {
    let snapshot: Snapshot
    var recent: [Snapshot] = []
    /// Opens another dashboard page (quick actions). nil in previews.
    var navigate: ((DashboardPage) -> Void)? = nil

    @AppStorage("diagnoseSymptom") private var symptom: Symptom = .slow
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private var result: DiagnosisResult {
        Diagnosis.diagnose(symptom, snapshot: snapshot, recent: recent)
    }

    var body: some View {
        let result = result
        VStack(alignment: .leading, spacing: 22) {
            picker
            switch symptom {
            case .slow: slowSection(result)
            case .hot: hotSection(result)
            case .loud: loudSection(result)
            case .draining: drainingSection(result)
            }
            Label("Statsly reads and explains only. It never changes anything on your Mac. Readings from \(snapshot.timestamp.formatted(date: .omitted, time: .standard)).",
                  systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
        }
        .animation(.snappy(duration: 0.25), value: symptom)
    }

    // MARK: Picker

    private var picker: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text("What's bothering you?").font(.title2.weight(.bold))
                HStack(spacing: 14) {
                    ForEach(Symptom.allCases) { symptomButton($0) }
                }
            }
        }
    }

    private func symptomButton(_ option: Symptom) -> some View {
        let selected = option == symptom
        return Button {
            symptom = option
        } label: {
            VStack(spacing: 10) {
                Image(systemName: option.icon)
                    .font(.system(size: 28))
                    .foregroundStyle(selected ? Theme.accent : .white.opacity(0.85))
                Text(option.shortTitle).font(.headline)
            }
            .frame(maxWidth: .infinity, minHeight: 92)
            .background(selected ? Theme.accentDim : .white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent.opacity(0.8) : Theme.border,
                                                                     lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.question)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Slow

    @ViewBuilder
    private func slowSection(_ result: DiagnosisResult) -> some View {
        let memoryIssue = result.findings.contains { $0.id == "memory" }
        let cpuIssue = result.findings.contains { $0.id == "cpu" }
        let tone = tone(result)
        HeroCard(icon: "tortoise", title: result.headline, tint: tone.color) {
            if memoryIssue || (!cpuIssue && snapshot.memory != nil && snapshot.cpu == nil), let m = snapshot.memory {
                ArcGauge(fraction: m.usedFraction, color: pressureColor(m.pressure)) {
                    Image(systemName: "memorychip").font(.system(size: 30)).foregroundStyle(pressureColor(m.pressure))
                    Text(pressureTitle(m.pressure)).font(.system(size: 40, weight: .bold, design: .rounded))
                    Text("Memory pressure").foregroundStyle(Theme.secondaryText)
                }
            } else if let cpu = snapshot.cpu {
                ArcGauge(fraction: cpu.totalLoad, color: GaugeColorScale.heat.color(at: cpu.totalLoad)) {
                    Image(systemName: "cpu").font(.system(size: 30)).foregroundStyle(GaugeColorScale.heat.color(at: cpu.totalLoad))
                    Text(Format.percent(cpu.totalLoad)).font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("CPU in use").foregroundStyle(Theme.secondaryText)
                }
            }
        } analysis: {
            findingsList(result)
        }

        if memoryIssue || !cpuIssue {
            memoryBreakdown
        }
        if cpuIssue || !memoryIssue {
            cpuBreakdown
        }
        quickActions("Quick actions", "Take a closer look or explore ways to improve performance.", [
            QuickAction(icon: "memorychip", title: "View memory", detail: "See memory pressure, swap and usage details.", page: .performance),
            QuickAction(icon: "square.stack.3d.up", title: "See top apps", detail: "Check which apps use the most CPU and memory.", page: .performance),
            QuickAction(icon: "gauge.with.dots.needle.67percent", title: "Check performance", detail: "Look at live load, clocks and the gauges.", page: .overview),
        ])
    }

    private var memoryBreakdown: some View {
        let m = snapshot.memory
        let top = Array(snapshot.processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(4))
        let topTotal = top.map(\.memoryBytes).reduce(0, +)
        let rest: UInt64 = (m?.usedBytes ?? 0) > topTotal ? (m?.usedBytes ?? 0) - topTotal : 0
        let rows: [BreakdownRow] = top.map {
            BreakdownRow(name: Diagnosis.display($0.name), bundlePath: $0.bundlePath, value: Double($0.memoryBytes),
                         label: Format.bytes($0.memoryBytes))
        } + (rest > 0 ? [BreakdownRow(name: "macOS and other apps", bundlePath: nil, value: Double(rest),
                                      label: Format.bytes(rest), isOther: true)] : [])
        return section("What's using memory", subtitle: memoryExplanation) {
            if let m {
                HStack(spacing: 12) {
                    miniStat("Used", Format.bytes(m.usedBytes), "of \(Format.bytes(m.totalBytes))")
                    miniStat("Swap", Format.bytes(m.swapUsedBytes), m.swapUsedBytes > 1_073_741_824 ? "on disk, slower than RAM" : "little or none")
                    miniStat("Compressed", Format.bytes(m.compressedBytes), "squeezed to fit")
                    miniStat("Pressure", pressureTitle(m.pressure), "macOS's own measure", color: pressureColor(m.pressure))
                }
            }
            breakdownList(rows)
        }
    }

    private var memoryExplanation: String {
        guard let m = snapshot.memory else { return "Memory readings aren't available." }
        switch m.pressure {
        case .normal:
            return "Pressure is normal: apps fit in memory, so nothing has to wait. macOS keeps memory full on purpose; \"used\" being high is fine."
        case .warning:
            return "Pressure is elevated: macOS is compressing memory and moving some to disk (swap). Switching apps or tabs can lag."
        case .critical:
            return "Pressure is high: memory is short and macOS leans on swap, which is much slower than RAM. Closing the biggest apps or tabs helps most."
        }
    }

    private var cpuBreakdown: some View {
        let top = Array(snapshot.processes.sorted { $0.cpu > $1.cpu }.prefix(5)).filter { $0.cpu > 0.01 }
        let rows = top.map {
            BreakdownRow(name: Diagnosis.display($0.name), bundlePath: $0.bundlePath, value: $0.cpu,
                         label: Format.processCPU($0.cpu))
        }
        let cores = snapshot.cpu?.cores.count ?? 0
        let load = snapshot.cpu?.totalLoad ?? 0
        let explanation = load >= 0.85
            ? "The CPU is nearly full, so apps queue for time. The busiest app below is the one to pause or quit."
            : (load >= 0.5 ? "The CPU is busy but has headroom." : "The CPU has plenty of headroom; it isn't what's slowing things down.")
        return section("What's using the CPU", subtitle: explanation + (cores > 0 ? " 100% = one full core; this Mac has \(cores)." : "")) {
            if rows.isEmpty {
                Text("No app is using a noticeable amount of CPU.").foregroundStyle(Theme.secondaryText)
            } else {
                breakdownList(rows)
            }
        }
    }

    // MARK: Hot

    @ViewBuilder
    private func hotSection(_ result: DiagnosisResult) -> some View {
        let t = snapshot.thermal
        let temp = t?.cpuCelsius
        let tone = tone(result)
        HeroCard(icon: "thermometer.medium", title: hotTitle(temp, state: t?.state), tint: tone.color) {
            if let temp {
                let fraction = (temp - 30) / 80
                ArcGauge(fraction: fraction, color: GaugeColorScale.heat.color(at: fraction)) {
                    Image(systemName: "thermometer.medium").font(.system(size: 30))
                        .foregroundStyle(GaugeColorScale.heat.color(at: fraction))
                    Text(Format.temperature(temp, unit: unit))
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("CPU temperature").foregroundStyle(Theme.secondaryText)
                }
            }
        } analysis: {
            if let state = t?.state {
                pill(stateTitle(state), icon: state < .serious ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                     color: stateColor(state))
            }
            Text(hotExplanation(temp, state: t?.state))
                .font(.title3)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            findingsList(result, skipInfo: true)
        }
        temperatureChart(title: "Recent temperature")
        quickActions("Quick checks", "Explore the main thermal factors on your Mac.", [
            QuickAction(icon: "cpu", title: "CPU & GPU activity", detail: "See how hard your processors are working.", page: .performance),
            QuickAction(icon: "fan", title: "Fan speed", detail: "Check your fan's current speed and behaviour.", page: .temperatures),
            QuickAction(icon: "thermometer.medium", title: "All temperature sensors", detail: "Every sensor reading on this Mac.", page: .temperatures),
        ])
    }

    private func hotTitle(_ temp: Double?, state: ThermalState?) -> String {
        guard let temp else { return "Statsly can't read temperatures on this Mac" }
        if (state ?? .nominal) >= .serious { return "Your Mac is hot enough to slow down" }
        if temp >= 90 { return "CPU temperature is high" }
        if temp >= 70 { return "CPU is warm, within its safe range" }
        return "CPU temperature is in a good range"
    }

    private func hotExplanation(_ temp: Double?, state: ThermalState?) -> String {
        guard let temp else { return "This Mac doesn't expose a CPU temperature sensor." }
        let reading = "This is an internal CPU sensor reading (\(Format.temperature(temp, unit: unit))). "
        switch state ?? .nominal {
        case .nominal:
            return reading + "macOS reports no thermal pressure. Apple silicon runs safely up to about 100 °C under load; the case surface feels cooler than the chip."
        case .fair:
            return reading + "macOS reports light thermal pressure: it's managing heat but hasn't slowed the chip yet."
        case .serious, .critical:
            return reading + "macOS is lowering clock speeds to cool down, so work takes longer. Clear the vents, use a hard surface, and ease heavy apps."
        }
    }

    // MARK: Loud

    @ViewBuilder
    private func loudSection(_ result: DiagnosisResult) -> some View {
        let fan = snapshot.thermal?.fans.max { $0.rpm < $1.rpm }
        let tone = tone(result)
        if let fan {
            let maxRPM = fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000
            let running = fan.rpm >= 1
            HeroCard(icon: "fan", title: running ? result.headline : "Measurable fan and temperature data", tint: tone.color) {
                ZStack(alignment: .bottomTrailing) {
                    FanRotor(rpm: fan.rpm, minRPM: fan.minRPM ?? 0, maxRPM: maxRPM)
                        .frame(width: 220, height: 220)
                        .shadow(color: Theme.accent.opacity(running ? 0.35 : 0.15), radius: 18)
                    Image(systemName: running ? "wind" : "pause.fill")
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 54, height: 54)
                        .background(Theme.background, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 3))
                        .help(running ? "Spinning at its live speed" : "Fan is stopped")
                }
                .frame(width: 260, height: 260)
            } analysis: {
                HStack(spacing: 14) {
                    heroStat("fan", "Fan speed", running ? Format.rpm(fan.rpm) : "0 rpm",
                             detail: running ? "\(Format.percent(min(fan.rpm / maxRPM, 1))) of max" : "Off")
                    if let c = snapshot.thermal?.cpuCelsius {
                        heroStat("thermometer.medium", "CPU temperature", Format.temperature(c, unit: unit), detail: nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                pill(running ? (fan.rpm / maxRPM >= 0.7 ? "Fan is working hard" : "Fan is running") : "No fan rotation reported in this reading",
                     icon: running && fan.rpm / maxRPM >= 0.7 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                     color: running && fan.rpm / maxRPM >= 0.7 ? GaugeColorScale.orange : Theme.accent)
                Text(loudExplanation(fan, maxRPM: maxRPM))
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HeroCard(icon: "leaf", title: "This Mac has no fan", tint: Theme.accent) {
                Image(systemName: "leaf")
                    .font(.system(size: 80, weight: .light))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 240, height: 220)
            } analysis: {
                Text("It's cooled passively, so it's silent. Any noise is from something else, such as speakers or an external drive. Under long heavy work it slows down a little instead of spinning up a fan.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        temperatureChart(title: fan != nil ? "Recent temperature and fan speed" : "Recent temperature", showFan: fan != nil)
        quickActions("What to check", "Where to look next.", [
            QuickAction(icon: "fan", title: "Fan sensors", detail: "Live fan speed, range and animation.", page: .temperatures),
            QuickAction(icon: "cpu", title: "CPU/GPU temperatures", detail: "Current temperatures for your processors.", page: .temperatures),
            QuickAction(icon: "record.circle", title: "Recent session readings", detail: "Review fan and temperature from saved sessions.", page: .sessions),
        ])
    }

    private func loudExplanation(_ fan: Fan, maxRPM: Double) -> String {
        guard fan.rpm >= 1 else {
            return "The fan is off, so any noise you hear isn't coming from it. Statsly can show fan and temperature readings, but it can't identify a sound source from telemetry alone."
        }
        let share = fan.rpm / maxRPM
        let culprit = Diagnosis.culprit(snapshot).map { " \($0.text), and that heat is what the fan is removing." } ?? ""
        if share >= 0.7 {
            return "The fan is near full speed because the chip is producing a lot of heat." + culprit + " It slows down on its own once the load drops."
        }
        if share >= 0.4 {
            return "The fan is at a moderate speed, which is audible in a quiet room but normal under sustained work." + culprit
        }
        return "The fan is at a low speed and should be barely audible." + culprit
    }

    // MARK: Draining

    @ViewBuilder
    private func drainingSection(_ result: DiagnosisResult) -> some View {
        if let b = snapshot.battery {
            let charging = b.state == .charging
            let onBattery = b.state == .discharging
            HeroCard(icon: "battery.75percent", title: "Battery status", tint: GaugeColorScale.charge.color(at: b.level)) {
                ArcGauge(fraction: b.level, color: GaugeColorScale.charge.color(at: b.level)) {
                    Image(systemName: charging ? "battery.100percent.bolt" : "battery.75percent")
                        .font(.system(size: 30))
                        .foregroundStyle(GaugeColorScale.charge.color(at: b.level))
                    Text(Format.percent(b.level)).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(charging ? "Charging" : (onBattery ? "On battery" : "Plugged in"))
                        .font(.headline)
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.6)))
                }
            } analysis: {
                HStack(spacing: 10) {
                    Image(systemName: charging ? "bolt.fill" : (onBattery ? "battery.50percent" : "powerplug"))
                        .foregroundStyle(Theme.accent)
                    Text(charging ? "Your Mac is charging right now" : (onBattery ? "Your Mac is running on battery" : "Plugged in, not charging"))
                }
                .font(.system(size: 26, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
                if charging, let full = Format.longMinutes(b.minutesToFull) {
                    pill("Estimated full in \(full)", icon: "clock", color: Theme.accent)
                } else if onBattery, let left = Format.longMinutes(b.minutesRemaining) {
                    pill("About \(left) left", icon: "clock", color: Theme.accent)
                }
                HStack(spacing: 12) {
                    if let h = b.health { heroStat("heart", "Battery health", Format.percent(h), detail: nil) }
                    if let c = b.cycleCount { heroStat("arrow.triangle.2.circlepath", "Cycle count", "\(c)", detail: nil) }
                    if onBattery, let d = b.drawWatts {
                        heroStat("bolt", "Battery draw", Format.watts(d), detail: nil)
                    } else if let w = snapshot.power?.systemWatts {
                        heroStat("bolt", "System power", Format.watts(w), detail: nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } footer: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(drainHeadline(b)).fontWeight(.semibold)
                        Text(drainDetail(b)).foregroundStyle(.white.opacity(0.75))
                    }
                } icon: {
                    Image(systemName: "info.circle").font(.title2)
                }
                .font(.body)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
            }
            energyBreakdown(result)
        } else {
            HeroCard(icon: "powerplug", title: "This Mac has no battery", tint: Theme.accent) {
                Image(systemName: "powerplug").font(.system(size: 70, weight: .light)).foregroundStyle(Theme.accent)
                    .frame(width: 240, height: 200)
            } analysis: {
                Text("It runs on mains power, so there's no battery to drain. The Overview shows how much power it draws.")
                    .font(.title3).foregroundStyle(.white.opacity(0.85))
            }
        }
        quickActions("Quick checks", "Battery details live on the Battery page.", [
            QuickAction(icon: "square.stack.3d.up", title: "Energy use by app", detail: "See which apps use the most power, now and over past days.", page: .battery),
            QuickAction(icon: "heart", title: "Battery health", detail: "Capacity trend and cycle count.", page: .battery),
            QuickAction(icon: "bolt", title: "Charging details", detail: "Charger wattage, charging power and time to full.", page: .battery),
        ])
    }

    private func drainHeadline(_ b: BatteryStats) -> String {
        let system = snapshot.power?.systemWatts.map { Format.watts($0) }
        switch b.state {
        case .discharging:
            return "The battery is supplying \(b.drawWatts.map { Format.watts($0) } ?? system ?? "power") right now."
        case .charging, .acNotCharging:
            return "System power is \(system ?? "n/a") (total Mac power use), not battery discharge."
        }
    }

    private func drainDetail(_ b: BatteryStats) -> String {
        switch b.state {
        case .discharging:
            let w = b.drawWatts ?? snapshot.power?.systemWatts ?? 0
            let level = w >= 15 ? "That's a heavy drain; expect a few hours at most."
                : (w >= 7 ? "That's a moderate drain, typical for active work." : "That's a light drain, typical for browsing and documents.")
            return level + " The display is usually the biggest single user after apps."
        case .charging, .acNotCharging:
            return "Battery drain isn't measured while plugged in. Below is what would drain it if you unplugged now."
        }
    }

    private func energyBreakdown(_ result: DiagnosisResult) -> some View {
        let energy = (snapshot.appEnergy ?? []).filter { $0.watts > 0.05 }.sorted { $0.watts > $1.watts }
        let paths = Dictionary(snapshot.processes.compactMap { p in p.bundlePath.map { (p.name, $0) } },
                               uniquingKeysWith: { a, _ in a })
        let rows = energy.prefix(5).map {
            BreakdownRow(name: Diagnosis.display($0.name), bundlePath: paths[$0.name], value: $0.watts,
                         label: Format.watts($0.watts), isOther: $0.name == "Other apps")
        }
        let apps = energy.map(\.watts).reduce(0, +)
        let system = snapshot.power?.systemWatts
        let rest = system.map { max(0, $0 - apps) }
        return section("What's using power",
                       subtitle: "From macOS's own per-app energy accounting." + (rest.map { " Apps use \(Format.watts(apps)); the other \(Format.watts($0)) goes to the display, radios and the rest of the hardware." } ?? "")) {
            if rows.isEmpty {
                Text("No app is using a noticeable amount of power.").foregroundStyle(Theme.secondaryText)
            } else {
                breakdownList(Array(rows))
            }
            findingsList(result, skipIDs: ["apps"])
        }
    }

    // MARK: Shared pieces

    private func findingsList(_ result: DiagnosisResult, skipInfo: Bool = false, skipIDs: Set<String> = []) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(result.findings.filter { !(skipInfo && $0.severity == .info) && !skipIDs.contains($0.id) }) { f in
                HStack(alignment: .top, spacing: 14) {
                    // Info findings are either an all-clear (check) or a tip (lightbulb).
                    Image(systemName: f.severity != .info ? "exclamationmark.circle.fill"
                          : (["ok", "quiet", "fanless"].contains(f.id) ? "checkmark.circle.fill" : "lightbulb.fill"))
                        .font(.title2)
                        .foregroundStyle(f.severity == .info ? Theme.accent : f.severity.color)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.title).font(.title3.weight(.semibold))
                        Text(f.detail)
                            .foregroundStyle(.white.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func temperatureChart(title: String, showFan: Bool = false) -> some View {
        let points = recent.compactMap { s in s.thermal?.cpuCelsius.map { (s.timestamp, $0) } }
        let fans = recent.compactMap { s in s.thermal?.fans.map(\.rpm).max().map { (s.timestamp, $0) } }
        let temps = points.map(\.1)
        let summary: String = {
            guard let lo = temps.min(), let hi = temps.max(), let first = points.first?.0, let last = points.last?.0,
                  last > first else { return "Collecting readings…" }
            let span = Format.duration(last.timeIntervalSince(first))
            let trend = (temps.last ?? 0) - (temps.first ?? 0)
            let direction = trend > 4 ? "rising" : (trend < -4 ? "falling" : "steady")
            return "Last \(span): \(Format.temperature(lo, unit: unit))–\(Format.temperature(hi, unit: unit)), \(direction)."
                + (hi - lo < 8 ? " Little change means a stable load." : " Swings follow bursts of work.")
        }()
        return section(title, subtitle: summary) {
            Chart {
                ForEach(points, id: \.0) { p in
                    AreaMark(x: .value("Time", p.0), yStart: .value("Base", (temps.min() ?? 30) - 5), yEnd: .value("°C", p.1))
                        .foregroundStyle(LinearGradient(colors: [Theme.accent.opacity(0.35), Theme.accent.opacity(0)],
                                                        startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Time", p.0), y: .value("°C", p.1))
                        .foregroundStyle(Theme.accent)
                        .interpolationMethod(.monotone)
                }
            }
            .chartYScale(domain: max((temps.min() ?? 30) - 5, 0)...max((temps.max() ?? 60) + 5, 40))
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                    AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Theme.secondaryText)
                }
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                    AxisGridLine().foregroundStyle(.white.opacity(0.06))
                    AxisValueLabel().foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(height: 140)
            if showFan, let peak = fans.map(\.1).max() {
                Text(peak < 1 ? "The fan stayed off over this period." : "Fan peaked at \(Format.rpm(peak)) over this period.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func section(_ title: String, subtitle: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.bold))
                Text(subtitle)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 4)
            DashCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) { content() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private struct BreakdownRow: Identifiable {
        var id: String { name }
        var name: String
        var bundlePath: String?
        var value: Double
        var label: String
        var isOther = false
    }

    private func breakdownList(_ rows: [BreakdownRow]) -> some View {
        let largest = rows.map(\.value).max() ?? 1
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                HStack(spacing: 14) {
                    Text("\(index + 1)")
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                    AppIcon(bundlePath: row.bundlePath, isOther: row.isOther)
                        .frame(width: 34, height: 34)
                    Text(row.name).font(.title3.weight(.medium)).lineLimit(1)
                    Spacer(minLength: 12)
                    GeometryReader { geo in
                        Capsule().fill(.white.opacity(0.08))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Theme.accent)
                                    .frame(width: max(8, geo.size.width * row.value / max(largest, 0.0001)))
                            }
                    }
                    .frame(width: 360, height: 12)
                    Text(row.label)
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .frame(width: 100, alignment: .trailing)
                }
                .padding(.vertical, 10)
            }
        }
    }

    private struct QuickAction: Identifiable {
        var id: String { title }
        var icon: String
        var title: String
        var detail: String
        var page: DashboardPage
    }

    private func quickActions(_ title: String, _ subtitle: String, _ actions: [QuickAction]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.bold))
                Text(subtitle).foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 10) {
                ForEach(actions) { action in
                    Button { navigate?(action.page) } label: {
                        HStack(spacing: 18) {
                            Image(systemName: action.icon)
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 56, height: 56)
                                .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 12))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(action.title).font(.title3.weight(.bold))
                                Text(action.detail).foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.title3.weight(.semibold))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .padding(14)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Open \(action.page.title)")
                }
            }
        }
    }

    private func heroStat(_ icon: String, _ title: String, _ value: String, detail: String?) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 28)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.white.opacity(0.75))
                Text(value)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                if let detail { Text(detail).font(.caption).foregroundStyle(Theme.secondaryText) }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    private func miniStat(_ title: String, _ value: String, _ detail: String, color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout).foregroundStyle(Theme.secondaryText)
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(color)
            Text(detail).font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
    }

    private func pill(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.title3.weight(.semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 18)
            .padding(.vertical, 9)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.6)))
    }

    private func tone(_ result: DiagnosisResult) -> (color: Color, ok: Bool) {
        if result.findings.contains(where: { $0.severity == .critical }) { return (GaugeColorScale.red, false) }
        if result.findings.contains(where: { $0.severity == .warning }) { return (GaugeColorScale.orange, false) }
        return (Theme.accent, true)
    }

    private func pressureTitle(_ p: MemoryPressure) -> String {
        switch p {
        case .normal: "Normal"
        case .warning: "Elevated"
        case .critical: "High"
        }
    }

    private func pressureColor(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal: Theme.accent
        case .warning: GaugeColorScale.yellow
        case .critical: GaugeColorScale.orange
        }
    }

    private func stateTitle(_ s: ThermalState) -> String {
        switch s {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious: throttling"
        case .critical: "Critical: throttling"
        }
    }

    private func stateColor(_ s: ThermalState) -> Color {
        switch s {
        case .nominal: Theme.accent
        case .fair: GaugeColorScale.yellow
        case .serious: GaugeColorScale.orange
        case .critical: GaugeColorScale.red
        }
    }
}

// MARK: - Hero card

/// Tinted card: icon + title, a visual on the left, the analysis on the right, optional footer.
private struct HeroCard<Visual: View, Analysis: View, Footer: View>: View {
    let icon: String
    let title: String
    let tint: Color
    @ViewBuilder var visual: Visual
    @ViewBuilder var analysis: Analysis
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 30)).foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .center, spacing: 30) {
                visual.frame(width: 300)
                Rectangle().fill(Theme.border).frame(width: 1).frame(maxHeight: 240)
                VStack(alignment: .leading, spacing: 16) { analysis }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            footer
        }
        .padding(26)
        .background {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 20).fill(Theme.card)
                RoundedRectangle(cornerRadius: 20)
                    .fill(LinearGradient(colors: [tint.opacity(0.22), tint.opacity(0.02), tint.opacity(0.14)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(tint.opacity(0.45)))
    }
}

extension HeroCard where Footer == EmptyView {
    init(icon: String, title: String, tint: Color, @ViewBuilder visual: () -> Visual, @ViewBuilder analysis: () -> Analysis) {
        self.init(icon: icon, title: title, tint: tint, visual: visual, analysis: analysis, footer: { EmptyView() })
    }
}

/// 270° arc, filled to `fraction`, with content in the middle.
private struct ArcGauge<Content: View>: View {
    let fraction: Double
    let color: Color
    @ViewBuilder var content: Content

    var body: some View {
        let f = min(max(fraction, 0), 1)
        ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * f)
                .stroke(color, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: color.opacity(0.6), radius: 10)
                .animation(.easeOut(duration: 0.6), value: f)
            VStack(spacing: 6) { content }
        }
        .frame(width: 250, height: 250)
        .padding(.top, 10)
    }
}

extension Symptom {
    var icon: String {
        switch self {
        case .slow: "tortoise"
        case .hot: "thermometer.medium"
        case .loud: "fan"
        case .draining: "battery.25percent"
        }
    }
}
