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
    @State private var sampler = Sampler()
    @State private var hardware = HardwareStore()
    @State private var launch = LaunchState()
    @State private var playground = PlaygroundStore()
    @StateObject private var updater = AppUpdater(feedURL: UpdateFeed.url)
    /// Settings › System › Enable menu bar integration.
    @AppStorage(Pref.menuBarEnabled) private var menuBarEnabled = true
    @AppStorage(Pref.menuBarLayout) private var menuBarLayoutJSON = ""

    init() {
        Pref.register()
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
        .handlesExternalEvents(matching: ["statsly"])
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
        .windowStyle(.plain)
        .windowLevel(.floating)
        .windowResizability(.contentSize)
        .windowBackgroundDragBehavior(.enabled)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        // Menu bar items (Settings › Menu Bar). Scenes can't be created in a loop, so there are
        // eight fixed slots; each shows the item at its position in the user's order.
        menuBarSlot(0)
        menuBarSlot(1)
        menuBarSlot(2)
        menuBarSlot(3)
        menuBarSlot(4)
        menuBarSlot(5)
        menuBarSlot(6)
        menuBarSlot(7)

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

extension StatslyApp {
    private var menuBarLayout: MenuBarLayout {
        MenuBarLayout.decode(menuBarLayoutJSON) ?? .current
    }

    private func menuBarSlot(_ index: Int) -> some Scene {
        MenuBarExtra(isInserted: Binding(
            get: { launch.menuBarShown && menuBarEnabled && index < menuBarLayout.slots().count },
            set: { inserted in
                // Slot 0 going away (e.g. ⌘-dragged out) hides the whole menu bar, as before.
                if index == 0 { launch.menuBarShown = inserted }
            })) {
            MenuBarSlotContent(sampler: sampler, hardware: hardware, index: index, layout: menuBarLayout)
        } label: {
            MenuBarSlotLabel(sampler: sampler, index: index, layout: menuBarLayout)
        }
        .menuBarExtraStyle(.window)
    }
}

/// What a menu bar slot opens: the item's own dropdown, or the full Statsly popover for the
/// Statsly icon and for all items combined into one.
private struct MenuBarSlotContent: View {
    let sampler: Sampler
    let hardware: HardwareStore
    let index: Int
    let layout: MenuBarLayout

    var body: some View {
        let slots = layout.slots()
        if slots.indices.contains(index), slots[index].count == 1, let item = slots[index].first, item.module != .statsly {
            LiveModuleDropdown(sampler: sampler, hardware: hardware, module: item.module, id: "dropdown\(index)")
        } else {
            LivePopover(sampler: sampler, hardware: hardware)
        }
    }
}

/// A module dropdown that reads the sampler only while open.
private struct LiveModuleDropdown: View {
    let sampler: Sampler
    let hardware: HardwareStore
    let module: MenuBarModule
    let id: String
    @State private var isOpen = false

    var body: some View {
        ModuleDropdown(module: module, snapshot: isOpen ? sampler.latest : nil,
                       history: isOpen ? Array(sampler.history.elements.suffix(60)) : [], hardware: hardware.report)
            .onAppear {
                isOpen = true
                sampler.setLive(id, true)
                hardware.loadIfNeeded()
            }
            .onDisappear {
                isOpen = false
                sampler.setLive(id, false)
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
                      hardware: report, sampler: sampler,
                      diskHistory: sampler.diskHistory.elements, networkHistory: sampler.networkHistory.elements)
            .ignoresSafeArea()
            .onAppear {
                sampler.setLive(WindowID.dashboard, true)
                hardware.loadIfNeeded()
            }
            .onDisappear { sampler.setLive(WindowID.dashboard, false) }
    }
}

/// Binds the menu bar popover to the sampler and tells it when the popover is open.
/// The popover's view stays alive while closed, so it only reads (and observes)
/// the sampler while open. Otherwise it would re-render on every tick for nobody.
private struct LivePopover: View {
    let sampler: Sampler
    let hardware: HardwareStore
    @State private var isOpen = false

    var body: some View {
        MenuBarView(snapshot: isOpen ? sampler.latest : nil,
                    topSuggestion: isOpen ? sampler.suggestions.first : nil,
                    recordingSince: sampler.recordingSince,
                    toggleRecording: { sampler.recordingSince == nil ? sampler.startRecording() : sampler.stopRecording() },
                    hardware: hardware.report)
            .onAppear {
                isOpen = true
                hardware.loadIfNeeded()
                sampler.setLive("popover", true)
            }
            .onDisappear {
                isOpen = false
                sampler.setLive("popover", false)
            }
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
