import CoreServices
import Foundation
import StatslyCore

/// The folders behind Junk Finder's "Look in" switches. The scan itself is
/// `FileDiscoveryScanner`.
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
}
