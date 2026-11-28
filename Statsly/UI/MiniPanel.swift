import SwiftUI
import StatslyCore

/// Small always-on-top panel with live stats, for watching numbers while working
/// (widgets only refresh every few minutes). Drag anywhere to move.
struct MiniPanel: View {
    let snapshot: Snapshot?
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        InstrumentPanel {
            VStack(spacing: 6) {
                if let snapshot {
                    CompactGaugeCluster(snapshot: snapshot, framed: false)
                    HStack(spacing: 12) {
                        if let watts = snapshot.power?.systemWatts {
                            Label(Format.watts(watts), systemImage: "bolt")
                        }
                        if let n = snapshot.network, let down = n.downloadBytesPerSecond, let up = n.uploadBytesPerSecond {
                            Label("↓\(Format.rate(bytesPerSecond: down)) ↑\(Format.rate(bytesPerSecond: up))", systemImage: "network")
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismissWindow(id: WindowID.mini)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .padding(6)
            .help("Close mini panel")
            .accessibilityLabel("Close mini panel")
        }
        .frame(width: 290)
    }
}

#Preview("Mini panel") {
    MiniPanel(snapshot: .mock).padding()
}

#Preview("Loading") {
    MiniPanel(snapshot: nil).padding()
}
