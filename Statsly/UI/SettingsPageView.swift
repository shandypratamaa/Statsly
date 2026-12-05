import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers
import StatslyCore

/// Settings: General, Appearance, Network, System and Advanced. Every control changes real
/// behaviour (see AppSettings.swift for what each key does).
struct SettingsPageView: View {
    var snapshot: Snapshot?
    var history: [Snapshot] = []
    var logs: UsageLogs? = nil
    var appGroupAvailable = true

    enum Tab: String, CaseIterable, Identifiable {
        case general, appearance, menuBar, network, system, advanced, playground
        var id: String { rawValue }
        var title: String { self == .menuBar ? "Menu Bar" : rawValue.capitalized }
        var icon: String {
            switch self {
            case .general: "gearshape"
            case .appearance: "paintbrush"
            case .menuBar: "menubar.rectangle"
            case .network: "network"
            case .system: "laptopcomputer"
            case .advanced: "slider.horizontal.3"
            case .playground: "gamecontroller"
            }
        }
    }

    @AppStorage("settingsTab") private var tab: Tab = .general

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            SettingsBanner()
            tabBar
            Group {
                switch tab {
                case .general: GeneralSettings()
                case .appearance: AppearanceSettings()
                case .menuBar: MenuBarSettings(snapshot: snapshot)
                case .network: NetworkSettings()
                case .system: SystemSettings()
                case .advanced: AdvancedSettings(snapshot: snapshot, history: history, logs: logs)
                case .playground: PlaygroundSettings(snapshot: snapshot)
                }
            }
            .transition(.opacity)
            Label(appGroupAvailable
                  ? "Widget data sharing is available."
                  : "Widget data sharing is unavailable. The app works, but widgets get no data.",
                  systemImage: appGroupAvailable ? "info.circle" : "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(Theme.tertiaryText)
        }
        .animation(.snappy(duration: 0.25), value: tab)
    }

    private var tabBar: some View {
        HStack(spacing: 12) {
            ForEach(Tab.allCases) { item in
                let selected = item == tab
                Button { tab = item } label: {
                    Label(item.title, systemImage: item.icon)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(selected ? Theme.accentDim : .white.opacity(0.03), in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? Theme.accent.opacity(0.8) : Theme.border, lineWidth: selected ? 1.5 : 1))
                        .shadow(color: Theme.accent.opacity(selected ? 0.3 : 0), radius: 10)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
        }
    }
}

// MARK: - Banner

/// Header with a slowly flowing green wave (pauses with Reduce Motion or when inactive).
private struct SettingsBanner: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused

    var body: some View {
        HStack(spacing: 22) {
            Image(systemName: "gearshape")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(Theme.accent)
                .frame(width: 84, height: 84)
                .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.accent.opacity(0.3)))
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings").font(.system(size: 38, weight: .bold))
                Text("Customize how Statsly works on your Mac.").font(.title3).foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            VersionLabel()
        }
        .padding(26)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22).fill(Theme.card)
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: systemReduceMotion || animationsPaused)) { context in
                    BannerWaves(t: context.date.timeIntervalSinceReferenceDate)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.accent.opacity(0.25)))
    }
}

private struct BannerWaves: View {
    let t: Double

    var body: some View {
        let accent = Theme.accent, accent2 = Theme.accent2
        Canvas { context, size in
            let w = size.width, h = size.height
            func wave(phase: Double, amplitude: Double, base: Double, width: CGFloat, opacity: Double) {
                var path = Path()
                let start = w * 0.42
                path.move(to: CGPoint(x: start, y: h))
                for i in 0...60 {
                    let x = start + (w - start) * CGFloat(i) / 60
                    let p = Double(i) / 60
                    let y = h * (base - 0.55 * p * p) + amplitude * sin(p * 5 + phase)
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                var glow = context
                glow.addFilter(.blur(radius: width * 3))
                glow.stroke(path, with: .color(accent.opacity(opacity * 0.6)), lineWidth: width * 2.5)
                context.stroke(path, with: .linearGradient(Gradient(colors: [accent.opacity(0), accent.opacity(opacity), accent2.opacity(opacity)]),
                                                           startPoint: CGPoint(x: start, y: h), endPoint: CGPoint(x: w, y: 0)),
                               lineWidth: width)
            }
            wave(phase: t * 0.8, amplitude: 9, base: 0.95, width: 2.5, opacity: 0.9)
            wave(phase: t * 0.6 + 1.5, amplitude: 12, base: 1.05, width: 1.5, opacity: 0.5)
            wave(phase: t * 0.45 + 3, amplitude: 7, base: 0.85, width: 1, opacity: 0.35)
            // Soft fill under the main wave.
            var fill = Path()
            fill.move(to: CGPoint(x: w * 0.42, y: h))
            for i in 0...60 {
                let p = Double(i) / 60
                fill.addLine(to: CGPoint(x: w * 0.42 + w * 0.58 * CGFloat(p), y: h * (0.95 - 0.55 * p * p) + 9 * sin(p * 5 + t * 0.8)))
            }
            fill.addLine(to: CGPoint(x: w, y: h))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(Gradient(colors: [accent.opacity(0.0), accent2.opacity(0.14)]),
                                                     startPoint: CGPoint(x: w * 0.4, y: h), endPoint: CGPoint(x: w, y: 0)))
        }
        .drawingGroup()
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: icon)
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 46, height: 46)
                        .background(Theme.accentDim, in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.title3.weight(.bold))
                        Text(subtitle).font(.callout).foregroundStyle(Theme.secondaryText)
                    }
                }
                VStack(spacing: 0) { content }
                    .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SettingRow<Control: View>: View {
    let icon: String
    let title: String
    var detail: String? = nil
    var last = false
    var disabled = false
    @ViewBuilder var control: Control

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    if let detail {
                        Text(detail).font(.caption).foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                control
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .opacity(disabled ? 0.45 : 1)
            .disabled(disabled)
            if !last { Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 54) }
        }
    }
}

struct ToggleRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    @Binding var isOn: Bool
    var last = false
    var disabled = false

    var body: some View {
        SettingRow(icon: icon, title: title, detail: detail, last: last, disabled: disabled) {
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().tint(Theme.accent)
        }
    }
}

private struct ActionRow: View {
    let icon: String
    let title: String
    var detail: String? = nil
    let button: String
    var role: ButtonRole? = nil
    var last = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        SettingRow(icon: icon, title: title, detail: detail, last: last, disabled: disabled) {
            Button(button, role: role, action: action).controlSize(.regular)
        }
    }
}

struct TwoColumns<Left: View, Right: View>: View {
    @ViewBuilder var left: Left
    @ViewBuilder var right: Right

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            VStack(spacing: 18) { left }.frame(maxWidth: .infinity)
            VStack(spacing: 18) { right }.frame(maxWidth: .infinity)
        }
    }
}

private func intervalTitle(_ seconds: Double) -> String {
    seconds < 1 ? "0.5 seconds" : (seconds == 1 ? "1 second" : "\(Int(seconds)) seconds")
}

private func hoursTitle(_ hours: Int) -> String {
    switch hours {
    case 1: "1 hour"
    case 24: "24 hours"
    case 168: "7 days"
    default: "30 days"
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage(SettingsKey.sampleInterval) private var sampleInterval = SettingsDefaults.sampleInterval
    @AppStorage(SettingsKey.menuBarLabel) private var menuBarLabel = SettingsDefaults.menuBarLabel
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    @AppStorage(SettingsKey.chipSpin) private var chipSpin = true
    @AppStorage(SettingsKey.allowPublicIPLookup) private var allowPublicIP = false
    @AppStorage("skipWelcome") private var skipWelcome = false
    @AppStorage(Pref.widgetRefresh) private var widgetRefresh = 60.0
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        TwoColumns {
            SettingsGroup(icon: "arrow.triangle.2.circlepath", title: "Update & Data",
                          subtitle: "How often Statsly reads your Mac.") {
                SettingRow(icon: "bolt", title: "Update every") {
                    Picker("", selection: $sampleInterval) {
                        ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { Text(intervalTitle($0)).tag($0) }
                    }
                    .labelsHidden().frame(width: 150)
                }
                CustomizeMenuBarRow()
                SettingRow(icon: "square.grid.2x2", title: "Widgets refresh",
                           detail: "Live asks macOS to redraw on every reading. macOS may still space updates out.", last: true) {
                    Picker("", selection: $widgetRefresh) {
                        ForEach(Pref.widgetRefreshOptions, id: \.seconds) { Text($0.title).tag($0.seconds) }
                    }
                    .labelsHidden().frame(width: 150)
                }
            }
            SettingsGroup(icon: "thermometer.medium", title: "Units", subtitle: "Your preferred measurement units.") {
                SettingRow(icon: "thermometer.sun", title: "Temperature", last: true) {
                    Picker("", selection: $unit) {
                        Text("Celsius (°C)").tag(TemperatureUnit.celsius)
                        Text("Fahrenheit (°F)").tag(TemperatureUnit.fahrenheit)
                    }
                    .labelsHidden().frame(width: 150)
                }
            }
        } right: {
            SettingsGroup(icon: "power", title: "Behavior", subtitle: "Startup and background behaviour.") {
                ToggleRow(icon: "desktopcomputer", title: "Launch at login", detail: "Open Statsly automatically when you log in.",
                          isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
                ToggleRow(icon: "sparkles", title: "Show welcome screen", detail: "The welcome screen each time Statsly opens.",
                          isOn: Binding(get: { !skipWelcome }, set: { skipWelcome = !$0 }))
                ToggleRow(icon: "cube", title: "Slowly rotate the 3D chip view", detail: "On Mac desktops, which show the chip instead of a MacBook.",
                          isOn: $chipSpin, last: true)
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(GaugeColorScale.red).padding(12)
                }
            }
            SettingsGroup(icon: "arrow.down.app", title: "Updates", subtitle: "New versions from GitHub.") {
                UpdatesSettings()
                    .padding(12)
            }
            SettingsGroup(icon: "lock.shield", title: "Network & Privacy", subtitle: "Network access.") {
                ToggleRow(icon: "globe", title: "Allow public IP lookup",
                          detail: "Adds a Look Up button that asks \(PublicIPLookup.endpoint.host() ?? "a web service") for your public IP.",
                          isOn: $allowPublicIP, last: true)
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginError = nil
        } catch {
            loginError = "Couldn't change the login item: \(error.localizedDescription)"
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Appearance

private struct AppearanceSettings: View {
    @AppStorage(SettingsKey.visualStyle) private var style = SettingsDefaults.visualStyle
    @AppStorage(SettingsKey.menuBarLabel) private var menuBarLabel = SettingsDefaults.menuBarLabel
    @AppStorage(Pref.pauseAnimationsInactive) private var pauseAnimations = true
    @AppStorage("cutawayLabels") private var cutawayLabels = true
    @AppStorage(Pref.theme) private var theme: AppTheme = .statsly

    var body: some View {
        VStack(spacing: 18) {
        themes
        TwoColumns {
            SettingsGroup(icon: "paintpalette", title: "Visual style", subtitle: "The hero visual on the Overview and in the menu bar popover.") {
                HStack(spacing: 14) {
                    ForEach(VisualStyle.allCases) { option in
                        let selected = option == style
                        Button { style = option } label: {
                            VStack(spacing: 10) {
                                Image(systemName: option.systemImage).font(.system(size: 30))
                                Text(option.title).font(.headline)
                            }
                            .frame(maxWidth: .infinity, minHeight: 110)
                            .background(selected ? Theme.accentDim : .clear, in: RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: selected ? 2 : 1))
                            .overlay(alignment: .topTrailing) {
                                if selected {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent).padding(8)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(14)
            }
            SettingsGroup(icon: "wand.and.stars", title: "Motion", subtitle: "Animations and power.") {
                ToggleRow(icon: "pause.circle", title: "Pause animations when inactive",
                          detail: "Spinning fans and glowing visuals stop while Statsly isn't the front app. Saves power.",
                          isOn: $pauseAnimations)
                ToggleRow(icon: "tag", title: "Show labels on the 3D Mac",
                          detail: "The readings and pointer lines on the Overview cutaway. Also the tag button on the cutaway.",
                          isOn: $cutawayLabels, last: true)
            }
        } right: {
            SettingsGroup(icon: "menubar.rectangle", title: "Menu bar", subtitle: "Items, styles and order.") {
                CustomizeMenuBarRow(last: true)
            }
        }
        }
    }

    private var themes: some View {
        SettingsGroup(icon: "swatchpalette", title: "Theme",
                      subtitle: "Accent colours and animated backgrounds. Gauges and the 3D Mac keep their own colours.") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 12)], spacing: 12) {
                ForEach(AppTheme.allCases) { option in
                    let p = option.palette
                    let selected = option == theme
                    Button { withAnimation(.snappy) { theme = option } } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10).fill(p.background)
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(LinearGradient(colors: [p.accent.opacity(0.85), p.accent2.opacity(0.55), .clear],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                                Image(systemName: option.symbol)
                                    .font(.system(size: 22, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.3), radius: 4)
                            }
                            .frame(height: 64)
                            HStack(spacing: 6) {
                                Circle().fill(p.accent).frame(width: 10, height: 10)
                                Circle().fill(p.accent2).frame(width: 10, height: 10)
                                Text(option.title).font(.callout.weight(.semibold))
                                Spacer(minLength: 0)
                                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(p.accent) }
                            }
                        }
                        .padding(10)
                        .background(.white.opacity(selected ? 0.06 : 0.02), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(selected ? p.accent : Theme.border, lineWidth: selected ? 2 : 1))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(option.title) theme")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Network

private struct NetworkSettings: View {
    @AppStorage(Pref.networkEnabled) private var enabled = true
    @AppStorage(Pref.networkInterval) private var interval = 1.0
    @AppStorage(SettingsKey.sampleInterval) private var sampleInterval = SettingsDefaults.sampleInterval
    @AppStorage(Pref.menuNetworkSpeed) private var menuSpeed = false
    @AppStorage(Pref.menuNetworkFormat) private var menuFormat = "both"
    @AppStorage(Pref.menuNetworkActivity) private var menuActivity = false
    @AppStorage(Pref.trafficHistory) private var traffic = true
    @AppStorage(Pref.trackDownload) private var trackDown = true
    @AppStorage(Pref.trackUpload) private var trackUp = true
    @AppStorage(Pref.trafficHistoryHours) private var historyHours = 168
    @AppStorage(Pref.networkNotifications) private var notifications = false
    @AppStorage(Pref.highUsageAlert) private var highUsage = false
    @AppStorage(Pref.usageThresholdMBs) private var threshold = 50.0
    @AppStorage(Pref.notificationsEnabled) private var macNotifications = false
    @AppStorage(SettingsKey.allowPublicIPLookup) private var allowPublicIP = false
    @AppStorage(Pref.showPublicIP) private var showPublicIP = true

    var body: some View {
        TwoColumns {
            SettingsGroup(icon: "waveform.path.ecg", title: "Network monitoring", subtitle: "Download and upload rates.") {
                ToggleRow(icon: "network", title: "Enable network monitoring", detail: "Off: no network readings anywhere in Statsly.",
                          isOn: $enabled)
                SettingRow(icon: "timer", title: "Network update frequency",
                           detail: interval < sampleInterval ? "Limited to the general update interval (\(intervalTitle(sampleInterval)))." : nil,
                           last: true, disabled: !enabled) {
                    Picker("", selection: $interval) {
                        ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { Text(intervalTitle($0)).tag($0) }
                    }
                    .labelsHidden().frame(width: 140)
                }
            }
            SettingsGroup(icon: "menubar.rectangle", title: "Menu bar", subtitle: "Network speed in the menu bar.") {
                CustomizeMenuBarRow(detail: "Add a Network item there: download, upload or both, as text or a graph.", last: true)
            }
            SettingsGroup(icon: "lock.shield", title: "Privacy", subtitle: "Your public IP address.") {
                ToggleRow(icon: "globe", title: "Allow public IP lookup",
                          detail: "Asks \(PublicIPLookup.endpoint.host() ?? "a web service") only when you press Look Up.", isOn: $allowPublicIP)
                ToggleRow(icon: "eye", title: "Display public IP address", detail: "Shows the Public IP field on the Network page.",
                          isOn: $showPublicIP, last: true, disabled: !allowPublicIP)
            }
        } right: {
            SettingsGroup(icon: "chart.bar.xaxis", title: "Data usage", subtitle: "Totals on the Network page. Stored only on this Mac.") {
                ToggleRow(icon: "clock.arrow.circlepath", title: "Enable traffic history", isOn: $traffic, disabled: !enabled)
                ToggleRow(icon: "arrow.down", title: "Track download usage", isOn: $trackDown, disabled: !enabled || !traffic)
                ToggleRow(icon: "arrow.up", title: "Track upload usage", isOn: $trackUp, disabled: !enabled || !traffic)
                SettingRow(icon: "calendar", title: "History duration", last: true, disabled: !enabled || !traffic) {
                    Picker("", selection: $historyHours) {
                        ForEach([1, 24, 168, 720], id: \.self) { Text(hoursTitle($0)).tag($0) }
                    }
                    .labelsHidden().frame(width: 140)
                }
            }
            SettingsGroup(icon: "bell", title: "Notifications", subtitle: "Alerts when traffic is unusually high.") {
                ToggleRow(icon: "bell.badge", title: "Enable network notifications",
                          detail: macNotifications ? nil : "Also needs macOS notifications on (System tab).",
                          isOn: Binding(get: { notifications }, set: { on in
                              notifications = on
                              if on { enableMacNotifications() }
                          }), disabled: !enabled)
                ToggleRow(icon: "exclamationmark.triangle", title: "High network usage alert",
                          detail: "When download + upload stay above the threshold for 10 seconds (at most every 15 minutes).",
                          isOn: $highUsage, disabled: !enabled || !notifications)
                SettingRow(icon: "gauge.with.needle", title: "Usage threshold", last: true, disabled: !enabled || !notifications || !highUsage) {
                    HStack(spacing: 6) {
                        TextField("", value: $threshold, format: .number.precision(.fractionLength(0...1)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                            .multilineTextAlignment(.trailing)
                        Text("MB/s").foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
    }

    private func enableMacNotifications() {
        Task {
            if await Notifier.requestPermission() { macNotifications = true }
        }
    }
}

// MARK: - System

private struct SystemSettings: View {
    @AppStorage(Pref.cpuEnabled) private var cpu = true
    @AppStorage(Pref.perCore) private var perCore = true
    @AppStorage(Pref.cpuFrequency) private var cpuFrequency = true
    @AppStorage(Pref.gpuEnabled) private var gpu = true
    @AppStorage(Pref.gpuUtilization) private var gpuUtilization = true
    @AppStorage(Pref.gpuInfo) private var gpuInfo = true
    @AppStorage(Pref.memoryEnabled) private var memory = true
    @AppStorage(Pref.memoryPressure) private var memoryPressure = true
    @AppStorage(Pref.swapUsage) private var swap = true
    @AppStorage(Pref.temperatureEnabled) private var temperature = true
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    @AppStorage(Pref.thermalSensors) private var thermalSensors = true
    @AppStorage(Pref.batteryEnabled) private var battery = true
    @AppStorage(Pref.lowBatteryNotifications) private var lowBattery = false
    @AppStorage(Pref.weeklyReportNotification) private var weeklyNotify = false
    @AppStorage(Pref.batteryHealth) private var batteryHealth = true
    @AppStorage(Pref.chargingStatus) private var chargingStatus = true
    @AppStorage(Pref.storageEnabled) private var storage = true
    @AppStorage(Pref.diskUsage) private var diskUsage = true
    @AppStorage(Pref.availableStorage) private var availableStorage = true
    @AppStorage(Pref.externalDrives) private var externalDrives = true
    @AppStorage(Pref.notificationsEnabled) private var notifications = false
    @AppStorage(Pref.menuBarEnabled) private var menuBar = true
    @AppStorage(Pref.hardwareInfo) private var hardwareInfo = true
    @AppStorage(Pref.watchHangs) private var watchHangs = true
    @AppStorage(Pref.hangNotifications) private var hangNotify = false
    @State private var notificationsDenied = false

    var body: some View {
        TwoColumns {
            SettingsGroup(icon: "cpu", title: "CPU monitoring", subtitle: "Load, cores and clocks.") {
                ToggleRow(icon: "cpu", title: "Enable CPU monitoring", detail: "Off also hides the Performance page.", isOn: $cpu)
                ToggleRow(icon: "square.grid.3x3", title: "Enable per-core monitoring", detail: "Per-core bars on the Performance page.",
                          isOn: $perCore, disabled: !cpu)
                ToggleRow(icon: "waveform.path.ecg", title: "Show CPU frequency", isOn: $cpuFrequency, last: true, disabled: !cpu)
            }
            SettingsGroup(icon: "rectangle.3.group", title: "GPU monitoring", subtitle: "Graphics load and details.") {
                ToggleRow(icon: "rectangle.3.group", title: "Enable GPU monitoring", isOn: $gpu)
                ToggleRow(icon: "percent", title: "Show GPU utilization", isOn: $gpuUtilization, disabled: !gpu)
                ToggleRow(icon: "info.circle", title: "Show GPU information", detail: "GPU cores and Metal on the Device page.",
                          isOn: $gpuInfo, last: true, disabled: !gpu)
            }
            SettingsGroup(icon: "memorychip", title: "Memory", subtitle: "RAM and swap.") {
                ToggleRow(icon: "memorychip", title: "Enable memory monitoring", isOn: $memory)
                ToggleRow(icon: "gauge.with.dots.needle.67percent", title: "Show memory pressure", isOn: $memoryPressure, disabled: !memory)
                ToggleRow(icon: "arrow.left.arrow.right", title: "Show swap memory usage", isOn: $swap, last: true, disabled: !memory)
            }
            SettingsGroup(icon: "thermometer.medium", title: "Temperature", subtitle: "Sensors, fans and system power.") {
                ToggleRow(icon: "thermometer.medium", title: "Enable temperature monitoring",
                          detail: "Off also stops fan speed and system power readings.", isOn: $temperature)
                SettingRow(icon: "thermometer.sun", title: "Temperature unit", disabled: !temperature) {
                    Picker("", selection: $unit) {
                        Text("Celsius").tag(TemperatureUnit.celsius)
                        Text("Fahrenheit").tag(TemperatureUnit.fahrenheit)
                    }
                    .labelsHidden().frame(width: 130)
                }
                ToggleRow(icon: "list.bullet.rectangle", title: "Show available thermal sensors",
                          detail: "Every sensor on the Temperatures page (read only while it's open).",
                          isOn: $thermalSensors, last: true, disabled: !temperature)
            }
        } right: {
            SettingsGroup(icon: "battery.75percent", title: "Battery", subtitle: "Level, health and charging.") {
                ToggleRow(icon: "battery.75percent", title: "Enable battery monitoring", isOn: $battery)
                ToggleRow(icon: "bell.badge", title: "Low battery notifications", detail: "At 20% and 10% while unplugged.",
                          isOn: Binding(get: { lowBattery }, set: { on in
                              lowBattery = on
                              if on { enableNotifications() }
                          }), disabled: !battery)
                ToggleRow(icon: "calendar", title: "Weekly report notification", detail: "On Monday mornings, when last week's report is ready.",
                          isOn: Binding(get: { weeklyNotify }, set: { on in
                              weeklyNotify = on
                              if on { enableNotifications() }
                          }))
                ToggleRow(icon: "heart", title: "Show battery health", detail: "Health and capacity trend on the Battery page.",
                          isOn: $batteryHealth, disabled: !battery)
                ToggleRow(icon: "bolt", title: "Show charging status", detail: "The charger card on the Battery page.",
                          isOn: $chargingStatus, last: true, disabled: !battery)
            }
            SettingsGroup(icon: "exclamationmark.octagon", title: "Apps", subtitle: "Apps that stop responding.") {
                ToggleRow(icon: "hourglass", title: "Watch for apps that stop responding",
                          detail: HangWatcher.isSupported
                              ? "Shows a banner with Wait or Force Quit. Statsly never quits an app by itself."
                              : "Not available on this version of macOS.",
                          isOn: Binding(get: { watchHangs }, set: { on in
                              watchHangs = on
                              HangWatcher.shared.update()
                          }), disabled: !HangWatcher.isSupported)
                ToggleRow(icon: "bell.badge", title: "Notify when an app stops responding",
                          isOn: Binding(get: { hangNotify }, set: { on in
                              hangNotify = on
                              if on { enableNotifications() }
                          }), last: true, disabled: !watchHangs || !HangWatcher.isSupported)
            }
            SettingsGroup(icon: "internaldrive", title: "Storage", subtitle: "Disks and space.") {
                ToggleRow(icon: "internaldrive", title: "Enable storage monitoring", isOn: $storage)
                ToggleRow(icon: "chart.pie", title: "Show disk usage", detail: "Where your space is used.", isOn: $diskUsage, disabled: !storage)
                ToggleRow(icon: "externaldrive.badge.checkmark", title: "Show available storage", isOn: $availableStorage, disabled: !storage)
                ToggleRow(icon: "externaldrive", title: "Monitor external drives", detail: "USB, Thunderbolt and SD cards on the Storage page.",
                          isOn: $externalDrives, last: true, disabled: !storage)
            }
            SettingsGroup(icon: "macwindow", title: "System integration", subtitle: "How Statsly fits into macOS.") {
                ToggleRow(icon: "bell", title: "Enable macOS notifications",
                          detail: notificationsDenied ? "Notifications are blocked for Statsly in System Settings › Notifications." : "Needed for any Statsly alert.",
                          isOn: Binding(get: { notifications }, set: { on in
                              if on { enableNotifications() } else { notifications = false }
                          }))
                ToggleRow(icon: "menubar.rectangle", title: "Enable menu bar integration",
                          detail: "The Statsly item in the menu bar. Off: open Statsly from the Dock or Spotlight.", isOn: $menuBar)
                ToggleRow(icon: "info.circle", title: "Show hardware information", detail: "The Device page.", isOn: $hardwareInfo, last: true)
            }
        }
    }

    private func enableNotifications() {
        Task {
            let granted = await Notifier.requestPermission()
            notifications = granted
            notificationsDenied = !granted
        }
    }
}

// MARK: - Advanced

private struct AdvancedSettings: View {
    var snapshot: Snapshot?
    var history: [Snapshot]
    var logs: UsageLogs?

    @AppStorage(SettingsKey.sampleInterval) private var sampleInterval = SettingsDefaults.sampleInterval
    @AppStorage(Pref.backgroundMonitoring) private var background = true
    @AppStorage(Pref.historyRetentionHours) private var retention = 720
    @AppStorage(Pref.lowPowerMonitoring) private var lowPower = false
    @AppStorage(Pref.reduceBackgroundCPU) private var reduceBackground = false
    @AppStorage(Pref.pauseAnimationsInactive) private var pauseAnimations = true
    @AppStorage(Pref.optimizeMemory) private var optimizeMemory = false
    @AppStorage(Pref.autoCleanup) private var autoCleanup = true
    @AppStorage(Pref.diagnosticLogging) private var diagnostics = false
    @AppStorage(Pref.developerMode) private var developer = false
    @AppStorage(Pref.debugLogging) private var debugLogging = false
    @AppStorage(Pref.rawMetrics) private var rawMetrics = false

    @State private var confirm: Confirmation?
    @State private var checks: [SensorCheck]?
    @State private var showConsole = false
    @State private var done: String?

    enum Confirmation: String, Identifiable {
        case clearHistory, clearCache, resetAdvanced, restoreAll
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let done {
                Label(done, systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 6)
            }
            TwoColumns {
                engine
                performance
                dataManagement
            } right: {
                diagnosticsGroup
                developerGroup
                recovery
            }
            if developer && rawMetrics, let snapshot {
                rawMetricsCard(snapshot)
            }
        }
        .sheet(item: Binding(get: { checks.map { CheckSheet.Payload(checks: $0) } }, set: { if $0 == nil { checks = nil } })) {
            CheckSheet(payload: $0)
        }
        .sheet(isPresented: $showConsole) { DebugConsole() }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible) {
            Button(confirmButton, role: .destructive) { runConfirmed() }
            Button("Cancel", role: .cancel) { confirm = nil }
        } message: {
            Text(confirmMessage)
        }
    }

    private var engine: some View {
        SettingsGroup(icon: "engine.combustion", title: "Monitoring engine", subtitle: "How and when Statsly samples.") {
            SettingRow(icon: "timer", title: "Sampling interval", detail: "Everything Statsly reads, live.") {
                Picker("", selection: $sampleInterval) {
                    ForEach([0.5, 1.0, 2.0, 5.0], id: \.self) { Text(intervalTitle($0)).tag($0) }
                }
                .labelsHidden().frame(width: 130)
            }
            ToggleRow(icon: "moon.zzz", title: "Enable background monitoring",
                      detail: "Off: no sampling while no Statsly window or popover is open (unless the menu bar shows a live value). Energy and charge history pause too.",
                      isOn: $background)
            SettingRow(icon: "calendar", title: "Monitoring history duration", detail: "How long app energy history is kept.", last: true) {
                Picker("", selection: $retention) {
                    ForEach([24, 168, 720], id: \.self) { Text(hoursTitle($0)).tag($0) }
                }
                .labelsHidden().frame(width: 130)
            }
        }
    }

    private var performance: some View {
        SettingsGroup(icon: "leaf", title: "Performance", subtitle: "Keep Statsly's own footprint small.") {
            ToggleRow(icon: "battery.25percent", title: "Low-power monitoring mode", detail: "On battery, sample at most every 5 seconds.", isOn: $lowPower)
            ToggleRow(icon: "speedometer", title: "Reduce background CPU usage", detail: "Background sampling every 15 s instead of 5 s.", isOn: $reduceBackground)
            ToggleRow(icon: "pause.circle", title: "Pause animations when inactive", isOn: $pauseAnimations)
            ToggleRow(icon: "memorychip", title: "Optimize memory usage", detail: "Keeps half as much live history. Applies after relaunch.",
                      isOn: $optimizeMemory, last: true)
        }
    }

    private var dataManagement: some View {
        SettingsGroup(icon: "externaldrive.badge.timemachine", title: "Data management", subtitle: "Your monitoring data on this Mac.") {
            SettingRow(icon: "square.and.arrow.up", title: "Export monitoring data", detail: "The last \(history.count) samples (up to an hour).") {
                HStack(spacing: 6) {
                    Button("CSV") { DataManagement.export(history, json: false) }
                    Button("JSON") { DataManagement.export(history, json: true) }
                }
                .disabled(history.isEmpty)
            }
            ActionRow(icon: "trash", title: "Clear monitoring history", detail: "App energy, charge and data-usage history.",
                      button: "Clear…", role: .destructive) { confirm = .clearHistory }
            ActionRow(icon: "arrow.counterclockwise", title: "Clear application cache", detail: "Storage breakdown and widget history; rebuilt automatically.",
                      button: "Clear…") { confirm = .clearCache }
            ToggleRow(icon: "sparkles", title: "Automatic history cleanup", detail: "Delete history older than the history duration.",
                      isOn: $autoCleanup, last: true)
        }
    }

    private var diagnosticsGroup: some View {
        SettingsGroup(icon: "stethoscope", title: "Diagnostics", subtitle: "For troubleshooting. Stays on this Mac.") {
            ToggleRow(icon: "doc.text", title: "Enable diagnostic logging",
                      detail: "Writes events to ~/Library/Logs/Statsly. No serial numbers or IP addresses.", isOn: $diagnostics)
            ActionRow(icon: "doc.text.magnifyingglass", title: "View diagnostic logs", button: "Open") {
                if FileManager.default.fileExists(atPath: DiagnosticsLog.fileURL.path) {
                    NSWorkspace.shared.open(DiagnosticsLog.fileURL)
                } else {
                    done = "No log yet. Turn on diagnostic logging first."
                }
            }
            ActionRow(icon: "sensor", title: "Check sensor availability", button: "Check") {
                Task { checks = await Task.detached(priority: .userInitiated) { SensorCheck.run() }.value }
            }
            ActionRow(icon: "doc.badge.gearshape", title: "Generate diagnostic report", detail: "Mac model, sensors and settings as a text file.",
                      button: "Save…", last: true) { saveReport() }
        }
    }

    private var developerGroup: some View {
        SettingsGroup(icon: "hammer", title: "Developer options", subtitle: "For working on Statsly.") {
            ToggleRow(icon: "hammer", title: "Enable developer mode", isOn: $developer)
            ToggleRow(icon: "ladybug", title: "Enable debug logging", detail: "Adds per-sample timings to the diagnostic log.",
                      isOn: $debugLogging, disabled: !developer || !diagnostics)
            ToggleRow(icon: "curlybraces", title: "Show raw system metrics", detail: "The live snapshot as JSON, below.",
                      isOn: $rawMetrics, disabled: !developer)
            ActionRow(icon: "terminal", title: "Open debug console", detail: "Live view of the diagnostic log.", button: "Open",
                      last: true, disabled: !developer) { showConsole = true }
        }
    }

    private var recovery: some View {
        SettingsGroup(icon: "arrow.uturn.backward.circle", title: "Recovery", subtitle: "Back to a clean state.") {
            ActionRow(icon: "slider.horizontal.3", title: "Reset advanced settings", button: "Reset…") { confirm = .resetAdvanced }
            ActionRow(icon: "gearshape.arrow.triangle.2.circlepath", title: "Restore all default settings", button: "Restore…",
                      role: .destructive) { confirm = .restoreAll }
            ActionRow(icon: "xmark.bin", title: "Clear cached data", button: "Clear…", last: true) { confirm = .clearCache }
        }
    }

    private func rawMetricsCard(_ s: Snapshot) -> some View {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let json = (try? encoder.encode(s.redacted)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        return DashCard(padding: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Raw system metrics (live)", systemImage: "curlybraces").font(.headline)
                ScrollView {
                    Text(json)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 320)
            }
        }
    }

    // MARK: Confirmations

    private var confirmTitle: String {
        switch confirm {
        case .clearHistory: "Clear monitoring history?"
        case .clearCache: "Clear cached data?"
        case .resetAdvanced: "Reset advanced settings?"
        case .restoreAll: "Restore all default settings?"
        case nil: ""
        }
    }

    private var confirmButton: String {
        switch confirm {
        case .clearHistory: "Clear history"
        case .clearCache: "Clear cache"
        case .resetAdvanced: "Reset"
        case .restoreAll: "Restore defaults"
        case nil: ""
        }
    }

    private var confirmMessage: String {
        switch confirm {
        case .clearHistory: "Deletes app energy and App Impact history, the charge history and network data usage. Battery health history and recorded sessions are kept. This can't be undone."
        case .clearCache: "The storage breakdown and widget history are rebuilt automatically."
        case .resetAdvanced: "Sampling, background, performance, cleanup, diagnostics and developer options go back to their defaults."
        case .restoreAll: "Every Statsly setting goes back to its default. Your data, sessions and widget designs are kept."
        case nil: ""
        }
    }

    private func runConfirmed() {
        switch confirm {
        case .clearHistory:
            DataManagement.clearHistory(includingBatteryHealth: false)
            logs?.resetAfterClear(includingBatteryHealth: false)
            done = "Monitoring history cleared."
        case .clearCache:
            DataManagement.clearCache()
            done = "Cache cleared."
        case .resetAdvanced:
            Pref.resetAdvanced()
            done = "Advanced settings reset."
        case .restoreAll:
            Pref.restoreAll()
            done = "All settings restored to defaults."
        case nil:
            break
        }
        confirm = nil
    }

    private func saveReport() {
        Task {
            let report = await Task.detached(priority: .userInitiated) { SensorCheck.report() }.value
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Statsly diagnostic report.txt"
            panel.allowedContentTypes = [.plainText]
            if panel.runModal() == .OK, let url = panel.url {
                try? report.write(to: url, atomically: true, encoding: .utf8)
                done = "Diagnostic report saved."
            }
        }
    }
}

private struct CheckSheet: View {
    struct Payload: Identifiable {
        let id = UUID()
        let checks: [SensorCheck]
    }

    let payload: Payload
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Sensor availability").font(.title2.weight(.bold))
            ForEach(payload.checks) { check in
                HStack(spacing: 12) {
                    Image(systemName: check.available ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(check.available ? Theme.accent : GaugeColorScale.orange)
                    Text(check.name).font(.headline)
                    Spacer()
                    Text(check.detail).foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 480)
        .foregroundStyle(.white)
        .background(Theme.background)
        .environment(\.colorScheme, .dark)
    }
}

private struct DebugConsole: View {
    @Environment(\.dismiss) private var dismiss
    @State private var text = DiagnosticsLog.tail()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Debug console", systemImage: "terminal").font(.title2.weight(.bold))
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
            Text("Shows the last 200 lines of the diagnostic log; refreshes every second.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 760, height: 520)
        .foregroundStyle(.white)
        .background(Theme.background)
        .environment(\.colorScheme, .dark)
        .task {
            while !Task.isCancelled {
                text = DiagnosticsLog.tail()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}


/// "Customize…" row that opens Settings › Menu Bar.
struct CustomizeMenuBarRow: View {
    var detail = "Choose items, styles, colours and order, like iStat Menus."
    var last = false
    @AppStorage("settingsTab") private var tab: SettingsPageView.Tab = .general

    var body: some View {
        SettingRow(icon: "menubar.rectangle", title: "Menu bar items", detail: detail, last: last) {
            Button("Customize…") { withAnimation(.snappy) { tab = .menuBar } }
        }
    }
}

/// "Statsly 1.3 (build 22)", from the app bundle.
struct VersionLabel: View {
    static var text: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String
        return "Version \(version)" + (build.map { " (build \($0))" } ?? "")
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text("STATSLY").font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Theme.tertiaryText)
            Text(Self.text)
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Theme.accentDim, in: Capsule())
                .background(Theme.card, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.35)))
                .textSelection(.enabled)
        }
        .padding(10)
        .background(Theme.card.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Statsly \(Self.text)")
    }
}
