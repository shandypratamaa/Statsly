import AppKit
import SwiftUI
import StatslyCore

// iStat Menus-style menu bar: up to 8 items, each one reading in its own style, or all of them
// merged into one item (Settings › Menu Bar). Menu bar labels only render Text and Image, so
// every item is drawn to an image, and only redrawn when what it shows changes.

/// What the menu bar items show right now, keyed by item id.
struct MenuBarState: Equatable {
    static let historyPoints = 30
    var readings: [String: MenuBarReading] = [:]
    /// 0…1 values, oldest first, for graph-style items.
    var history: [String: [Double]] = [:]
}

extension MenuBarLayout {
    /// The saved layout; first time, converted from the older "Menu bar shows" settings.
    nonisolated static var current: MenuBarLayout {
        let d = UserDefaults.standard
        if let saved = decode(d.string(forKey: Pref.menuBarLayout)) { return saved }
        return migrated(mode: d.string(forKey: SettingsKey.menuBarLabel),
                        stats: d.string(forKey: SettingsKey.menuBarStats).map(MenuBarStat.decode) ?? MenuBarStat.defaultSelection,
                        networkSpeed: d.bool(forKey: Pref.menuNetworkSpeed),
                        networkFormat: d.string(forKey: Pref.menuNetworkFormat))
    }

    /// Something in the menu bar changes with the readings (not only the Statsly icon).
    nonisolated var isLive: Bool { visibleItems.contains { $0.module != .statsly } }

    /// Items per menu bar slot: one each, or all of them in slot 0 when combined.
    func slots() -> [[MenuBarItemConfig]] {
        combined ? [visibleItems] : visibleItems.map { [$0] }
    }
}

// MARK: - Drawing

/// One item as SwiftUI (also used for the settings preview).
struct MenuBarItemView: View {
    let item: MenuBarItemConfig
    let reading: MenuBarReading?
    var history: [Double] = []
    /// Template drawing uses black (the menu bar recolours it); the preview uses the real colour.
    var ink: Color = .black

    private static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    private var valueWidth: CGFloat {
        (item.module.widthTemplate(network: item.network) as NSString).size(withAttributes: [.font: Self.valueFont]).width + 1
    }

    /// Green → yellow → red by level (reversed for battery), when "colour by level" is on.
    private var levelColor: Color {
        guard item.colored, let f = reading?.fraction else { return ink }
        return GaugeColorScale.heat.color(at: reading?.highIsGood == true ? 1 - f : f)
    }

    var body: some View {
        Group {
            switch item.style {
            case .icon:
                Image(systemName: item.module.symbol).font(.system(size: 14))
            case .value:
                valueText
            case .iconValue:
                HStack(spacing: 3) {
                    Image(systemName: item.module.symbol).font(.system(size: 11))
                    valueText
                }
            case .twoLine:
                VStack(alignment: .leading, spacing: -2) {
                    Text(item.module.shortLabel).font(.system(size: 7.5, weight: .bold)).opacity(0.75)
                    Text(reading?.text ?? "–").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(levelColor)
                        .frame(width: max(valueWidth - 6, 22), alignment: .leading)
                }
            case .bar:
                HStack(spacing: 3) {
                    Image(systemName: item.module.symbol).font(.system(size: 10))
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 1.5).strokeBorder(ink.opacity(0.5), lineWidth: 1)
                        RoundedRectangle(cornerRadius: 1.5).fill(levelColor)
                            .frame(height: 14 * (reading?.fraction ?? 0))
                    }
                    .frame(width: 6, height: 14)
                    if item.showValue { valueText }
                }
            case .graph:
                HStack(spacing: 3) {
                    ZStack {
                        SparklineShape(values: history, capacity: MenuBarState.historyPoints, closed: true)
                            .fill(levelColor.opacity(0.35))
                        SparklineShape(values: history, capacity: MenuBarState.historyPoints, closed: false)
                            .stroke(levelColor, style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
                    }
                    .frame(width: 30, height: 14)
                    if item.showValue { valueText }
                }
            case .ring:
                HStack(spacing: 3) {
                    ZStack {
                        Circle().stroke(ink.opacity(0.3), lineWidth: 2.5)
                        Circle().trim(from: 0, to: reading?.fraction ?? 0)
                            .stroke(levelColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 13, height: 13)
                    if item.showValue { valueText }
                }
            }
        }
        .foregroundStyle(ink)
        .frame(height: 18)
    }

    private var valueText: some View {
        Text(reading?.text ?? "–")
            .font(.system(size: 12))
            .monospacedDigit()
            .foregroundStyle(levelColor)
            // Fixed width so the item doesn't jiggle between "9%" and "100%".
            .frame(width: valueWidth, alignment: .leading)
    }
}

/// Draws one menu bar slot to an image, cached per distinct content.
@MainActor
enum MenuBarImage {
    private static var cache: [Int: NSImage] = [:]

    static func make(_ items: [MenuBarItemConfig], state: MenuBarState) -> NSImage {
        var hasher = Hasher()
        for item in items {
            hasher.combine(item)
            hasher.combine(state.readings[item.id]?.text)
            hasher.combine(state.readings[item.id].map { Int(($0.fraction ?? 0) * 40) })
            if item.style == .graph { hasher.combine(state.history[item.id]?.map { Int($0 * 30) }) }
        }
        let key = hasher.finalize()
        if let cached = cache[key] { return cached }
        if cache.count > 300 { cache.removeAll() }

        let content = HStack(spacing: 8) {
            ForEach(items) { item in
                MenuBarItemView(item: item, reading: state.readings[item.id], history: state.history[item.id] ?? [])
            }
        }
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: 22, height: 16))
        // Template images follow the menu bar's light/dark appearance. Colour-by-level items
        // keep their colours, so the image can't be a template then.
        image.isTemplate = !items.contains { $0.colored && $0.style != .icon }
        cache[key] = image
        return image
    }
}

/// The label of menu bar slot `index`.
struct MenuBarSlotLabel: View {
    let sampler: Sampler
    let index: Int
    let layout: MenuBarLayout

    var body: some View {
        let slots = layout.slots()
        if slots.indices.contains(index) {
            let items = slots[index]
            Image(nsImage: MenuBarImage.make(items, state: sampler.menuBar))
                .accessibilityLabel(items.map { item in
                    "\(item.module.title) \(sampler.menuBar.readings[item.id]?.text ?? "")"
                }.joined(separator: ", "))
        }
    }
}

/// Values 0...1, newest on the right. Fewer values than `capacity` grow in from the right.
nonisolated struct SparklineShape: Shape {
    let values: [Double]
    let capacity: Int
    let closed: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard values.count > 1, capacity > 1 else { return path }
        let step = rect.width / CGFloat(capacity - 1)
        let offset = capacity - values.count

        func point(_ i: Int) -> CGPoint {
            let v = min(max(values[i], 0), 1)
            return CGPoint(x: CGFloat(offset + i) * step, y: rect.maxY - CGFloat(v) * rect.height)
        }

        path.move(to: point(0))
        for i in 1..<values.count { path.addLine(to: point(i)) }
        if closed {
            path.addLine(to: CGPoint(x: point(values.count - 1).x, y: rect.maxY))
            path.addLine(to: CGPoint(x: point(0).x, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
