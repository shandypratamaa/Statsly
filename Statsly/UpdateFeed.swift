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
                if let update = updater.availableUpdate {
                    HStack {
                        Label("Statsly \(update.version) is available", systemImage: "arrow.down.circle.fill")
                            .foregroundStyle(Theme.accent)
                        Spacer()
                        Button("See What's New…") { updater.showUpdate() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                }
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

/// "Statsly x is available" banner. Shows up live as soon as a background check finds a
/// newer release; the button opens Sparkle's window with the release notes and Install.
struct UpdateBanner: View {
    /// One line for the menu bar popovers.
    var compact = false
    @Environment(\.appUpdater) private var environmentUpdater

    var body: some View {
        if let updater = environmentUpdater ?? AppUpdater.current {
            UpdateBannerContent(updater: updater, compact: compact)
        }
    }
}

private struct UpdateBannerContent: View {
    @ObservedObject var updater: AppUpdater
    let compact: Bool

    private var current: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        if updater.showsBanner, let update = updater.availableUpdate {
            Group {
                if compact { compactBody(update) } else { fullBody(update) }
            }
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    private func fullBody(_ update: AppUpdater.AvailableUpdate) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(.black)
                .frame(width: 42, height: 42)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("Statsly \(update.version) is available").font(.headline)
                Text(current.isEmpty
                     ? "See what's new and install it when you're ready."
                     : "You have \(current). See what's new and install it when you're ready.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button {
                updater.showUpdate()
            } label: {
                Label("See What's New", systemImage: "sparkles").fontWeight(.semibold)
            }
            .buttonStyle(AccentButtonStyle())
            .disabled(updater.isConfigured && !updater.canCheckForUpdates)
            closeButton
        }
        .padding(16)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1.5))
    }

    private func compactBody(_ update: AppUpdater.AvailableUpdate) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.accent)
            Text("Statsly \(update.version) is available")
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 6)
            Button("Update…") {
                MenuBarController.shared?.closePopovers()
                updater.showUpdate()
            }
                .buttonStyle(AccentButtonStyle())
                .controlSize(.small)
                .disabled(updater.isConfigured && !updater.canCheckForUpdates)
            closeButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Theme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1))
    }

    private var closeButton: some View {
        Button {
            withAnimation(.snappy) { updater.dismissBanner() }
        } label: {
            Image(systemName: "xmark").font(.caption.weight(.bold))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Hide until the next version")
    }
}
