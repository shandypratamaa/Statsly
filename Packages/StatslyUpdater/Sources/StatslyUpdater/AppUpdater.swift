import Foundation
import Sparkle

/// In-app updates from GitHub Releases, via Sparkle.
///
/// The feed (appcast.xml) is attached to each GitHub release; every update archive is signed
/// with the project's EdDSA key and Sparkle refuses anything whose signature doesn't match
/// `SUPublicEDKey` in Info.plist. Nothing is checked until the user allows it (Sparkle asks
/// on the second launch) or presses "Check for Updates…".
///
/// Updates found by a background check don't pop up a window: they're published as
/// `availableUpdate`, which the app shows as a banner ("gentle reminder"). The user opens
/// Sparkle's window from there.
@MainActor
public final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// A newer version that is waiting for the user.
    public struct AvailableUpdate: Equatable, Sendable {
        public let version: String
        public let build: String
        public let date: Date?

        public init(version: String, build: String, date: Date?) {
            self.version = version
            self.build = build
            self.date = date
        }
    }

    /// The running updater, for views outside the SwiftUI environment (menu bar popovers).
    public private(set) static weak var current: AppUpdater?

    private var controller: SPUStandardUpdaterController!

    /// Mirrors Sparkle's state for the UI.
    @Published public private(set) var canCheckForUpdates = false
    @Published public var automaticallyChecks: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }
    /// Set when a check finds a newer version; cleared once it is installed, skipped or gone.
    @Published public private(set) var availableUpdate: AvailableUpdate?
    /// The version the user closed the banner for (it comes back for a newer one).
    @Published public private(set) var dismissedVersion: String?

    /// Feed address, e.g. https://github.com/owner/Statsly/releases/latest/download/appcast.xml
    public let feedURL: URL?

    /// How often background checks run while automatic checks are on.
    public static let checkInterval: TimeInterval = 6 * 3600

    public init(feedURL: URL?) {
        self.feedURL = feedURL
        automaticallyChecks = false
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: feedURL != nil, updaterDelegate: self,
                                                  userDriverDelegate: self)
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        if feedURL != nil { controller.updater.updateCheckInterval = Self.checkInterval }
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
        Self.current = self
    }

    /// For screenshots and previews only: a banner without a real update check.
    public init(sampleUpdate: AvailableUpdate) {
        feedURL = nil
        automaticallyChecks = false
        super.init()
        availableUpdate = sampleUpdate
    }

    public var isConfigured: Bool { feedURL != nil }

    /// The banner should show: an update is waiting and the user hasn't closed it.
    public var showsBanner: Bool {
        guard let availableUpdate else { return false }
        return availableUpdate.version != dismissedVersion
    }

    public func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Opens Sparkle's window for the waiting update (release notes, Install).
    public func showUpdate() {
        checkForUpdates()
    }

    /// Hides the banner until a newer version is found.
    public func dismissBanner() {
        dismissedVersion = availableUpdate?.version
    }

    public var lastCheck: Date? { controller?.updater.lastUpdateCheckDate }

    // MARK: SPUUpdaterDelegate

    nonisolated public func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated { feedURL?.absoluteString }
    }

    nonisolated public func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let found = AvailableUpdate(version: item.displayVersionString, build: item.versionString, date: item.date)
        MainActor.assumeIsolated { availableUpdate = found }
    }

    nonisolated public func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        MainActor.assumeIsolated { availableUpdate = nil }
    }

    nonisolated public func updater(_ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice,
                                    forUpdate updateItem: SUAppcastItem, state: SPUUserUpdateState) {
        // "Remind Me Later" keeps the banner; Install and Skip clear it.
        guard choice != .dismiss else { return }
        MainActor.assumeIsolated { availableUpdate = nil }
    }

    // MARK: SPUStandardUserDriverDelegate (gentle reminders)

    nonisolated public var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Background checks never open a window on their own; the banner tells the user instead.
    nonisolated public func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                                 andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }
}
