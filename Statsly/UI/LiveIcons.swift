import SwiftUI
import StatslyCore

/// Icons that reflect the reading they sit next to: color follows the same scale as the dials,
/// shapes change with the value, and a few move (the fan spins with its RPM, the battery
/// fades while charging). Hovering lifts the icon slightly.
///
/// Self-cost: only the fan animates continuously, and only while it is spinning
/// (Apple silicon laptops usually keep it at 0 rpm). Everything else changes on new readings.
struct LiveIcon: View {
    enum Kind: Equatable {
        case cpu(load: Double)
        case gpu(load: Double)
        case memory(pressure: MemoryPressure)
        case swap(bytes: UInt64)
        case storage(usedFraction: Double)
        case thermometer(celsius: Double)
        case fan(rpm: Double, maxRPM: Double)
        case battery(level: Double, charging: Bool)
    }

    let kind: Kind
    var size: CGFloat = 22

    @State private var hovering = false

    var body: some View {
        content
            .font(.system(size: size, weight: .regular))
            .frame(width: size * 1.4, height: size * 1.4)
            .scaleEffect(hovering ? 1.12 : 1)
            .animation(.spring(duration: 0.25), value: hovering)
            .onHover { hovering = $0 }
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .cpu(let load):
            Image(systemName: load >= 0.7 ? "cpu.fill" : "cpu")
                .foregroundStyle(GaugeColorScale.heat.color(at: load))
                .symbolEffect(.bounce, value: load >= 0.7)
        case .gpu(let load):
            Image(systemName: "rectangle.3.group")
                .foregroundStyle(GaugeColorScale.heat.color(at: load))
        case .memory(let pressure):
            Image(systemName: "memorychip")
                .foregroundStyle(pressureColor(pressure))
                .symbolEffect(.bounce, value: pressure)
        case .swap(let bytes):
            Image(systemName: "arrow.left.arrow.right")
                .foregroundStyle(bytes > 4_000_000_000 ? GaugeColorScale.orange
                                 : (bytes > 1_000_000_000 ? GaugeColorScale.yellow : .white.opacity(0.85)))
                // Bounces when swap grows by another gigabyte.
                .symbolEffect(.bounce, value: bytes / 1_000_000_000)
        case .storage(let used):
            Image(systemName: used >= 0.9 ? "externaldrive.fill.badge.exclamationmark" : "internaldrive")
                .foregroundStyle(used >= 0.9 ? GaugeColorScale.red : (used >= 0.8 ? GaugeColorScale.yellow : .white.opacity(0.85)))
        case .thermometer(let celsius):
            let fraction = (celsius - 30) / 80
            Image(systemName: celsius >= 80 ? "thermometer.high" : (celsius >= 50 ? "thermometer.medium" : "thermometer.low"))
                .foregroundStyle(GaugeColorScale.heat.color(at: fraction))
        case .fan(let rpm, let maxRPM):
            SpinningFan(rpm: rpm, maxRPM: maxRPM)
        case .battery(let level, let charging):
            Image(systemName: batterySymbol(level: level, charging: charging))
                .foregroundStyle(GaugeColorScale.charge.color(at: level))
                .symbolEffect(.pulse, options: .repeating, isActive: charging)
        }
    }

    private func pressureColor(_ p: MemoryPressure) -> Color {
        switch p {
        case .normal: .white.opacity(0.85)
        case .warning: GaugeColorScale.yellow
        case .critical: GaugeColorScale.red
        }
    }

    private func batterySymbol(level: Double, charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        return switch level {
        case ..<0.13: "battery.0percent"
        case ..<0.38: "battery.25percent"
        case ..<0.63: "battery.50percent"
        case ..<0.88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

/// Fan icon that turns at a speed following the real RPM (slowed down so it stays readable).
/// Still at 0 rpm; no redraws then.
private struct SpinningFan: View {
    let rpm: Double
    let maxRPM: Double
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }
    @State private var phase = SpinPhase()
    @State private var steady = SteadyRPM()

    var body: some View {
        let rpm = steady.filter(self.rpm)
        let fraction = min(max(rpm / max(maxRPM, 1), 0), 1)
        let spinning = rpm >= 1 && !reduceMotion
        // 0.4 turns/s at the slowest, 2 turns/s at full speed (the icon has few blades).
        let degreesPerSecond = (0.4 + 1.6 * fraction) * 360
        let icon = Image(systemName: "fan")
            .foregroundStyle(rpm < 1 ? .white.opacity(0.85) : GaugeColorScale.heat.color(at: fraction))
        if spinning {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                icon.rotationEffect(.degrees(phase.angle(at: context.date, degreesPerSecond: degreesPerSecond)))
            }
        } else {
            icon
        }
    }
}

#Preview("Live icons") {
    HStack(spacing: 18) {
        LiveIcon(kind: .cpu(load: 0.85))
        LiveIcon(kind: .gpu(load: 0.2))
        LiveIcon(kind: .memory(pressure: .warning))
        LiveIcon(kind: .swap(bytes: 6_800_000_000))
        LiveIcon(kind: .storage(usedFraction: 0.65))
        LiveIcon(kind: .thermometer(celsius: 57))
        LiveIcon(kind: .fan(rpm: 2400, maxRPM: 5900))
        LiveIcon(kind: .battery(level: 0.87, charging: true))
    }
    .padding()
    .background(Theme.background)
}

/// Rotation that stays continuous when the speed changes: the angle is integrated frame by frame
/// and the speed eases toward the new target, instead of `time × speed` (which jumps whenever
/// a new RPM reading arrives). Plain class on purpose: updating it must not trigger a redraw.
final class SpinPhase {
    private var degrees = 0.0
    private var speed: Double?
    private var last: Date?

    /// Advances to `date` and returns the angle in degrees.
    func angle(at date: Date, degreesPerSecond target: Double) -> Double {
        let dt = last.map { min(max(date.timeIntervalSince($0), 0), 0.1) } ?? 0
        last = date
        let current = speed ?? target
        // Reach the new speed in roughly half a second, like a real fan spinning up.
        let eased = current + (target - current) * min(dt * 4, 1)
        speed = eased
        degrees = (degrees + eased * dt).truncatingRemainder(dividingBy: 360)
        return degrees
    }
}

/// How fast to draw a fan: spread over the fan's own min–max range so a change in RPM is
/// visible, and capped so the blades never move close to a full gap per frame (which makes
/// them look stopped or backwards).
enum FanSpeed {
    static func fraction(rpm: Double, minRPM: Double, maxRPM: Double) -> Double {
        let lo = max(min(minRPM, maxRPM - 1), 0)
        return min(max((rpm - lo) / max(maxRPM - lo, 1), 0), 1)
    }

    /// Turns per second for the drawing: 0.7 at the minimum, 2.2 flat out (under half a blade gap
    /// per frame even on a 60 Hz display).
    static func turnsPerSecond(rpm: Double, minRPM: Double, maxRPM: Double) -> Double {
        0.7 + 1.5 * fraction(rpm: rpm, minRPM: minRPM, maxRPM: maxRPM)
    }
}
