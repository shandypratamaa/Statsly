import AppKit
import Charts
import SwiftUI
import StatslyCore

/// Reliability: apps not responding right now (Wait / Force Quit), recent crashes in plain
/// words, and how long the Mac takes to start up.
struct ReliabilityPage: View {
    /// Screenshots: sample data instead of reading this Mac.
    var sampleCrashes: [CrashReport]? = nil
    var sampleStartups: StartupHistory? = nil

    @State private var loadedCrashes: [CrashGroup] = []
    @State private var loadedStartups = StartupHistory()
    @State private var loaded = false

    // Samples are used directly (screenshots render without running `.task`).
    private var crashes: [CrashGroup] { sampleCrashes.map(CrashGroup.group) ?? loadedCrashes }
    private var startups: StartupHistory { sampleStartups ?? loadedStartups }
    private var loading: Bool { sampleCrashes == nil && !loaded }
    @State private var expanded: Set<String> = []
    @AppStorage(Pref.watchHangs) private var watchHangs = true

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            notResponding
            startupCard
            crashCard
        }
        .task {
            guard sampleCrashes == nil else { return }
            let (c, s) = await Task.detached(priority: .utility) {
                (CrashGroup.group(CrashReportReader.read()), StartupTracker.recordCurrentBoot())
            }.value
            loadedCrashes = c
            loadedStartups = s
            loaded = true
        }
    }

    // MARK: Not responding

    private var notResponding: some View {
        let watcher = HangWatcher.shared
        return DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Apps not responding").font(.title3.weight(.bold))
                        Text("Same check as Activity Monitor. Statsly never quits an app by itself.")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Toggle("Watch", isOn: Binding(get: { watchHangs }, set: { on in
                        watchHangs = on
                        watcher.update()
                    }))
                    .toggleStyle(.switch).controlSize(.small)
                    .disabled(!HangWatcher.isSupported)
                }
                if !HangWatcher.isSupported {
                    Label("This check isn't available on this version of macOS.", systemImage: "minus.circle")
                        .foregroundStyle(Theme.secondaryText)
                } else if !watchHangs {
                    Label("Watching is off.", systemImage: "pause.circle").foregroundStyle(Theme.secondaryText)
                } else if watcher.hung.isEmpty {
                    Label("All apps are responding.", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.accent)
                } else {
                    ForEach(watcher.hung) { app in
                        HungAppRow(app: app, compact: false)
                    }
                }
            }
        }
    }

    // MARK: Startup

    private var startupCard: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Startup time").font(.title3.weight(.bold))
                if let latest = startups.latest {
                    HStack(alignment: .top, spacing: 28) {
                        stat("Power on to login screen", latest.toLoginScreen, slower: startups.isSlower(\.toLoginScreen),
                             usual: startups.usual(\.toLoginScreen))
                        stat("Login to desktop", latest.loginToDesktop, slower: startups.isSlower(\.loginToDesktop),
                             usual: startups.usual(\.loginToDesktop))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Last started").font(.caption).foregroundStyle(Theme.secondaryText)
                            Text(latest.bootDate.formatted(date: .abbreviated, time: .shortened)).font(.title3.weight(.semibold))
                            Text("Up for \(Format.duration(Date.now.timeIntervalSince(latest.bootDate)))")
                                .font(.caption).foregroundStyle(Theme.tertiaryText)
                        }
                    }
                    if startups.records.count >= 2 {
                        chart.frame(height: 150)
                    } else {
                        Text("A trend appears after the next restart.").font(.caption).foregroundStyle(Theme.tertiaryText)
                    }
                } else {
                    Label(loading ? "Reading…" : "Couldn't read the start times.", systemImage: "clock")
                        .foregroundStyle(Theme.secondaryText)
                }
                Text("Measured from when macOS started its own processes: the kernel, the login screen (WindowServer) and your desktop (Finder and the Dock). Time spent typing your password isn't counted. One record per restart, kept on this Mac.")
                    .font(.caption).foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func stat(_ title: String, _ value: Double?, slower: Bool, usual: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
            Text(value.map { Self.seconds($0) } ?? "Not measured").font(.title3.weight(.semibold))
            if slower, let usual {
                Label("Slower than usual (\(Self.seconds(usual)))", systemImage: "tortoise")
                    .font(.caption).foregroundStyle(GaugeColorScale.yellow)
            } else if let usual {
                Text("Usually \(Self.seconds(usual))").font(.caption).foregroundStyle(Theme.tertiaryText)
            }
        }
        .frame(minWidth: 180, alignment: .leading)
    }

    private var chart: some View {
        let recent = Array(startups.records.suffix(14))
        return Chart {
            ForEach(recent) { r in
                if let s = r.toLoginScreen {
                    BarMark(x: .value("Start", r.bootDate, unit: .day), y: .value("Seconds", s))
                        .foregroundStyle(by: .value("Part", "To login screen"))
                }
                if let s = r.loginToDesktop {
                    BarMark(x: .value("Start", r.bootDate, unit: .day), y: .value("Seconds", s))
                        .foregroundStyle(by: .value("Part", "Login to desktop"))
                }
            }
        }
        .chartForegroundStyleScale(["To login screen": Theme.accent, "Login to desktop": Theme.accent2])
        .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let s = v.as(Double.self) { Text("\(Int(s)) s") } } } }
        .chartLegend(position: .top, alignment: .leading)
    }

    static func seconds(_ s: Double) -> String {
        s >= 90 ? "\(Int(s / 60)) min \(Int(s) % 60) s" : String(format: "%.0f s", s)
    }

    // MARK: Crashes

    private var crashCard: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Crashes").font(.title3.weight(.bold))
                        Text("Apps that quit unexpectedly in the last \(CrashReportReader.maxAgeDays) days, from the reports macOS keeps on this Mac.")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    Button("Open in Console") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Console.app")) }
                        .controlSize(.small)
                }
                if loading {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 60)
                } else if crashes.isEmpty {
                    Label("No crashes in the last \(CrashReportReader.maxAgeDays) days.", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Theme.accent)
                } else {
                    ForEach(crashes) { group in
                        crashRow(group)
                        if group.id != crashes.last?.id { Divider().overlay(Theme.border) }
                    }
                }
            }
        }
    }

    private func crashRow(_ g: CrashGroup) -> some View {
        let weekCount = g.count(since: .now.addingTimeInterval(-7 * 86_400))
        let isOpen = expanded.contains(g.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                AppIcon(bundlePath: appPath(g)).frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(g.appName).font(.headline)
                        Text(g.reports.count == 1 ? "1 crash" : "\(g.reports.count) crashes")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background((weekCount >= 3 ? GaugeColorScale.red : Theme.accent).opacity(0.18), in: Capsule())
                        Spacer()
                        Text("Last crash \(g.latest.date.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Text(g.latest.explanation).font(.callout)
                    Text(g.advice()).font(.caption).foregroundStyle(Theme.secondaryText)
                }
            }
            HStack(spacing: 12) {
                Button(isOpen ? "Hide reports" : "Show reports") {
                    withAnimation(.snappy) { if isOpen { expanded.remove(g.id) } else { expanded.insert(g.id) } }
                }
                .buttonStyle(.plain).foregroundStyle(Theme.accent).font(.caption.weight(.medium))
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: g.latest.path)])
                }
                .buttonStyle(.plain).foregroundStyle(Theme.secondaryText).font(.caption)
            }
            .padding(.leading, 42)
            if isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(g.reports.prefix(10)) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(r.date.formatted(date: .abbreviated, time: .shortened))\(r.version.map { " · version \($0)" } ?? "") · \(r.exceptionType ?? "Unknown")\(r.signal.map { " (\($0))" } ?? "")")
                                .font(.caption.monospacedDigit())
                            if let reason = r.reason {
                                Text(reason).font(.caption2.monospaced()).foregroundStyle(Theme.tertiaryText).lineLimit(2)
                            }
                        }
                    }
                }
                .padding(.leading, 42)
            }
        }
        .padding(.vertical, 4)
    }

    private func appPath(_ g: CrashGroup) -> String? {
        g.bundleID.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0)?.path }
    }
}

/// One frozen app: name, how long, Wait and Force Quit… (asks first).
struct HungAppRow: View {
    let app: HangWatcher.HungApp
    let compact: Bool

    var body: some View {
        Group {
            if compact {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        icon(18)
                        Text("\(app.name) isn't responding").font(.callout.weight(.semibold)).lineLimit(1)
                    }
                    HStack {
                        Spacer()
                        buttons
                    }
                }
            } else {
                HStack(spacing: 12) {
                    icon(30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(app.name) isn't responding").font(.headline).lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 5)) { _ in
                            Text("For \(HangWatcher.duration(since: app.since)). It may recover on its own; force quitting loses unsaved changes.")
                                .font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                    Spacer(minLength: 6)
                    buttons
                }
            }
        }
        .padding(compact ? 10 : 14)
        .background(GaugeColorScale.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: compact ? 10 : 12))
        .overlay(RoundedRectangle(cornerRadius: compact ? 10 : 12).strokeBorder(GaugeColorScale.yellow.opacity(0.5)))
    }

    @ViewBuilder private func icon(_ size: CGFloat) -> some View {
        if let url = app.bundleURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "hourglass").foregroundStyle(GaugeColorScale.yellow).frame(width: size, height: size)
        }
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Wait") { withAnimation(.snappy) { HangWatcher.shared.wait(app) } }
                .controlSize(compact ? .small : .regular)
            Button("Force Quit…") {
                if compact { MenuBarController.shared?.closePopovers() }
                HangWatcher.shared.confirmForceQuit(app)
            }
            .buttonStyle(DangerButtonStyle())
            .fixedSize()
        }
    }
}

/// Banner for the dashboard and menu bar popovers while an app isn't responding.
struct HangBanner: View {
    var compact = false

    var body: some View {
        let apps = HangWatcher.shared.visible
        if !apps.isEmpty {
            VStack(spacing: 6) {
                ForEach(apps.prefix(compact ? 2 : 3)) { HungAppRow(app: $0, compact: compact) }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}

/// Red capsule for Force Quit (stays red when the window is inactive).
struct DangerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(.white)
            .background(GaugeColorScale.red.opacity(configuration.isPressed ? 0.7 : 0.9), in: Capsule())
            .contentShape(Capsule())
    }
}
