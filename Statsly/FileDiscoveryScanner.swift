import CoreServices
import CryptoKit
import Foundation
import Observation
import Synchronization
import StatslyCore

/// Runs Junk Finder scans and keeps the latest result for the Junk Finder page, the Storage
/// page and One-Click Diagnose. Read-only: it never changes, moves or removes anything.
@MainActor
@Observable
final class FileDiscoveryStore {
    static let shared = FileDiscoveryStore()

    enum Phase: Equatable {
        case idle
        case scanning(files: Int, folder: String)
        case checkingDuplicates(done: Int, of: Int)
    }

    private(set) var result: DiscoveryResult?
    private(set) var phase: Phase = .idle
    private var worker: Task<Void, Never>?

    var isScanning: Bool { phase != .idle }

    /// Folders the user chose (Junk Finder › Look in), plus any custom folders.
    static func roots() -> [URL] {
        let excluded = Set((UserDefaults.standard.string(forKey: Pref.junkExcluded) ?? "iCloudDrive,externalDrives")
            .split(separator: ",").compactMap { JunkLocation(rawValue: String($0)) })
        var roots = JunkScanner.roots(for: Set(JunkLocation.allCases).subtracting(excluded))
        roots += customFolders()
        return roots
    }

    static func customFolders() -> [URL] {
        (UserDefaults.standard.string(forKey: Pref.junkCustomFolders) ?? "")
            .split(separator: "\n").map { URL(fileURLWithPath: String($0), isDirectory: true) }
    }

    static func setCustomFolders(_ urls: [URL]) {
        UserDefaults.standard.set(urls.map(\.path).joined(separator: "\n"), forKey: Pref.junkCustomFolders)
    }

    /// Starts a scan (no-op while one runs). `completion` runs on the main actor when done.
    func scan(completion: (@MainActor (DiscoveryResult?) -> Void)? = nil) {
        guard worker == nil else { return }
        let roots = Self.roots()
        let progress = ScanProgress()
        phase = .scanning(files: 0, folder: "")
        let job = Task.detached(priority: .utility) { FileDiscoveryScanner.scan(roots: roots, progress: progress) }
        worker = Task { [weak self] in
            // Progress: poll the worker's counters a few times a second (cheap, no per-file hops).
            while true {
                guard let self else { break }
                let p = progress.read()
                if p.finished { break }
                self.phase = p.hashTotal > 0 ? .checkingDuplicates(done: p.hashDone, of: p.hashTotal)
                                             : .scanning(files: p.files, folder: p.folder)
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { job.cancel() }
            }
            let value = await job.value
            guard let self else { return }
            if let value { self.result = value }
            self.phase = .idle
            self.worker = nil
            completion?(value)
        }
    }

    func cancel() {
        worker?.cancel()
    }

    /// Screenshots only: show sample results.
    func showSample(_ sample: DiscoveryResult) { result = sample }

    /// After the user moves files to the Trash: drop them from the result.
    func remove(paths: Set<String>) {
        guard var r = result else { return }
        r.files.removeAll { paths.contains($0.path) }
        r.duplicateGroups = r.duplicateGroups.map { $0.filter { !paths.contains($0) } }.filter { $0.count > 1 }
        result = r
    }
}

/// Counters shared between the scan thread and the UI.
nonisolated final class ScanProgress: Sendable {
    struct State { var files = 0; var folder = ""; var hashDone = 0; var hashTotal = 0; var finished = false }
    private let state = Mutex(State())
    func read() -> State { state.withLock { $0 } }
    func update(_ change: (inout State) -> Void) { state.withLock { change(&$0) } }
}

nonisolated enum FileDiscoveryScanner {
    private static let skippedFolders: Set<String> = ["node_modules", "Library", ".Trash", ".git", "DerivedData"]
    private static let maxFiles = 600_000
    /// Files larger than this aren't hashed (too slow); they can't be confirmed as duplicates.
    private static let maxHashBytes: UInt64 = 2_000_000_000

    /// Walks `roots` and returns kept files and duplicate groups, or nil if cancelled.
    static func scan(roots: [URL], rules: DiscoveryRules = .standard, now: Date = .now, progress: ScanProgress) -> DiscoveryResult? {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey,
                                         .contentModificationDateKey, .creationDateKey, .ubiquitousItemDownloadingStatusKey]
        defer { progress.update { $0.finished = true } }
        let iCloud = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs").standardizedFileURL.path
        var files: [DiscoveredFile] = []
        var seen = Set<String>()
        var visited = 0
        var unreadable: [String] = []

        for root in roots {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else { continue }
            // A real read: macOS privacy protection (Desktop, Documents, Downloads, drives)
            // passes the permission check but refuses the listing.
            guard FileManager.default.isReadableFile(atPath: root.path), !FolderAccess.isDenied(root) else {
                unreadable.append(root.path)
                continue
            }
            progress.update { $0.folder = root.lastPathComponent }
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                              errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in walker {
                visited += 1
                if visited % 500 == 0 {
                    if Task.isCancelled { return nil }
                    let count = visited
                    progress.update { $0.files = count }
                }
                if visited > maxFiles { break }
                guard let values = try? url.resourceValues(forKeys: keys) else { continue }
                let name = url.lastPathComponent
                if values.isDirectory == true {
                    let doubleCounted = (name == "Desktop" || name == "Documents")
                        && url.deletingLastPathComponent().standardizedFileURL.path == iCloud
                    if skippedFolders.contains(name) || doubleCounted { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                // iCloud placeholders take no space on this Mac.
                if let status = values.ubiquitousItemDownloadingStatus, status != .current { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }

                let bytes = UInt64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                var file = DiscoveredFile(path: path, bytes: bytes, created: values.creationDate,
                                          modified: values.contentModificationDate, lastOpened: nil,
                                          isScreenCapture: DiscoveryCategory.looksLikeScreenCapture(name))
                // Cheap filter first; Spotlight only for files that might be listed.
                let kind = file.kind
                let interesting = kind == .image || kind == .pdf || kind == .document || kind == .video
                guard interesting || DiscoveryCategory.worthKeeping(file, rules: rules, now: now) else { continue }
                if interesting || bytes >= rules.minimumBytes {
                    file = withSpotlight(file)
                }
                if DiscoveryCategory.worthKeeping(file, rules: rules, now: now) { files.append(file) }
            }
        }
        if Task.isCancelled { return nil }

        // Duplicates: same size, then same quick hash (start + end), then same full SHA-256.
        let candidates = DuplicateFinder.sizeGroups(files, minimumBytes: rules.minimumBytes)
            .map { $0.filter { $0.bytes <= maxHashBytes } }.filter { $0.count > 1 }
        let total = candidates.reduce(0) { $0 + $1.count }
        progress.update { $0.hashTotal = max(total, 0) }
        var done = 0
        let quick = DuplicateFinder.confirm(candidates) { f in
            done += 1
            if done % 20 == 0 { let d = done; progress.update { $0.hashDone = d } }
            return Task.isCancelled ? nil : hash(f.url, quick: true)
        }
        if Task.isCancelled { return nil }
        let byPath = Dictionary(files.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        let groups = DuplicateFinder.confirm(quick.map { $0.compactMap { byPath[$0] } }) { f in
            Task.isCancelled ? nil : hash(f.url, quick: false)
        }
        if Task.isCancelled { return nil }
        return DiscoveryResult(files: files, duplicateGroups: groups, scannedFiles: visited, finishedAt: now,
                               unreadable: unreadable, rules: rules)
    }

    /// Last-opened date, screen-capture flag and pixel size, from Spotlight. Missing data stays nil.
    private static func withSpotlight(_ f: DiscoveredFile) -> DiscoveredFile {
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, f.url as CFURL) else { return f }
        let lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        let capture = (MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool) ?? false
        let width = (MDItemCopyAttribute(item, kMDItemPixelWidth) as? NSNumber)?.intValue
        let height = (MDItemCopyAttribute(item, kMDItemPixelHeight) as? NSNumber)?.intValue
        return DiscoveredFile(path: f.path, bytes: f.bytes, created: f.created, modified: f.modified, lastOpened: lastUsed,
                              isScreenCapture: f.isScreenCapture || capture, pixelWidth: width, pixelHeight: height)
    }

    /// SHA-256 of the whole file, or (quick) of its first and last 64 KB.
    private static func hash(_ url: URL, quick: Bool) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        let chunk = quick ? 65_536 : 1_048_576
        if quick {
            guard let head = try? handle.read(upToCount: chunk) else { return nil }
            hasher.update(data: head)
            if let end = try? handle.seekToEnd(), end > UInt64(chunk * 2) {
                try? handle.seek(toOffset: end - UInt64(chunk))
                if let tail = try? handle.read(upToCount: chunk) { hasher.update(data: tail) }
            }
        } else {
            while true {
                if Task.isCancelled { return nil }
                guard let data = try? handle.read(upToCount: chunk), !data.isEmpty else { break }
                hasher.update(data: data)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
