import Foundation
import Observation
import WidgetKit
import StatslyCore

/// Owns the providers and does the actual sensor reads, off the main actor.
/// Groups turned off in Settings › System are not read at all (no kernel calls for them).
actor SensorReader {
    private let cpu = CPUProvider()
    private let memory = MemoryProvider()
    private let battery = BatteryProvider()
    private let storage = StorageProvider()
    private let network = NetworkProvider()
    private let smc = SMCProvider()
    private let gpu = GPUProvider()
    private let processes = ProcessProvider()
    private let ioReport = IOReportProvider()

    private var lastNetworkRead: Date?
    private var lastNetwork: NetworkStats?

    func read(_ options: MonitoringOptions = MonitoringOptions(), networkInterval: Double = 0) -> Snapshot {
        var snapshot = Snapshot(timestamp: .now)
        if options.cpu { cpu.update(&snapshot) }
        if options.memory { memory.update(&snapshot) }
        // Battery also creates the PowerStats that SMC adds system power to.
        if options.battery { battery.update(&snapshot) }
        if options.storage { storage.update(&snapshot) }
        if options.network {
            // Network can be read less often than everything else; reuse the last rates between reads.
            if let last = lastNetworkRead, snapshot.timestamp.timeIntervalSince(last) < networkInterval - 0.05 {
                snapshot.network = lastNetwork
            } else {
                network.update(&snapshot)
                lastNetworkRead = snapshot.timestamp
                lastNetwork = snapshot.network
            }
        }
        // SMC: temperatures, fans and system power.
        if options.temperature { smc.update(&snapshot) }
        if options.gpu { gpu.update(&snapshot) }
        if options.cpu || options.memory { processes.update(&snapshot) }
        // After CPU and GPU: adds clocks and GPU power to their sections.
        if options.cpu || options.gpu { ioReport?.update(&snapshot) }
        return snapshot
    }
}

/// Publishes a fresh `Snapshot` every tick for the UI, and keeps recent history.
///
/// Self-cost: samples at the user's interval only while something live is on screen
/// (a text/sparkline menu bar label, the popover, or the dashboard). Otherwise it
/// slows to `SettingsDefaults.backgroundInterval`.
@MainActor
@Observable
final class Sampler {
    /// 10 minutes at 1 s.
    static let historyCapacity = 600

    /// "Optimize memory usage" halves the in-memory histories (applies at next launch).
    static func capacity(_ n: Int) -> Int {
        UserDefaults.standard.bool(forKey: Pref.optimizeMemory) ? n / 2 : n
    }

    private(set) var latest: Snapshot?
    private(set) var history = History<Snapshot>(capacity: Sampler.capacity(Sampler.historyCapacity))
    /// Total CPU load only, kept longer for the Performance chart (60 min at 2 s).
    private(set) var cpuHistory = History<CPUPoint>(capacity: Sampler.capacity(1_800))
    /// Disk read/write and network down/up rates for the Storage and Network charts (1 h at 1 s).
    private(set) var diskHistory = History<RatePoint>(capacity: Sampler.capacity(3_600))
    private(set) var networkHistory = History<RatePoint>(capacity: Sampler.capacity(3_600))
    /// Menu bar CPU text. Set only when it changes: each menu bar redraw costs AppKit
    /// a snapshot per display (`NSStatusItem _updateReplicants`), so skipping identical
    /// redraws is the main self-cost saving for the text label.
    private(set) var menuBarCPUText = "–"
    /// "Custom stats" label: "cpu|12%;thermometer.medium|54°", set only when it changes.
    private(set) var menuBarStatsText = ""
    /// Current suggestions, most severe first. Set only when they change.
    private(set) var suggestions: [Suggestion] = []
    @ObservationIgnored private var engine = InsightEngine()
    /// Per-app energy per day and battery health history (persisted).
    let logs = UsageLogs()
    /// Non-nil while a session is being recorded.
    private(set) var recordingSince: Date?
    private(set) var recordingError: String?
    @ObservationIgnored private var recorder: SessionRecorder?

    @ObservationIgnored private let reader = SensorReader()
    @ObservationIgnored private var liveViews: Set<String> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let widgetStore = SharedStore.appGroup()
    @ObservationIgnored private var lastWidgetWrite: Date?
    /// How often fresh data goes to the widgets (Settings › Widgets refresh). WidgetKit may
    /// still space reloads out (it rations them), so widgets show when they were last updated.
    /// "Live" is every sample, at least 5 s apart.
    static var widgetWriteInterval: TimeInterval {
        let chosen = UserDefaults.standard.double(forKey: Pref.widgetRefresh)
        return chosen <= 0 ? 5 : chosen
    }

    init() {
        start()
    }

    func start() {
        loop?.cancel()
        loop = Task { [reader] in
            while !Task.isCancelled {
                let interval = self.currentInterval
                guard interval.isFinite else {
                    // Background monitoring is off and nothing is on screen: wait for a view to appear.
                    try? await Task.sleep(for: .seconds(2))
                    continue
                }
                let started = Date.now
                let snapshot = await reader.read(MonitoringOptions.current,
                                                 networkInterval: UserDefaults.standard.double(forKey: Pref.networkInterval))
                DiagnosticsLog.debug(String(format: "sample took %.1f ms", Date.now.timeIntervalSince(started) * 1000))
                self.ingest(snapshot)
                try? await Task.sleep(for: .seconds(interval))
            }
        }
    }

    /// Views call this from onAppear/onDisappear so sampling speeds up while they are visible.
    func setLive(_ id: String, _ isLive: Bool) {
        let wasEmpty = liveViews.isEmpty
        if isLive { liveViews.insert(id) } else { liveViews.remove(id) }
        // Becoming visible: restart so the view gets data now, not after a slow tick.
        if isLive, wasEmpty, UserDefaults.standard.menuBarLabel == .icon || !Pref.flag(Pref.menuBarEnabled) { start() }
    }

    /// Starts recording every sample to a session file (sampling at the live rate meanwhile).
    func startRecording() {
        guard recorder == nil else { return }
        do {
            recorder = try SessionRecorder()
            recordingSince = .now
            recordingError = nil
            setLive("recording", true)
        } catch {
            recordingError = "Couldn't start recording: \(error.localizedDescription)"
        }
    }

    func stopRecording() {
        recorder?.close()
        recorder = nil
        recordingSince = nil
        setLive("recording", false)
    }

    /// Last `n` CPU totals, oldest first, for sparklines.
    func cpuTrend(_ n: Int) -> [Double] {
        history.suffix(n).compactMap { $0.cpu?.totalLoad }
    }

    /// Seconds until the next sample; `.infinity` pauses sampling (background monitoring off,
    /// nothing visible).
    private var currentInterval: Double {
        let defaults = UserDefaults.standard
        var base = defaults.sampleInterval
        // Low-power monitoring: at most every 5 s while on battery.
        if defaults.bool(forKey: Pref.lowPowerMonitoring), latest?.battery?.state == .discharging {
            base = max(base, 5)
        }
        let labelIsLive = defaults.menuBarLabel != .icon && defaults.bool(forKey: Pref.menuBarEnabled)
        if labelIsLive || !liveViews.isEmpty { return base }
        if !defaults.bool(forKey: Pref.backgroundMonitoring) { return .infinity }
        let background = defaults.bool(forKey: Pref.reduceBackgroundCPU) ? 15 : SettingsDefaults.backgroundInterval
        return max(base, background)
    }

    private func ingest(_ snapshot: Snapshot) {
        latest = snapshot
        history.append(snapshot)
        if let cpu = snapshot.cpu {
            cpuHistory.append(CPUPoint(date: snapshot.timestamp, load: cpu.totalLoad))
        }
        if let st = snapshot.storage, let r = st.readBytesPerSecond, let w = st.writeBytesPerSecond {
            diskHistory.append(RatePoint(date: snapshot.timestamp, first: r, second: w))
        }
        if let n = snapshot.network, let d = n.downloadBytesPerSecond, let u = n.uploadBytesPerSecond {
            networkHistory.append(RatePoint(date: snapshot.timestamp, first: d, second: u))
        }
        if let cpu = snapshot.cpu {
            let text = Format.percent(cpu.totalLoad)
            if text != menuBarCPUText { menuBarCPUText = text }
        }
        let d = UserDefaults.standard
        let showNetwork = d.bool(forKey: Pref.menuNetworkSpeed) && d.bool(forKey: Pref.networkEnabled)
        if d.menuBarLabel == .stats || showNetwork {
            let fahrenheit = d.string(forKey: SettingsKey.temperatureUnit) == TemperatureUnit.fahrenheit.rawValue
            var stats: [MenuBarStat] = switch d.menuBarLabel {
            case .stats: d.menuBarStats
            case .cpuPercent: [.cpu]
            default: []
            }
            if showNetwork, !stats.contains(.network) { stats.append(.network) }
            let format = d.string(forKey: Pref.menuNetworkFormat) ?? "both"
            let text = stats.compactMap { stat -> String? in
                guard let value = stat.text(snapshot, fahrenheit: fahrenheit, networkFormat: format) else { return nil }
                // Activity indicator: a filled icon while traffic is above 50 KB/s.
                if stat == .network, d.bool(forKey: Pref.menuNetworkActivity), let n = snapshot.network {
                    let busy = (n.downloadBytesPerSecond ?? 0) + (n.uploadBytesPerSecond ?? 0) > 50_000
                    return "network|\(value)|\(busy ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle")"
                }
                return "\(stat.rawValue)|\(value)"
            }
            .joined(separator: ";")
            if text != menuBarStatsText { menuBarStatsText = text }
        }
        if let recorder {
            do {
                try recorder.append(snapshot)
                if snapshot.timestamp.timeIntervalSince(recorder.started) > SessionRecorder.maxDuration { stopRecording() }
            } catch {
                recordingError = "Recording stopped: \(error.localizedDescription)"
                stopRecording()
            }
        }
        logs.ingest(snapshot)
        Notifier.shared.evaluate(snapshot)
        let fresh = engine.evaluate(snapshot)
        if fresh != suggestions { suggestions = fresh }
        shareWithWidget(snapshot)
    }

    /// Writes the snapshot (without private details) to the App Group and asks WidgetKit
    /// to reload, throttled. The second sample is the first with CPU load, so it goes out
    /// right away; after that every `widgetWriteInterval`.
    private func shareWithWidget(_ snapshot: Snapshot) {
        guard let widgetStore, snapshot.cpu != nil else { return }
        if let last = lastWidgetWrite, snapshot.timestamp.timeIntervalSince(last) < Self.widgetWriteInterval { return }
        lastWidgetWrite = snapshot.timestamp
        do {
            try widgetStore.write(snapshot.redacted)
            // Last 10 minutes for the widgets' mini charts.
            let cutoff = snapshot.timestamp.addingTimeInterval(-600)
            try widgetStore.writeHistory(WidgetPoint.downsample(history.elements.filter { $0.timestamp >= cutoff }))
            WidgetCenter.shared.reloadAllTimelines()
            // Control Center controls read the same snapshot.
            if #available(macOS 26.0, *) { ControlCenter.shared.reloadAllControls() }
        } catch {
            // Widget data is optional; the app keeps working without it.
        }
    }
}

/// Two rates at one moment: disk read/write or network download/upload (bytes per second).
struct RatePoint: Sendable, Hashable {
    let date: Date
    let first: Double
    let second: Double
}

/// One total-CPU reading for the long history chart.
struct CPUPoint: Sendable, Hashable {
    let date: Date
    let load: Double
}
