//
//  StatslyApp.swift
//  Statsly
//
//  Created by Shandy Putra Pratama on 11/26/26.
//

import SwiftUI
import StatslyCore
import StatslyUpdater

@main
struct StatslyApp: App {
    @State private var sampler: Sampler
    @State private var hardware: HardwareStore
    @State private var launch = LaunchState()
    @State private var playground = PlaygroundStore()
    @StateObject private var updater = AppUpdater(feedURL: UpdateFeed.url)
    /// Settings › System › Enable menu bar integration.

    init() {
        Pref.register()
        let sampler = Sampler()
        let hardware = HardwareStore()
        _sampler = State(initialValue: sampler)
        _hardware = State(initialValue: hardware)
        // Menu bar items are AppKit status items (Settings › Menu Bar); they appear once
        // the launch screens are done (LaunchState.menuBarShown).
        MenuBarController.install(sampler: sampler, hardware: hardware)
        // Reliability: watch for apps that stop responding; note how long this boot took.
        HangWatcher.shared.update()
        Task.detached(priority: .background) { StartupTracker.recordCurrentBoot() }
        // Debug aid: `Statsly --print-hardware-report` prints the report (never the serial) and exits.
        if CommandLine.arguments.contains("--print-hardware-report") {
            var report = HardwareInfoProvider.read()
            report.displays = DisplayInfo.read()
            print(report.text(includeSerial: false))
            exit(0)
        }
        // Debug aid: `Statsly --print-smc` lists temperature (T*), fan (F*) and power (P*) keys with values.
        if CommandLine.arguments.contains("--print-smc") {
            guard let smc = SMCKit() else { print("SMC unavailable"); exit(1) }
            for key in smc.allKeys() where ["T", "F", "P"].contains(key.prefix(1)) {
                if let info = smc.keyInfo(key), let value = smc.number(key) {
                    print("\(key)\t\(info.type)\t\(value)")
                }
            }
            exit(0)
        }
        // Debug aid: `Statsly --print-hid` lists the IOHID fallback's temperature readings.
        if CommandLine.arguments.contains("--print-hid") {
            guard let hid = HIDTemperatures() else { print("IOHID temperatures unavailable"); exit(1) }
            for reading in hid.readings() { print("\(reading.kind.rawValue)\t\(reading.celsius)") }
            exit(0)
        }
        // Debug aid: `Statsly --print-processes` samples for 2 s and prints the heaviest apps.
        if CommandLine.arguments.contains("--print-processes") {
            let provider = ProcessProvider()
            Thread.sleep(forTimeInterval: 2)
            var snapshot = Snapshot(timestamp: .now)
            provider.update(&snapshot)
            Thread.sleep(forTimeInterval: ProcessProvider.minimumInterval)
            snapshot = Snapshot(timestamp: .now)
            provider.update(&snapshot)
            for p in snapshot.processes {
                print("\(p.name)\tCPU \(Format.processCPU(p.cpu))\tmem \(Format.bytes(p.memoryBytes))\t\(p.watts.map { Format.watts($0) } ?? "-")\t\(p.processCount) proc")
            }
            print("--- power per app (coalition energy)")
            for e in snapshot.appEnergy ?? [] { print("\(e.name)\t\(Format.watts(e.watts))") }
            print("total \(Format.watts((snapshot.appEnergy ?? []).map(\.watts).reduce(0, +)))")
            exit(0)
        }
        // Debug aid: `Statsly --record-test` records 3 samples, reloads them, deletes the file.
        if CommandLine.arguments.contains("--record-test") {
            do {
                let recorder = try SessionRecorder()
                let providers: [any MetricProvider] = [CPUProvider(), MemoryProvider(), NetworkProvider()]
                for _ in 0..<3 {
                    Thread.sleep(forTimeInterval: 1)
                    var snapshot = Snapshot(timestamp: .now)
                    for provider in providers { provider.update(&snapshot) }
                    try recorder.append(snapshot)
                }
                recorder.close()
                let loaded = SessionStore.load(recorder.url)
                let listed = SessionStore.list().contains { $0.url == recorder.url }
                print("recorded 3, loaded \(loaded.count), listed \(listed), ip stripped \(loaded.allSatisfy { $0.network?.localIPv4 == nil })")
                try FileManager.default.removeItem(at: recorder.url)
            } catch {
                print("record test failed: \(error)")
            }
            exit(0)
        }
        // Debug aid: `Statsly --render-card <file.png>` renders the shareable card with live stats.
        if let flag = CommandLine.arguments.firstIndex(of: "--render-card"), CommandLine.arguments.count > flag + 1 {
            var report = HardwareInfoProvider.read()
            report.displays = DisplayInfo.read()
            let providers: [any MetricProvider] = [CPUProvider(), MemoryProvider(), BatteryProvider(), SMCProvider()]
            Thread.sleep(forTimeInterval: 1)
            var live = Snapshot(timestamp: .now)
            for provider in providers { provider.update(&live) }
            let renderer = ImageRenderer(content: HardwareReportCard(report: report, live: live.redacted))
            renderer.scale = 2
            if let tiff = renderer.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
               let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1]))
            }
            exit(0)
        }
        // Build aid: `Statsly --render-icon <AppIcon.appiconset>` draws the app icon at every size.
        if let flag = CommandLine.arguments.firstIndex(of: "--render-icon"), CommandLine.arguments.count > flag + 1 {
            AppIconRenderer.render(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true))
            exit(0)
        }
        // Docs aid: `Statsly --render-screenshots <dir>` renders README images from mock data only.
        if let flag = CommandLine.arguments.firstIndex(of: "--render-screenshots"), CommandLine.arguments.count > flag + 1 {
            Screenshots.render(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true))
            exit(0)
        }
        if let flag = CommandLine.arguments.firstIndex(of: "--render-diagnose-junk"), CommandLine.arguments.count > flag + 1 {
            Screenshots.renderDiagnoseAndJunk(to: URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true))
            exit(0)
        }
        // Debug aid: `Statsly --print-file-scan <folder>` runs Junk Finder's scan on one folder.
        if let flag = CommandLine.arguments.firstIndex(of: "--print-file-scan"), CommandLine.arguments.count > flag + 1 {
            let root = URL(fileURLWithPath: CommandLine.arguments[flag + 1], isDirectory: true)
            if let r = FileDiscoveryScanner.scan(roots: [root], progress: ScanProgress()) {
                print("checked \(r.scannedFiles), kept \(r.files.count), duplicate groups \(r.duplicateGroups.count)")
                for c in DiscoveryCategory.allCases {
                    let s = r.summary(c)
                    print("\(c.title)\t\(s.count)\t\(Format.storageBytes(s.bytes))")
                }
                let opened = r.files.filter { $0.lastOpened != nil }.count
                print("with Spotlight open date: \(opened) of \(r.files.count)")
                for g in r.duplicateGroups.prefix(3) { print("dup: \(g.map { ($0 as NSString).lastPathComponent })") }
            }
            exit(0)
        }
        // Debug aid: `Statsly --print-reliability` prints startup times, recent crashes and apps not responding.
        if CommandLine.arguments.contains("--print-reliability") {
            if let r = StartupTracker.measureCurrentBoot() {
                print("boot \(r.bootDate) → login screen \(r.toLoginScreen.map { String(format: "%.1f s", $0) } ?? "-"), login \(r.loginDate.map { "\($0)" } ?? "-") → desktop \(r.loginToDesktop.map { String(format: "%.1f s", $0) } ?? "-")")
            }
            let groups = CrashGroup.group(CrashReportReader.read())
            print("\ncrashes (30 days): \(groups.count) apps")
            for g in groups {
                print("  \(g.appName) ×\(g.reports.count), last \(g.latest.date): \(g.latest.explanation) | \(g.advice())")
                if let reason = g.latest.reason { print("    \(reason.prefix(120))") }
            }
            let me = ProcessInfo.processInfo.processIdentifier
            let hung = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && $0.processIdentifier != me && Unresponsive.check($0.processIdentifier) }
            print("\nnot responding (check \(Unresponsive.isAvailable ? "available" : "unavailable")): \(hung.map { $0.localizedName ?? "?" })")
            exit(0)
        }
        // Debug aid: `Statsly --print-impact <seconds>` samples processes and prints App Impact rankings.
        if let flag = CommandLine.arguments.firstIndex(of: "--print-impact") {
            let seconds = CommandLine.arguments.count > flag + 1 ? Double(CommandLine.arguments[flag + 1]) ?? 20 : 20
            let provider = ProcessProvider()
            var day = ImpactDay(day: "debug")
            let end = Date.now.addingTimeInterval(seconds)
            while Date.now < end {
                Thread.sleep(forTimeInterval: ProcessProvider.minimumInterval)
                var s = Snapshot(timestamp: .now)
                provider.update(&s)
                if let b = ImpactFeed.shared.take() { day.add(b.samples, seconds: b.interval, onBattery: false) }
            }
            print("sampled \(Int(day.sampledSeconds)) s, \(day.apps.count) apps")
            for metric in ImpactMetric.allCases {
                print("\n[\(metric.title)]")
                for row in day.ranked(metric).prefix(6) {
                    let v: String = switch metric {
                    case .energy: String(format: "%.4f Wh", row.value)
                    case .cpu: String(format: "%.1f core-s", row.value)
                    case .memory: Format.bytes(UInt64(row.value))
                    case .wakeups: String(format: "%.0f /s", row.value)
                    }
                    print("  \(row.name): \(v) (\(Format.percent(row.share))) active \(Int(row.totals.activeSeconds)) s")
                }
            }
            exit(0)
        }
        // Debug aid: `Statsly --print-health-check` reads this Mac for 4 s and prints the report (no file scan).
        if CommandLine.arguments.contains("--print-health-check") {
            let providers: [any MetricProvider] = [CPUProvider(), MemoryProvider(), BatteryProvider(), StorageProvider(),
                                                   SMCProvider(), GPUProvider(), ProcessProvider()]
            var samples: [Snapshot] = []
            for _ in 0..<5 {
                var s = Snapshot(timestamp: .now)
                for p in providers { p.update(&s) }
                samples.append(s)
                Thread.sleep(forTimeInterval: 1)
            }
            let report = HardwareInfoProvider.read()
            let inputs = HealthInputs(performance: HealthCheckRunner.performance(Array(samples.dropFirst())),
                                      storage: HealthCheckRunner.storage(samples.last, report: report),
                                      battery: HealthCheckRunner.battery(samples.last), hasBattery: samples.last?.battery != nil,
                                      thermals: HealthCheckRunner.thermals(samples, latest: samples.last),
                                      system: HealthCheckRunner.system())
            let r = HealthScoring.evaluate(inputs, modelName: report.modelName)
            print("overall \(r.score.map(String.init) ?? "-") \(r.status.title)")
            for c in r.categories {
                print("\n[\(c.category.title)] \(c.score.map(String.init) ?? "-") \(c.status.title)\(c.note.map { " — \($0)" } ?? "")")
                for f in c.findings { print("  ! \(f.title) (−\(f.penalty)): \(f.detail)") }
                for m in c.metrics { print("  \(m.label): \(m.value ?? "Not available")") }
            }
            exit(0)
        }
        // Debug aid: `Statsly --print-snapshot` samples for 2 s and prints one redacted snapshot.
        if CommandLine.arguments.contains("--print-snapshot") {
            let providers: [any MetricProvider] = [CPUProvider(), MemoryProvider(), BatteryProvider(),
                                                   StorageProvider(), NetworkProvider(), SMCProvider(), GPUProvider(), ProcessProvider()]
                + [IOReportProvider()].compactMap { $0 }
            Thread.sleep(forTimeInterval: 2)
            var snapshot = Snapshot(timestamp: .now)
            for provider in providers { provider.update(&snapshot) }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(snapshot.redacted) { print(String(decoding: data, as: UTF8.self)) }
            exit(0)
        }
    }

    // Never read `sampler.latest` here: anything this body reads re-evaluates
    // every scene, menu bar included, on each tick. Live views read it themselves.
    var body: some Scene {
        Window("Statsly", id: WindowID.dashboard) {
            LaunchGate(sampler: sampler, hardware: hardware, launch: launch)
                .environment(\.appUpdater, updater)
                .environment(\.playground, playground)
                .modifier(PauseAnimationsWhenInactive())
                // Links from Control Center controls: statsly://page/<page>, statsly://record
                .onOpenURL { StatslyLink.open($0, sampler: sampler) }
        }
        .handlesExternalEvents(matching: ["statsly://page", "statsly://record", "statsly://dashboard"])
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 980)
        // Opens at launch with the welcome/loading screens; the menu bar item follows once ready.
        .defaultLaunchBehavior(.presented)

        Window("Statsly Mini", id: WindowID.mini) {
            LiveMiniPanel(sampler: sampler)
        }
        .handlesExternalEvents(matching: ["statsly://mini"])
        .windowStyle(.plain)
        .windowLevel(.floating)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            // Statsly › Settings… (⌘,): the same settings as the dashboard page.
            ThemedSettingsWindow()
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
            .environment(\.appUpdater, updater)
            .environment(\.playground, playground)
            .modifier(PauseAnimationsWhenInactive())
        }
    }
}

/// Welcome, then loading, then the dashboard. Only on the first window of each launch:
/// reopening the window later goes straight to the dashboard.
private struct LaunchGate: View {
    let sampler: Sampler
    let hardware: HardwareStore
    let launch: LaunchState
    @AppStorage(Pref.theme) private var theme: AppTheme = .statsly
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        // Theme colours are static; set them, then rebuild the window so every view picks them up.
        let _ = Theme.apply(theme)
        ZStack {
            switch launch.stage {
            case .welcome:
                WelcomeView(onStart: { withAnimation(.easeInOut(duration: 0.4)) { launch.stage = .loading } },
                            sampler: sampler, hardware: hardware)
                    .transition(.opacity)
            case .loading:
                LoadingView(sampler: sampler, hardware: hardware) {
                    withAnimation(.easeInOut(duration: 0.45)) { launch.finishLoading() }
                }
                .transition(.opacity)
            case .ready:
                LiveDashboard(sampler: sampler, hardware: hardware)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .frame(minWidth: 1040, minHeight: 680)
        .background(Theme.background)
        .ignoresSafeArea()
        .id(theme)
        .onAppear {
            AppActions.openWindow = openWindow
            // Sample while the launch screens show, so the dashboard opens with data.
            sampler.setLive("launch", true)
            hardware.loadIfNeeded()
        }
        .onDisappear {
            sampler.setLive("launch", false)
            // Closed early: still finish, so the menu bar item appears.
            if launch.stage != .ready { launch.finishLoading() }
        }
    }
}

/// Binds the dashboard to the sampler and tells it when the window is visible.
private struct LiveDashboard: View {
    let sampler: Sampler
    let hardware: HardwareStore
    @Environment(\.playground) private var playground

    var body: some View {
        // Playground: the dashboard shows simulated values; the sampler keeps reading the real Mac.
        let simulated = playground?.enabled == true
        let (snapshot, history) = playground?.apply(sampler.latest, history: sampler.history.elements)
            ?? (sampler.latest, sampler.history.elements)
        let report = playground?.hardware(hardware.report) ?? hardware.report
        DashboardView(snapshot: snapshot, suggestions: simulated ? [] : sampler.suggestions, history: history,
                      cpuHistory: sampler.cpuHistory.elements, logs: sampler.logs,
                      appGroupAvailable: AppEnvironment.appGroupAvailable, modelName: report?.displayName,
                      hardware: report, sampler: sampler, hardwareStore: hardware,
                      diskHistory: sampler.diskHistory.elements, networkHistory: sampler.networkHistory.elements)
            .ignoresSafeArea()
            .onAppear {
                sampler.setLive(WindowID.dashboard, true)
                hardware.loadIfNeeded()
            }
            .onDisappear { sampler.setLive(WindowID.dashboard, false) }
    }
}

/// Binds the floating mini panel to the sampler; it counts as a live view.
private struct LiveMiniPanel: View {
    let sampler: Sampler

    var body: some View {
        MiniPanel(snapshot: sampler.latest)
            .onAppear { sampler.setLive(WindowID.mini, true) }
            .onDisappear { sampler.setLive(WindowID.mini, false) }
    }
}

enum WindowID {
    static let dashboard = "dashboard"
    static let mini = "mini"
}

enum AppEnvironment {
    /// Checked once at launch. When false, the app still works; only the widget gets no data.
    static let appGroupAvailable = SharedStore.appGroup() != nil
}

/// The ⌘, settings window, rebuilt when the theme changes.
private struct ThemedSettingsWindow: View {
    @AppStorage(Pref.theme) private var theme: AppTheme = .statsly

    var body: some View {
        let _ = Theme.apply(theme)
        ScrollView {
            SettingsPageView(snapshot: nil).padding(24)
        }
        .frame(minWidth: 980, minHeight: 720)
        .id(theme)
    }
}

/// statsly:// links (Control Center controls): open a dashboard page, or start/stop recording.
@MainActor
enum StatslyLink {
    static func open(_ url: URL, sampler: Sampler) {
        guard url.scheme == "statsly" else { return }
        switch url.host() {
        case "page":
            if let page = DashboardPage(rawValue: url.lastPathComponent) {
                UserDefaults.standard.set(page.rawValue, forKey: "dashboardPage")
            }
        case "record":
            if sampler.recordingSince == nil { sampler.startRecording() } else { sampler.stopRecording() }
            UserDefaults.standard.set(DashboardPage.sessions.rawValue, forKey: "dashboardPage")
        default:
            break
        }
        NSApp.activate()
    }
}
