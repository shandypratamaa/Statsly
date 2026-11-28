import Foundation
import StatslyCore

/// Recorded sessions live in ~/Library/Application Support/Statsly/Sessions as JSON Lines
/// (`.statslysession`). Local only; network identifiers are stripped when recording.
nonisolated enum SessionStore {
    struct Info: Identifiable, Hashable, Sendable {
        var id: URL { url }
        let url: URL
        let created: Date
        /// Last write, i.e. when recording stopped.
        let modified: Date
        let bytes: Int
        /// User-given name, or "Session 01" numbered by recording order.
        var name: String

        /// Recorded length, from file creation to last write.
        var duration: TimeInterval { max(modified.timeIntervalSince(created), 0) }
        var title: String { created.formatted(date: .abbreviated, time: .shortened) }
    }

    static var directory: URL {
        URL.applicationSupportDirectory
            .appending(path: "Statsly", directoryHint: .isDirectory)
            .appending(path: "Sessions", directoryHint: .isDirectory)
    }

    static func list() -> [Info] {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        let names = loadNames()
        let oldestFirst = files
            .filter { $0.pathExtension == SessionFile.fileExtension }
            .map { url -> Info in
                let values = try? url.resourceValues(forKeys: Set(keys))
                let created = values?.creationDate ?? .distantPast
                return Info(url: url, created: created, modified: values?.contentModificationDate ?? created,
                            bytes: values?.fileSize ?? 0, name: "")
            }
            .sorted { $0.created < $1.created }
        return oldestFirst.enumerated().map { index, info in
            var info = info
            info.name = names[info.url.lastPathComponent] ?? String(format: "Session %02d", index + 1)
            return info
        }
        .reversed()
    }

    // MARK: Names

    /// Custom names, keyed by file name, in Sessions/names.json.
    private static var namesURL: URL { directory.appending(path: "names.json") }

    private static func loadNames() -> [String: String] {
        guard let data = try? Data(contentsOf: namesURL) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    /// Empty name restores the numbered default.
    static func rename(_ info: Info, to name: String) {
        var names = loadNames()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        names[info.url.lastPathComponent] = trimmed.isEmpty ? nil : String(trimmed.prefix(60))
        if let data = try? JSONEncoder().encode(names) { try? data.write(to: namesURL, options: .atomic) }
    }

    static func forget(_ info: Info) {
        var names = loadNames()
        guard names.removeValue(forKey: info.url.lastPathComponent) != nil else { return }
        if let data = try? JSONEncoder().encode(names) { try? data.write(to: namesURL, options: .atomic) }
    }

    static func load(_ url: URL) -> [Snapshot] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return SessionFile.decode(data)
    }

    static func newFileURL(now: Date = .now) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return directory.appending(path: "Session \(formatter.string(from: now)).\(SessionFile.fileExtension)")
    }
}

/// Appends snapshots to a session file while recording.
nonisolated final class SessionRecorder {
    let url: URL
    let started: Date
    private let handle: FileHandle

    /// Hard stop so a forgotten recording can't fill the disk (~4 MB per hour at 2 s).
    static let maxDuration: TimeInterval = 8 * 3600

    init() throws {
        url = try SessionStore.newFileURL()
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        handle = try FileHandle(forWritingTo: url)
        started = .now
    }

    func append(_ snapshot: Snapshot) throws {
        try handle.write(contentsOf: SessionFile.encodeLine(snapshot))
    }

    func close() {
        try? handle.close()
    }
}
