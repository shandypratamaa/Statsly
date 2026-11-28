import SwiftUI
import StatslyCore

/// Per-core load bars, grouped into performance and efficiency clusters.
/// Flat 2D view; the 3D chip view (M1b) builds on the same data.
struct CoreGridView: View {
    let cpu: CPUStats

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            group("Performance", cpu.performanceCores)
            group("Efficiency", cpu.efficiencyCores)
            group("Cores", cpu.cores.filter { $0.kind == .unknown })
        }
    }

    @ViewBuilder
    private func group(_ title: String, _ cores: [CoreLoad]) -> some View {
        if !cores.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(cores) { core in
                        CoreBar(load: core.load)
                            .accessibilityLabel("\(title) core \(core.index): \(Format.percent(core.load))")
                    }
                }
                Text("\(title) · \(Format.percent(CPULoad.total(cores.map(\.load))))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct CoreBar: View {
    let load: Double
    private let height: CGFloat = 64

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 3)
                .fill(.quaternary)
            RoundedRectangle(cornerRadius: 3)
                .fill(Color(load: load))
                .frame(height: max(2, height * min(max(load, 0), 1)))
        }
        .frame(width: 14, height: height)
    }
}

#Preview("M4 (4P + 6E)") {
    CoreGridView(cpu: Snapshot.mock.cpu!).padding()
}

#Preview("Hot") {
    CoreGridView(cpu: Snapshot.hot.cpu!).padding()
}

#Preview("Unknown topology") {
    let cores = (0..<8).map { CoreLoad(index: $0, kind: .unknown, load: Double($0) / 8) }
    return CoreGridView(cpu: CPUStats(totalLoad: 0.44, cores: cores)).padding()
}
