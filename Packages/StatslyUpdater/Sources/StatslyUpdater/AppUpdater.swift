import Foundation
import Sparkle

/// In-app updates from GitHub Releases, via Sparkle.
///
/// The feed (appcast.xml) is attached to each GitHub release; every update archive is signed
/// with the project's EdDSA key and Sparkle refuses anything whose signature doesn't match
/// `SUPublicEDKey` in Info.plist. Nothing is checked until the user allows it (Sparkle asks
/// on the second launch) or presses "Check for Updates…".
@MainActor
public final class AppUpdater: NSObject, ObservableObject, SPUUpdaterDelegate {
    private var controller: SPUStandardUpdaterController!

    /// Mirrors Sparkle's state for the UI.
    @Published public private(set) var canCheckForUpdates = false
    @Published public var automaticallyChecks: Bool {
        didSet { controller.updater.automaticallyChecksForUpdates = automaticallyChecks }
    }

    /// Feed address, e.g. https://github.com/owner/Statsly/releases/latest/download/appcast.xml
    public let feedURL: URL?

    public init(feedURL: URL?) {
        self.feedURL = feedURL
        automaticallyChecks = false
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: feedURL != nil, updaterDelegate: self,
                                                  userDriverDelegate: nil)
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .assign(to: &$canCheckForUpdates)
    }

    public var isConfigured: Bool { feedURL != nil }

    public func checkForUpdates() {
        controller.checkForUpdates(nil)
    }

    public var lastCheck: Date? { controller.updater.lastUpdateCheckDate }

    // MARK: SPUUpdaterDelegate

    nonisolated public func feedURLString(for updater: SPUUpdater) -> String? {
        MainActor.assumeIsolated { feedURL?.absoluteString }
    }
}
