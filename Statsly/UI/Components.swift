import SwiftUI
import StatslyCore

/// Marks views that show `Snapshot.mock` instead of real sensor data.
struct SampleBadge: View {
    var body: some View {
        Text("Sample data")
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.orange.opacity(0.2), in: Capsule())
            .foregroundStyle(.orange)
    }
}

/// One label/value line. Renders nothing when the value is unavailable,
/// so missing sensors hide their row instead of showing a guess.
struct StatRow: View {
    let title: String
    let systemImage: String
    let value: String?

    var body: some View {
        if let value {
            HStack {
                Label(title, systemImage: systemImage)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(value)
                    .monospacedDigit()
            }
        }
    }
}

/// Dashboard tile. Renders nothing when the value is unavailable.
struct StatCard: View {
    let title: String
    let systemImage: String
    let value: String?
    var detail: String? = nil

    var body: some View {
        if let value {
            VStack(alignment: .leading, spacing: 6) {
                Label(title, systemImage: systemImage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.system(.title, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                // Always reserve the detail line so tiles in a grid row line up.
                Text(detail ?? " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(detail == nil)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }
}

#Preview("Components") {
    VStack(alignment: .leading, spacing: 12) {
        SampleBadge()
        StatRow(title: "CPU", systemImage: "cpu", value: "42%")
        StatRow(title: "Hidden", systemImage: "xmark", value: nil)
        StatCard(title: "CPU", systemImage: "cpu", value: "42%", detail: "4P + 6E cores")
    }
    .padding()
    .frame(width: 300)
}
