import Foundation

/// Where update information comes from: the `appcast.xml` attached to the latest GitHub
/// release of the repository set in STATSLY_GITHUB_REPO (Info.plist key `StatslyGitHubRepo`).
enum UpdateFeed {
    static var repository: String? {
        guard let repo = Bundle.main.object(forInfoDictionaryKey: "StatslyGitHubRepo") as? String,
              repo.contains("/"), !repo.hasPrefix("OWNER/"), !repo.contains("$(")
        else { return nil }
        return repo
    }

    /// nil until a real repository is configured, so no update checks happen before then.
    static var url: URL? {
        repository.flatMap { URL(string: "https://github.com/\($0)/releases/latest/download/appcast.xml") }
    }
}

import SwiftUI
import StatslyUpdater

extension EnvironmentValues {
    /// The app's updater; nil in previews and screenshots.
    @Entry var appUpdater: AppUpdater? = nil
}

/// "Updates" rows for Settings: automatic checks, Check Now, last check.
struct UpdatesSettings: View {
    @Environment(\.appUpdater) private var updater

    var body: some View {
        if let updater {
            UpdatesRows(updater: updater)
        }
    }
}

private struct UpdatesRows: View {
    @ObservedObject var updater: AppUpdater

    var body: some View {
        Section("Updates") {
            if updater.isConfigured {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                HStack {
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                    Spacer()
                    if let last = updater.lastCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text("Checks \(UpdateFeed.repository ?? "GitHub") for a new release. Updates are signed; Statsly installs only ones signed by its developer, and asks before installing.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Updates aren't set up in this build (no GitHub repository configured).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
