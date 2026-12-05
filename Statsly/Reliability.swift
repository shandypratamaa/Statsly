import AppKit
import Darwin
import Foundation
import Observation
import StatslyCore
import UserNotifications

// MARK: - Startup time

/// Measures how long the Mac took to start, from process start times (no logs, no admin):
/// boot (`kern.boottime`) → WindowServer (login screen) and console login → Finder/Dock
/// (desktop). Recorded once per boot in ~/Library/Application Support/Statsly/Startup.json.
nonisolated enum StartupTracker {
    static var file: URL { UsageLogs.directory.appending(path: "Startup.json") }

    static func load() -> StartupHistory {
        guard let data = try? Data(contentsOf: file),
              let h = try? JSONDecoder().decode(StartupHistory.self, from: data) else { return StartupHistory() }
        return h
    }

    /// Measures the current boot and saves it, unless this boot is already recorded with
    /// both times (later reads can be wrong if Finder or the Dock restarted since).
    @discardableResult
    static func recordCurrentBoot() -> StartupHistory {
        var history = load()
        guard let current = measureCurrentBoot() else { return history }
        if let existing = history.records.first(where: { abs($0.bootDate.timeIntervalSince(current.bootDate)) < 2 }),
           existing.toLoginScreen != nil, existing.loginToDesktop != nil {
            return history
        }
        history.record(current)
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(history).write(to: file, options: .atomic)
        } catch {}
        return history
    }

    static func measureCurrentBoot() -> StartupRecord? {
        guard let boot = bootDate() else { return nil }
        let uid = getuid()
        var windowServer: Date?
        var desktop: Date?
        for pid in allPIDs() where pid > 0 {
            guard let (name, owner, start) = info(pid) else { continue }
            if name == "WindowServer" {
                windowServer = min(windowServer ?? start, start)
            } else if owner == uid, ["Finder", "Dock", "SystemUIServer"].contains(name) {
                desktop = min(desktop ?? start, start)
            }
        }
        return StartupRecord.measure(boot: boot, windowServerStart: windowServer, login: consoleLogin(after: boot),
                                     desktopStart: desktop)
    }

    static func bootDate() -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0, tv.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(tv.tv_sec) + Double(tv.tv_usec) / 1e6)
    }

    /// Latest console login of this user since boot (utmpx).
    private static func consoleLogin(after boot: Date) -> Date? {
        let user = NSUserName()
        var latest: Date?
        setutxent()
        defer { endutxent() }
        while let entry = getutxent() {
            let e = entry.pointee
            guard e.ut_type == USER_PROCESS else { continue }
            let line = withUnsafeBytes(of: e.ut_line) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let name = withUnsafeBytes(of: e.ut_user) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard line == "console", name == user else { continue }
            let date = Date(timeIntervalSince1970: Double(e.ut_tv.tv_sec) + Double(e.ut_tv.tv_usec) / 1e6)
            if date >= boot.addingTimeInterval(-5) { latest = max(latest ?? date, date) }
        }
        return latest
    }

    /// Name, owner and start time of a process. `sysctl` (like `ps`) also reads processes of
    /// other users, such as WindowServer.
    private static func info(_ pid: pid_t) -> (String, uid_t, Date)? {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var kp = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &kp, &size, nil, 0) == 0, size > 0 else { return nil }
        let name = withUnsafeBytes(of: kp.kp_proc.p_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let t = kp.kp_proc.p_starttime
        return (name, kp.kp_eproc.e_ucred.cr_uid, Date(timeIntervalSince1970: Double(t.tv_sec) + Double(t.tv_usec) / 1e6))
    }

    private static func allPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = pids.withUnsafeMutableBufferPointer {
            proc_listallpids($0.baseAddress, Int32($0.count * MemoryLayout<pid_t>.size))
        }
        return filled > 0 ? Array(pids.prefix(Int(filled))) : []
    }
}

// MARK: - Crash reports

/// Reads crash reports macOS saved for this user (read-only).
nonisolated enum CrashReportReader {
    static let maxAgeDays = 30
    private static let maxFiles = 400
    private static let maxBytes = 8_000_000

    static var folders: [URL] {
        let user = URL.homeDirectory.appending(path: "Library/Logs/DiagnosticReports", directoryHint: .isDirectory)
        return [user, user.appending(path: "Retired", directoryHint: .isDirectory),
                URL(fileURLWithPath: "/Library/Logs/DiagnosticReports", isDirectory: true)]
    }

    static func read(now: Date = .now) -> [CrashReport] {
        let cutoff = now.addingTimeInterval(-Double(maxAgeDays) * 86_400)
        let fm = FileManager.default
        var candidates: [(URL, Date)] = []
        for folder in folders {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? []
            for url in files where url.pathExtension == "ips" && !url.lastPathComponent.hasPrefix("ExcUserFault") {
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                guard let modified = values?.contentModificationDate, modified >= cutoff,
                      (values?.fileSize ?? 0) <= maxBytes else { continue }
                candidates.append((url, modified))
            }
        }
        let newest = candidates.sorted { $0.1 > $1.1 }.prefix(maxFiles)
        var seen = Set<String>()
        return newest.compactMap { url, _ in
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  let report = CrashReport.parse(text, path: url.path), report.date >= cutoff,
                  seen.insert(url.lastPathComponent).inserted
            else { return nil }
            return report
        }
    }
}

// MARK: - Not responding apps

/// Watches for apps that stopped responding (Activity Monitor's "Not Responding") and lets
/// the user force quit one, after asking. It never quits anything on its own.
///
/// The check is WindowServer's own: an app is unresponsive when it hasn't handled the
/// events sent to it for several seconds. That call (`SLSEventIsAppUnresponsive`) isn't in
/// the public SDK, so it's loaded at run time; if it's missing the watcher stays off.
@MainActor
@Observable
final class HangWatcher {
    static let shared = HangWatcher()

    struct HungApp: Identifiable, Equatable {
        var id: pid_t { pid }
        let pid: pid_t
        let name: String
        let bundleURL: URL?
        let since: Date
    }

    private(set) var hung: [HungApp] = []
    /// Apps the user chose to wait for (hidden until they hang again).
    private(set) var waitingFor: Set<pid_t> = []
    var visible: [HungApp] { hung.filter { !waitingFor.contains($0.pid) } }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var notified: Set<pid_t> = []
    static let interval: TimeInterval = 3

    static var isSupported: Bool { Unresponsive.isAvailable }

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Pref.watchHangs)
    }

    /// Starts or stops checking to match the setting.
    func update() {
        if Self.isEnabled && Self.isSupported {
            guard timer == nil else { return }
            let t = Timer(timeInterval: Self.interval, repeats: true) { _ in
                MainActor.assumeIsolated { HangWatcher.shared.check() }
            }
            t.tolerance = 1
            RunLoop.main.add(t, forMode: .common)
            timer = t
            check()
        } else {
            timer?.invalidate()
            timer = nil
            hung = []
        }
    }

    func check() {
        let me = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated
        }
        var now: [HungApp] = []
        for app in apps where Unresponsive.check(app.processIdentifier) {
            let previous = hung.first { $0.pid == app.processIdentifier }
            now.append(previous ?? HungApp(pid: app.processIdentifier, name: app.localizedName ?? "An app",
                                           bundleURL: app.bundleURL, since: .now))
        }
        if now != hung { hung = now }
        let alive = Set(now.map(\.pid))
        waitingFor.formIntersection(alive)
        notified.formIntersection(alive)
        for app in now where !notified.contains(app.pid) {
            notified.insert(app.pid)
            notify(app)
        }
    }

    func wait(_ app: HungApp) {
        waitingFor.insert(app.pid)
    }

    /// Asks first, then force quits. Returns true if the app was asked to quit.
    @discardableResult
    func confirmForceQuit(_ app: HungApp) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Force quit \(app.name)?"
        alert.informativeText = "\(app.name) hasn't responded for \(Self.duration(since: app.since)). Any unsaved changes in it will be lost."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Force Quit")
        alert.addButton(withTitle: "Cancel")
        if let url = app.bundleURL { alert.icon = NSWorkspace.shared.icon(forFile: url.path) }
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn,
              let running = NSRunningApplication(processIdentifier: app.pid) else { return false }
        let ok = running.forceTerminate()
        DiagnosticsLog.info("force quit \(app.name) (user confirmed): \(ok)")
        if ok { hung.removeAll { $0.pid == app.pid } }
        return ok
    }

    static func duration(since date: Date) -> String {
        let s = max(Int(Date.now.timeIntervalSince(date)), 0) + 5  // flagged after ~5 s
        return s < 60 ? "\(s) seconds" : Format.duration(Double(s))
    }

    private func notify(_ app: HungApp) {
        let d = UserDefaults.standard
        guard d.bool(forKey: Pref.notificationsEnabled), d.bool(forKey: Pref.hangNotifications) else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(app.name) isn't responding"
        content.body = "Open Statsly to wait or force quit it."
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "hang-\(app.pid)", content: content, trigger: nil))
    }

    /// Screenshots only.
    func showSample(_ apps: [HungApp]) {
        timer?.invalidate()
        timer = nil
        hung = apps
    }
}

/// WindowServer's "is this app responding?" check, loaded at run time.
nonisolated enum Unresponsive {
    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias CheckFn = @convention(c) (Int32, UnsafePointer<ProcessSerialNumber>) -> Bool
    private typealias PSNFn = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus

    private static let functions: (ConnectionFn, CheckFn, PSNFn)? = {
        let any = UnsafeMutableRawPointer(bitPattern: -2)
        let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
        guard let conn = dlsym(skyLight, "SLSMainConnectionID") ?? dlsym(any, "CGSMainConnectionID"),
              let check = dlsym(skyLight, "SLSEventIsAppUnresponsive") ?? dlsym(any, "CGSEventIsAppUnresponsive"),
              let psn = dlsym(any, "GetProcessForPID")
        else { return nil }
        return (unsafeBitCast(conn, to: ConnectionFn.self), unsafeBitCast(check, to: CheckFn.self),
                unsafeBitCast(psn, to: PSNFn.self))
    }()

    static var isAvailable: Bool { functions != nil }

    static func check(_ pid: pid_t) -> Bool {
        guard let (connection, check, psnFor) = functions else { return false }
        var psn = ProcessSerialNumber()
        guard psnFor(pid, &psn) == noErr else { return false }
        return check(connection(), &psn)
    }
}

// MARK: - Folder access

/// macOS asks once before an app reads Desktop, Documents, Downloads, external or network
/// drives. If the user said no, macOS never asks again by itself. "Ask Again" clears
/// Statsly's answer for that folder (`tccutil reset <service> <bundle id>`, which needs no
/// admin for the app's own entries) and reads the folder, so macOS shows its prompt again.
nonisolated enum FolderAccess {
    enum Service: String, CaseIterable {
        case desktop = "SystemPolicyDesktopFolder"
        case documents = "SystemPolicyDocumentsFolder"
        case downloads = "SystemPolicyDownloadsFolder"
        case removable = "SystemPolicyRemovableVolumes"
        case network = "SystemPolicyNetworkVolumes"
    }

    /// The protection that covers `url`, if macOS asks for it.
    static func service(for url: URL) -> Service? {
        let path = url.standardizedFileURL.path
        let home = URL.homeDirectory.path
        func under(_ folder: String) -> Bool { path == "\(home)/\(folder)" || path.hasPrefix("\(home)/\(folder)/") }
        if under("Desktop") { return .desktop }
        if under("Documents") { return .documents }
        if under("Downloads") { return .downloads }
        if path.hasPrefix("/Volumes/") {
            let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey])
            return values?.volumeIsLocal == false ? .network : .removable
        }
        return nil
    }

    /// True when macOS refused to list the folder.
    static func isDenied(_ url: URL) -> Bool {
        do {
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
            return false
        } catch let error as NSError {
            if error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoPermissionError { return true }
            if let posix = error.userInfo[NSUnderlyingErrorKey] as? NSError, posix.domain == NSPOSIXErrorDomain,
               posix.code == Int(EPERM) || posix.code == Int(EACCES) { return true }
            return false
        }
    }

    /// Clears Statsly's earlier answer for each folder's protection, then reads the folder so
    /// macOS asks again. Blocks while the prompt is up: call it off the main thread.
    /// Returns the folders still denied afterwards.
    static func askAgain(for urls: [URL]) -> [URL] {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.shandy.Statsly"
        for service in Set(urls.compactMap(service(for:))) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            p.arguments = ["reset", service.rawValue, bundleID]
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                p.waitUntilExit()
                DiagnosticsLog.info("folder access reset \(service.rawValue): \(p.terminationStatus)")
            } catch {
                DiagnosticsLog.info("folder access reset failed: \(error.localizedDescription)")
            }
        }
        return urls.filter(isDenied)
    }

    /// System Settings › Privacy & Security › Files and Folders.
    @MainActor static func openSettings(fullDiskAccess: Bool = false) {
        let anchor = fullDiskAccess ? "Privacy_AllFiles" : "Privacy_FilesAndFolders"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
