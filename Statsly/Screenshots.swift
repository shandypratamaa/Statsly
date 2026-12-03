import AppKit
import SwiftUI
import StatslyCore

/// Renders README screenshots from mock data (never real sensors, so nothing private
/// ends up in the repository). Run: `Statsly --render-screenshots docs/screenshots`.
@MainActor
enum Screenshots {
    static func render(to directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let history: [Snapshot] = (0..<150).map { i in
            var s = Snapshot.hot
            s.timestamp = Date(timeIntervalSince1970: 1_795_000_000 + Double(i) * 2)
            let slow = (70..<92).contains(i)
            s.cpu?.performanceMHz = slow ? 2_950 : 4_300 + Double(i % 5) * 30
            s.cpu?.totalLoad = 0.9
            s.thermal?.cpuCelsius = slow ? 101 : 84 + Double(i % 9)
            s.thermal?.state = slow ? .serious : .fair
            s.power?.systemWatts = slow ? 21 : 29 + Double(i % 4)
            return s
        }
        var hotWithSuggestions = InsightEngine()
        var hot = Snapshot.hot
        hot.timestamp = Date(timeIntervalSince1970: 1_795_000_000)
        _ = hotWithSuggestions.evaluate(hot)
        hot.timestamp = hot.timestamp.addingTimeInterval(180)
        let suggestions = hotWithSuggestions.evaluate(hot)

        save(DashboardView(snapshot: .mock, history: sampleHistory(), modelName: "MacBook Pro M4")
                .frame(width: 1240, height: 1000), "dashboard", in: directory)
        var diag = Snapshot.hot
        diag.appEnergy = [AppEnergy(name: "Google Chrome", watts: 14.2), AppEnergy(name: "Xcode", watts: 5.1)]
        let previousSymptom = UserDefaults.standard.string(forKey: "diagnoseSymptom")
        for symptom in Symptom.allCases {
            UserDefaults.standard.set(symptom.rawValue, forKey: "diagnoseSymptom")
            save(ScrollView { DiagnoseView(snapshot: diag, recent: sampleHistory(from: diag, count: 120)).padding(28) }
                    .frame(width: 1300, height: 1500)
                    .background(Theme.background)
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark), "diagnose-\(symptom.rawValue)", in: directory)
        }
        UserDefaults.standard.set(previousSymptom, forKey: "diagnoseSymptom")
        save(ScrollView {
                DeviceSpecsView(report: .mock, live: .mock, sampleUSB: [
                    USBDevices.Device(id: 1, name: "Magic Keyboard", vendor: "Apple Inc.", speed: "USB 1 (12 Mbit/s)", powerMA: 500),
                    USBDevices.Device(id: 2, name: "Portable SSD T7", vendor: "Samsung", speed: "USB 3 (10 Gbit/s)", powerMA: 900),
                ]).padding(28)
            }
                .frame(width: 1010, height: 1400)
                .background(Theme.background)
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark), "device", in: directory)
        var temps = Snapshot.mock
        temps.thermal?.fans = [Fan(id: 0, rpm: 3_200, minRPM: 2_317, maxRPM: 6_550)]
        save(ScrollView {
                TemperaturesPageView(snapshot: temps, model: "MacBook Pro",
                                     sampleReadings: TemperatureSamples.readings, playsIntro: false)
                    .padding(28)
            }
            .frame(width: 1010, height: 1500)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "temperatures", in: directory)
        let now = Date.now
        var chargingBattery = Snapshot.charging.battery!
        chargingBattery.level = 0.58
        save(ScrollView {
                BatteryPageView(battery: chargingBattery, lowPowerMode: true,
                                appEnergy: BatterySamples.appEnergy, systemWatts: 7.8,
                                now: now, chargeLog: BatterySamples.chargeLog(now: now),
                                charger: BatterySamples.charger, model: "MacBook Pro",
                                energyToday: BatteryHistorySamples.energyDay(),
                                loadEnergyDays: { _ in [BatteryHistorySamples.energyDay()] },
                                healthHistory: HealthHistory())
                    .padding(28)
            }
            .frame(width: 1010, height: 1400)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "battery-page", in: directory)
        var perf = Snapshot.mock
        perf.cpu?.performanceMHz = 4_200
        perf.cpu?.efficiencyMHz = 2_360
        perf.processes = perf.processes.map { p in
            var p = p
            if p.name == "Safari" { p.bundlePath = "/Applications/Safari.app" }
            return p
        }
        save(ScrollView {
                PerformancePageView(snapshot: perf, cpuHistory: sampleCPUHistory(), history: sampleHistory(),
                                    chipName: "Apple M4")
                    .padding(28)
            }
            .frame(width: 1010, height: 1450)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "performance", in: directory)
        save(SessionsView(sampler: nil, sample: sampleHistory(from: .hot, count: 126))
                .padding(28)
                .frame(width: 1400, height: 1300, alignment: .top)
                .background(Theme.background)
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark), "sessions", in: directory)
        let volumes = StorageBreakdown.Volumes(capacity: 494_384_795_648, free: 88_136_822_784, macOS: 27_876_651_008,
                                               data: 368_546_631_680, vm: 9_664_323_584, other: 0)
        let breakdown = StorageBreakdown.compose(
            volumes: volumes,
            scanned: [.applications: 38_400_000_000, .documents: 64_700_000_000, .media: 21_100_000_000,
                      .developer: 118_400_000_000],
            purgeable: 6_200_000_000, at: .now.addingTimeInterval(-300))
        let rates: [RatePoint] = (0..<120).map { i in
            let x = Double(i)
            return RatePoint(date: Date.now.addingTimeInterval(-120 + x),
                             first: 7_500_000 + 900_000 * sin(x / 5), second: 300_000 + 250_000 * max(0, sin(x / 3)))
        }
        var storageSnap = Snapshot.mock
        storageSnap.storage = StorageStats(totalBytes: 494_384_795_648, availableBytes: 171_800_000_000,
                                           readBytesPerSecond: 8_000_000, writeBytesPerSecond: 615_800)
        save(ScrollView {
                StoragePageView(snapshot: storageSnap, hardware: .mock, diskHistory: rates,
                                scanner: StorageScanner(sample: breakdown))
                    .padding(28)
            }
            .frame(width: 1400, height: 1250)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "storage", in: directory)
        save(ScrollView {
                NetworkPageView(snapshot: .mock, history: rates).padding(28)
            }
            .frame(width: 1400, height: 900)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "network", in: directory)
        save(WelcomeView(onStart: {}, staticPreview: true)
                .frame(width: 1240, height: 980)
                .environment(\.colorScheme, .dark), "welcome", in: directory)
        save(WelcomeView(onStart: {}, staticPreview: true)
                .frame(width: 1040, height: 700)
                .environment(\.colorScheme, .dark), "welcome-small", in: directory)
        save(WelcomeView(onStart: {}, staticPreview: true, previewPrivacy: true)
                .frame(width: 1240, height: 980)
                .environment(\.colorScheme, .dark), "welcome-privacy", in: directory)
        save(ScrollView {
                WidgetsPageView(data: WidgetData(snapshot: .hot, history: WidgetData.sample.history, isSampleData: false))
                    .padding(28)
            }
            .frame(width: 1240, height: 2600)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "widgets-page", in: directory)
        save(widgetSheet(), "widgets", in: directory)
        let previousTab = UserDefaults.standard.string(forKey: "settingsTab")
        for tab in ["general", "appearance", "network", "system", "advanced"] {
            UserDefaults.standard.set(tab, forKey: "settingsTab")
            save(ScrollView { SettingsPageView(snapshot: .mock, history: sampleHistory()).padding(28) }
                    .frame(width: 1240, height: 1500)
                    .background(Theme.background)
                    .foregroundStyle(.white)
                    .environment(\.colorScheme, .dark), "settings-\(tab)", in: directory)
        }
        // Settings › Menu Bar with the Classic preset (then the user's own layout is put back).
        let previousLayout = UserDefaults.standard.string(forKey: Pref.menuBarLayout)
        UserDefaults.standard.set(MenuBarLayout.presets[1].layout.encoded(), forKey: Pref.menuBarLayout)
        UserDefaults.standard.set("menuBar", forKey: "settingsTab")
        save(ScrollView { SettingsPageView(snapshot: .mock).padding(28) }
                .frame(width: 1240, height: 1300)
                .background(Theme.background)
                .foregroundStyle(.white)
                .environment(\.colorScheme, .dark), "settings-menubar", in: directory)
        UserDefaults.standard.set(previousLayout, forKey: Pref.menuBarLayout)
        save(panel(ModuleDropdown(module: .cpu, snapshot: .hot, history: sampleHistory(from: .hot)), width: 300), "menubar-dropdown-cpu", in: directory)
        save(panel(ModuleDropdown(module: .battery, snapshot: .mock, history: sampleHistory()), width: 300), "menubar-dropdown-battery", in: directory)
        let playground = PlaygroundStore()
        playground.enabled = true
        PlaygroundConfig.presets[2].apply(&playground.config)
        UserDefaults.standard.set("playground", forKey: "settingsTab")
        save(ScrollView { SettingsPageView(snapshot: .mock).padding(28) }
                .frame(width: 1240, height: 2200)
                .background(Theme.background)
                .foregroundStyle(.white)
                .environment(\.playground, playground)
                .environment(\.colorScheme, .dark), "settings-playground", in: directory)
        UserDefaults.standard.set(previousTab, forKey: "settingsTab")
        // 3D overview: one fan (MacBook Pro M4), two fans (M4 Max), none (MacBook Air).
        let previousStyle = UserDefaults.standard.string(forKey: SettingsKey.visualStyle)
        let previousPage = UserDefaults.standard.string(forKey: "dashboardPage")
        UserDefaults.standard.set(VisualStyle.chip3D.rawValue, forKey: SettingsKey.visualStyle)
        UserDefaults.standard.set(DashboardPage.overview.rawValue, forKey: "dashboardPage")
        /// A busy Mac of this model with its real specs (cores, GPU, memory) everywhere.
        func variant(_ mac: PlaygroundMac, fanRPM: Double) -> (Snapshot, HardwareReport) {
            let hot = Snapshot.hot
            var config = PlaygroundConfig()
            config.mac = mac
            config.cpuLoad = hot.cpu?.totalLoad ?? 0.9
            config.gpuLoad = hot.gpu?.utilization ?? 0.7
            config.memoryUsed = hot.memory?.usedFraction ?? 0.65
            config.cpuCelsius = hot.thermal?.cpuCelsius ?? 95
            config.gpuCelsius = hot.thermal?.gpuCelsius ?? 88
            config.thermalState = hot.thermal?.state ?? .serious
            config.fanRPM = fanRPM
            config.systemWatts = hot.power?.systemWatts ?? 40
            var snap = config.apply(to: hot)
            snap.processes = hot.processes
            return (snap, config.hardware(base: .mock))
        }
        let variants: [(String, (Snapshot, HardwareReport))] = [
            ("overview-3d-pro", variant(.pro14M4, fanRPM: 3_400)),
            ("overview-3d-max", variant(.pro16M4Max, fanRPM: 3_900)),
            ("overview-3d-air", variant(.air13M3, fanRPM: 0)),
        ]
        for (name, v) in variants {
            save(DashboardView(snapshot: v.0, history: sampleHistory(from: v.0), modelName: v.1.modelName, hardware: v.1)
                    .frame(width: 1500, height: 1400), name, in: directory)
        }
        let simulated = playground.config.apply(to: .mock)
        let simReport = playground.config.hardware(base: .mock)
        save(DashboardView(snapshot: simulated, history: sampleHistory(from: simulated), modelName: simReport.displayName, hardware: simReport)
                .environment(\.playground, playground)
                .frame(width: 1500, height: 1500), "overview-playground", in: directory)
        let narrow = variants[0].1
        save(DashboardView(snapshot: narrow.0, history: sampleHistory(from: narrow.0), modelName: narrow.1.modelName, hardware: narrow.1)
                .frame(width: 1080, height: 2000), "overview-3d-narrow", in: directory)
        UserDefaults.standard.set(previousStyle, forKey: SettingsKey.visualStyle)
        UserDefaults.standard.set(previousPage, forKey: "dashboardPage")
        save(panel(GaugeClusterView(snapshot: .mock), width: 1000), "gauges", in: directory)
        save(panel(MenuBarView(snapshot: .mock, topSuggestion: suggestions.first), width: 340), "popover", in: directory)
        // Menu bar popover with the live 3D MacBook (two-fan M4 Max).
        UserDefaults.standard.set(VisualStyle.chip3D.rawValue, forKey: SettingsKey.visualStyle)
        let (maxSnap, maxReport) = variant(.pro16M4Max, fanRPM: 3_900)
        save(panel(MenuBarView(snapshot: maxSnap, hardware: maxReport), width: 340), "popover-3d", in: directory)
        // Share card, weekly report and battery forecast from a sample week (Thu and Sat: not running).
        let week = sampleWeek()
        let start = WeeklyReport.weekStart(containing: week.now)
        let report = WeeklyReport.build(weekStarting: start, log: week.log, energy: [:], health: week.health, now: week.now)
        if let card = ShareCardImage(content: ShareCardContent(snapshot: maxSnap, hardware: maxReport, modelName: nil, week: report)).render(),
           let tiff = card.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: directory.appending(path: "share-card.png"))
        }
        UserDefaults.standard.set(DashboardPage.weekly.rawValue, forKey: "dashboardPage")
        var weekly = DashboardView(snapshot: maxSnap, history: sampleHistory(from: maxSnap), modelName: maxReport.modelName, hardware: maxReport)
        weekly.weeklySample = (week.log, week.now)
        save(weekly
                .frame(width: 1500, height: 1500), "weekly-report", in: directory)
        UserDefaults.standard.set(previousPage, forKey: "dashboardPage")
        save(ScrollView {
                BatteryForecastCard(history: week.health, dayLog: week.log, cycles: 338, now: week.now).padding(28)
            }
            .frame(width: 1010, height: 760)
            .background(Theme.background)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark), "battery-forecast", in: directory)
        UserDefaults.standard.set(previousStyle, forKey: SettingsKey.visualStyle)
        // Themes: the dashboard and welcome screen in Sunset and Ocean.
        for theme in [AppTheme.sunset, .ocean] {
            Theme.apply(theme)
            save(DashboardView(snapshot: .mock, history: sampleHistory(), modelName: "MacBook Pro", hardware: .mock)
                    .frame(width: 1500, height: 1100), "theme-\(theme.rawValue)", in: directory)
            save(WelcomeView(onStart: {}, staticPreview: true)
                    .frame(width: 1240, height: 980)
                    .environment(\.colorScheme, .dark), "theme-\(theme.rawValue)-welcome", in: directory)
        }
        Theme.apply(.statsly)
        save(panel(SuggestionsView(suggestions: suggestions), width: 760), "suggestions", in: directory)
        save(panel(TimelineChartsView(history: history), width: 760), "timeline", in: directory)
        save(panel(ThermalHeatMapView(thermal: Snapshot.hot.thermal!), width: 760), "heatmap", in: directory)
        save(panel(BatteryView(battery: Snapshot.mock.battery!, processes: Snapshot.hot.processes + Snapshot.mock.processes),
                   width: 760), "battery", in: directory)
        save(HardwareReportCard(report: .mock, live: Snapshot.mock.redacted), "report-card", in: directory)
    }

    private static func panel(_ view: some View, width: CGFloat) -> some View {
        view
            .padding(20)
            .frame(width: width)
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.colorScheme, .light)
    }

    /// Snapshots a real NSHostingView in an offscreen window, so AppKit-backed controls
    /// (GroupBox, buttons) render too; `ImageRenderer` leaves those blank.
    /// A sample week up to Saturday afternoon: Thursday and Saturday Statsly wasn't running.
    private static func sampleWeek() -> (log: DayLog, health: HealthHistory, now: Date) {
        let cal = Calendar.current
        let monday = WeeklyReport.weekStart(containing: .now)
        let now = cal.date(byAdding: .hour, value: 5 * 24 + 15, to: monday)!
        var log = DayLog()
        var health = HealthHistory()
        let plan: [(day: Int, hours: Double, temp: Double, load: Double, app: String)] = [
            (0, 6, 62, 0.28, "Xcode"), (1, 8, 71, 0.41, "Google Chrome"), (2, 5, 94, 0.78, "Final Cut Pro"),
            (4, 7, 80, 0.55, "Google Chrome"),
        ]
        for (index, p) in plan.enumerated() {
            let dayStart = cal.date(byAdding: .day, value: p.day, to: monday)!.addingTimeInterval(9 * 3600)
            let key = EnergyDay.key(for: dayStart)
            let steps = Int(p.hours * 3600 / 60)
            for i in 0..<steps {
                var snap = Snapshot.hot
                snap.timestamp = dayStart.addingTimeInterval(Double(i) * 60)
                let wave = sin(Double(i) / 25)
                snap.thermal?.cpuCelsius = p.temp - 12 + 12 * wave
                snap.thermal?.state = (p.temp + 12 * wave - 12) >= 95 ? .serious : .nominal
                snap.cpu?.totalLoad = max(0.05, p.load + 0.15 * wave)
                snap.processes = [ProcessUsage(name: p.app, cpu: 2.4 * p.load, memoryBytes: 1), ProcessUsage(name: "Safari", cpu: 0.3, memoryBytes: 1)]
                snap.battery?.cycleCount = 336 + index
                snap.storage?.availableBytes = 160_000_000_000 - UInt64(index) * 2_500_000_000 - UInt64(i) * 1_000_000
                log.add(snap, seconds: 60, day: key)
            }
            health.addHabits(day: key, seconds: (p.day == 1 ? 5.5 : 1.5) * 3600, atFullOnPower: true, chargingHot: false)
            health.addHabits(day: key, seconds: p.day == 2 ? 40 * 60 : 0, atFullOnPower: false, chargingHot: true)
        }
        for i in 0..<12 {
            let date = cal.date(byAdding: .day, value: -110 + i * 10, to: now)!
            health.record(day: EnergyDay.key(for: date), maximumCapacity: 0.93 - Double(i) * 0.0022, cycleCount: 290 + i * 4)
        }
        return (log, health, now)
    }

    private static func save(_ view: some View, _ name: String, in directory: URL) {
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI finish its first update pass.
        RunLoop.main.run(until: .now.addingTimeInterval(0.3))
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: directory.appending(path: "\(name).png"))
    }

    /// Every widget design at every size, for checking layouts. Low (0%) and high (100%) values
    /// test that needles never cross the numbers.
    private static func widgetSheet() -> some View {
        var low = Snapshot.mock
        low.cpu?.totalLoad = 0.0
        low.gpu = GPUStats(utilization: 1.0)
        low.battery?.state = .charging
        low.battery?.minutesToFull = 61
        low.charger = ChargerInfo(connected: true, watts: 70, isCharging: true, chargingWatts: 41.9, inputWatts: 48.5)
        let lowData = WidgetData(snapshot: low, history: WidgetData.sample.history, isSampleData: false)
        let hotData = WidgetData(snapshot: .hot, history: WidgetData.sample.history, isSampleData: false)
        let presets = WidgetTemplates.all
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(BuiltInWidget.allCases) { widget in
                HStack(alignment: .top, spacing: 20) {
                    ForEach(widget.sizes) { size in WidgetPreviewCard(.builtIn(widget), size: size, data: lowData) }
                    ForEach(widget.sizes) { size in WidgetPreviewCard(.builtIn(widget), size: size, data: hotData) }
                }
            }
            FlowRow(spacing: 20) {
                ForEach(presets) { preset in WidgetPreviewCard(.custom(preset), size: preset.size, data: hotData) }
            }
            .frame(width: 1600)
        }
        .padding(30)
        .background(Color(white: 0.22))
    }
}
