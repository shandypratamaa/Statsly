import Foundation
import Security

/// Reads and writes the latest `Snapshot` as JSON in the App Group container,
/// so the widget can show it. The app writes; the widget only reads.
///
/// Every failure returns nil or throws; callers must keep working without the store.
public struct SharedStore: Sendable {
    public static let fileName = "snapshot.json"

    public let fileURL: URL

    public init(directory: URL) {
        self.fileURL = directory.appendingPathComponent(Self.fileName)
    }

    /// The store in this process's App Group container, or nil if the group is unavailable
    /// (e.g. unsigned build, missing entitlement).
    public static func appGroup() -> SharedStore? {
        guard let groupID = appGroupIdentifier(),
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
        else { return nil }
        return SharedStore(directory: container)
    }

    /// Reads the group ID from this process's own entitlements, since
    /// `$(TeamIdentifierPrefix)` is only resolved at signing time.
    public static func appGroupIdentifier() -> String? {
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil),
              let groups = value as? [String]
        else { return nil }
        return groups.first { $0.hasSuffix("statsly") } ?? groups.first
    }

    public func write(_ snapshot: Snapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: fileURL, options: .atomic)
    }

    /// Recent history for the widgets' mini charts, next to the snapshot.
    public var historyURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("history.json") }

    public func writeHistory(_ points: [WidgetPoint]) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(points).write(to: historyURL, options: .atomic)
    }

    public func readHistory() -> [WidgetPoint] {
        guard let data = try? Data(contentsOf: historyURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([WidgetPoint].self, from: data)) ?? []
    }

    public func read() -> Snapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(Snapshot.self, from: data)
    }
}
