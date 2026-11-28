import SwiftUI
import StatslyCore

/// Playground mode: the dashboard shows values set in Settings › Playground instead of this
/// Mac's readings. Real monitoring keeps running underneath (menu bar, widgets, recordings and
/// history stay real). Never saved: Playground is off at every launch.
@MainActor
@Observable
final class PlaygroundStore {
    var enabled = false
    var config = PlaygroundConfig()

    /// The snapshot and history the dashboard should show.
    func apply(_ snapshot: Snapshot?, history: [Snapshot]) -> (Snapshot?, [Snapshot]) {
        guard enabled else { return (snapshot, history) }
        func wobble(_ s: Snapshot) -> Double { (s.timestamp.timeIntervalSinceReferenceDate / 9).truncatingRemainder(dividingBy: 1) }
        return (snapshot.map { config.apply(to: $0, wobble: wobble($0)) },
                history.map { config.apply(to: $0, wobble: wobble($0)) })
    }

    func hardware(_ real: HardwareReport?) -> HardwareReport? {
        enabled ? config.hardware(base: real) : real
    }
}

extension EnvironmentValues {
    /// nil in previews and screenshots.
    @Entry var playground: PlaygroundStore? = nil
}

/// Shown at the top of every dashboard page while Playground is on.
struct PlaygroundBanner: View {
    let store: PlaygroundStore

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.title2)
                .foregroundStyle(.black)
                .frame(width: 42, height: 42)
                .background(GaugeColorScale.yellow, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("Playground mode · sample data").font(.headline)
                Text("You’re seeing a simulated \(store.config.mac.title). Battery, storage and widgets still show your real Mac, which keeps being monitored in the background.")
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Button {
                withAnimation(.snappy) { store.enabled = false }
            } label: {
                Label("Turn off Playground", systemImage: "xmark.circle.fill")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .tint(GaugeColorScale.yellow)
            .foregroundStyle(.black)
            .controlSize(.large)
        }
        .padding(16)
        .background(GaugeColorScale.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(GaugeColorScale.yellow.opacity(0.6), lineWidth: 1.5))
    }
}
