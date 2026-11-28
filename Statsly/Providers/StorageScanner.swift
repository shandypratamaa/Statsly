import Foundation
import StatslyCore

/// Measures where the startup disk's space goes: APFS volume sizes from
/// `diskutil apfs list -plist` (exact, no admin rights needed) plus the allocated size of a
/// few well-known folders. Runs only when asked (Scan / Rescan on the Storage page) and
/// keeps the last result so the page opens instantly.
@MainActor
@Observable
final class StorageScanner {
    private(set) var breakdown: StorageBreakdown?
    private(set) var scanning = false
    /// "Scanning Documents…" while a scan runs.
    private(set) var progress: String?
    private(set) var failed = false

    private static let cacheKey = "storageBreakdown"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey) {
            breakdown = try? JSONDecoder().decode(StorageBreakdown.self, from: data)
        }
    }

    /// Previews and screenshots.
    init(sample: StorageBreakdown) {
        breakdown = sample
    }

    var isStale: Bool {
        breakdown.map { Date.now.timeIntervalSince($0.scannedAt) > 3600 } ?? true
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        failed = false
        progress = "Reading volumes…"
        Task {
            let result = await Task.detached(priority: .utility) { () -> StorageBreakdown? in
                guard let volumes = Self.readVolumes() else { return nil }
                var scanned: [StorageBreakdown.Category: UInt64] = [:]
                var unreadable: [String] = []
                let home = URL.homeDirectory
                for (category, folders) in Self.folders(home: home) {
                    await MainActor.run { self.progress = "Measuring \(category.title)…" }
                    for folder in folders {
                        let (bytes, complete) = Self.allocatedSize(of: folder)
                        scanned[category, default: 0] += bytes
                        if !complete { unreadable.append(folder.lastPathComponent) }
                    }
                }
                return StorageBreakdown.compose(volumes: volumes, scanned: scanned,
                                                purgeable: Self.purgeable(containerFree: volumes.free),
                                                unreadable: unreadable)
            }.value
            if let result {
                breakdown = result
                if let data = try? JSONEncoder().encode(result) {
                    UserDefaults.standard.set(data, forKey: Self.cacheKey)
                }
            } else {
                failed = true
            }
            scanning = false
            progress = nil
        }
    }

    // MARK: Measuring

    nonisolated private static func folders(home: URL) -> [(StorageBreakdown.Category, [URL])] {
        [
            (.applications, [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]),
            (.documents, [home.appending(path: "Documents"), home.appending(path: "Desktop"),
                          home.appending(path: "Downloads"), home.appending(path: "Library/Mobile Documents")]),
            (.media, [home.appending(path: "Pictures"), home.appending(path: "Movies"), home.appending(path: "Music")]),
            (.developer, [home.appending(path: "Library/Developer")]),
        ]
    }

    nonisolated private static func readVolumes() -> StorageBreakdown.Volumes? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["apfs", "list", "-plist"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return StorageBreakdown.parseVolumes(plist: data)
    }

    /// Space macOS can reclaim by itself: free-for-important-use minus truly free blocks.
    nonisolated private static func purgeable(containerFree: UInt64) -> UInt64 {
        let url = URL(fileURLWithPath: "/")
        guard let important = (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage, important > 0 else { return 0 }
        let value = UInt64(important)
        return value > containerFree ? value - containerFree : 0
    }

    /// Allocated bytes of every file under `folder` (packages included, symlinks not followed).
    /// `complete` is false when part of it couldn't be read (e.g. the Photos library without
    /// Full Disk Access).
    nonisolated static func allocatedSize(of folder: URL) -> (bytes: UInt64, complete: Bool) {
        guard FileManager.default.fileExists(atPath: folder.path) else { return (0, true) }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        var complete = true
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), options: [],
            errorHandler: { _, _ in complete = false; return true })
        else { return (0, false) }
        var total: UInt64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += UInt64(values.totalFileAllocatedSize ?? 0)
        }
        return (total, complete)
    }
}

/// Largest files under a folder the user picks. Read-only: Statsly never deletes anything.
nonisolated enum LargeFileFinder {
    struct Item: Identifiable, Sendable {
        var id: URL { url }
        let url: URL
        let bytes: UInt64
    }

    static func largest(in folder: URL, limit: Int = 30) -> [Item] {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: keys, options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true })
        else { return [] }
        var top: [Item] = []
        var floor: UInt64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let bytes = UInt64(values.totalFileAllocatedSize ?? 0)
            guard top.count < limit || bytes > floor else { continue }
            top.append(Item(url: url, bytes: bytes))
            top.sort { $0.bytes > $1.bytes }
            if top.count > limit { top.removeLast() }
            floor = top.last?.bytes ?? 0
        }
        return top
    }
}
