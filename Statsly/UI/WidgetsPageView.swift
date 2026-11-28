import SwiftUI
import StatslyCore

/// "Widgets" page: a live preview of every widget Statsly offers. macOS only lets people place
/// widgets themselves (Edit Widgets › Statsly), so this page just shows what's there.
struct WidgetsPageView: View {
    let data: WidgetData
    @AppStorage(Pref.widgetRefresh) private var widgetRefresh = 60.0

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            intro
            section("Built-in", subtitle: "Overview, Temperatures and Battery & Power, each in several sizes.") {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(BuiltInWidget.allCases) { widget in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(widget.title).font(.headline)
                            HStack(alignment: .top, spacing: 20) {
                                ForEach(widget.sizes) { size in
                                    VStack(alignment: .leading, spacing: 6) {
                                        WidgetPreviewCard(.builtIn(widget), size: size, data: data)
                                        Text(size.title).font(.caption).foregroundStyle(Theme.secondaryText)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            ForEach(WidgetSize.allCases) { size in
                let templates = WidgetTemplates.all.filter { $0.size == size }
                if !templates.isEmpty {
                    section(size.title, subtitle: subtitle(size, count: templates.count)) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: size.previewSize.width), spacing: 20, alignment: .topLeading)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(templates) { template in
                                VStack(alignment: .leading, spacing: 6) {
                                    WidgetPreviewCard(.custom(template), size: size, data: data)
                                    Text(template.name).font(.callout.weight(.semibold))
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func subtitle(_ size: WidgetSize, count: Int) -> String {
        "\(count) \(size.title.lowercased()) widgets."
    }

    private var intro: some View {
        DashCard(padding: 20) {
            HStack(spacing: 16) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 56, height: 56)
                    .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Desktop widgets").font(.title2.weight(.bold))
                    Text("To add one: right-click your desktop › Edit Widgets… › search “Statsly”, then drag a widget onto the desktop. Previews below use your Mac's live readings.")
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    Text("Refresh").font(.caption).foregroundStyle(Theme.secondaryText)
                    Picker("", selection: $widgetRefresh) {
                        ForEach(Pref.widgetRefreshOptions, id: \.seconds) { Text($0.title).tag($0.seconds) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Live asks macOS to redraw on every reading (at least 5 s apart). macOS may still space updates out.")
                }
            }
        }
    }

    private func section(_ title: String, subtitle: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title2.weight(.bold))
                Text(subtitle).foregroundStyle(Theme.secondaryText)
            }
            DashCard(padding: 20) {
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct FlowRow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
