import SwiftUI
import StatslyCore

/// Pages in the dashboard sidebar.
enum DashboardPage: String, CaseIterable, Identifiable {
    case overview, diagnose, performance, apps, temperatures, network, battery, storage, junk, reliability, weekly, device, hardware, sessions, widgets, settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .diagnose: "Diagnose"
        case .performance: "Performance"
        case .apps: "App Impact"
        case .reliability: "Reliability"
        case .temperatures: "Temperatures"
        case .network: "Network"
        case .battery: "Battery"
        case .storage: "Storage"
        case .junk: "Junk Finder"
        case .weekly: "Weekly report"
        case .device: "Device"
        case .hardware: "Hardware Test"
        case .sessions: "Sessions"
        case .widgets: "Widgets"
        case .settings: "Settings"
        }
    }

    /// Pages that show readings refreshed every few seconds (get the "Updated" time).
    var showsLiveData: Bool {
        switch self {
        case .overview, .performance, .temperatures, .network, .battery, .storage: true
        default: false
        }
    }

    var systemImage: String {
        switch self {
        case .overview: "house"
        case .diagnose: "stethoscope"
        case .performance: "chart.line.uptrend.xyaxis"
        case .apps: "chart.bar.doc.horizontal"
        case .reliability: "checkmark.shield"
        case .temperatures: "thermometer.medium"
        case .network: "network"
        case .battery: "battery.75percent"
        case .storage: "cylinder.split.1x2"
        case .junk: "sparkle.magnifyingglass"
        case .weekly: "calendar"
        case .device: "laptopcomputer"
        case .hardware: "checklist"
        case .sessions: "record.circle"
        case .widgets: "square.grid.2x2"
        case .settings: "gearshape"
        }
    }
}

/// Main window: dark sidebar layout with Overview, Performance, Battery, Storage, Settings.
///
/// Self-cost: every block has a fixed height and the card grid has a fixed column count,
/// so content height never depends on width (see the layout-loop note in GaugeClusterView).
struct DashboardView: View {
    let snapshot: Snapshot?
    var suggestions: [Suggestion] = []
    /// Recent snapshots, oldest first, for sparklines and the timeline.
    var history: [Snapshot] = []
    /// Long CPU load history for the Performance chart.
    var cpuHistory: [CPUPoint] = []
    /// Long-term records for the Battery page (nil in previews).
    var logs: UsageLogs? = nil
    /// Screenshots: a sample week instead of saved history.
    var weeklySample: (log: DayLog, now: Date)? = nil
    var isSampleData = false
    var appGroupAvailable = true
    var modelName: String? = nil
    /// Static specs for the Device page; nil while loading.
    var hardware: HardwareReport? = nil
    /// For the Sessions page's Record/Stop; nil in previews.
    var sampler: Sampler? = nil
    /// For One-Click Diagnose (drive health, model); nil in previews.
    var hardwareStore: HardwareStore? = nil
    /// Disk and network rate history for the Storage and Network charts.
    var diskHistory: [RatePoint] = []
    var networkHistory: [RatePoint] = []
    /// Storage breakdown (scanned on request). Previews/screenshots pass a sample.
    var storageScanner: StorageScanner? = nil
    /// Screenshots: sample App Impact days.
    var impactSample: [ImpactDay]? = nil
    @State private var ownScanner = StorageScanner()
    /// Custom widget designs (Widgets page). Previews/screenshots pass a sample store.

    @AppStorage("dashboardPage") private var page: DashboardPage = .overview
    /// Share card being shown (Overview or Weekly report "Share").
    @State private var shareWeek: ShareRequest?

    struct ShareRequest: Identifiable {
        let id = UUID()
        var week: WeeklyReport?
    }
    @AppStorage(Pref.hardwareInfo) private var showHardwarePage = true
    @Environment(\.playground) private var playground
    @AppStorage(SettingsKey.visualStyle) private var style = SettingsDefaults.visualStyle
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit

    private let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 4)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.border).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    UpdateBanner()
                    HangBanner()
                    if let playground, playground.enabled {
                        PlaygroundBanner(store: playground)
                    }
                    if let snapshot {
                        content(snapshot)
                    } else {
                        ProgressView("Reading sensors…")
                            .frame(maxWidth: .infinity, minHeight: 300)
                    }
                    Credits()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                }
                .padding(28)
            }
            .scrollIndicators(.never)
            .background(Theme.background)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .frame(minWidth: 1040, minHeight: 680)
        .sheet(item: $shareWeek) { request in
            if let snapshot {
                ShareCardSheet(content: ShareCardContent(snapshot: snapshot.redacted, hardware: hardware.map { var h = $0; h.serialNumber = nil; return h },
                                                         modelName: modelName, week: request.week ?? currentWeek))
            }
        }
    }

    /// This week's report for the share card, when there's history.
    private var currentWeek: WeeklyReport? {
        guard let logs else { return nil }
        let start = WeeklyReport.weekStart(containing: .now)
        let keys = (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }.map { EnergyDay.key(for: $0) }
        let r = WeeklyReport.build(weekStarting: start, log: logs.dayLog, energy: logs.energy(for: keys), health: logs.health)
        return r.isEmpty ? nil : r
    }

    // MARK: Sidebar

    private static let sidebarSections: [(title: String, pages: [DashboardPage])] = [
        ("Monitor", [.overview, .performance, .apps, .temperatures, .network]),
        ("Health", [.diagnose, .reliability, .battery, .storage, .junk, .weekly]),
        ("Device", [.device, .hardware, .sessions, .widgets]),
    ]

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                StatslyLogo()
                    .frame(width: 50, height: 50)
                VStack(alignment: .leading, spacing: 3) {
                    Text("STATSLY")
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .tracking(1.5)
                    Text("MAC SYSTEM MONITOR")
                        .font(.system(size: 9.5, weight: .medium))
                        .tracking(1.6)
                        .foregroundStyle(Theme.secondaryText)
                    Text("by Shandy Putra")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Theme.accent.opacity(0.85))
                }
                .fixedSize()
            }
            .padding(.leading, 10)
            .padding(.top, 46)
            .padding(.bottom, 26)

            // Scrolls when the window is too short for every page.
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Self.sidebarSections, id: \.title) { section in
                        Text(section.title.uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(2.2)
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 12)
                            .padding(.top, 14)
                            .padding(.bottom, 6)
                        ForEach(section.pages.filter { $0 != .device || showHardwarePage }) { sidebarItem($0) }
                    }
                }
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)

            Spacer(minLength: 8)

            sidebarItem(.settings)
                .padding(.bottom, 10)
            Rectangle().fill(Theme.border).frame(height: 1)
            Button {
                page = .diagnose
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "laptopcomputer")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.8))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(modelName ?? "This Mac")
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(systemStatus.color).frame(width: 7, height: 7)
                            Text(systemStatus.text)
                                .font(.caption)
                                .foregroundStyle(systemStatus.color)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Diagnose")
        }
        .padding(.horizontal, 12)
        .frame(width: 250)
        .background(alignment: .topLeading) {
            // Soft glow behind the logo.
            RadialGradient(colors: [Theme.accent.opacity(0.16), .clear], center: .center, startRadius: 0, endRadius: 140)
                .frame(width: 280, height: 260)
                .offset(x: -50, y: -40)
                .allowsHitTesting(false)
        }
        .background(Theme.sidebar)
        .clipped()
    }

    private func sidebarItem(_ item: DashboardPage) -> some View {
        let selected = page == item
        return Button {
            page = item
        } label: {
            HStack(spacing: 14) {
                Image(systemName: item.systemImage)
                    .font(.system(size: 17))
                    .frame(width: 24)
                Text(item.title)
                    .font(.system(size: 15, weight: selected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Theme.accentDim)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.18)))
                        .overlay(alignment: .leading) {
                            UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10)
                                .fill(Theme.accent)
                                .frame(width: 4)
                        }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? .white : .white.opacity(0.75))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var systemStatus: (text: String, color: Color) {
        guard let top = suggestions.first else { return ("All systems normal", Theme.accent) }
        let count = suggestions.count
        return ("\(count) suggestion\(count == 1 ? "" : "s")", top.severity.color)
    }

    /// Live data for the widget previews: same redaction and 10-minute history as the real widgets.
    private func widgetData(_ s: Snapshot, history: [Snapshot]? = nil) -> WidgetData {
        let cutoff = s.timestamp.addingTimeInterval(-600)
        return WidgetData(snapshot: s.redacted, history: WidgetPoint.downsample((history ?? self.history).filter { $0.timestamp >= cutoff }),
                          isSampleData: isSampleData)
    }

    /// Widget previews: always this Mac's real readings (desktop widgets never see Playground).
    private func realWidgetData(_ shown: Snapshot) -> WidgetData {
        if playground?.enabled == true, let sampler, let real = sampler.latest {
            return widgetData(real, history: sampler.history.elements)
        }
        return widgetData(shown)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            // Settings has its own banner title.
            if page != .settings {
                Text(page.title)
                    .font(.system(size: 34, weight: .bold))
            }
            Spacer()
            if isSampleData { SampleBadge() }
            if page == .overview {
                VisualStylePicker()
                if snapshot != nil {
                    Button { shareWeek = ShareRequest(week: nil) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .help("Make an image of your Mac and its stats to post")
                }
            }
            if let snapshot, page.showsLiveData {
                Text(snapshot.timestamp.timeIntervalSinceNow > -10
                     ? "Updated just now"
                     : "Updated \(snapshot.timestamp.formatted(date: .omitted, time: .standard))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    // MARK: Pages

    @ViewBuilder
    private func content(_ s: Snapshot) -> some View {
        if let off = disabledMonitor(for: page) {
            MonitoringOffCard(title: off.title, key: off.key)
        } else {
            pageContent(s)
        }
    }

    /// The page's monitor when it's turned off in Settings › System / Network.
    private func disabledMonitor(for page: DashboardPage) -> (title: String, key: String)? {
        let map: [DashboardPage: (String, String)] = [
            .performance: ("CPU", Pref.cpuEnabled), .temperatures: ("Temperature", Pref.temperatureEnabled),
            .battery: ("Battery", Pref.batteryEnabled), .storage: ("Storage", Pref.storageEnabled),
            .network: ("Network", Pref.networkEnabled), .device: ("Hardware information", Pref.hardwareInfo),
        ]
        guard let entry = map[page], !Pref.flag(entry.1) else { return nil }
        return entry
    }

    @ViewBuilder
    private func pageContent(_ s: Snapshot) -> some View {
        switch page {
        case .overview: overview(s)
        case .diagnose:
            DiagnosePage(snapshot: s, recent: history, sampler: sampler, hardware: hardwareStore, navigate: { page = $0 })
        case .performance: performance(s)
        case .temperatures: TemperaturesPageView(snapshot: s, model: hardware?.modelName ?? modelName)
        case .battery: batteryPage(s)
        case .storage:
            StoragePageView(snapshot: s, hardware: hardware, diskHistory: diskHistory,
                            scanner: storageScanner ?? ownScanner)
        case .junk:
            JunkFinderPage()
        case .apps:
            AppImpactPage(logs: logs, sampleDays: impactSample)
        case .reliability:
            ReliabilityPage()
        case .hardware:
            HardwareTestPage()
        case .network:
            NetworkPageView(snapshot: s, history: networkHistory, usage: logs?.network)
        case .weekly:
            WeeklyReportView(log: logs?.dayLog ?? weeklySample?.log ?? DayLog(),
                             energy: { [logs] keys in logs?.energy(for: keys) ?? [:] },
                             health: logs?.health ?? HealthHistory(),
                             now: weeklySample?.now ?? .now,
                             onShare: { shareWeek = ShareRequest(week: $0) })
        case .device:
            if let hardware {
                DeviceSpecsView(report: hardware, live: s)
            } else {
                ProgressView("Reading hardware…").frame(maxWidth: .infinity, minHeight: 300)
            }
        case .sessions:
            SessionsView(sampler: sampler)
        case .widgets:
            WidgetsPageView(data: realWidgetData(s))
        case .settings:
            SettingsPageView(snapshot: s, history: history, logs: logs, appGroupAvailable: appGroupAvailable)
        }
    }

    // MARK: Overview

    @ViewBuilder
    private func overview(_ s: Snapshot) -> some View {
        if style == .chip3D {
            overview3D(s)
        } else {
            overviewGauges(s)
        }
    }

    /// "3D" visual style: suggestion line, live MacBook cutaway with device and health cards,
    /// stat cards, then activity, thermals and battery side by side.
    @ViewBuilder
    private func overview3D(_ s: Snapshot) -> some View {
        DiagnoseOverviewCard(navigate: { page = $0 })
        statusBanner(s, showsHero: false)
        Overview3DHero(snapshot: s, hardware: hardware, modelName: modelName, navigate: { page = $0 })
        statGrid(s)
        // Wide: activity, thermals and battery side by side. Narrow: activity on its own row.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 18) {
                SystemActivityCard(history: history)
                    .frame(minWidth: 420)
                bottomPanels(s)
            }
            .frame(height: 330)
            VStack(spacing: 18) {
                SystemActivityCard(history: history)
                    .frame(height: 300)
                HStack(alignment: .top, spacing: 18) { bottomPanels(s, fill: true) }
                    .frame(height: 330)
            }
        }
    }

    @ViewBuilder
    private func bottomPanels(_ s: Snapshot, fill: Bool = false) -> some View {
        if let thermal = s.thermal {
            thermalCard(thermal)
                .frame(minWidth: 380, maxWidth: fill ? .infinity : 420)
        }
        if let battery = s.battery {
            compactBatteryCard(battery)
                .frame(minWidth: 250, maxWidth: fill ? .infinity : 300)
        }
    }

    private func compactBatteryCard(_ b: BatteryStats) -> some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    LiveIcon(kind: .battery(level: b.level, charging: b.state == .charging), size: 22)
                    Text("Battery").font(.title3.weight(.bold))
                }
                Spacer(minLength: 0)
                VStack(spacing: 4) {
                    Text(Format.percent(b.level))
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(b.stateText).foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
                Rectangle().fill(Theme.border).frame(height: 1)
                if let health = b.health {
                    HStack(spacing: 6) {
                        Text("Health").foregroundStyle(Theme.secondaryText)
                        Text(Format.percent(health)).fontWeight(.bold)
                        Text("·").foregroundStyle(Theme.tertiaryText)
                        Text(health >= 0.8 ? "Normal" : "Service")
                            .fontWeight(.semibold)
                            .foregroundStyle(health >= 0.8 ? Theme.accent : .orange)
                    }
                }
                if let cycles = b.cycleCount {
                    Text("\(cycles) cycles").foregroundStyle(Theme.secondaryText)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .contentShape(Rectangle())
        .onTapGesture { page = .battery }
        .help("Open the Battery page")
    }

    @ViewBuilder
    private func overviewGauges(_ s: Snapshot) -> some View {
        DiagnoseOverviewCard(navigate: { page = $0 })
        statusBanner(s)
        statGrid(s)
        HStack(alignment: .top, spacing: 18) {
            SystemActivityCard(history: history)
            if let thermal = s.thermal {
                thermalCard(thermal)
                    .frame(width: 420)
            }
        }
        .frame(height: 330)
        if let battery = s.battery {
            batteryCard(battery)
        }
    }

    private func statusBanner(_ s: Snapshot, showsHero: Bool = true) -> some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                if let top = suggestions.first {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: top.severity.symbol)
                            .font(.title2)
                            .foregroundStyle(top.severity.color)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(top.title)
                                .font(.title2.weight(.semibold))
                                .foregroundStyle(top.severity.color)
                            Text(top.reason)
                                .font(.callout)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(2)
                        }
                        Spacer()
                        diagnoseButton
                    }
                    .frame(height: 52, alignment: .top)
                } else {
                    HStack {
                        Label("Running smoothly", systemImage: "checkmark.circle.fill")
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        diagnoseButton
                    }
                    .frame(height: 52, alignment: .leading)
                }
                if showsHero {
                    switch style {
                    case .gauges:
                        GaugeClusterView(snapshot: s, framed: false, height: 200, spacing: 8)
                    case .chip3D:
                        if let cpu = s.cpu {
                            ChipSceneView(cpu: cpu, gpu: s.gpu)
                                .frame(height: 260)
                        }
                    }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.06), .clear], startPoint: .top, endPoint: .bottom))
        )
    }

    private var diagnoseButton: some View {
        Button {
            page = .diagnose
        } label: {
            Label("Diagnose", systemImage: "stethoscope")
        }
        .controlSize(.large)
        .help("Why is my Mac slow, hot, loud or draining?")
    }

    private func trend(_ value: (Snapshot) -> Double?) -> [Double] {
        history.suffix(60).compactMap(value)
    }

    private func statGrid(_ s: Snapshot) -> some View {
        HStack(alignment: .top, spacing: 18) {
            if let cpu = s.cpu {
                DashStat(title: "CPU", systemImage: "cpu", value: Format.percent(cpu.totalLoad),
                         trend: trend { $0.cpu?.totalLoad }, liveIcon: .cpu(load: cpu.totalLoad))
            }
            if let memory = s.memory {
                DashStat(title: "Memory", systemImage: "memorychip", value: Format.bytes(memory.usedBytes),
                         trend: trend { $0.memory.map { Double($0.usedBytes) } },
                         liveIcon: .memory(pressure: memory.pressure),
                         badge: memory.pressure == .normal || !Pref.flag(Pref.memoryPressure) ? nil
                            : ("Pressure \(memory.pressure.rawValue)",
                               memory.pressure == .critical ? GaugeColorScale.red : GaugeColorScale.orange))
                if Pref.flag(Pref.swapUsage) {
                    DashStat(title: "Swap", systemImage: "arrow.left.arrow.right", value: Format.bytes(memory.swapUsedBytes),
                             trend: trend { $0.memory.map { Double($0.swapUsedBytes) } },
                             liveIcon: .swap(bytes: memory.swapUsedBytes))
                }
            }
            if let storage = s.storage {
                DashStat(title: "Storage", systemImage: "internaldrive",
                         value: "\(Format.storageBytes(storage.availableBytes)) free", progress: storage.usedFraction,
                         liveIcon: .storage(usedFraction: storage.usedFraction))
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func batteryCard(_ b: BatteryStats) -> some View {
        DashCard(padding: 22) {
            HStack(alignment: .center, spacing: 28) {
                HStack(spacing: 12) {
                    LiveIcon(kind: .battery(level: b.level, charging: b.state == .charging), size: 26)
                    Text("Battery").font(.title2.weight(.semibold))
                }
                Rectangle().fill(Theme.border).frame(width: 1, height: 60)
                Text(Format.percent(b.level))
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.stateText).font(.title3).foregroundStyle(Theme.secondaryText)
                    Text(batterySubtitle(b)).font(.title3)
                }
                if let health = b.health {
                    Rectangle().fill(Theme.border).frame(width: 1, height: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text("Health").font(.title3).foregroundStyle(Theme.secondaryText)
                            Text(Format.percent(health)).font(.title3.weight(.bold))
                            Text("·").foregroundStyle(Theme.tertiaryText)
                            Text(health >= 0.8 ? "Normal" : "Service recommended")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(health >= 0.8 ? Theme.accent : .orange)
                        }
                        if let cycles = b.cycleCount {
                            Text("\(cycles) cycles").foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { page = .battery }
        .help("Open the Battery page")
    }

    private func batterySubtitle(_ b: BatteryStats) -> String {
        switch b.state {
        case .discharging: b.minutesRemaining.map { "\(Format.minutes($0)) remaining" } ?? "Calculating…"
        case .charging: b.minutesToFull.map { "Full in \(Format.minutes($0))" } ?? "Charging"
        case .acNotCharging: "On power adapter"
        }
    }

    private func thermalCard(_ t: ThermalStats) -> some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label {
                        Text("Thermals").font(.title2.weight(.semibold))
                    } icon: {
                        LiveIcon(kind: .thermometer(celsius: t.cpuCelsius ?? 40), size: 20)
                    }
                    Spacer()
                    StatusPill(text: "macOS: \(thermalText(t.state))",
                               systemImage: t.state < .serious ? "checkmark.circle" : "exclamationmark.triangle",
                               color: thermalColor(t.state))
                }
                HStack(spacing: 0) {
                    if let c = t.cpuCelsius {
                        thermalReading("CPU", Format.temperature(c, unit: unit), .thermometer(celsius: c))
                    }
                    if let g = t.gpuCelsius {
                        Rectangle().fill(Theme.border).frame(width: 1, height: 44)
                        thermalReading("GPU", Format.temperature(g, unit: unit), .gpu(load: (g - 30) / 80))
                    }
                    if let fan = t.fans.first {
                        Rectangle().fill(Theme.border).frame(width: 1, height: 44)
                        thermalReading("Fan", Format.rpm(fan.rpm),
                                       .fan(rpm: fan.rpm, maxRPM: fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000))
                    }
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                Text("Sensor readings").font(.callout).foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    ForEach(t.groups) { group in
                        thermalTile(group)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func thermalReading(_ title: String, _ value: String, _ icon: LiveIcon.Kind) -> some View {
        HStack(spacing: 10) {
            LiveIcon(kind: icon, size: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.callout).foregroundStyle(Theme.secondaryText)
                Text(value)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 8)
        .accessibilityElement(children: .combine)
    }

    private func thermalTile(_ group: SensorGroup) -> some View {
        let heat = (group.averageCelsius - 30) / 70
        return VStack(alignment: .leading, spacing: 4) {
            Text(group.kind.title).font(.callout).lineLimit(1).minimumScaleFactor(0.7)
            Text(Format.temperature(group.averageCelsius, unit: unit))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(heat > 0.55 ? .black : .white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(load: heat), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func thermalText(_ state: ThermalState) -> String {
        switch state {
        case .nominal: "Temperature normal"
        case .fair: "Warm"
        case .serious: "Throttling"
        case .critical: "Critical"
        }
    }

    private func thermalColor(_ state: ThermalState) -> Color {
        switch state {
        case .nominal: Theme.accent
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }


    // MARK: Performance

    private func performance(_ s: Snapshot) -> some View {
        PerformancePageView(snapshot: s, cpuHistory: cpuHistory, history: history, chipName: hardware?.chipName)
    }

    // MARK: Battery

    @ViewBuilder
    private func batteryPage(_ s: Snapshot) -> some View {
        if let battery = s.battery {
            BatteryPageView(battery: battery, lowPowerMode: s.power?.lowPowerMode ?? false,
                            processes: s.processes, appEnergy: s.appEnergy, systemWatts: s.power?.systemWatts,
                            now: s.timestamp, chargeLog: logs?.charge ?? ChargeLog(), charger: s.charger,
                            model: hardware?.modelName,
                            energyToday: logs?.today, loadEnergyDays: { [logs] n in logs?.days(n) ?? [] },
                            healthHistory: logs?.health, dayLog: logs?.dayLog ?? DayLog())
        } else {
            DashCard {
                Label("This Mac has no battery.", systemImage: "powerplug")
                    .foregroundStyle(Theme.secondaryText)
            }
            if let thermal = s.thermal {
                ThermalHeatMapView(thermal: thermal)
            }
        }
    }

}

/// Sample history for previews and screenshots: gentle waves around the mock values.
func sampleHistory(from base: Snapshot = .mock, count: Int = 60) -> [Snapshot] {
    (0..<count).map { i in
        var s = base
        let x = Double(i)
        s.timestamp = base.timestamp.addingTimeInterval((x - Double(count)) * 2)
        s.cpu?.totalLoad = max(0, (base.cpu?.totalLoad ?? 0.2) + 0.06 * sin(x / 4) + 0.03 * sin(x / 1.7))
        s.memory?.usedBytes = UInt64(Double(base.memory?.usedBytes ?? 0) * (1 + 0.01 * sin(x / 6)))
        s.memory?.swapUsedBytes = UInt64(Double(base.memory?.swapUsedBytes ?? 1_000_000_000) * (1 + 0.02 * sin(x / 7)) + 1)
        s.thermal?.cpuCelsius = (base.thermal?.cpuCelsius ?? 50) + 2.5 * sin(x / 6)
        s.thermal?.gpuCelsius = (base.thermal?.gpuCelsius ?? 45) + 1.5 * sin(x / 5)
        if var fan = s.thermal?.fans.first {
            fan.rpm = max(0, fan.rpm + 120 * sin(x / 5))
            s.thermal?.fans = [fan]
        }
        s.power?.systemWatts = (base.power?.systemWatts ?? 8) + 1.5 * sin(x / 5)
        if let level = base.battery?.level, base.battery?.state == .discharging {
            s.battery?.level = level + 0.0008 * (Double(count) - x)
        }
        return s
    }
}

#Preview("Overview") {
    DashboardView(snapshot: .mock, history: sampleHistory(), isSampleData: true, modelName: "MacBook Pro")
        .frame(width: 1240, height: 980)
}

#Preview("Overview with a warning") {
    var engine = InsightEngine()
    var s = Snapshot.hot
    s.timestamp = .distantPast
    _ = engine.evaluate(s)
    s.timestamp = Date.distantPast.addingTimeInterval(120)
    return DashboardView(snapshot: .hot, suggestions: engine.evaluate(s), history: sampleHistory(from: .hot),
                         modelName: "MacBook Pro")
        .frame(width: 1240, height: 980)
}

#Preview("Desktop, no App Group") {
    DashboardView(snapshot: .desktop, isSampleData: true, appGroupAvailable: false, modelName: "Mac mini")
        .frame(width: 1240, height: 900)
}

#Preview("Loading") {
    DashboardView(snapshot: nil)
        .frame(width: 1240, height: 700)
}

// MARK: - Logo

/// Statsly logo: a rounded hexagon with a heartbeat line, glowing in the accent color.
struct StatslyLogo: View {
    /// Welcome/loading screens: the heartbeat line redraws itself and the glow breathes.
    var animated = false
    var lineWidth: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        if animated && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                // 1.6 s beat: the trace sweeps in, holds, fades.
                let phase = (t / 1.6).truncatingRemainder(dividingBy: 1)
                let head = min(phase / 0.55, 1)
                let tail = max(0, (phase - 0.55) / 0.45)
                logo(trim: (tail, head), glow: 0.45 + 0.3 * sin(t * 2.2))
            }
        } else {
            logo(trim: (0, 1), glow: 0.6)
        }
    }

    private func logo(trim: (Double, Double), glow: Double) -> some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                HexagonShape()
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
                PulseShape()
                    .stroke(Theme.accent.opacity(animated ? 0.18 : 0), style: StrokeStyle(lineWidth: lineWidth * 0.85, lineCap: .round, lineJoin: .round))
                    .padding(side * 0.26)
                PulseShape()
                    .trim(from: trim.0, to: trim.1)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: lineWidth * 0.85, lineCap: .round, lineJoin: .round))
                    .padding(side * 0.26)
            }
            .shadow(color: Theme.accent.opacity(glow), radius: side * 0.16)
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
    }
}

nonisolated private struct HexagonShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2 - 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        var p = Path()
        for i in 0..<6 {
            let a = Double(i) * .pi / 3 - .pi / 2
            let pt = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
}

/// Flat line, a small dip, a tall spike, back to flat.
nonisolated private struct PulseShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, y = rect.midY
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: y))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.32, y: y))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + h * 0.12))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.56, y: rect.maxY - h * 0.12))
        p.addLine(to: CGPoint(x: rect.minX + w * 0.66, y: y))
        p.addLine(to: CGPoint(x: rect.maxX, y: y))
        return p
    }
}

/// Shown instead of a page whose monitor is turned off, with a one-click way back on.
struct MonitoringOffCard: View {
    let title: String
    let key: String

    var body: some View {
        DashCard(padding: 28) {
            VStack(spacing: 14) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.secondaryText)
                Text("\(title) monitoring is off").font(.title2.weight(.bold))
                Text("Statsly isn't reading these sensors, so this page has nothing to show. Turn it back on here or in Settings.")
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                Button {
                    UserDefaults.standard.set(true, forKey: key)
                } label: {
                    Label("Turn on \(title.lowercased()) monitoring", systemImage: "play.circle")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .controlSize(.large)
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        }
    }
}
