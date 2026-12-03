import Foundation

// Junk Finder: storage discovery. Finds files worth a look (screenshots, large or old files,
// duplicates…) and explains why. It never removes, moves or changes anything by itself.
//
// Dates: "modified" and "created" come from the file system. "Last opened" comes only from
// Spotlight (kMDItemLastUsedDate). When Spotlight has no record, it is nil and shown as "Not
// recorded"; it is never replaced by another date.

/// Broad file type, from the extension.
public enum FileKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case image, pdf, document, video, audio, archive, installer, other

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .image: "Images"
        case .pdf: "PDFs"
        case .document: "Documents"
        case .video: "Videos"
        case .audio: "Audio"
        case .archive: "Archives"
        case .installer: "Installers"
        case .other: "Other"
        }
    }

    public var symbol: String {
        switch self {
        case .image: "photo"
        case .pdf: "doc.richtext"
        case .document: "doc.text"
        case .video: "film"
        case .audio: "waveform"
        case .archive: "archivebox"
        case .installer: "shippingbox"
        case .other: "doc"
        }
    }

    public static let extensions: [FileKind: Set<String>] = [
        .image: ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp", "raw", "dng", "cr2", "cr3", "nef", "arw", "svg", "psd"],
        .pdf: ["pdf"],
        .document: ["doc", "docx", "pages", "key", "ppt", "pptx", "numbers", "xls", "xlsx", "csv", "rtf", "txt", "md", "odt", "ods", "odp", "epub"],
        .video: ["mov", "mp4", "m4v", "avi", "mkv", "webm"],
        .audio: ["mp3", "m4a", "aac", "wav", "aiff", "aif", "flac", "ogg"],
        .archive: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz"],
        .installer: ["dmg", "pkg", "mpkg", "iso", "xip"],
    ]

    private static let lookup: [String: FileKind] = {
        var map: [String: FileKind] = [:]
        for (kind, exts) in extensions { for e in exts { map[e] = kind } }
        return map
    }()

    public static func kind(forExtension ext: String) -> FileKind {
        lookup[ext.lowercased()] ?? .other
    }
}

/// One file found by a scan. Sizes are the space it takes on disk.
public struct DiscoveredFile: Identifiable, Sendable, Hashable {
    public var id: String { path }
    public let path: String
    public let bytes: UInt64
    public let created: Date?
    public let modified: Date?
    /// From Spotlight only; nil when Spotlight has no record of it being opened.
    public let lastOpened: Date?
    /// Spotlight's screen-capture flag, or a screenshot-style name.
    public let isScreenCapture: Bool
    /// Pixel size for images, when Spotlight knows it.
    public let pixelWidth: Int?
    public let pixelHeight: Int?

    public init(path: String, bytes: UInt64, created: Date?, modified: Date?, lastOpened: Date?,
                isScreenCapture: Bool = false, pixelWidth: Int? = nil, pixelHeight: Int? = nil) {
        self.path = path
        self.bytes = bytes
        self.created = created
        self.modified = modified
        self.lastOpened = lastOpened
        self.isScreenCapture = isScreenCapture
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    public var url: URL { URL(fileURLWithPath: path) }
    public var name: String { (path as NSString).lastPathComponent }
    public var folder: String { (path as NSString).deletingLastPathComponent }
    public var fileExtension: String { (name as NSString).pathExtension.lowercased() }
    public var kind: FileKind { FileKind.kind(forExtension: fileExtension) }
    /// "PNG", "PDF"… for format filters.
    public var format: String { fileExtension.isEmpty ? "No extension" : fileExtension.uppercased() }
}

/// Thresholds, in one place so the UI can explain every category.
public struct DiscoveryRules: Sendable, Equatable {
    public var screenshotDays = 30
    public var oldDays = 365
    public var notOpenedDays = 180
    public var largeImageBytes: UInt64 = 10_000_000
    public var largePDFBytes: UInt64 = 20_000_000
    public var largeFileBytes: UInt64 = 500_000_000
    /// Old and unopened files smaller than this aren't listed (too small to matter).
    public var minimumBytes: UInt64 = 1_000_000
    public var installerDays = 14

    public init() {}
    public static let standard = DiscoveryRules()
}

/// What Junk Finder groups files into. A file can be in several categories.
public enum DiscoveryCategory: String, CaseIterable, Sendable, Identifiable {
    case screenshots, largeImages, oldImages, unopenedImages
    case pdfs, largePDFs, oldPDFs, unopenedDocuments
    case largeFiles, oldFiles, installers, duplicates

    public var id: String { rawValue }

    public enum Group: String, CaseIterable, Sendable, Identifiable {
        case images, documents, general
        public var id: String { rawValue }
        public var title: String {
            switch self {
            case .images: "Images"
            case .documents: "PDFs & documents"
            case .general: "All files"
            }
        }
    }

    public var group: Group {
        switch self {
        case .screenshots, .largeImages, .oldImages, .unopenedImages: .images
        case .pdfs, .largePDFs, .oldPDFs, .unopenedDocuments: .documents
        case .largeFiles, .oldFiles, .installers, .duplicates: .general
        }
    }

    public var title: String {
        switch self {
        case .screenshots: "Screenshots"
        case .largeImages: "Large images"
        case .oldImages: "Old images"
        case .unopenedImages: "Images not opened lately"
        case .pdfs: "All PDFs"
        case .largePDFs: "Large PDFs"
        case .oldPDFs: "Old PDFs"
        case .unopenedDocuments: "Documents not opened lately"
        case .largeFiles: "Large files"
        case .oldFiles: "Old files"
        case .installers: "Leftover installers"
        case .duplicates: "Duplicates"
        }
    }

    public var symbol: String {
        switch self {
        case .screenshots: "camera.viewfinder"
        case .largeImages: "photo.badge.arrow.down"
        case .oldImages: "photo.on.rectangle.angled"
        case .unopenedImages: "eye.slash"
        case .pdfs: "doc.richtext"
        case .largePDFs: "doc.badge.arrow.up"
        case .oldPDFs: "clock.badge.exclamationmark"
        case .unopenedDocuments: "doc.questionmark"
        case .largeFiles: "externaldrive.badge.exclamationmark"
        case .oldFiles: "calendar.badge.clock"
        case .installers: "shippingbox"
        case .duplicates: "plus.square.on.square"
        }
    }

    /// Plain-language rule, shown on the card.
    public func rule(_ r: DiscoveryRules) -> String {
        switch self {
        case .screenshots: "Screenshots and screen recordings taken more than \(r.screenshotDays) days ago."
        case .largeImages: "Images of \(Format.storageBytes(r.largeImageBytes)) or more."
        case .oldImages: "Images not modified in over \(r.oldDays / 365) year."
        case .unopenedImages: "Images Spotlight says you last opened over \(r.notOpenedDays) days ago. Files with no recorded open date aren't included."
        case .pdfs: "Every PDF in the folders you chose."
        case .largePDFs: "PDFs of \(Format.storageBytes(r.largePDFBytes)) or more."
        case .oldPDFs: "PDFs not modified in over \(r.oldDays / 365) year."
        case .unopenedDocuments: "PDFs and documents Spotlight says you last opened over \(r.notOpenedDays) days ago. Files with no recorded open date aren't included."
        case .largeFiles: "Any file of \(Format.storageBytes(r.largeFileBytes)) or more."
        case .oldFiles: "Files over \(Format.storageBytes(r.minimumBytes)) not modified in over \(r.oldDays / 365) year."
        case .installers: "Disk images and installer packages older than \(r.installerDays) days."
        case .duplicates: "Files with identical contents (same size and SHA-256). Keep one copy of each."
        }
    }

    /// Whether `file` belongs here. Duplicates are found across files, not one at a time.
    public func matches(_ f: DiscoveredFile, rules r: DiscoveryRules, now: Date) -> Bool {
        func days(_ d: Date?) -> Double? { d.map { now.timeIntervalSince($0) / 86_400 } }
        let modifiedDays = days(f.modified)
        let openedDays = days(f.lastOpened)
        let isOld = (modifiedDays ?? 0) > Double(r.oldDays)
        let notOpened = (openedDays ?? 0) > Double(r.notOpenedDays)
        switch self {
        case .screenshots:
            let captureAge = days(f.created ?? f.modified) ?? 0
            return f.isScreenCapture && (f.kind == .image || f.kind == .video) && captureAge > Double(r.screenshotDays)
        case .largeImages: return f.kind == .image && f.bytes >= r.largeImageBytes
        case .oldImages: return f.kind == .image && isOld && f.bytes >= r.minimumBytes
        case .unopenedImages: return f.kind == .image && notOpened && f.bytes >= r.minimumBytes
        case .pdfs: return f.kind == .pdf
        case .largePDFs: return f.kind == .pdf && f.bytes >= r.largePDFBytes
        case .oldPDFs: return f.kind == .pdf && isOld
        case .unopenedDocuments: return (f.kind == .pdf || f.kind == .document) && notOpened
        case .largeFiles: return f.bytes >= r.largeFileBytes
        case .oldFiles: return isOld && f.bytes >= r.minimumBytes
        case .installers: return f.kind == .installer && (modifiedDays ?? 0) > Double(r.installerDays)
        case .duplicates: return false
        }
    }

    /// Whether a scan should keep this file (it matches some category, or could be a duplicate).
    public static func worthKeeping(_ f: DiscoveredFile, rules: DiscoveryRules, now: Date) -> Bool {
        f.bytes >= rules.minimumBytes || allCases.contains { $0.matches(f, rules: rules, now: now) }
    }

    /// Screenshot-style names, for files Spotlight hasn't flagged.
    public static func looksLikeScreenCapture(_ name: String) -> Bool {
        let lower = name.lowercased()
        return ["screenshot", "screen shot", "screen recording", "cleanshot", "simulator screen shot"].contains { lower.hasPrefix($0) }
    }
}

/// The result of a scan: every kept file, plus duplicate groups.
public struct DiscoveryResult: Sendable {
    public var files: [DiscoveredFile]
    /// Groups of identical files (paths), largest waste first.
    public var duplicateGroups: [[String]]
    public var scannedFiles: Int
    public var finishedAt: Date
    /// Folders that couldn't be read (permissions).
    public var unreadable: [String]
    public var rules: DiscoveryRules

    public init(files: [DiscoveredFile], duplicateGroups: [[String]], scannedFiles: Int, finishedAt: Date,
                unreadable: [String] = [], rules: DiscoveryRules = .standard) {
        self.files = files
        self.duplicateGroups = duplicateGroups
        self.scannedFiles = scannedFiles
        self.finishedAt = finishedAt
        self.unreadable = unreadable
        self.rules = rules
    }

    /// Paths that are extra copies (every duplicate except the first of each group).
    public var duplicatePaths: Set<String> {
        Set(duplicateGroups.flatMap { $0.dropFirst() })
    }

    public func files(in category: DiscoveryCategory) -> [DiscoveredFile] {
        if category == .duplicates {
            let all = Set(duplicateGroups.flatMap { $0 })
            return files.filter { all.contains($0.path) }
        }
        return files.filter { category.matches($0, rules: rules, now: finishedAt) }
    }

    /// Count and space. For duplicates, only the extra copies' space (what keeping one would save).
    public func summary(_ category: DiscoveryCategory) -> (count: Int, bytes: UInt64) {
        let list = files(in: category)
        if category == .duplicates {
            let extra = duplicatePaths
            return (list.count, list.filter { extra.contains($0.path) }.reduce(0) { $0 + $1.bytes })
        }
        return (list.count, list.reduce(0) { $0 + $1.bytes })
    }
}

/// Sorting options for the file list.
public enum DiscoverySort: String, CaseIterable, Sendable, Identifiable {
    case size, name, modified, lastOpened

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .size: "Size"
        case .name: "Name"
        case .modified: "Date modified"
        case .lastOpened: "Last opened"
        }
    }

    public func sorted(_ files: [DiscoveredFile]) -> [DiscoveredFile] {
        switch self {
        case .size: files.sorted { $0.bytes > $1.bytes }
        case .name: files.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        // Oldest first: the likeliest to be forgotten. Unknown dates go last.
        case .modified: files.sorted { ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
        case .lastOpened: files.sorted { ($0.lastOpened ?? .distantFuture) < ($1.lastOpened ?? .distantFuture) }
        }
    }
}

/// Duplicate detection: candidates share an exact size; the scanner confirms with a hash.
public enum DuplicateFinder {
    /// Files grouped by identical size (only groups of 2+), skipping tiny files.
    public static func sizeGroups(_ files: [DiscoveredFile], minimumBytes: UInt64 = 100_000) -> [[DiscoveredFile]] {
        Dictionary(grouping: files.filter { $0.bytes >= minimumBytes }, by: \.bytes)
            .values
            .filter { $0.count > 1 }
            .map { $0.sorted { $0.path < $1.path } }
    }

    /// Confirmed groups from `hash` (nil = couldn't read: left out), largest waste first.
    public static func confirm(_ candidates: [[DiscoveredFile]], hash: (DiscoveredFile) -> String?) -> [[String]] {
        var groups: [(waste: UInt64, paths: [String])] = []
        for group in candidates {
            var byHash: [String: [DiscoveredFile]] = [:]
            for f in group { if let h = hash(f) { byHash[h, default: []].append(f) } }
            for same in byHash.values where same.count > 1 {
                // Keep the oldest copy first: likely the original.
                let ordered = same.sorted { ($0.created ?? .distantFuture) < ($1.created ?? .distantFuture) }
                groups.append((UInt64(same.count - 1) * same[0].bytes, ordered.map(\.path)))
            }
        }
        return groups.sorted { $0.waste > $1.waste }.map(\.paths)
    }
}
