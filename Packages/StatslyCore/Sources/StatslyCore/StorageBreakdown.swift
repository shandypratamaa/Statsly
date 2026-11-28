import Foundation

/// Where the startup disk's space goes. Built from APFS volume sizes (exact) plus folder
/// scans; "System Data" is the remainder of the Data volume, so the parts always add up
/// to the space actually used on the disk.
public struct StorageBreakdown: Codable, Sendable, Equatable {
    public enum Category: String, Codable, Sendable, CaseIterable, Identifiable {
        case applications, documents, media, developer, macOS, systemData, purgeable, otherVolumes

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .applications: "Applications"
            case .documents: "Documents"
            case .media: "Photos & media"
            case .developer: "Developer"
            case .macOS: "macOS"
            case .systemData: "System Data"
            case .purgeable: "Purgeable"
            case .otherVolumes: "Other volumes"
            }
        }

        public var symbol: String {
            switch self {
            case .applications: "app.badge"
            case .documents: "doc"
            case .media: "photo"
            case .developer: "hammer"
            case .macOS: "apple.logo"
            case .systemData: "gearshape"
            case .purgeable: "arrow.3.trianglepath"
            case .otherVolumes: "externaldrive"
            }
        }

        /// What it contains, for the help tag.
        public var detail: String {
            switch self {
            case .applications: "/Applications and ~/Applications"
            case .documents: "Documents, Desktop, Downloads and iCloud Drive files on this Mac"
            case .media: "Pictures (including the Photos library), Movies and Music"
            case .developer: "~/Library/Developer: Xcode data, simulators, caches"
            case .macOS: "The sealed system volume plus Preboot, Recovery and Update"
            case .systemData: "Everything else on the Data volume: caches, logs, app support files, swap, Time Machine snapshots"
            case .purgeable: "Space macOS can free on its own when needed (caches, local snapshots)"
            case .otherVolumes: "Other volumes in the same container"
            }
        }
    }

    public struct Item: Codable, Sendable, Equatable, Identifiable {
        public var category: Category
        public var bytes: UInt64
        public var id: Category { category }
        public init(category: Category, bytes: UInt64) {
            self.category = category
            self.bytes = bytes
        }
    }

    /// Largest first, empty parts dropped.
    public var items: [Item]
    /// Container capacity minus container free: what all items add up to.
    public var usedBytes: UInt64
    public var capacityBytes: UInt64
    public var scannedAt: Date
    /// Folders that couldn't be fully read (their space ends up in System Data).
    public var unreadable: [String]

    public init(items: [Item], usedBytes: UInt64, capacityBytes: UInt64, scannedAt: Date, unreadable: [String]) {
        self.items = items
        self.usedBytes = usedBytes
        self.capacityBytes = capacityBytes
        self.scannedAt = scannedAt
        self.unreadable = unreadable
    }

    /// APFS sizes of the startup container, in bytes.
    public struct Volumes: Sendable, Equatable {
        public var capacity: UInt64
        public var free: UInt64
        /// System, Preboot, Recovery, Update.
        public var macOS: UInt64
        public var data: UInt64
        public var vm: UInt64
        public var other: UInt64

        public init(capacity: UInt64, free: UInt64, macOS: UInt64, data: UInt64, vm: UInt64, other: UInt64) {
            self.capacity = capacity
            self.free = free
            self.macOS = macOS
            self.data = data
            self.vm = vm
            self.other = other
        }
    }

    /// Combines volume sizes with folder scans. Scanned folders are capped so they never
    /// exceed the Data volume; purgeable space is carved out of System Data.
    public static func compose(volumes v: Volumes, scanned: [Category: UInt64], purgeable: UInt64,
                               unreadable: [String] = [], at date: Date = .now) -> StorageBreakdown {
        var remaining = v.data
        var items: [Item] = []
        for category in [Category.applications, .documents, .media, .developer] {
            let bytes = min(scanned[category] ?? 0, remaining)
            remaining -= bytes
            items.append(Item(category: category, bytes: bytes))
        }
        let purge = min(purgeable, remaining)
        remaining -= purge
        items.append(Item(category: .purgeable, bytes: purge))
        items.append(Item(category: .systemData, bytes: remaining + v.vm))
        items.append(Item(category: .macOS, bytes: v.macOS))
        items.append(Item(category: .otherVolumes, bytes: v.other))

        let used = v.capacity > v.free ? v.capacity - v.free : 0
        return StorageBreakdown(
            items: items.filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes },
            usedBytes: used, capacityBytes: v.capacity, scannedAt: date, unreadable: unreadable)
    }

    /// Reads the startup container from `diskutil apfs list -plist` output.
    public static func parseVolumes(plist data: Data) -> Volumes? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let containers = root["Containers"] as? [[String: Any]] else { return nil }
        for container in containers {
            let volumes = container["Volumes"] as? [[String: Any]] ?? []
            func roles(_ v: [String: Any]) -> [String] { v["Roles"] as? [String] ?? [] }
            guard volumes.contains(where: { roles($0).contains("System") }) else { continue }
            func size(_ v: [String: Any]) -> UInt64 { (v["CapacityInUse"] as? NSNumber)?.uint64Value ?? 0 }
            var result = Volumes(
                capacity: (container["CapacityCeiling"] as? NSNumber)?.uint64Value ?? 0,
                free: (container["CapacityFree"] as? NSNumber)?.uint64Value ?? 0,
                macOS: 0, data: 0, vm: 0, other: 0)
            for v in volumes {
                let r = roles(v)
                if r.contains("Data") { result.data += size(v) }
                else if r.contains("VM") { result.vm += size(v) }
                else if !r.isEmpty, r.allSatisfy({ ["System", "Preboot", "Recovery", "Update"].contains($0) }) {
                    result.macOS += size(v)
                } else { result.other += size(v) }
            }
            return result
        }
        return nil
    }
}
