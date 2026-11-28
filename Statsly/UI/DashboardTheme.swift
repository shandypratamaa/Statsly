import SwiftUI
import StatslyCore

/// Dark dashboard look: tinted surfaces, an accent colour, thin borders. The colours come from
/// the theme picked in Settings › Appearance; gauges and the 3D Mac use fixed colours instead.
enum Theme {
    /// Set at launch and whenever the theme changes (the window is rebuilt right after).
    static var palette = AppTheme.stored.palette

    static func apply(_ theme: AppTheme) {
        if palette != theme.palette { palette = theme.palette }
    }

    static var background: Color { palette.background }
    static var sidebar: Color { palette.sidebar }
    static var card: Color { palette.card }
    static let border = Color.white.opacity(0.07)
    static var accent: Color { palette.accent }
    static var accentDim: Color { palette.accent.opacity(0.18) }
    /// Second colour for gradients and animated backgrounds.
    static var accent2: Color { palette.accent2 }
    static let secondaryText = Color.white.opacity(0.6)
    static let tertiaryText = Color.white.opacity(0.4)
    /// Statsly mint. Gauges and the 3D Mac keep it whatever the theme.
    static let brand = Color(red: 0.18, green: 0.90, blue: 0.65)
}

/// Colour themes (Settings › Appearance).
enum AppTheme: String, CaseIterable, Identifiable {
    case statsly, ocean, forest, sunset, mountain, rain, sunny

    var id: String { rawValue }
    var title: String { self == .statsly ? "Statsly" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .statsly: "waveform.path.ecg"
        case .ocean: "water.waves"
        case .forest: "tree"
        case .sunset: "sun.horizon"
        case .mountain: "mountain.2"
        case .rain: "cloud.rain"
        case .sunny: "sun.max"
        }
    }

    static var stored: AppTheme {
        UserDefaults.standard.string(forKey: Pref.theme).flatMap(AppTheme.init(rawValue:)) ?? .statsly
    }

    struct Palette: Equatable {
        typealias RGB = (Double, Double, Double)
        let accentRGB: [Double]
        let accent2RGB: [Double]
        let baseRGB: [Double]

        init(accent: RGB, accent2: RGB, base: RGB) {
            accentRGB = [accent.0, accent.1, accent.2]
            accent2RGB = [accent2.0, accent2.1, accent2.2]
            baseRGB = [base.0, base.1, base.2]
        }

        private func color(_ c: [Double], scale: Double = 1, lift: Double = 0) -> Color {
            Color(red: c[0] * scale + lift, green: c[1] * scale + lift, blue: c[2] * scale + lift)
        }

        var accent: Color { color(accentRGB) }
        var accent2: Color { color(accent2RGB) }
        var background: Color { color(baseRGB) }
        var sidebar: Color { color(baseRGB, scale: 0.75) }
        var card: Color { color(baseRGB, scale: 1.25, lift: 0.006) }
    }

    var palette: Palette {
        switch self {
        case .statsly: Palette(accent: (0.18, 0.90, 0.65), accent2: (0.30, 0.80, 0.95), base: (0.055, 0.075, 0.11))
        case .ocean: Palette(accent: (0.22, 0.68, 1.00), accent2: (0.30, 0.95, 0.92), base: (0.035, 0.07, 0.125))
        case .forest: Palette(accent: (0.46, 0.84, 0.36), accent2: (0.86, 0.76, 0.36), base: (0.04, 0.08, 0.06))
        case .sunset: Palette(accent: (1.00, 0.52, 0.36), accent2: (0.96, 0.36, 0.66), base: (0.10, 0.055, 0.085))
        case .mountain: Palette(accent: (0.60, 0.68, 1.00), accent2: (0.86, 0.90, 0.98), base: (0.06, 0.07, 0.105))
        case .rain: Palette(accent: (0.52, 0.74, 0.92), accent2: (0.66, 0.60, 0.96), base: (0.05, 0.065, 0.095))
        case .sunny: Palette(accent: (1.00, 0.80, 0.26), accent2: (1.00, 0.55, 0.22), base: (0.09, 0.08, 0.05))
        }
    }
}

/// Rounded dark card used for every dashboard section.
struct DashCard<Content: View>: View {
    var padding: CGFloat = 18
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border))
    }
}

/// Small line chart that scales to its own min/max. Values oldest first.
struct MiniSparkline: View {
    let values: [Double]

    var body: some View {
        let lo = values.min() ?? 0
        let hi = values.max() ?? 1
        let span = max(hi - lo, max(abs(hi) * 0.05, 0.0001))
        // Keep flat lines in the middle instead of glued to the bottom.
        let normalized = values.map { 0.15 + 0.7 * ($0 - lo) / span }
        ZStack {
            SparklineShape(values: normalized, capacity: max(values.count, 2), closed: true)
                .fill(LinearGradient(colors: [Theme.accent.opacity(0.25), Theme.accent.opacity(0)],
                                     startPoint: .top, endPoint: .bottom))
            SparklineShape(values: normalized, capacity: max(values.count, 2), closed: false)
                .stroke(Theme.accent, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Stat card: icon, title, big value, then a sparkline or a progress bar.
struct DashStat: View {
    let title: String
    let systemImage: String
    let value: String
    var trend: [Double] = []
    /// 0...1; shows a bar with percentage instead of a sparkline.
    var progress: Double? = nil
    /// Icon that reacts to the reading (replaces `systemImage`).
    var liveIcon: LiveIcon.Kind? = nil
    /// Small warning capsule under the value ("Pressure warning").
    var badge: (text: String, color: Color)? = nil

    var body: some View {
        DashCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    if let liveIcon {
                        LiveIcon(kind: liveIcon, size: 22).frame(width: 30)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(width: 30)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.callout)
                            .foregroundStyle(Theme.secondaryText)
                        Text(value)
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText())
                        if let badge {
                            Label(badge.text, systemImage: "exclamationmark.triangle")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(badge.color)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(badge.color.opacity(0.12), in: Capsule())
                                .overlay(Capsule().strokeBorder(badge.color.opacity(0.5)))
                                .padding(.top, 4)
                        }
                    }
                }
                Group {
                    if let progress {
                        HStack(spacing: 10) {
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.1))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(Theme.accent)
                                            .frame(width: max(6, geo.size.width * min(max(progress, 0), 1)))
                                    }
                            }
                            .frame(height: 8)
                            Text(Format.percent(progress))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                        }
                    } else if trend.count >= 2 {
                        MiniSparkline(values: trend)
                    } else {
                        Color.clear
                    }
                }
                .frame(height: 26)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rounded status capsule ("LIVE", "Temperature normal").
struct StatusPill: View {
    let text: String
    var systemImage: String? = nil
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 6) {
            if let systemImage {
                Image(systemName: systemImage)
            } else {
                Circle().fill(color).frame(width: 7, height: 7)
            }
            Text(text)
        }
        .font(.callout.weight(.semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.5)))
    }
}

#Preview("Stat cards") {
    HStack {
        DashStat(title: "CPU", systemImage: "cpu", value: "21%", trend: (0..<40).map { 0.2 + 0.1 * sin(Double($0) / 3) })
        DashStat(title: "Storage", systemImage: "internaldrive", value: "161.9 GB free", progress: 0.68)
    }
    .padding()
    .frame(width: 640)
    .background(Theme.background)
    .environment(\.colorScheme, .dark)
}
