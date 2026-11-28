import SwiftUI
import StatslyCore

/// Connection details. Local and public IP are private: hidden until revealed,
/// never logged or exported. Public IP needs the opt-in setting and a button press.
struct NetworkDetailsView: View {
    let network: NetworkStats

    @AppStorage(SettingsKey.allowPublicIPLookup) private var allowPublicIPLookup = false
    @State private var revealLocal = false
    @State private var publicIP: String?
    @State private var lookingUp = false
    @State private var lookupFailed = false

    var body: some View {
        DashCard(padding: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 18) {
                    Image(systemName: kindSymbol)
                        .font(.system(size: 24))
                        .foregroundStyle(.white.opacity(0.9))
                        .frame(width: 56, height: 56)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
                    Text("Connection").font(.title2.weight(.bold))
                }
                .padding(.trailing, 28)
                divider
                Text(network.kind.title + (network.interfaceName.map { " (\($0))" } ?? ""))
                    .font(.title2)
                    .padding(.horizontal, 40)
                divider
                HStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Local IP").font(.callout).foregroundStyle(Theme.secondaryText)
                        Text(revealLocal ? (network.localIPv4 ?? "n/a") : "•••.•••.•••.•••")
                            .font(.title3.monospaced())
                            .textSelection(.enabled)
                    }
                    revealButton($revealLocal, what: "local IP")
                        .font(.title3)
                }
                .padding(.horizontal, 40)
                if allowPublicIPLookup && UserDefaults.standard.bool(forKey: Pref.showPublicIP) {
                    divider
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Public IP").font(.callout).foregroundStyle(Theme.secondaryText)
                        HStack(spacing: 8) {
                            if let publicIP {
                                Text(publicIP).font(.title3.monospaced()).textSelection(.enabled)
                                Button("Hide") { self.publicIP = nil }.buttonStyle(.borderless)
                            } else {
                                Button(lookingUp ? "Looking up…" : "Look Up") { lookUp() }
                                    .disabled(lookingUp)
                                if lookupFailed {
                                    Text("Lookup failed").font(.caption).foregroundStyle(Theme.secondaryText)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 40)
                }
                Spacer(minLength: 16)
                divider
                Text("IP hidden until revealed.")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.leading, 28)
                    .help("IP addresses are never saved, logged or exported.")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 20)
        }
    }

    private var divider: some View {
        Rectangle().fill(Theme.border).frame(width: 1, height: 56)
    }

    private var kindSymbol: String {
        switch network.kind {
        case .wifi: "wifi"
        case .ethernet: "cable.connector.horizontal"
        case .cellular: "antenna.radiowaves.left.and.right"
        case .other: "network"
        case .offline: "wifi.slash"
        }
    }

    private func revealButton(_ binding: Binding<Bool>, what: String) -> some View {
        Button {
            binding.wrappedValue.toggle()
        } label: {
            Image(systemName: binding.wrappedValue ? "eye.slash" : "eye")
        }
        .buttonStyle(.borderless)
        .help(binding.wrappedValue ? "Hide \(what)" : "Show \(what)")
        .accessibilityLabel(binding.wrappedValue ? "Hide \(what)" : "Show \(what)")
    }

    private func lookUp() {
        lookingUp = true
        lookupFailed = false
        Task {
            let result = await PublicIPLookup.fetch()
            publicIP = result
            lookupFailed = result == nil
            lookingUp = false
        }
    }
}

#Preview("Wi-Fi") {
    NetworkDetailsView(network: Snapshot.mock.network!).padding().frame(width: 600)
}

#Preview("Offline") {
    NetworkDetailsView(network: NetworkStats(kind: .offline)).padding().frame(width: 600)
}
