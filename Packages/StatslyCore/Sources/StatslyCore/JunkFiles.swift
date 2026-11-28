import Foundation

/// Kinds of files Storage › Junk finder lists. Nothing is ever removed automatically:
/// the person reviews the list and moves what they choose to the Trash.
public enum JunkKind: String, CaseIterable, Sendable, Identifiable {
    case screenshots, pdfs, images, installers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .screenshots: "Screenshots & recordings"
        case .pdfs: "Unused PDFs"
        case .images: "Unused images"
        case .installers: "Old installers"
        }
    }

    public var symbol: String {
        switch self {
        case .screenshots: "camera.viewfinder"
        case .pdfs: "doc.richtext"
        case .images: "photo"
        case .installers: "shippingbox"
        }
    }

    public var explanation: String {
        switch self {
        case .screenshots: "Screenshots and screen recordings older than \(JunkRules.screenshotDays) days."
        case .pdfs: "PDFs not opened in \(JunkRules.unusedDays) days."
        case .images: "Images over 1 MB not opened in \(JunkRules.unusedDays) days."
        case .installers: "Disk images and installer packages older than \(JunkRules.installerDays) days."
        }
    }
}

public enum JunkRules {
    public static let screenshotDays = 14
    public static let unusedDays = 90
    public static let installerDays = 14
    public static let minImageBytes: UInt64 = 1_000_000

    private static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp"]
    private static let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso"]
    private static let screenshotPrefixes = ["screenshot", "screen shot", "screen recording", "cleanshot"]

    /// Which kind of junk a file is, if any. `lastUsed` is when it was last opened (or, if
    /// that isn't known, last changed); `isScreenCapture` is Spotlight's flag for screenshots.
    public static func kind(name: String, bytes: UInt64, lastUsed: Date, isScreenCapture: Bool = false,
                            now: Date = .now) -> JunkKind? {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        let age = now.timeIntervalSince(lastUsed) / 86_400
        let isImage = imageExtensions.contains(ext)
        let looksLikeCapture = isScreenCapture || screenshotPrefixes.contains { lower.hasPrefix($0) }
        if looksLikeCapture, isImage || ext == "mov" || ext == "mp4" {
            return age >= Double(screenshotDays) ? .screenshots : nil
        }
        if ext == "pdf" { return age >= Double(unusedDays) ? .pdfs : nil }
        if isImage { return age >= Double(unusedDays) && bytes >= minImageBytes ? .images : nil }
        if installerExtensions.contains(ext) { return age >= Double(installerDays) ? .installers : nil }
        return nil
    }
}

public struct JunkItem: Identifiable, Sendable, Hashable {
    public var id: URL { url }
    public let url: URL
    public let bytes: UInt64
    public let kind: JunkKind
    public let lastUsed: Date

    public init(url: URL, bytes: UInt64, kind: JunkKind, lastUsed: Date) {
        self.url = url
        self.bytes = bytes
        self.kind = kind
        self.lastUsed = lastUsed
    }
}

/// Folders and disk types the junk finder can look in; each can be switched off.
public enum JunkLocation: String, CaseIterable, Sendable, Identifiable {
    case desktop, documents, downloads, pictures, movies, music, iCloudDrive, externalDrives

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .iCloudDrive: "iCloud Drive"
        case .externalDrives: "External drives"
        default: rawValue.capitalized
        }
    }

    public var symbol: String {
        switch self {
        case .desktop: "menubar.dock.rectangle"
        case .documents: "doc"
        case .downloads: "arrow.down.circle"
        case .pictures: "photo.on.rectangle"
        case .movies: "film"
        case .music: "music.note"
        case .iCloudDrive: "icloud"
        case .externalDrives: "externaldrive"
        }
    }

    /// Included unless switched off. iCloud Drive and external drives start off (slow, and
    /// iCloud files may only be placeholders on this Mac).
    public var onByDefault: Bool { self != .iCloudDrive && self != .externalDrives }
}
