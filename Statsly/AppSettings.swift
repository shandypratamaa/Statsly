import AppKit
import Foundation
import StatslyCore

/// Keys for the Settings page (Network, System, Advanced). Every one changes real behaviour;
/// defaults are registered at launch so `UserDefaults.bool(forKey:)` and `@AppStorage` agree.
nonisolated enum Pref {
    // Network
    static let networkEnabled = "net.enabled"
    /// Seconds between network reads; never faster than the sampling interval.
    static let networkInterval = "net.interval"
    static let menuNetworkSpeed = "net.menuSpeed"
    /// "both", "down" or "up".
    static let menuNetworkFormat = "net.menuFormat"
    static let menuNetworkActivity = "net.menuActivity"
    static let trafficHistory = "net.trafficHistory"
    static let trackDownload = "net.trackDownload"
    static let trackUpload = "net.trackUpload"
    static let trafficHistoryHours = "net.trafficHistoryHours"
    static let networkNotifications = "net.notifications"
    static let highUsageAlert = "net.highUsageAlert"
    static let usageThresholdMBs = "net.thresholdMBs"
    static let showPublicIP = "net.showPublicIP"

    // System
    static let cpuEnabled = "sys.cpu"
    static let perCore = "sys.perCore"
    static let cpuFrequency = "sys.cpuFrequency"
    static let gpuEnabled = "sys.gpu"
    static let gpuUtilization = "sys.gpuUtilization"
    static let gpuInfo = "sys.gpuInfo"
    static let memoryEnabled = "sys.memory"
    static let memoryPressure = "sys.memoryPressure"
    static let swapUsage = "sys.swap"
    static let temperatureEnabled = "sys.temperature"
    static let thermalSensors = "sys.thermalSensors"
    static let batteryEnabled = "sys.battery"
    static let lowBatteryNotifications = "sys.lowBatteryNotify"
    static let weeklyReportNotification = "sys.weeklyReportNotify"
    static let batteryHealth = "sys.batteryHealth"
    static let chargingStatus = "sys.chargingStatus"
    static let storageEnabled = "sys.storage"
    static let diskUsage = "sys.diskUsage"
    static let availableStorage = "sys.availableStorage"
    static let externalDrives = "sys.externalDrives"
    static let notificationsEnabled = "sys.notifications"
    static let menuBarEnabled = "sys.menuBar"
    static let hardwareInfo = "sys.hardwareInfo"

    // Advanced
    static let backgroundMonitoring = "adv.background"
    static let historyRetentionHours = "adv.retentionHours"
    static let lowPowerMonitoring = "adv.lowPower"
    static let reduceBackgroundCPU = "adv.reduceBackground"
    static let pauseAnimationsInactive = "adv.pauseAnimations"
    static let optimizeMemory = "adv.optimizeMemory"
    static let autoCleanup = "adv.autoCleanup"
    static let diagnosticLogging = "adv.diagnosticLogging"
    static let developerMode = "adv.developerMode"
    static let debugLogging = "adv.debugLogging"
    static let rawMetrics = "adv.rawMetrics"

    /// Storage › Junk finder: locations switched off (comma-separated JunkLocation raw values).
    static let junkExcluded = "storage.junkExcluded"
    /// Extra folders Junk Finder looks in (newline-separated paths).
    static let junkCustomFolders = "storage.junkCustomFolders"

    /// Menu bar items (MenuBarLayout as JSON). Missing: converted from the older settings.
    static let menuBarLayout = "menuBar.layout"
    /// Seconds between menu bar updates while nothing else of Statsly is on screen.
    static let menuBarInterval = "menuBar.interval"
    static let menuBarIntervalOptions: [(seconds: Double, title: String)] = [(1, "Every second"), (2, "Every 2 seconds"), (5, "Every 5 seconds")]

    /// Apps › watch for apps that stop responding (banner with Wait / Force Quit).
    static let watchHangs = "apps.watchHangs"
    static let hangNotifications = "apps.hangNotify"

    /// Colour theme (AppTheme raw value).
    static let theme = "appearance.theme"

    /// Desktop widgets: seconds between updates; 0 = live (every sample, at least 5 s apart).
    static let widgetRefresh = "widgets.refresh"
    static let widgetRefreshOptions: [(seconds: Double, title: String)] = [(0, "Live"), (60, "Every minute"), (300, "Every 5 minutes")]

    nonisolated(unsafe) static let defaults: [String: Any] = [
        networkEnabled: true, networkInterval: 1.0, menuNetworkSpeed: false, menuNetworkFormat: "both",
        menuNetworkActivity: false, trafficHistory: true, trackDownload: true, trackUpload: true,
        trafficHistoryHours: 24 * 7, networkNotifications: false, highUsageAlert: false, usageThresholdMBs: 50.0,
        showPublicIP: true,
        cpuEnabled: true, perCore: true, cpuFrequency: true, gpuEnabled: true, gpuUtilization: true, gpuInfo: true,
        memoryEnabled: true, memoryPressure: true, swapUsage: true, temperatureEnabled: true, thermalSensors: true,
        batteryEnabled: true, lowBatteryNotifications: false, weeklyReportNotification: false, batteryHealth: true, chargingStatus: true,
        storageEnabled: true, diskUsage: true, availableStorage: true, externalDrives: true,
        notificationsEnabled: false, menuBarEnabled: true, hardwareInfo: true,
        backgroundMonitoring: true, historyRetentionHours: 24 * 30, lowPowerMonitoring: false,
        reduceBackgroundCPU: false, pauseAnimationsInactive: true, optimizeMemory: false, autoCleanup: true,
        diagnosticLogging: false, developerMode: false, debugLogging: false, rawMetrics: false,
        widgetRefresh: 60.0, menuBarInterval: 2.0, watchHangs: true, hangNotifications: false,
    ]

    static let advancedKeys: [String] = [
        SettingsKey.sampleInterval, backgroundMonitoring, historyRetentionHours, lowPowerMonitoring, reduceBackgroundCPU,
        pauseAnimationsInactive, optimizeMemory, autoCleanup, diagnosticLogging, developerMode, debugLogging, rawMetrics,
    ]

    /// Every setting Statsly stores (Settings page and older keys), for "Restore all defaults".
    static var allKeys: [String] {
        Array(defaults.keys) + [SettingsKey.sampleInterval, SettingsKey.menuBarLabel, SettingsKey.menuBarStats,
                                SettingsKey.temperatureUnit, SettingsKey.chipSpin, SettingsKey.visualStyle,
                                SettingsKey.allowPublicIPLookup, menuBarLayout]
    }

    static func register() {
        UserDefaults.standard.register(defaults: defaults)
    }

    static func resetAdvanced() {
        advancedKeys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    static func restoreAll() {
        allKeys.forEach(UserDefaults.standard.removeObject(forKey:))
    }

    static func flag(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Which sensor groups the sampler reads this tick.
nonisolated struct MonitoringOptions: Sendable, Equatable {
    var cpu = true
    var gpu = true
    var memory = true
    var temperature = true
    var battery = true
    var storage = true
    var network = true

    static var current: MonitoringOptions {
        MonitoringOptions(cpu: Pref.flag(Pref.cpuEnabled), gpu: Pref.flag(Pref.gpuEnabled),
                          memory: Pref.flag(Pref.memoryEnabled), temperature: Pref.flag(Pref.temperatureEnabled),
                          battery: Pref.flag(Pref.batteryEnabled), storage: Pref.flag(Pref.storageEnabled),
                          network: Pref.flag(Pref.networkEnabled))
    }
}

import SwiftUI

extension EnvironmentValues {
    /// True while Statsly isn't the active app and "Pause animations when inactive" is on:
    /// spinning fans, glowing logos and other continuous animations stop to save power.
    @Entry var animationsPaused = false
}

/// Applies `animationsPaused` from app activity and the setting.
struct PauseAnimationsWhenInactive: ViewModifier {
    @AppStorage(Pref.pauseAnimationsInactive) private var enabled = true
    @State private var active = NSApplication.shared.isActive

    func body(content: Content) -> some View {
        content
            .environment(\.animationsPaused, enabled && !active)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in active = true }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in active = false }
    }
}
