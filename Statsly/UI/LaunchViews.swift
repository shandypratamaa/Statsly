import SwiftUI
import StatslyCore

/// App-wide launch state: which screen the dashboard window shows, and whether the menu bar
/// item has been added yet (it appears once the app is ready, after the window).
@MainActor
@Observable
final class LaunchState {
    enum Stage { case welcome, loading, ready }

    var stage: Stage
    var menuBarShown = false {
        didSet { if menuBarShown { MenuBarController.shared?.show() } }
    }

    init() {
        stage = UserDefaults.standard.bool(forKey: "skipWelcome") ? .loading : .welcome
        // Safety net: the menu bar item always shows up, even if the window never opens
        // or is closed during the welcome screen.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(6))
            self?.menuBarShown = true
        }
    }

    func finishLoading() {
        stage = .ready
        menuBarShown = true
    }
}

// MARK: - Background

/// Slow-moving glowing green ribbons. They drift on their own and lean toward the pointer.
private struct GlowBackground: View {
    var pointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        if reduceMotion {
            canvas(t: 0)
        } else {
            // 20 fps is smooth for slow drifting ribbons and halves the redraw cost.
            TimelineView(.animation(minimumInterval: 1.0 / 20)) { context in
                canvas(t: context.date.timeIntervalSinceReferenceDate)
            }
        }
    }

    private func canvas(t: Double) -> some View {
        let accent = Theme.accent, accent2 = Theme.accent2
        return Canvas { context, size in
            let w = size.width, h = size.height
            // Pointer pull: -1...1 from the centre.
            let px = pointer.map { ($0.x / max(w, 1) - 0.5) * 2 } ?? 0
            let py = pointer.map { ($0.y / max(h, 1) - 0.5) * 2 } ?? 0

            func ribbon(from start: CGPoint, c1: CGPoint, c2: CGPoint, to end: CGPoint, width: CGFloat, opacity: Double) {
                var path = Path()
                path.move(to: start)
                path.addCurve(to: end, control1: c1, control2: c2)
                // Cheap glow: a wider, fainter stroke instead of a per-frame blur filter.
                context.stroke(path, with: .color(accent.opacity(opacity * 0.12)), lineWidth: width * 6)
                context.stroke(path, with: .color(accent.opacity(opacity * 0.25)), lineWidth: width * 3)
                context.stroke(path, with: .linearGradient(
                    Gradient(colors: [accent.opacity(0), accent.opacity(opacity), accent2.opacity(opacity), accent2.opacity(0)]),
                    startPoint: start, endPoint: end), lineWidth: width)
            }

            let a = sin(t * 0.35), b = cos(t * 0.27), c = sin(t * 0.21 + 1)
            // Top-left sweep.
            ribbon(from: CGPoint(x: -0.05 * w, y: (0.42 + 0.04 * a) * h),
                   c1: CGPoint(x: (0.12 + 0.03 * px) * w, y: (0.12 + 0.05 * b + 0.04 * py) * h),
                   c2: CGPoint(x: (0.32 + 0.04 * px) * w, y: (-0.02 + 0.04 * a) * h),
                   to: CGPoint(x: 0.58 * w, y: -0.06 * h), width: 3, opacity: 0.9)
            ribbon(from: CGPoint(x: -0.05 * w, y: (0.55 + 0.05 * c) * h),
                   c1: CGPoint(x: (0.18 + 0.02 * px) * w, y: (0.2 + 0.06 * a) * h),
                   c2: CGPoint(x: 0.4 * w, y: (0.02 + 0.05 * b) * h),
                   to: CGPoint(x: 0.7 * w, y: -0.08 * h), width: 1.5, opacity: 0.45)
            // Bottom-right sweep.
            ribbon(from: CGPoint(x: 0.55 * w, y: 1.06 * h),
                   c1: CGPoint(x: (0.78 + 0.03 * px) * w, y: (0.98 + 0.03 * b) * h),
                   c2: CGPoint(x: (0.92 + 0.03 * px) * w, y: (0.86 + 0.05 * c + 0.03 * py) * h),
                   to: CGPoint(x: 1.05 * w, y: (0.62 + 0.05 * a) * h), width: 3, opacity: 0.85)
            ribbon(from: CGPoint(x: 0.45 * w, y: 1.08 * h),
                   c1: CGPoint(x: 0.72 * w, y: (1.02 + 0.04 * a) * h),
                   c2: CGPoint(x: 0.9 * w, y: (0.78 + 0.05 * b) * h),
                   to: CGPoint(x: 1.06 * w, y: (0.5 + 0.06 * c) * h), width: 1.5, opacity: 0.4)

            // Soft light that follows the pointer.
            if let pointer {
                context.fill(Path(ellipseIn: CGRect(x: pointer.x - 220, y: pointer.y - 220, width: 440, height: 440)),
                             with: .radialGradient(Gradient(colors: [accent.opacity(0.08), .clear]),
                                                   center: pointer, startRadius: 0, endRadius: 220))
            }
        }
        .background(
            RadialGradient(colors: [Theme.card, Theme.background],
                           center: .center, startRadius: 0, endRadius: 900))
        .drawingGroup()
    }
}

/// "© 2026 Shandy Putra Pratama" footer, on the launch screens and every dashboard page.
struct Credits: View {
    static let text = "© 2026 Shandy Putra Pratama"

    var body: some View {
        Text(Credits.text)
            .font(.footnote)
            .tracking(0.6)
            .foregroundStyle(Theme.tertiaryText)
    }
}

// MARK: - Welcome

struct WelcomeView: View {
    var onStart: () -> Void
    /// Screenshots: open with everything shown (and optionally the privacy card).
    var staticPreview = false
    var previewPrivacy = false
    /// Live readings for the 3D card (sampling already runs during the launch screens).
    var sampler: Sampler? = nil
    var hardware: HardwareStore? = nil

    @AppStorage("skipWelcome") private var skipWelcome = false
    @State private var pointer: CGPoint?
    @State private var showPrivacy = false
    @State private var appeared = false
    /// Valid temperature sensors on this Mac (differs by model); read once in the background.
    @State private var sensorCount: Int?

    var body: some View {
        ZStack {
            GlowBackground(pointer: pointer)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer(minLength: 40)
                HStack(spacing: 22) {
                    StatslyLogo(animated: true, lineWidth: 5)
                        .frame(width: 92, height: 92)
                    Text("STATSLY")
                        .font(.system(size: 48, weight: .heavy, design: .rounded))
                        .tracking(5)
                }
                .scaleEffect(appeared ? 1 : 0.92)
                .opacity(appeared ? 1 : 0)
                Text("Welcome to Statsly")
                    .font(.system(size: 56, weight: .bold, design: .rounded))
                    .padding(.top, 28)
                    .opacity(appeared ? 1 : 0)
                    .offset(y: appeared ? 0 : 12)
                Text("A clearer view of how your Mac is doing.")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.8))
                    .padding(.top, 12)
                    .opacity(appeared ? 1 : 0)
                Grid(horizontalSpacing: 20, verticalSpacing: 20) {
                    GridRow {
                        FeatureCard(kind: .gauges, delay: 0.10, appeared: appeared)
                        FeatureCard(kind: .sensors(count: sensorCount), delay: 0.18, appeared: appeared)
                        FeatureCard(kind: .fans, delay: 0.26, appeared: appeared)
                    }
                    GridRow {
                        FeatureCard(kind: .mac3D, delay: 0.34, appeared: appeared, sampler: sampler, hardware: hardware)
                        FeatureCard(kind: .replay, delay: 0.42, appeared: appeared)
                        FeatureCard(kind: .battery, delay: 0.50, appeared: appeared)
                    }
                }
                .padding(.top, 36)
                StartButton(action: onStart)
                    .padding(.top, 52)
                    .opacity(appeared ? 1 : 0)
                HStack(spacing: 22) {
                    Button("Privacy") { withAnimation(.spring(duration: 0.4)) { showPrivacy = true } }
                        .buttonStyle(.plain)
                        .underline()
                        .foregroundStyle(Theme.accent)
                    Toggle("Skip this next time", isOn: $skipWelcome)
                        .toggleStyle(.checkbox)
                        .foregroundStyle(Theme.secondaryText)
                }
                .font(.title3)
                .padding(.top, 22)
                Label("Your readings stay on this Mac.", systemImage: "info.circle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.top, 26)
                Spacer(minLength: 24)
                Credits().padding(.bottom, 22)
            }
            .padding(.horizontal, 40)
            .fitToWindow(design: CGSize(width: 1240, height: 980))
            .blur(radius: showPrivacy ? 8 : 0)
            if showPrivacy {
                PrivacySheet { withAnimation(.spring(duration: 0.35)) { showPrivacy = false } }
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(1)
            }
        }
        .foregroundStyle(.white)
        .environment(\.welcomeStatic, staticPreview)
        .onContinuousHover { phase in
            switch phase {
            case .active(let location): pointer = location
            case .ended: pointer = nil
            }
        }
        .task {
            guard !staticPreview else { sensorCount = 57; return }
            sensorCount = await Task.detached(priority: .utility) {
                SensorCatalog.group(AllSensorsReader().read()).map(\.sensors.count).reduce(0, +)
            }.value
        }
        .onAppear {
            if staticPreview {
                appeared = true
                showPrivacy = previewPrivacy
            } else {
                withAnimation(.spring(duration: 0.8)) { appeared = true }
            }
        }
    }
}

// MARK: - Feature cards

/// The three headline features, each with a small live preview. Hovering speeds the
/// preview up and reveals a one-line explanation; on the replay card the pointer scrubs.
private struct FeatureCard: View {
    enum Kind { case gauges, sensors(count: Int?), fans, mac3D, replay, battery }

    let kind: Kind
    let delay: Double
    let appeared: Bool
    var sampler: Sampler? = nil
    var hardware: HardwareStore? = nil
    @Environment(\.welcomeStatic) private var instant
    @State private var hovering = false
    @State private var scrub: CGFloat?

    private var title: String {
        switch kind {
        case .gauges: "Live speedometer gauges"
        case .sensors: "Every sensor inside"
        case .fans: "Fans at real speed"
        case .mac3D: "Your Mac in 3D"
        case .replay: "Record & replay sessions"
        case .battery: "Battery & charger insight"
        }
    }

    private var detail: String {
        switch kind {
        case .gauges: "CPU, GPU, memory, heat and battery, colour-coded as they move."
        case .sensors(let count):
            (count.map { $0 > 0 ? "\($0) temperature sensors on this Mac, " : "Temperature sensors on your Mac, " }
                ?? "Every temperature sensor on your Mac, ") + "read live. The number varies by model."
        case .fans: "MacBook Pro and other Macs with fans. MacBook Air is fanless, so it shows temperatures only."
        case .mac3D: "Live fans, heat and airflow. Switch to Playground to try other MacBooks."
        case .replay: "Record a game or export, then scrub through how your Mac handled it."
        case .battery: "Health, cycles, real charging watts, and which apps drain it."
        }
    }

    var body: some View {
        VStack(spacing: 10) {
            preview
                .frame(height: 74)
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .multilineTextAlignment(.center)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(height: 32, alignment: .top)
                .opacity(hovering ? 1 : 0.6)
        }
        .padding(.horizontal, 16)
        .frame(width: 290, height: 192)
        .background(.white.opacity(hovering ? 0.065 : 0.035), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20)
            .strokeBorder(hovering ? Theme.accent.opacity(0.7) : Theme.border, lineWidth: hovering ? 1.5 : 1))
        .shadow(color: Theme.accent.opacity(hovering ? 0.3 : 0), radius: 20)
        .scaleEffect(hovering ? 1.04 : 1)
        .offset(y: appeared ? (hovering ? -4 : 0) : 24)
        .opacity(appeared ? 1 : 0)
        .animation(instant ? nil : .spring(duration: 0.6).delay(appeared && !hovering ? delay : 0), value: appeared)
        .animation(.spring(duration: 0.3), value: hovering)
        .onHover { hovering = $0 }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var preview: some View {
        switch kind {
        case .gauges:
            MiniGauge(boost: hovering)
                .scaleEffect(0.78)
                .frame(width: 100, height: 74)
        case .sensors:
            SensorTiles(boost: hovering)
                .frame(width: 220, height: 66)
        case .fans:
            HStack(spacing: 14) {
                FanRotor(rpm: hovering ? 5_800 : 2_600, minRPM: 2_300, maxRPM: 6_500, blades: 11)
                    .frame(width: 70, height: 70)
                VStack(alignment: .leading, spacing: 2) {
                    Text(hovering ? "5,800 rpm" : "2,600 rpm")
                        .font(.system(size: 17, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("MacBook Pro")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        case .mac3D:
            Mini3DMac(sampler: sampler, hardware: hardware, hot: hovering)
                .frame(width: 258, height: 74)
        case .replay:
            MiniReplay(scrub: scrub)
                .frame(width: 230, height: 70)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): scrub = min(max(p.x / 230, 0), 1)
                    case .ended: scrub = nil
                    }
                }
        case .battery:
            MiniBattery(charging: hovering)
                .frame(width: 200, height: 70)
        }
    }
}

/// A grid of small heat tiles whose temperatures shimmer; hovering heats them up.
private struct SensorTiles: View {
    var boost: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 8, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let columns = Array(repeating: GridItem(.fixed(30), spacing: 4), count: 6)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<12, id: \.self) { i in
                    let base = 40 + Double((i * 37) % 23) + (boost ? 25 : 0)
                    let c = base + 4 * sin(t * (0.8 + Double(i % 5) * 0.3) + Double(i))
                    let color = GaugeColorScale.heat.color(at: (c - 30) / 80)
                    Text("\(Int(c))°")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 30, height: 31)
                        .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color.opacity(0.55)))
                }
            }
            .animation(.easeInOut(duration: 0.4), value: boost)
        }
    }
}

/// A small top-down cutaway. "Live" shows this Mac's real fans and temperatures;
/// "Playground" cycles through other MacBooks heating up and cooling down.
private struct Mini3DMac: View {
    var sampler: Sampler?
    var hardware: HardwareStore?
    var hot: Bool
    @State private var playground = false
    /// When the pointer arrived; heat and fan speed ramp up over `rampSeconds` from there.
    @State private var hoverStart: Date?
    @Environment(\.welcomeStatic) private var instant
    private let rampSeconds = 2.5

    var body: some View {
        HStack(spacing: 12) {
            TimelineView(.periodic(from: .now, by: hot || playground ? 0.2 : 2)) { context in
                let (snapshot, fans, chip) = scene(at: context.date)
                let _ = updateCaption(snapshot)
                // Drawn at twice the size, then scaled down, so strokes and text stay in proportion.
                MacCutawayView(snapshot: snapshot, fanCount: fans, chip: ChipBadge.parse(chip), compact: true)
                    .frame(width: 236, height: 148)
                    .scaleEffect(0.5)
                    .frame(width: 118, height: 74)
                    .id(fans)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    pill("Live", selected: !playground) { playground = false }
                    pill("Playground", selected: playground) { playground = true }
                }
                .background(.white.opacity(0.05), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.border))
                Text(caption)
                    .font(.caption2)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)
            }
        }
        .onChange(of: hot, initial: true) { _, isHot in hoverStart = isHot ? .now : nil }
    }

    @State private var caption = "Your Mac, live"

    /// "CPU 62°C · 3,400 rpm" from what the cutaway is drawing (so hover shows the rise).
    private func updateCaption(_ s: Snapshot) {
        var text = playground && !hot ? "Sample MacBooks" : "Your Mac, live"
        if let t = s.thermal?.cpuCelsius {
            text = "CPU \(Int(t))°C"
            if let fan = s.thermal?.fans.first { text += fan.rpm < 1 ? " · fans idle" : " · \(Int(fan.rpm).formatted()) rpm" }
        }
        if text != caption { Task { @MainActor in caption = text } }
    }

    /// 0 → 1 while hovered, eased.
    private func ramp(at date: Date) -> Double {
        if instant { return hot ? 1 : 0 }
        guard let start = hoverStart else { return 0 }
        let x = min(max(date.timeIntervalSince(start) / rampSeconds, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// Hover on the live Mac: CPU heads to 95 °C and fans to ~90% of their range.
    private func heated(_ real: Snapshot, by r: Double) -> Snapshot {
        guard r > 0, var thermal = real.thermal else { return real }
        var s = real
        let cpu = thermal.cpuCelsius ?? 50
        thermal.cpuCelsius = cpu + (max(95, cpu) - cpu) * r
        if let gpu = thermal.gpuCelsius { thermal.gpuCelsius = gpu + (max(88, gpu) - gpu) * r }
        thermal.fans = thermal.fans.map { fan in
            var f = fan
            let low: Double = fan.minRPM ?? 1_200
            let high: Double = max(fan.maxRPM ?? 6_000, low + 1)
            let target: Double = max(low + (high - low) * 0.9, fan.rpm)
            f.rpm = fan.rpm + (target - fan.rpm) * r
            return f
        }
        s.thermal = thermal
        return s
    }

    private func pill(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.snappy(duration: 0.2), action) }) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(selected ? Theme.accentDim : .clear, in: Capsule())
                .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Live: the real snapshot and fan layout. Playground: a model every 6 s, heat rising and falling.
    private func scene(at date: Date) -> (Snapshot, Int, String) {
        if !playground, !instant, let s = sampler?.latest {
            let report = hardware?.report
            let fans = FanLayout.fanCount(reported: s.thermal?.fans, model: report?.modelName, chipName: report?.chipName)
            return (heated(s, by: ramp(at: date)), fans, report?.chipName ?? "Mac")
        }
        let t = instant ? 2.0 : date.timeIntervalSinceReferenceDate
        let macs: [PlaygroundMac] = [.pro16M4Max, .pro14M4, .air15M4]
        var config = PlaygroundConfig()
        config.mac = playground ? macs[Int(t / 6) % macs.count] : .pro16M4Max
        let wave = (sin(t * .pi / 6) + 1) / 2
        let r = ramp(at: date)
        let heat = wave + (1 - wave) * r
        config.cpuCelsius = 48 + heat * 46
        config.gpuCelsius = config.cpuCelsius - 6
        config.cpuLoad = 0.2 + heat * 0.75
        config.fanRPM = config.mac.fans == 0 ? 0 : 1_800 + heat * 3_800
        return (config.apply(to: .mock), config.mac.fans, config.mac.chip)
    }
}

/// A battery that drains slowly, or fills with a fading bolt while hovered ("charging").
private struct MiniBattery: View {
    var charging: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let level = charging ? 0.55 + 0.4 * ((t / 3).truncatingRemainder(dividingBy: 1)) : 0.72 - 0.04 * sin(t * 0.5)
            let color = GaugeColorScale.charge.color(at: level)
            HStack(spacing: 16) {
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(0.7), lineWidth: 2.5)
                    RoundedRectangle(cornerRadius: 5)
                        .fill(color)
                        .padding(5)
                        .frame(width: 5 * 2 + (84 - 10) * level)
                    if charging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                            .opacity(0.4 + 0.6 * abs(sin(t * 2.5)))
                            .frame(width: 84)
                    }
                }
                .frame(width: 84, height: 42)
                .overlay(alignment: .trailing) {
                    RoundedRectangle(cornerRadius: 2).fill(.white.opacity(0.7)).frame(width: 4, height: 14).offset(x: 7)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.percent(level))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text(charging ? "Charging 38 W" : "Health 97%")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
    }
}

/// A small speedometer whose needle wanders, and climbs into the red on hover.
private struct MiniGauge: View {
    var boost: Bool
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let target = boost ? 0.82 + 0.08 * sin(t * 3) : 0.38 + 0.14 * sin(t * 0.9) + 0.05 * sin(t * 2.3)
            gauge(min(max(target, 0), 1))
        }
    }

    private func gauge(_ value: Double) -> some View {
        let stops = GaugeColorScale.heat.stops
        return ZStack {
            Circle()
                .trim(from: 0, to: 0.75)
                .stroke(.white.opacity(0.1), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: 0.75 * value)
                // Last stop wraps back to green so the rounded start cap (just below 0°) isn't red.
                .stroke(AngularGradient(stops: stops.map { .init(color: $0.color, location: $0.location * 0.75) }
                                            + [.init(color: stops.first?.color ?? .green, location: 1)],
                                        center: .center, angle: .zero),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(135))
                .shadow(color: GaugeColorScale.heat.color(at: value).opacity(0.6), radius: 6)
            Capsule()
                .fill(.white)
                .frame(width: 3, height: 34)
                .offset(y: -17)
                .rotationEffect(.degrees(-135 + 270 * value))
            Circle().fill(.white).frame(width: 9, height: 9)
            Text(Format.percent(value))
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .monospacedDigit()
                .offset(y: 30)
        }
        .frame(width: 96, height: 96)
    }
}

/// A tiny session chart: it draws itself in, then a playhead sweeps it (or follows the pointer).
private struct MiniReplay: View {
    var scrub: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    private static let values: [Double] = (0..<40).map { i in
        let x = Double(i)
        return 0.35 + 0.25 * sin(x / 5) + 0.12 * sin(x / 1.7) + (i > 18 && i < 26 ? 0.2 : 0)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let sweep = CGFloat((t / 4).truncatingRemainder(dividingBy: 1))
            chart(head: scrub ?? sweep)
        }
    }

    private func chart(head: CGFloat) -> some View {
        let accent = Theme.accent
        return Canvas { context, size in
            let values = Self.values
            func point(_ i: Int) -> CGPoint {
                CGPoint(x: size.width * CGFloat(i) / CGFloat(values.count - 1),
                        y: size.height * (1 - values[i]) * 0.85 + 4)
            }
            var line = Path()
            for i in values.indices { i == 0 ? line.move(to: point(i)) : line.addLine(to: point(i)) }
            var area = line
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.addLine(to: CGPoint(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(Gradient(colors: [accent.opacity(0.3), .clear]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            // Playhead with the value it's on.
            let x = head * size.width
            let i = min(max(Int((head * CGFloat(values.count - 1)).rounded()), 0), values.count - 1)
            var rule = Path()
            rule.move(to: CGPoint(x: x, y: 0))
            rule.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(rule, with: .color(.white.opacity(0.85)), lineWidth: 1.5)
            let p = CGPoint(x: x, y: point(i).y)
            context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.white))
        }
    }
}

// MARK: - Privacy

/// Privacy statement as a modal card on the same animated green background.
private struct PrivacySheet: View {
    var onClose: () -> Void

    private let points: [(String, String, String)] = [
        ("lock", "Stays on this Mac", "Readings are taken and stored only on this Mac. Nothing is uploaded."),
        ("eye.slash", "No tracking", "No analytics, accounts, ads or crash reporting."),
        ("network", "Almost no network", "Only update checks against GitHub (you choose whether they run automatically) and the optional public IP lookup you turn on yourself."),
        ("number", "Private details hidden", "Serial number and IP addresses stay hidden until you reveal them, and are left out of exports."),
        ("hand.raised", "Read-only", "Statsly reads and explains. It never changes, deletes or closes anything."),
    ]

    var body: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    StatslyLogo(animated: true, lineWidth: 3.5)
                        .frame(width: 50, height: 50)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Your privacy").font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("How Statsly handles your data").foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.title3.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close")
                }
                ForEach(points, id: \.1) { icon, title, detail in
                    HStack(alignment: .top, spacing: 16) {
                        Image(systemName: icon)
                            .font(.title2)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 44, height: 44)
                            .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.title3.weight(.semibold))
                            Text(detail)
                                .foregroundStyle(.white.opacity(0.75))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                Button(action: onClose) {
                    Text("Got it")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
                Text(Credits.text)
                    .font(.footnote)
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(maxWidth: .infinity)
            }
            .padding(34)
            .frame(width: 620)
            .background {
                GlowBackground(pointer: nil)
                    .clipShape(RoundedRectangle(cornerRadius: 26))
            }
            .overlay(RoundedRectangle(cornerRadius: 26).strokeBorder(Theme.accent.opacity(0.45)))
            .shadow(color: Theme.accent.opacity(0.25), radius: 40)
            .fitToWindow(design: CGSize(width: 700, height: 860))
        }
    }
}

private struct StartButton: View {
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }

    var body: some View {
        Button(action: action) {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion)) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                // Breathing glow plus a light sheen that sweeps across every few seconds.
                let breath = 0.5 + 0.5 * sin(t * 2.2)
                let sheen = CGFloat((t / 3.2).truncatingRemainder(dividingBy: 1)) * 1.8 - 0.4
                HStack(spacing: 12) {
                    Text("Get started")
                    Image(systemName: "arrow.right")
                        .offset(x: hovering ? 4 : 0)
                }
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(.black)
                .frame(width: 420, height: 70)
                .background(
                    LinearGradient(colors: [Theme.accent, Theme.accent2],
                                   startPoint: .leading, endPoint: .trailing),
                    in: Capsule())
                .overlay {
                    LinearGradient(colors: [.clear, .white.opacity(0.45), .clear],
                                   startPoint: UnitPoint(x: sheen - 0.15, y: 0), endPoint: UnitPoint(x: sheen + 0.15, y: 1))
                        .clipShape(Capsule())
                        .blendMode(.plusLighter)
                        .allowsHitTesting(false)
                }
                .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .background {
                    // Breathing glow: a fixed blur whose opacity changes (cheap to recomposite).
                    Capsule().fill(Theme.accent)
                        .blur(radius: 22)
                        .opacity((hovering ? 0.6 : 0.3) + 0.3 * breath)
                }
            }
            .scaleEffect(hovering ? 1.03 : 1)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .keyboardShortcut(.defaultAction)
        .onHover { hovering = $0 }
        .animation(.spring(duration: 0.3), value: hovering)
    }
}

private struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.spring(duration: 0.2), value: configuration.isPressed)
    }
}

// MARK: - Loading

/// Waits for real readiness (first CPU reading, hardware details) so the dashboard opens
/// complete, but never longer than `maxWait`. Progress reflects finished steps.
struct LoadingView: View {
    let sampler: Sampler
    let hardware: HardwareStore
    var onDone: () -> Void

    static let maxWait: TimeInterval = 3
    static let minShow: TimeInterval = 0.9

    @State private var started = Date.now
    @State private var finished = false

    private struct Step {
        let icon: String
        let text: String
        let done: Bool
    }

    private var steps: [Step] {
        [
            Step(icon: "sensor", text: "Connecting to your Mac's sensors", done: sampler.latest != nil),
            Step(icon: "cpu", text: "Measuring CPU and memory", done: sampler.latest?.cpu != nil),
            Step(icon: "info.circle", text: "Reading hardware details", done: hardware.report != nil),
            Step(icon: "laptopcomputer", text: "Preparing dashboard", done: false),
        ]
    }

    var body: some View {
        let steps = steps
        let doneCount = steps.filter(\.done).count
        let current = steps.first { !$0.done } ?? steps[steps.count - 1]
        ZStack {
            GlowBackground(pointer: nil)
                .opacity(0.45)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer()
                HStack(spacing: 18) {
                    StatslyLogo(animated: true, lineWidth: 4)
                        .frame(width: 66, height: 66)
                    Text("STATSLY")
                        .font(.system(size: 34, weight: .heavy, design: .rounded))
                        .tracking(4)
                }
                Text("Loading system readings…")
                    .font(.system(size: 48, weight: .bold, design: .rounded))
                    .padding(.top, 40)
                Text("Getting everything ready so the dashboard opens complete")
                    .font(.system(size: 22))
                    .foregroundStyle(.white.opacity(0.75))
                    .padding(.top, 12)
                ProgressBar(fraction: finished ? 1 : Double(doneCount) / Double(steps.count))
                    .frame(width: 480, height: 10)
                    .padding(.top, 44)
                HStack(spacing: 16) {
                    Image(systemName: current.icon)
                        .font(.system(size: 30, weight: .light))
                        .symbolEffect(.pulse, options: .repeating)
                    Text(finished ? "Ready" : current.text)
                        .font(.system(size: 24))
                        .contentTransition(.opacity)
                }
                .padding(.top, 40)
                .animation(.easeInOut(duration: 0.25), value: current.text)
                Label("Readings stay on this Mac.", systemImage: "info.circle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.top, 60)
                Spacer()
                Credits().padding(.bottom, 22)
            }
            .fitToWindow(design: CGSize(width: 1240, height: 980))
        }
        .foregroundStyle(.white)
        .task {
            started = .now
            hardware.loadIfNeeded()
            // Check readiness every 100 ms until ready or out of time.
            while !Task.isCancelled {
                let elapsed = Date.now.timeIntervalSince(started)
                let ready = sampler.latest?.cpu != nil && hardware.report != nil
                if (ready && elapsed >= Self.minShow) || elapsed >= Self.maxWait { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            withAnimation(.easeOut(duration: 0.25)) { finished = true }
            try? await Task.sleep(for: .milliseconds(250))
            onDone()
        }
    }
}

private struct ProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(.white.opacity(0.1))
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(Theme.accent)
                        .frame(width: max(geo.size.height, geo.size.width * max(fraction, 0.06)))
                        .shadow(color: Theme.accent.opacity(0.6), radius: 8)
                        .animation(.easeOut(duration: 0.4), value: fraction)
                }
        }
    }
}

extension EnvironmentValues {
    /// Screenshots: skip entrance animations on the welcome screen.
    @Entry var welcomeStatic = false
}

extension View {
    /// Lays the view out at its design size and scales it down uniformly to fit smaller
    /// windows (never up), centred. Keeps the launch screens whole at any window size.
    func fitToWindow(design: CGSize) -> some View {
        GeometryReader { geo in
            let scale = min(1, geo.size.width / design.width, geo.size.height / design.height)
            self
                .frame(width: design.width, height: max(design.height, geo.size.height / max(scale, 0.01)))
                .scaleEffect(scale)
                .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}
