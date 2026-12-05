import Charts
import SwiftUI
import StatslyCore

/// Diagnose page: One-Click Diagnose (health check) or the "why is my Mac…" answers.
struct DiagnosePage: View {
    let snapshot: Snapshot
    let recent: [Snapshot]
    let sampler: Sampler?
    let hardware: HardwareStore?
    let navigate: (DashboardPage) -> Void

    enum Mode: String { case check, ask }
    @AppStorage("diagnose.mode") private var mode: Mode = .check

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Picker("", selection: $mode) {
                Label("One-Click Diagnose", systemImage: "stethoscope").tag(Mode.check)
                Label("Ask a question", systemImage: "questionmark.bubble").tag(Mode.ask)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 380)
            switch mode {
            case .check: HealthCheckView(sampler: sampler, hardware: hardware, navigate: navigate)
            case .ask: DiagnoseView(snapshot: snapshot, recent: recent, navigate: navigate)
            }
        }
    }
}

struct HealthCheckView: View {
    let sampler: Sampler?
    let hardware: HardwareStore?
    let navigate: (DashboardPage) -> Void

    @State private var runner = HealthCheckRunner.shared
    @AppStorage("diagnose.includeFiles") private var includeFiles = true
    /// Set by the Overview button: start as soon as the page opens.
    @AppStorage("diagnose.autostart") private var autostart = false
    @State private var shownID: UUID?
    @State private var selected: HealthCategory?
    @State private var showCriteria = false

    private var shown: HealthReport? {
        shownID.flatMap { id in runner.history.first { $0.id == id } } ?? runner.latest
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            hero
            if !runner.running, let report = shown {
                categoryGrid(report)
                if let c = selected ?? report.categories.first(where: { $0.score != nil })?.category, let cat = report.category(c) {
                    categoryDetail(cat, report)
                }
                if showCriteria { criteria }
                historyCard
            }
            privacyNote
        }
        .onAppear {
            if autostart {
                autostart = false
                run()
            }
        }
    }

    private func run() {
        guard let sampler, let hardware else { return }
        shownID = nil
        selected = nil
        runner.start(sampler: sampler, hardware: hardware, includeFiles: includeFiles)
    }

    // MARK: Hero

    private var hero: some View {
        DashCard(padding: 26) {
            HStack(alignment: .center, spacing: 28) {
                ZStack {
                    if runner.running {
                        ScanningRing()
                    } else {
                        ScoreRing(score: shown?.score, status: shown?.status ?? .unavailable)
                    }
                }
                .frame(width: 168, height: 168)

                VStack(alignment: .leading, spacing: 12) {
                    if runner.running {
                        Text("Checking your Mac…").font(.title.weight(.bold))
                        Text(runner.detail).foregroundStyle(Theme.secondaryText).contentTransition(.opacity)
                        stepList
                        Button("Stop") { runner.cancel() }
                    } else if let report = shown {
                        reportSummary(report)
                    } else {
                        Text("One-Click Diagnose").font(.title.weight(.bold))
                        Text("A full health check in about \(Int(HealthCheckRunner.sampleSeconds) + 4) seconds: performance, storage, battery, thermals, system and files. You get a score out of 100, what's behind it and what to do. Nothing on your Mac is changed.")
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        runControls
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var runControls: some View {
        HStack(spacing: 14) {
            Button(action: run) {
                Label(runner.latest == nil ? "Run One-Click Diagnose" : "Run again", systemImage: "stethoscope")
                    .font(.headline)
                    .padding(.horizontal, 10).padding(.vertical, 4)
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(sampler == nil || runner.running)
            Toggle("Include file scan", isOn: $includeFiles)
                .toggleStyle(.checkbox)
                .help("Looks for large, old and duplicate files in the folders chosen in Junk Finder. Takes longer.")
        }
    }

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(HealthCategory.allCases) { c in
                HStack(spacing: 10) {
                    Group {
                        switch runner.steps[c] ?? .pending {
                        case .pending: Image(systemName: "circle").foregroundStyle(Theme.tertiaryText)
                        case .running: ProgressView().controlSize(.mini)
                        case .done(let status): Image(systemName: status == .unavailable ? "minus.circle" : "checkmark.circle.fill")
                                .foregroundStyle(status.color)
                        }
                    }
                    .frame(width: 18)
                    Image(systemName: c.symbol).frame(width: 18).foregroundStyle(Theme.secondaryText)
                    Text(c.title).fontWeight(runner.current == c ? .semibold : .regular)
                    if case .done(let status) = runner.steps[c] {
                        Text(status.title).font(.caption).foregroundStyle(status.color)
                    }
                }
                .font(.callout)
                .animation(.snappy, value: runner.steps[c])
            }
        }
    }

    private func reportSummary(_ report: HealthReport) -> some View {
        let previous = runner.previous(to: report)
        let change = previous.map { report.change(since: $0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(headline(report)).font(.title.weight(.bold))
                if let delta = change?.overall, delta != 0 {
                    deltaBadge(delta)
                }
            }
            Text("Checked \(report.date.formatted(date: .abbreviated, time: .shortened))\(report.modelName.map { " · \($0)" } ?? "")\(report.osVersion.map { " · \($0)" } ?? "")")
                .font(.callout).foregroundStyle(Theme.secondaryText)
            if let top = report.topFindings.first {
                Label(top.title, systemImage: top.severity.symbol)
                    .foregroundStyle(top.severity.color)
            } else {
                Label("Nothing needs attention.", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.accent)
            }
            HStack(spacing: 14) {
                runControls
                Button(showCriteria ? "Hide scoring" : "How the score works") { withAnimation(.snappy) { showCriteria.toggle() } }
                    .buttonStyle(.link)
            }
            if shownID != nil, shownID != runner.latest?.id {
                Button("Back to the latest check") { shownID = nil }.buttonStyle(.link)
            }
        }
    }

    private func headline(_ r: HealthReport) -> String {
        guard let s = r.score else { return "Not enough data" }
        return switch r.status {
        case .good: "Your Mac is healthy · \(s)"
        case .fair: "Mostly healthy · \(s)"
        case .attention: "Needs some attention · \(s)"
        case .critical: "Needs attention now · \(s)"
        case .unavailable: "Not enough data"
        }
    }

    private func deltaBadge(_ delta: Int) -> some View {
        Label("\(delta > 0 ? "+" : "")\(delta) since last", systemImage: delta > 0 ? "arrow.up.right" : "arrow.down.right")
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(delta > 0 ? Theme.accent : GaugeColorScale.orange)
            .background((delta > 0 ? Theme.accent : GaugeColorScale.orange).opacity(0.15), in: Capsule())
    }

    // MARK: Categories

    private func categoryGrid(_ report: HealthReport) -> some View {
        let change = runner.previous(to: report).map { report.change(since: $0).categories } ?? [:]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
            ForEach(report.categories) { cat in
                let isSelected = (selected ?? report.categories.first { $0.score != nil }?.category) == cat.category
                Button { withAnimation(.snappy) { selected = cat.category } } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Image(systemName: cat.category.symbol)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(cat.status.color)
                                .frame(width: 32, height: 32)
                                .background(cat.status.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                            Text(cat.category.title).font(.headline)
                            Spacer()
                            if let d = change[cat.category], d != 0 {
                                Text("\(d > 0 ? "+" : "")\(d)").font(.caption.weight(.semibold))
                                    .foregroundStyle(d > 0 ? Theme.accent : GaugeColorScale.orange)
                            }
                        }
                        HStack(alignment: .firstTextBaseline) {
                            Text(cat.score.map(String.init) ?? "—")
                                .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                            Text(cat.status.title).font(.callout.weight(.semibold)).foregroundStyle(cat.status.color)
                        }
                        Text(cat.findings.first(where: { $0.penalty > 0 })?.title ?? cat.note ?? "No problems found")
                            .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(16)
                    .background(isSelected ? Theme.accentDim : Theme.card, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(isSelected ? Theme.accent.opacity(0.6) : Theme.border))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(cat.category.title): \(cat.score.map { "\($0) of 100" } ?? "not available"), \(cat.status.title)")
            }
        }
    }

    private func categoryDetail(_ cat: CategoryReport, _ report: HealthReport) -> some View {
        DashCard(padding: 22) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    Label(cat.category.title, systemImage: cat.category.symbol).font(.title3.weight(.bold))
                    if cat.findings.isEmpty {
                        Label(cat.score == nil ? (cat.note ?? "Not available.") : "No problems found.",
                              systemImage: cat.score == nil ? "minus.circle" : "checkmark.seal.fill")
                            .foregroundStyle(cat.score == nil ? Theme.secondaryText : Theme.accent)
                    }
                    ForEach(cat.findings) { f in findingRow(f) }
                    if let note = cat.note, !cat.findings.isEmpty || cat.score != nil {
                        Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(Theme.tertiaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let page = page(for: cat.category) {
                        Button("Open \(page.title)") { navigate(page) }.controlSize(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 8) {
                    Text("READINGS").font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Theme.tertiaryText)
                    ForEach(cat.metrics) { m in
                        HStack(alignment: .top) {
                            Text(m.label).foregroundStyle(Theme.secondaryText)
                            Spacer(minLength: 12)
                            Text(m.value ?? "Not available").multilineTextAlignment(.trailing)
                                .foregroundStyle(m.value == nil ? Theme.tertiaryText : .white)
                        }
                        .font(.callout)
                    }
                }
                .frame(width: 360)
            }
        }
    }

    private func findingRow(_ f: HealthFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: f.severity.symbol).foregroundStyle(f.severity.color).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(f.title).font(.headline)
                    if f.penalty > 0 {
                        Text("−\(f.penalty)").font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.tertiaryText)
                    }
                }
                Text(f.detail).foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                if let tip = f.recommendation {
                    Label(tip, systemImage: "lightbulb").font(.callout).foregroundStyle(Theme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(f.severity.color.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private func page(for c: HealthCategory) -> DashboardPage? {
        switch c {
        case .performance: .performance
        case .storage: .storage
        case .battery: .battery
        case .thermals: .temperatures
        case .system: .device
        case .files: .junk
        }
    }

    // MARK: Criteria

    private var criteria: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                Text("How the score works").font(.title3.weight(.bold))
                Text("Each category starts at 100 and loses the points below for each problem found. The overall score is the weighted average of the categories that could be checked; any that couldn't are left out, not guessed. 85+ is Good, 65–84 Fair, 40–64 Needs attention, below 40 Critical.")
                    .foregroundStyle(Theme.secondaryText).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 18), GridItem(.flexible(), spacing: 18)], alignment: .leading, spacing: 14) {
                    ForEach(HealthCategory.allCases) { c in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(c.title) · weight \(Int(c.weight * 100))%").font(.headline)
                            ForEach(c.criteria, id: \.self) { Text("• \($0)").font(.callout).foregroundStyle(Theme.secondaryText) }
                        }
                    }
                }
            }
        }
    }

    // MARK: History

    private var historyCard: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("History").font(.title3.weight(.bold))
                    Text("Saved on this Mac only").font(.caption).foregroundStyle(Theme.tertiaryText)
                    Spacer()
                    if !runner.history.isEmpty {
                        Button("Clear history", role: .destructive) { runner.deleteHistory(); shownID = nil }
                            .controlSize(.small)
                    }
                }
                let scored = runner.history.filter { $0.score != nil }
                if scored.count >= 2 {
                    Chart(scored) { r in
                        LineMark(x: .value("Date", r.date), y: .value("Score", r.score ?? 0))
                            .foregroundStyle(Theme.accent).interpolationMethod(.monotone)
                        PointMark(x: .value("Date", r.date), y: .value("Score", r.score ?? 0))
                            .foregroundStyle(r.id == shown?.id ? .white : Theme.accent)
                    }
                    .chartYScale(domain: 0...100)
                    .frame(height: 140)
                }
                VStack(spacing: 0) {
                    ForEach(Array(runner.history.reversed().prefix(12))) { r in
                        Button { withAnimation(.snappy) { shownID = r.id; selected = nil } } label: {
                            HStack {
                                Circle().fill(r.status.color).frame(width: 8, height: 8)
                                Text(r.date.formatted(date: .abbreviated, time: .shortened))
                                Spacer()
                                if let prev = runner.previous(to: r), let d = r.change(since: prev).overall, d != 0 {
                                    Text("\(d > 0 ? "+" : "")\(d)").font(.caption.weight(.semibold))
                                        .foregroundStyle(d > 0 ? Theme.accent : GaugeColorScale.orange)
                                }
                                Text(r.score.map { "\($0)" } ?? "—").font(.body.weight(.semibold).monospacedDigit()).frame(width: 40, alignment: .trailing)
                            }
                            .padding(.vertical, 7).padding(.horizontal, 10)
                            .background(r.id == shown?.id ? Theme.accentDim : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var privacyNote: some View {
        Label("One-Click Diagnose only reads. It never deletes files, quits apps or changes settings, and reports stay on this Mac.",
              systemImage: "lock.shield")
            .font(.caption).foregroundStyle(Theme.tertiaryText)
    }
}

// MARK: - Rings

private struct ScoreRing: View {
    let score: Int?
    let status: HealthStatus
    @State private var shown: Double = 0

    init(score: Int?, status: HealthStatus) {
        self.score = score
        self.status = status
        // Images draw the filled ring; the app animates it in.
        _shown = State(initialValue: Screenshots.isRendering ? Double(score ?? 0) / 100 : 0)
    }

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.07), lineWidth: 14)
            ScoreArc(fraction: shown)
            VStack(spacing: 0) {
                Text(score.map(String.init) ?? "—")
                    .font(.system(size: 50, weight: .bold, design: .rounded)).monospacedDigit()
                Text(score == nil ? "No score yet" : "out of 100").font(.caption).foregroundStyle(Theme.secondaryText)
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.9)) { shown = Double(score ?? 0) / 100 } }
        .onChange(of: score) { _, new in withAnimation(.easeOut(duration: 0.9)) { shown = Double(new ?? 0) / 100 } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(score.map { "Health score \($0) of 100, \(status.title)" } ?? "No score yet")
    }

    /// Gradient over only the drawn arc. A full-circle gradient wraps around, so the rounded start
    /// cap (just before 0°) took the end color and showed as a bright dot.
    static func arcGradient(_ colors: [Color], to fraction: Double) -> AngularGradient {
        let pad = 8.0 // degrees, covers the round caps
        return AngularGradient(colors: colors, center: .center,
                               startAngle: .degrees(-pad), endAngle: .degrees(max(fraction, 0.01) * 360 + pad))
    }
}

/// The filled part of the score ring: red at 0, yellow mid-way, green near 100, so the tip's
/// color tells the score. Animatable, so the tip color follows the arc as it fills.
private struct ScoreArc: View, Animatable {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    var body: some View {
        let scale = GaugeColorScale.health
        let width = 14.0
        ZStack {
            // Butt caps: a round cap would reach past 0° and pick up the gradient's far end.
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(AngularGradient(stops: scale.stops, center: .center, startAngle: .zero, endAngle: .degrees(360)),
                        style: StrokeStyle(lineWidth: width, lineCap: .butt))
            // Round ends drawn as dots in the exact color at each end.
            Circle()
                .trim(from: 0, to: 0.0001)
                .stroke(scale.blended(at: 0), style: StrokeStyle(lineWidth: width, lineCap: .round))
            Circle()
                .trim(from: max(fraction - 0.0001, 0), to: fraction)
                .stroke(scale.blended(at: fraction), style: StrokeStyle(lineWidth: width, lineCap: .round))
        }
        .rotationEffect(.degrees(-90))
        .opacity(fraction > 0.001 ? 1 : 0)
    }
}

private struct ScanningRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            ZStack {
                Circle().stroke(.white.opacity(0.07), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(ScoreRing.arcGradient([Theme.accent.opacity(0), Theme.accent], to: 0.28),
                            style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(t * 220))
                Image(systemName: "stethoscope")
                    .font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .scaleEffect(1 + 0.06 * sin(t * 4))
            }
        }
        .accessibilityLabel("Checking")
    }
}

extension HealthStatus {
    var color: Color {
        switch self {
        case .good: Theme.accent
        case .fair: GaugeColorScale.yellow
        case .attention: GaugeColorScale.orange
        case .critical: GaugeColorScale.red
        case .unavailable: Theme.tertiaryText
        }
    }
}

/// Overview: the One-Click Diagnose entry point, with the latest score.
struct DiagnoseOverviewCard: View {
    let navigate: (DashboardPage) -> Void
    @State private var runner = HealthCheckRunner.shared
    @AppStorage("diagnose.autostart") private var autostart = false
    @AppStorage("diagnose.mode") private var mode: DiagnosePage.Mode = .check

    var body: some View {
        DashCard(padding: 18) {
            HStack(spacing: 18) {
                Image(systemName: "stethoscope")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 50, height: 50)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                    .shadow(color: Theme.accent.opacity(0.5), radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text("One-Click Diagnose").font(.title3.weight(.bold))
                    Text(summary).font(.callout).foregroundStyle(Theme.secondaryText).lineLimit(1)
                }
                Spacer()
                if let latest = runner.latest, let score = latest.score {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(score)").font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(latest.status.color)
                        Text(latest.status.title).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Button("View report") { mode = .check; navigate(.diagnose) }
                }
                Button {
                    mode = .check
                    autostart = true
                    navigate(.diagnose)
                } label: {
                    Label(runner.running ? "Checking…" : "Diagnose now", systemImage: "play.fill")
                        .font(.headline).padding(.horizontal, 8).padding(.vertical, 3)
                }
                .buttonStyle(AccentButtonStyle())
                .disabled(runner.running)
            }
        }
    }

    private var summary: String {
        guard let latest = runner.latest else {
            return "Check performance, storage, battery, thermals, system and files in one go."
        }
        let when = latest.date.formatted(.relative(presentation: .named))
        if let top = latest.topFindings.first { return "Last check \(when): \(top.title)" }
        return "Last check \(when): nothing needs attention."
    }
}

/// Emerald filled button for the main actions; stays emerald when the window isn't focused.
struct AccentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .foregroundStyle(.black.opacity(isEnabled ? 0.85 : 0.5))
            .background(Theme.accent.opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.4), in: Capsule())
            .shadow(color: Theme.accent.opacity(isEnabled ? 0.35 : 0), radius: 10)
            .contentShape(Capsule())
    }
}
