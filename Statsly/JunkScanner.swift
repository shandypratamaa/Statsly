import CoreServices
import Foundation
import StatslyCore

/// Walks the chosen folders for files that look like junk (see `JunkRules`). Read-only: it
/// never changes or removes anything. Runs off the main thread.
nonisolated enum JunkScanner {
    /// Folders to look in for these locations. iCloud Drive skips its Desktop and Documents
    /// folders (those have their own switches).
    static func roots(for locations: Set<JunkLocation>) -> [URL] {
        let home = URL.homeDirectory
        var roots: [URL] = []
        for location in JunkLocation.allCases where locations.contains(location) {
            switch location {
            case .desktop: roots.append(home.appending(path: "Desktop"))
            case .documents: roots.append(home.appending(path: "Documents"))
            case .downloads: roots.append(home.appending(path: "Downloads"))
            case .pictures: roots.append(home.appending(path: "Pictures"))
            case .movies: roots.append(home.appending(path: "Movies"))
            case .music: roots.append(home.appending(path: "Music"))
            case .iCloudDrive: roots.append(home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs"))
            case .externalDrives: roots += ExternalDrive.read().map(\.url)
            }
        }
        return roots
    }

    private static let candidateExtensions: Set<String> = [
        "pdf", "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "mov", "mp4", "dmg", "pkg", "mpkg", "iso",
    ]
    private static let skippedFolders: Set<String> = ["node_modules", "Library", ".Trash"]
    private static let maxFiles = 400_000

    static func scan(_ locations: Set<JunkLocation>, now: Date = .now) -> [JunkItem] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileSizeKey,
                                      .contentModificationDateKey, .creationDateKey, .ubiquitousItemDownloadingStatusKey]
        let iCloud = URL.homeDirectory.appending(path: "Library/Mobile Documents/com~apple~CloudDocs").standardizedFileURL.path
        var items: [JunkItem] = []
        var seen = Set<String>()
        var visited = 0
        for root in roots(for: locations) {
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                visited += 1
                if visited > maxFiles || Task.isCancelled { return items.sorted { $0.bytes > $1.bytes } }
                let name = url.lastPathComponent
                guard let values = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isDirectory == true {
                    let path = url.standardizedFileURL.path
                    let doubleCounted = path.hasPrefix(iCloud) && (name == "Desktop" || name == "Documents")
                        && url.deletingLastPathComponent().standardizedFileURL.path == iCloud
                    if skippedFolders.contains(name) || doubleCounted { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true,
                      candidateExtensions.contains((name as NSString).pathExtension.lowercased()) else { continue }
                // iCloud placeholders take no space on this Mac.
                if let status = values.ubiquitousItemDownloadingStatus, status != .current { continue }
                let path = url.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let bytes = UInt64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                let (lastUsed, isCapture) = spotlight(url, fallback: [values.contentModificationDate, values.creationDate])
                if let kind = JunkRules.kind(name: name, bytes: bytes, lastUsed: lastUsed, isScreenCapture: isCapture, now: now) {
                    items.append(JunkItem(url: url, bytes: bytes, kind: kind, lastUsed: lastUsed))
                }
            }
        }
        return items.sorted { $0.bytes > $1.bytes }
    }

    /// When the file was last opened and whether it's a screen capture, from Spotlight.
    /// Without Spotlight data, the newer of its modified and created dates.
    private static func spotlight(_ url: URL, fallback: [Date?]) -> (Date, Bool) {
        let changed = fallback.compactMap { $0 }.max() ?? .distantPast
        guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL) else { return (changed, false) }
        let used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
        let capture = (MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString) as? Bool) ?? false
        return (max(used ?? changed, changed), capture)
    }
}
