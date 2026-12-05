import AppKit
import DiskArbitration
import Foundation
import UniformTypeIdentifiers
import UserNotifications
import StatslyCore

// Services behind Settings › Network / System / Advanced: diagnostics log, notifications,
// external drives, sensor checks, export and cleanup. All local; nothing is sent anywhere.

// MARK: - Diagnostics log

/// Plain-text log in ~/Library/Logs/Statsly/Statsly.log, written only while
/// "Enable diagnostic logging" is on. Never contains serial numbers or IP addresses.
nonisolated enum DiagnosticsLog {
    static var fileURL: URL {
        URL.libraryDirectory.appending(path: "Logs/Statsly/Statsly.log")
    }

    private static let queue = DispatchQueue(label: "statsly.log")
    private static let maxBytes = 2_000_000

    static func info(_ message: String) {
        guard UserDefaults.standard.bool(forKey: Pref.diagnosticLogging) else { return }
        write("INFO", message)
    }

    /// Only with developer mode + debug logging (e.g. per-sample timings).
    static func debug(_ message: String) {
        let d = UserDefaults.standard
        guard d.bool(forKey: Pref.diagnosticLogging), d.bool(forKey: Pref.developerMode), d.bool(forKey: Pref.debugLogging)
        else { return }
        write("DEBUG", message)
    }

    private static func write(_ level: String, _ message: String) {
        let line = "\(Date.now.formatted(.iso8601)) [\(level)] \(message)\n"
        queue.async {
            let url = fileURL
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // Keep the log small: start over past 2 MB.
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > maxBytes {
                try? FileManager.default.removeItem(at: url)
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }

    static func tail(_ lines: Int = 200) -> String {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return "No log yet." }
        return text.split(separator: "\n").suffix(lines).joined(separator: "\n")
    }
}

// MARK: - Notifications

/// macOS notifications for high network usage and low battery. Off by default; asks for
/// permission when turned on. Each alert has a cool-down so it doesn't repeat.
@MainActor
final class Notifier {
    static let shared = Notifier()

    private var highUsageSince: Date?
    private var lastHighUsageAlert: Date?
    private var lowBatteryAlerted: Set<Int> = []

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func evaluate(_ s: Snapshot) {
        let d = UserDefaults.standard
        guard d.bool(forKey: Pref.notificationsEnabled) else { return }

        // High network usage: above the threshold for 10 s, at most every 15 minutes.
        if d.bool(forKey: Pref.networkNotifications), d.bool(forKey: Pref.highUsageAlert), let n = s.network {
            let threshold = max(d.double(forKey: Pref.usageThresholdMBs), 0.1) * 1_000_000
            let rate = (n.downloadBytesPerSecond ?? 0) + (n.uploadBytesPerSecond ?? 0)
            if rate >= threshold {
                highUsageSince = highUsageSince ?? s.timestamp
                if let since = highUsageSince, s.timestamp.timeIntervalSince(since) >= 10,
                   lastHighUsageAlert.map({ s.timestamp.timeIntervalSince($0) > 900 }) ?? true {
                    lastHighUsageAlert = s.timestamp
                    post("High network usage", "\(Format.rate(bytesPerSecond: rate)) for the last few seconds.")
                }
            } else {
                highUsageSince = nil
            }
        }

        // Weekly report: Monday from 9:00, once per week.
        if d.bool(forKey: Pref.weeklyReportNotification) {
            let cal = Calendar.current
            let week = EnergyDay.key(for: WeeklyReport.weekStart(containing: s.timestamp))
            if cal.component(.weekday, from: s.timestamp) == 2, cal.component(.hour, from: s.timestamp) >= 9,
               d.string(forKey: "weeklyReportNotifiedWeek") != week {
                d.set(week, forKey: "weeklyReportNotifiedWeek")
                post("Your weekly report is ready", "Last week's hottest day, heat, battery and storage are in Statsly › Weekly report.")
            }
        }

        // Low battery at 20% and 10%, once per discharge.
        if d.bool(forKey: Pref.lowBatteryNotifications), let b = s.battery {
            if b.state != .discharging {
                lowBatteryAlerted.removeAll()
            } else {
                for level in [20, 10] where b.level * 100 <= Double(level) && !lowBatteryAlerted.contains(level) {
                    lowBatteryAlerted.insert(level)
                    post("Battery at \(Format.percent(b.level))",
                         Format.longMinutes(b.minutesRemaining).map { "About \($0) left. Plug in soon." } ?? "Plug in soon.")
                }
            }
        }
    }

    private func post(_ title: String, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
        DiagnosticsLog.info("notification: \(title)")
    }
}

// MARK: - External drives

nonisolated struct ExternalDrive: Identifiable, Sendable {
    var id: URL { url }
    let url: URL
    let name: String
    let total: UInt64
    let available: UInt64
    let isRemovable: Bool

    var usedFraction: Double { total == 0 ? 0 : 1 - Double(available) / Double(total) }

    /// Mounted drives other than the startup disk (USB, Thunderbolt, SD cards). Opened disk
    /// images (.dmg installers) mount like drives too, but aren't drives, so they're left out.
    static func read() -> [ExternalDrive] {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeIsInternalKey, .volumeIsRemovableKey, .volumeIsBrowsableKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        let session = DASessionCreate(kCFAllocatorDefault)
        return urls.compactMap { url in
            guard url.path != "/", let v = try? url.resourceValues(forKeys: Set(keys)),
                  v.volumeIsBrowsable == true, v.volumeIsInternal != true,
                  !isDiskImage(url, session: session),
                  let total = v.volumeTotalCapacity, total > 0 else { return nil }
            return ExternalDrive(url: url, name: v.volumeName ?? url.lastPathComponent, total: UInt64(total),
                                 available: UInt64(max(v.volumeAvailableCapacity ?? 0, 0)),
                                 isRemovable: v.volumeIsRemovable ?? false)
        }
    }

    /// True for volumes backed by a disk image: Disk Arbitration reports their device model as
    /// "Disk Image" (an opened .dmg, or a sparse bundle).
    static func isDiskImage(_ url: URL, session: DASession?) -> Bool {
        guard let session, let disk = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, url as CFURL),
              let info = DADiskCopyDescription(disk) as? [CFString: Any] else { return false }
        let model = (info[kDADiskDescriptionDeviceModelKey] as? String)?.trimmingCharacters(in: .whitespaces)
        return model == "Disk Image"
    }
}

// MARK: - Sensor check

nonisolated struct SensorCheck: Identifiable, Sendable {
    var id: String { name }
    let name: String
    let available: Bool
    let detail: String

    /// What this Mac exposes, read fresh (not from the running sampler).
    nonisolated static func run() -> [SensorCheck] {
        var snapshot = Snapshot(timestamp: .now)
        let providers: [any MetricProvider] = [CPUProvider(), MemoryProvider(), BatteryProvider(), StorageProvider(),
                                               NetworkProvider(), SMCProvider(), GPUProvider()]
        Thread.sleep(forTimeInterval: 0.3)
        for p in providers { p.update(&snapshot) }
        let sensors = AllSensorsReader().read().filter { SensorCatalog.validRange.contains($0.celsius) }
        let fans = snapshot.thermal?.fans ?? []
        return [
            SensorCheck(name: "CPU load", available: snapshot.cpu != nil,
                        detail: snapshot.cpu.map { "\($0.cores.count) cores" } ?? "Not readable"),
            SensorCheck(name: "Memory", available: snapshot.memory != nil,
                        detail: snapshot.memory.map { Format.bytes($0.totalBytes) } ?? "Not readable"),
            SensorCheck(name: "GPU", available: snapshot.gpu != nil, detail: snapshot.gpu == nil ? "Not readable" : "Utilization available"),
            SensorCheck(name: "Temperature sensors", available: !sensors.isEmpty,
                        detail: sensors.isEmpty ? "None readable" : "\(sensors.count) sensors"),
            SensorCheck(name: "Fans", available: !fans.isEmpty, detail: fans.isEmpty ? "None (fanless or not readable)" : "\(fans.count) fan(s)"),
            SensorCheck(name: "System power", available: snapshot.power?.systemWatts != nil,
                        detail: snapshot.power?.systemWatts.map { Format.watts($0) } ?? "Not readable"),
            SensorCheck(name: "Battery", available: snapshot.battery != nil,
                        detail: snapshot.battery.map { "\(Format.percent($0.level)), \($0.cycleCount.map { "\($0) cycles" } ?? "cycles n/a")" } ?? "No battery"),
            SensorCheck(name: "Storage", available: snapshot.storage != nil,
                        detail: snapshot.storage.map { Format.storageBytes($0.totalBytes) } ?? "Not readable"),
            SensorCheck(name: "Network", available: snapshot.network != nil,
                        detail: snapshot.network.map { $0.kind.title } ?? "Not readable"),
        ]
    }

    /// Plain-text report for support: app version, Mac model, checks, settings. No serial or IPs.
    nonisolated static func report() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = "\(info["CFBundleShortVersionString"] ?? "?") (\(info["CFBundleVersion"] ?? "?"))"
        var hardware = HardwareInfoProvider.read()
        hardware.serialNumber = nil
        var lines = ["Statsly diagnostic report", "Generated \(Date.now.formatted(.iso8601))", "Statsly \(version)",
                     "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)", "", hardware.text(includeSerial: false),
                     "", "SENSOR AVAILABILITY"]
        lines += run().map { "\($0.available ? "✓" : "✗") \($0.name): \($0.detail)" }
        lines += ["", "SETTINGS"]
        let d = UserDefaults.standard
        lines += Pref.allKeys.sorted().map { "\($0) = \(d.object(forKey: $0).map { "\($0)" } ?? "default")" }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Data management

@MainActor
enum DataManagement {
    /// Saves the in-memory history (up to the last hour) as CSV or JSON.
    static func export(_ history: [Snapshot], json: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [json ? .json : .commaSeparatedText]
        panel.nameFieldStringValue = "Statsly monitoring \(Date.now.formatted(.iso8601.year().month().day())).\(json ? "json" : "csv")"
        let data: Data? = {
            if json {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                return try? encoder.encode(history.map(\.redacted))
            }
            return Data(SessionAnalysis.csv(history).utf8)
        }()
        guard let data, panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Energy per app, charge history, network usage. Battery health history is kept unless asked.
    static func clearHistory(includingBatteryHealth: Bool) {
        let dir = UsageLogs.directory
        let fm = FileManager.default
        try? fm.removeItem(at: dir.appending(path: "Energy"))
        try? fm.removeItem(at: dir.appending(path: "Impact"))
        try? fm.removeItem(at: dir.appending(path: "ChargeHistory.json"))
        try? fm.removeItem(at: dir.appending(path: "NetworkUsage.json"))
        try? fm.removeItem(at: dir.appending(path: "DailyLog.json"))
        if includingBatteryHealth { try? fm.removeItem(at: dir.appending(path: "BatteryHealth.json")) }
        DiagnosticsLog.info("history cleared (battery health: \(includingBatteryHealth))")
    }

    /// Cached results that are rebuilt on demand (storage breakdown, widget history).
    static func clearCache() {
        UserDefaults.standard.removeObject(forKey: "storageBreakdown")
        if let store = SharedStore.appGroup() {
            try? FileManager.default.removeItem(at: store.historyURL)
        }
        DiagnosticsLog.info("cache cleared")
    }
}
