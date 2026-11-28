import SwiftUI
import StatslyCore

/// Plain-language hints. Statsly never acts on them itself.
struct SuggestionsView: View {
    let suggestions: [Suggestion]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                if suggestions.isEmpty {
                    Label("All good. Nothing needs your attention right now.", systemImage: "checkmark.seal")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(suggestions) { suggestion in
                        SuggestionRow(suggestion: suggestion)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        } label: {
            Text("Suggestions")
        }
    }
}

struct SuggestionRow: View {
    let suggestion: Suggestion
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: suggestion.severity.symbol)
                .foregroundStyle(suggestion.severity.color)
                .font(compact ? .body : .title3)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.title).font(compact ? .callout.weight(.semibold) : .headline)
                Text(suggestion.reason)
                    .font(compact ? .caption : .callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(compact ? 5 : nil)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

extension Suggestion.Severity {
    var symbol: String {
        switch self {
        case .info: "lightbulb"
        case .warning: "exclamationmark.triangle"
        case .critical: "exclamationmark.octagon"
        }
    }

    var color: Color {
        switch self {
        case .info: .blue
        case .warning: .orange
        case .critical: .red
        }
    }
}

/// Heaviest apps right now.
struct ProcessListView: View {
    let processes: [ProcessUsage]

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 5) {
                    GridRow {
                        Text("App")
                        Text("CPU").gridColumnAlignment(.trailing)
                        Text("Memory").gridColumnAlignment(.trailing)
                        Text("Power").gridColumnAlignment(.trailing)
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    Divider().gridCellUnsizedAxes(.horizontal)
                    ForEach(processes) { p in
                        GridRow {
                            HStack(spacing: 4) {
                                Text(p.name).lineLimit(1)
                                if p.processCount > 1 {
                                    Text("×\(p.processCount)").font(.caption2).foregroundStyle(.tertiary)
                                }
                            }
                            Text(Format.processCPU(p.cpu)).monospacedDigit()
                            Text(Format.bytes(p.memoryBytes)).monospacedDigit()
                            Text(p.watts.flatMap { $0 >= 0.05 ? Format.watts($0) : nil } ?? "–").monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
                Text("Apps owned by you. System processes run as root and can't be read without admin rights.")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        } label: {
            Text("Top apps")
        }
    }
}

#Preview("Suggestions") {
    var engine = InsightEngine()
    var s = Snapshot.hot
    s.battery?.health = 0.72
    s.timestamp = .distantPast
    _ = engine.evaluate(s)
    s.timestamp = Date.distantPast.addingTimeInterval(200)
    return SuggestionsView(suggestions: engine.evaluate(s)).padding().frame(width: 640)
}

#Preview("All good") {
    SuggestionsView(suggestions: []).padding().frame(width: 640)
}

#Preview("Top apps") {
    ProcessListView(processes: Snapshot.hot.processes + Snapshot.mock.processes).padding().frame(width: 640)
}
