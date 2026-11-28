import AppKit
import SwiftUI
import StatslyCore

/// The always-visible menu bar item. Kept narrow: notch Macs hide overflowing items.
struct MenuBarLabel: View {
    let sampler: Sampler
    @AppStorage(SettingsKey.menuBarLabel) private var mode = SettingsDefaults.menuBarLabel
    @AppStorage(Pref.menuNetworkSpeed) private var networkSpeed = false

    var body: some View {
        if networkSpeed && mode != .stats && !sampler.menuBarStatsText.isEmpty {
            Image(nsImage: StatsLabelImage.image(for: sampler.menuBarStatsText))
                .accessibilityLabel(StatsLabelImage.spoken(sampler.menuBarStatsText))
        } else {
            modeLabel
        }
    }

    @ViewBuilder
    private var modeLabel: some View {
        switch mode {
        case .icon:
            Image(systemName: "gauge.with.dots.needle.33percent")
                .accessibilityLabel("Statsly")
        case .cpuPercent:
            // Reads only `menuBarCPUText`, which changes only when the shown value does.
            // One cached image redraws cheaper than an Image + Text stack.
            Image(nsImage: TextLabelImage.image(for: sampler.menuBarCPUText))
                .accessibilityLabel("CPU \(sampler.menuBarCPUText)")
        case .sparkline:
            Image(nsImage: SparklineImage.make(sampler.cpuTrend(SparklineImage.points)))
                .accessibilityLabel("CPU \(sampler.menuBarCPUText)")
        case .stats:
            Image(nsImage: StatsLabelImage.image(for: sampler.menuBarStatsText))
                .accessibilityLabel(StatsLabelImage.spoken(sampler.menuBarStatsText))
        }
    }
}

/// "cpu icon + 42%" drawn once per distinct string and cached (at most ~102 entries).
@MainActor
enum TextLabelImage {
    private static var cache: [String: NSImage] = [:]

    static func image(for text: String) -> NSImage {
        if let cached = cache[text] { return cached }
        let content = HStack(spacing: 2) {
            Image(systemName: "cpu")
            // Fixed width so the item doesn't jiggle between "9%" and "100%".
            Text(text)
                .monospacedDigit()
                .frame(width: 34, alignment: .leading)
        }
        .font(.system(size: 13))
        .foregroundStyle(.black)

        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: 50, height: 16))
        image.isTemplate = true
        cache[text] = image
        return image
    }
}

/// "Custom stats": icon + value pairs drawn as one template image, cached per distinct string.
/// Each value has a fixed width (its stat's widest text) so the item doesn't jiggle.
@MainActor
enum StatsLabelImage {
    private static var cache: [String: NSImage] = [:]

    /// "stat|value" or "stat|value|symbol" (symbol overrides the stat's icon).
    private static func items(_ text: String) -> [(MenuBarStat, String, String)] {
        text.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "|", maxSplits: 2).map(String.init)
            guard parts.count >= 2, let stat = MenuBarStat(rawValue: parts[0]) else { return nil }
            return (stat, parts[1], parts.count == 3 ? parts[2] : stat.symbol)
        }
    }

    static func spoken(_ text: String) -> String {
        items(text).map { "\($0.0.title) \($0.1)" }.joined(separator: ", ")
    }

    static func image(for text: String) -> NSImage {
        if let cached = cache[text] { return cached }
        if cache.count > 400 { cache.removeAll() }
        let items = items(text)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        let content = HStack(spacing: 7) {
            if items.isEmpty {
                Image(systemName: "gauge.with.dots.needle.33percent")
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 2) {
                    Image(systemName: item.2)
                        .font(.system(size: 11))
                    Text(item.1)
                        .monospacedDigit()
                        .frame(width: ((item.1.contains("↑") ? "↓999K ↑999K" : item.0.widthTemplate) as NSString)
                            .size(withAttributes: [.font: font]).width + 1, alignment: .leading)
                }
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.black)

        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage(size: NSSize(width: 40, height: 16))
        image.isTemplate = true
        cache[text] = image
        return image
    }
}

/// Menu bar labels only render Text and Image, so the sparkline is drawn to a template image.
@MainActor
enum SparklineImage {
    static let points = 30
    static let size = CGSize(width: 34, height: 16)

    static func make(_ values: [Double]) -> NSImage {
        let content = ZStack {
            SparklineShape(values: values, capacity: points, closed: true)
                .fill(.black.opacity(0.35))
            SparklineShape(values: values, capacity: points, closed: false)
                .stroke(.black, style: StrokeStyle(lineWidth: 1.25, lineJoin: .round))
        }
        .frame(width: size.width, height: size.height)

        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage(size: size)
        // Template images follow the menu bar's light/dark appearance.
        image.isTemplate = true
        return image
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

#Preview("Sparkline") {
    let values = (0..<30).map { 0.3 + 0.25 * sin(Double($0) / 3) }
    return Image(nsImage: SparklineImage.make(values))
        .padding()
}
