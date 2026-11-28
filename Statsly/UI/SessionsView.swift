import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers
import StatslyCore

/// "Sessions" dashboard page: record a session, then replay it with a synchronized hardware
/// timeline and an analysis of how the Mac handled it (throttling, memory, busiest apps).
struct SessionsView: View {
    /// nil in previews and screenshots: recording controls are disabled.
    let sampler: Sampler?
    /// Previews/screenshots: show this recording as a sample session instead of reading files.
    var sample: [Snapshot]? = nil

    @State private var sessions: [SessionStore.Info] = []
    @State private var selection: SessionStore.Info?
    @State private var loaded: [Snapshot] = []
    @State private var analysis: SessionAnalysis?
    @State private var loading = false
    /// Index into `loaded` of the selected moment.
    @State private var moment: Int?
    @State private var renaming = false
    /// Session waiting for delete confirmation.
    @State private var pendingDelete: SessionStore.Info?
    @State private var draftName = ""
    @State private var visible: Set<SessionSeries> = Set(SessionSeries.allCases)

    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private var isSample: Bool { sample != nil }

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            listCard
                .frame(width: 270)
            detail
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .onAppear(perform: refresh)
        .onChange(of: selection) { _, new in load(new) }
        .onChange(of: sampler?.recordingSince) { _, _ in refresh() }
        .confirmationDialog("Move \u{201C}\(pendingDelete?.name ?? "")\u{201D} to the Trash?",
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let session = pendingDelete { trash(session) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("Frees \(ByteCountFormatter.string(fromByteCount: Int64(pendingDelete?.bytes ?? 0), countStyle: .file)). You can restore it from the Trash.")
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $draftName)
            Button("Rename") { commitRename() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave empty to use the numbered name.")
        }
    }

    // MARK: List

    private var listCard: some View {
        DashCard(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                recordBar
                Rectangle().fill(Theme.border).frame(height: 1)
                Text(sessions.isEmpty ? "Recorded sessions" : "Recorded sessions · \(sessions.count)")
                    .font(.caption.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(Theme.accent)
                if let since = sampler?.recordingSince {
                    recordingRow(since)
                }
                if isSample, let a = analysis {
                    HStack(spacing: 10) {
                        Image(systemName: "cpu").foregroundStyle(Theme.accent).frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Session 01").font(.callout.weight(.semibold))
                            Text("\(a.start.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(Format.duration(a.duration))")
                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
                    .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 10))
                } else if sessions.isEmpty && sampler?.recordingSince == nil {
                    Text("None yet. Press Record, run your game, render or build, then press Stop.")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 4) {
                        ForEach(sessions) { sessionRow($0) }
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 640, alignment: .topLeading)
        }
    }

    private var recordBar: some View {
        HStack(spacing: 10) {
            if let since = sampler?.recordingSince {
                Button { sampler?.stopRecording() } label: {
                    Label("Stop", systemImage: "stop.circle.fill")
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                Text(since, style: .timer)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
            } else {
                Button { sampler?.startRecording() } label: {
                    Label("Record", systemImage: "record.circle")
                        .fontWeight(.semibold)
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(sampler == nil)
            }
            Spacer()
            if let error = sampler?.recordingError {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(.yellow)
                    .help(error)
            }
        }
    }

    private func recordingRow(_ since: Date) -> some View {
        HStack(spacing: 10) {
            Circle().fill(.red).frame(width: 9, height: 9)
                .symbolEffect(.pulse)
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording…").font(.callout.weight(.semibold))
                HStack(spacing: 4) {
                    Text("Started \(since.formatted(date: .omitted, time: .shortened)) ·")
                    Text(since, style: .timer).monospacedDigit()
                }
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }

    private func sessionRow(_ session: SessionStore.Info) -> some View {
        let selected = selection == session
        return Button {
            selection = session
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "cpu")
                    .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.name)
                        .font(.callout.weight(selected ? .semibold : .medium))
                        .lineLimit(1)
                    Text("\(session.created.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(Format.duration(session.duration))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(session.bytes), countStyle: .file))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer(minLength: 0)
                Button {
                    pendingDelete = session
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Move this recording to the Trash")
                .accessibilityLabel("Delete \(session.name)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(selected ? Theme.accentDim : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? Theme.accent.opacity(0.35) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Rename…") { startRename(session) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([session.url]) }
            Divider()
            Button("Move to Trash", role: .destructive) { pendingDelete = session }
        }
    }

    // MARK: Detail

    @ViewBuilder
    private var detail: some View {
        if loading {
            placeholder { ProgressView("Loading session…") }
        } else if selection == nil && !isSample {
            placeholder {
                ContentUnavailableView("Select a session", systemImage: "chart.xyaxis.line",
                                       description: Text("Pick a recording on the left to replay it and see how your Mac handled it."))
            }
        } else if let analysis, loaded.count >= 2 {
            let index = min(moment ?? loaded.count - 1, loaded.count - 1)
            VStack(alignment: .leading, spacing: 16) {
                header(analysis)
                averageStats(analysis)
                analysisStrip(analysis)
                timelineCard(analysis, index: index)
                HStack(alignment: .top, spacing: 16) {
                    summaryCard(analysis)
                    appsCard(analysis)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            placeholder {
                ContentUnavailableView("Session too short", systemImage: "hourglass",
                                       description: Text("Record for at least a few seconds."))
            }
        }
    }

    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        DashCard(padding: 18) {
            content().frame(maxWidth: .infinity, minHeight: 420)
        }
    }

    // MARK: Header

    private func header(_ a: SessionAnalysis) -> some View {
        HStack(alignment: .center, spacing: 16) {
            Image(systemName: "cpu")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 62, height: 62)
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 12) {
                    Text(selection?.name ?? "Session 01")
                        .font(.system(size: 30, weight: .bold))
                        .lineLimit(1)
                    if isSample { StatusPill(text: "SAMPLE DATA") }
                }
                Text(timeRange(a))
                    .font(.title3.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer(minLength: 12)
            Button { if let selection { startRename(selection) } } label: {
                pillButton("Rename", icon: "pencil")
            }
            .buttonStyle(.plain)
            .disabled(selection == nil)
            Menu {
                Button("Metrics as CSV…") { exportCSV() }
                if let selection {
                    Button("Show recording in Finder") { NSWorkspace.shared.activateFileViewerSelecting([selection.url]) }
                }
            } label: {
                pillButton("Export", icon: "square.and.arrow.up")
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func timeRange(_ a: SessionAnalysis) -> String {
        let day = a.start.formatted(date: .abbreviated, time: .omitted)
        let from = a.start.formatted(date: .omitted, time: .standard)
        let to = a.end.formatted(date: .omitted, time: .standard)
        return "\(day) · \(from) – \(to) (\(Format.duration(a.duration)))"
    }

    private func pillButton(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12)))
            .contentShape(Rectangle())
    }

    // MARK: Moment stats

    /// Session-wide averages (the selected moment has its own panel beside the timeline).
    private func averageStats(_ a: SessionAnalysis) -> some View {
        HStack(spacing: 12) {
            statTile("CPU usage", "cpu", a.cpuLoad.map { Format.percent($0.average) },
                     detail: a.cpuLoad.map { "avg · peak \(Format.percent($0.maximum))" })
            statTile("CPU temperature", "thermometer.medium", a.cpuCelsius.map { Format.temperature($0.average, unit: unit) },
                     detail: a.cpuCelsius.map { "avg · peak \(Format.temperature($0.maximum, unit: unit))" })
            if let c = a.pCoreGHz {
                statTile("P-core clock", "waveform.path.ecg", Format.clock(mhz: c.average * 1000),
                         detail: "avg · peak \(Format.clock(mhz: c.maximum * 1000))")
            }
            if a.hasFans, let f = a.fanRPM {
                statTile("Fan speed", "fan", "\(Int(f.average.rounded()).formatted()) rpm",
                         detail: "avg · peak \(Int(f.maximum.rounded()).formatted()) rpm")
            }
            statTile("System power", "bolt", a.systemWatts.map { Format.watts($0.average) },
                     detail: a.systemWatts.map { "avg · peak \(Format.watts($0.maximum))" })
            statTile("Thermal state", "square.stack.3d.up", stateText(a.worstThermalState),
                     detail: "worst during session", color: stateColor(a.worstThermalState))
        }
    }

    private func statTile(_ title: String, _ icon: String, _ value: String?, detail: String? = nil,
                          color: Color? = nil) -> some View {
        DashCard(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: icon)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(value ?? "n/a")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(color ?? .white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(detail ?? " ")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Analysis strip

    private func analysisStrip(_ a: SessionAnalysis) -> some View {
        let good = a.verdict == .comfortable || a.verdict == .warmButSteady
        let tint = good ? Theme.accent : (a.verdict == .throttled ? GaugeColorScale.orange : GaugeColorScale.yellow)
        return HStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: good ? "checkmark.seal" : "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("How your Mac handled it").font(.caption).foregroundStyle(Theme.secondaryText)
                    Text(a.verdict.title).font(.headline)
                }
            }
            .padding(.trailing, 18)
            stripDivider
            stripItem(ok: a.throttleEvents.isEmpty && a.worstThermalState < .serious,
                      title: a.throttleEvents.isEmpty
                        ? (a.worstThermalState >= .serious ? "Heavy thermal pressure" : "No throttling detected")
                        : "Throttled \(a.throttleEvents.count)× · \(Format.duration(a.throttledSeconds))",
                      detail: "From macOS thermal state and P-core clock drops.")
            stripDivider
            stripItem(ok: a.worstMemoryPressure == .normal,
                      title: a.worstMemoryPressure == .normal ? "Memory stayed comfortable" : "Memory pressure: \(a.worstMemoryPressure.rawValue)",
                      detail: a.swapGrowthBytes > 0 ? "Swap grew \(Format.bytes(a.swapGrowthBytes))." : "No swap growth.")
            if let top = a.apps.first(where: { $0.name != "Other apps" }) {
                stripDivider
                HStack(spacing: 12) {
                    AppIcon(bundlePath: bundlePath(top.name)).frame(width: 30, height: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Busiest app: \(top.name)").font(.headline).lineLimit(1)
                        Text("\(Format.percent(top.share)) of recorded app activity")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                .padding(.leading, 18)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(0.35)))
    }

    private var stripDivider: some View {
        Rectangle().fill(Theme.border).frame(width: 1, height: 40)
    }

    private func stripItem(ok: Bool, title: String, detail: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: ok ? "checkmark.circle" : "exclamationmark.circle")
                .font(.title2)
                .foregroundStyle(ok ? Theme.accent : GaugeColorScale.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
            }
        }
        .padding(.horizontal, 18)
    }

    // MARK: Timeline

    private func timelineCard(_ a: SessionAnalysis, index: Int) -> some View {
        let series = availableSeries
        let points = downsampled
        return DashCard(padding: 20) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Hardware timeline").font(.title2.weight(.bold))
                        Text("Synchronized hardware metrics during the session. Drag across a chart to pick a moment.")
                            .foregroundStyle(Theme.secondaryText)
                    }
                    HStack(spacing: 8) {
                        ForEach(series) { s in
                            Toggle(isOn: Binding(
                                get: { visible.contains(s) },
                                set: { on in if on { visible.insert(s) } else if visible.count > 1 { visible.remove(s) } })) {
                                Text(s.title)
                            }
                            .toggleStyle(.checkbox)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(.white.opacity(0.04), in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.border))
                        }
                    }
                    let shown = series.filter { visible.contains($0) }
                    VStack(spacing: 6) {
                        ForEach(shown) { s in
                            seriesChart(s, points: points, cursor: loaded[index].timestamp,
                                        showsAxis: s == shown.last, a: a)
                        }
                    }
                }
                selectedMoment(loaded[index], a: a, series: series)
                    .frame(width: 230)
            }
        }
    }

    /// Series the recording actually has data for (no fan chart on fanless Macs, etc.).
    private var availableSeries: [SessionSeries] {
        SessionSeries.allCases.filter { series in loaded.contains { series.value($0, unit: unit) != nil } }
    }

    private var downsampled: [Snapshot] {
        let maxPoints = 300
        guard loaded.count > maxPoints else { return loaded }
        let step = Double(loaded.count) / Double(maxPoints)
        return (0..<maxPoints).map { loaded[Int(Double($0) * step)] }
    }

    private func seriesChart(_ series: SessionSeries, points: [Snapshot], cursor: Date, showsAxis: Bool,
                             a: SessionAnalysis) -> some View {
        let values: [(Date, Double)] = points.compactMap { s in series.value(s, unit: unit).map { (s.timestamp, $0) } }
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(series.title) (\(series.unitLabel(unit)))")
                .font(.callout.weight(.semibold))
            Chart {
                ForEach(a.throttleEvents) { e in
                    RectangleMark(xStart: .value("Start", e.start), xEnd: .value("End", max(e.end, e.start.addingTimeInterval(2))))
                        .foregroundStyle(GaugeColorScale.orange.opacity(0.15))
                }
                ForEach(values, id: \.0) { point in
                    LineMark(x: .value("Time", point.0), y: .value(series.title, point.1))
                        .foregroundStyle(Theme.accent)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)
                }
                RuleMark(x: .value("Moment", cursor))
                    .foregroundStyle(.white.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
            }
            .chartXScale(domain: a.start...a.end)
            .chartYScale(domain: series.domain(values.map(\.1)))
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(.white.opacity(0.06))
                    AxisValueLabel {
                        // Fixed width so every panel's plot area lines up.
                        Text(value.as(Double.self).map(Self.axisLabel) ?? "")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 34, alignment: .leading)
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundStyle(.white.opacity(0.08))
                    if showsAxis {
                        AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                            guard let plot = proxy.plotFrame else { return }
                            let x = drag.location.x - geo[plot].origin.x
                            if let date: Date = proxy.value(atX: x) { select(date) }
                        })
                }
            }
            .frame(height: showsAxis ? 104 : 84)
        }
    }

    private static func axisLabel(_ v: Double) -> String {
        if v >= 1000 { return v.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(v / 1000))k" : String(format: "%.1fk", v / 1000) }
        return v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v)
    }

    private func select(_ date: Date) {
        guard !loaded.isEmpty else { return }
        // Binary search for the nearest sample.
        var lo = 0, hi = loaded.count - 1
        while lo < hi {
            let mid = (lo + hi) / 2
            if loaded[mid].timestamp < date { lo = mid + 1 } else { hi = mid }
        }
        if lo > 0, abs(loaded[lo - 1].timestamp.timeIntervalSince(date)) < abs(loaded[lo].timestamp.timeIntervalSince(date)) {
            lo -= 1
        }
        moment = lo
    }

    private func selectedMoment(_ s: Snapshot, a: SessionAnalysis, series: [SessionSeries]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Selected moment").font(.headline).foregroundStyle(Theme.accent)
            Text(s.timestamp.formatted(date: .omitted, time: .standard))
                .font(.title3.weight(.bold).monospacedDigit())
                .padding(.top, 6)
            Text("\(Format.duration(s.timestamp.timeIntervalSince(a.start))) into session")
                .font(.callout)
                .foregroundStyle(Theme.secondaryText)
                .padding(.bottom, 8)
            ForEach(series) { item in
                Rectangle().fill(Theme.border).frame(height: 1)
                HStack(spacing: 12) {
                    Image(systemName: item.symbol)
                        .font(.title3)
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.caption).foregroundStyle(Theme.secondaryText)
                        Text(item.formatted(s, unit: unit))
                            .font(.system(size: 19, weight: .bold, design: .rounded))
                            .monospacedDigit()
                    }
                }
                .padding(.vertical, 8)
            }
            if a.throttleEvents.contains(where: { s.timestamp >= $0.start && s.timestamp <= $0.end }) {
                Label("Slowing down at this moment", systemImage: "exclamationmark.triangle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(GaugeColorScale.orange)
                    .padding(.top, 6)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    // MARK: Summary and apps

    private func summaryCard(_ a: SessionAnalysis) -> some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session summary").font(.title2.weight(.bold))
                    Text("Evidence-based notes from the recorded hardware data.")
                        .foregroundStyle(Theme.secondaryText)
                }
                ForEach(a.notes, id: \.self) { note in
                    let warning = note.hasPrefix("Slowed") || note.hasPrefix("Memory") || note.hasPrefix("macOS reported")
                        || note.hasPrefix("CPU temperature kept")
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: warning ? "exclamationmark.circle" : "checkmark.circle")
                            .foregroundStyle(warning ? GaugeColorScale.orange : Theme.accent)
                        Text(note).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.body)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func appsCard(_ a: SessionAnalysis) -> some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("App activity").font(.title2.weight(.bold))
                    Text("Share of recorded app CPU time, not battery use.")
                        .foregroundStyle(Theme.secondaryText)
                }
                if a.apps.isEmpty {
                    Text("No app activity recorded.").foregroundStyle(Theme.secondaryText)
                }
                ForEach(a.apps) { app in
                    HStack(spacing: 12) {
                        AppIcon(bundlePath: app.name == "Other apps" ? nil : bundlePath(app.name),
                                isOther: app.name == "Other apps")
                            .frame(width: 26, height: 26)
                        Text(app.name).lineLimit(1).frame(width: 120, alignment: .leading)
                        GeometryReader { geo in
                            Capsule().fill(.white.opacity(0.08))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Theme.accent)
                                        .frame(width: max(8, geo.size.width * app.share))
                                }
                        }
                        .frame(height: 12)
                        Text(Format.percent(app.share))
                            .monospacedDigit()
                            .frame(width: 48, alignment: .trailing)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func bundlePath(_ name: String) -> String? {
        for s in loaded.reversed() {
            if let p = s.processes.first(where: { $0.name == name })?.bundlePath { return p }
        }
        return nil
    }

    // MARK: Helpers

    private func stateText(_ s: ThermalState) -> String {
        switch s {
        case .nominal: "Nominal"
        case .fair: "Fair"
        case .serious: "Serious"
        case .critical: "Critical"
        }
    }

    private func stateColor(_ s: ThermalState) -> Color {
        switch s {
        case .nominal: .white
        case .fair: GaugeColorScale.yellow
        case .serious: GaugeColorScale.orange
        case .critical: GaugeColorScale.red
        }
    }

    // MARK: Actions

    private func refresh() {
        if let sample {
            loaded = sample
            analysis = SessionAnalysis.analyze(sample)
            moment = sample.count / 2
            return
        }
        let list = SessionStore.list()
        sessions = list
        if let current = selection, let updated = list.first(where: { $0.url == current.url }), updated.name != current.name {
            selection = updated
        }
    }

    private func load(_ session: SessionStore.Info?) {
        guard let session else { loaded = []; analysis = nil; return }
        if session.url == loadedURL { return }
        loading = true
        Task {
            let (snapshots, result) = await Task.detached(priority: .userInitiated) {
                let s = SessionStore.load(session.url)
                return (s, SessionAnalysis.analyze(s))
            }.value
            loaded = snapshots
            analysis = result
            loadedURL = session.url
            // Start on the hottest moment: usually the most interesting one.
            moment = snapshots.indices.max { (snapshots[$0].thermal?.cpuCelsius ?? 0) < (snapshots[$1].thermal?.cpuCelsius ?? 0) }
            loading = false
        }
    }

    @State private var loadedURL: URL?

    private func startRename(_ session: SessionStore.Info) {
        selection = session
        draftName = session.name
        renaming = true
    }

    private func commitRename() {
        guard let selection else { return }
        SessionStore.rename(selection, to: draftName)
        refresh()
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(selection?.name ?? "Session").csv"
        let csv = SessionAnalysis.csv(loaded)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? csv.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private func trash(_ session: SessionStore.Info) {
        try? FileManager.default.trashItem(at: session.url, resultingItemURL: nil)
        SessionStore.forget(session)
        if selection == session {
            selection = nil
            loadedURL = nil
        }
        refresh()
    }
}

// MARK: - Series

enum SessionSeries: String, CaseIterable, Identifiable {
    case cpu, temperature, clock, fan, power

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpu: "CPU usage"
        case .temperature: "CPU temperature"
        case .clock: "P-core clock"
        case .fan: "Fan RPM"
        case .power: "System power"
        }
    }

    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .temperature: "thermometer.medium"
        case .clock: "waveform.path.ecg"
        case .fan: "fan"
        case .power: "bolt"
        }
    }

    func unitLabel(_ unit: TemperatureUnit) -> String {
        switch self {
        case .cpu: "%"
        case .temperature: unit == .celsius ? "°C" : "°F"
        case .clock: "GHz"
        case .fan: "rpm"
        case .power: "W"
        }
    }

    func value(_ s: Snapshot, unit: TemperatureUnit) -> Double? {
        switch self {
        case .cpu: s.cpu.map { $0.totalLoad * 100 }
        case .temperature: s.thermal?.cpuCelsius.map { unit == .celsius ? $0 : $0 * 9 / 5 + 32 }
        case .clock: s.cpu?.performanceMHz.map { $0 / 1000 }
        case .fan: s.thermal.flatMap { $0.fans.isEmpty ? nil : $0.fans.map(\.rpm).max() }
        case .power: s.power?.systemWatts
        }
    }

    func formatted(_ s: Snapshot, unit: TemperatureUnit) -> String {
        switch self {
        case .cpu: s.cpu.map { Format.percent($0.totalLoad) } ?? "n/a"
        case .temperature: s.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) } ?? "n/a"
        case .clock: s.cpu?.performanceMHz.map { Format.clock(mhz: $0) } ?? "n/a"
        case .fan: value(s, unit: unit).map { "\(Int($0.rounded()).formatted()) rpm" } ?? "n/a"
        case .power: s.power?.systemWatts.map { Format.watts($0) } ?? "n/a"
        }
    }

    /// Fixed floors so a flat line doesn't fill the whole panel.
    func domain(_ values: [Double]) -> ClosedRange<Double> {
        let hi = values.max() ?? 1
        switch self {
        case .cpu: return 0...100
        case .temperature: return max((values.min() ?? 30) - 10, 0)...max(hi + 5, 60)
        case .clock: return 0...max(hi * 1.1, 1)
        case .fan: return 0...max(hi * 1.1, 2_000)
        case .power: return 0...max(hi * 1.15, 10)
        }
    }
}
