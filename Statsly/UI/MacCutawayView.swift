import SwiftUI
import StatslyCore

/// Parts of the cutaway that can be clicked for details.
enum MacComponent: Hashable, Identifiable {
    case fan(Int), soc, memory, battery, ssd

    var id: String {
        switch self {
        case .fan(let i): "fan\(i)"
        case .soc: "soc"
        case .memory: "memory"
        case .battery: "battery"
        case .ssd: "ssd"
        }
    }
}

/// A 2.5D cutaway of the MacBook, drawn in perspective and driven by live readings:
/// CPU cores take the colour of their load, fans spin at their real speed, battery cells fill
/// to the charge level, the heat pipes warm with the CPU, memory fills with usage.
///
/// Three layouts, picked by the Mac's fan count:
/// - 2 fans (14"/16" MacBook Pro with Pro or Max): fans in both top corners, symmetrical.
/// - 1 fan (base MacBook Pro): one fan in its casing on the left.
/// - 0 fans (MacBook Air): no fan; a heat spreader over the chip.
struct MacCutawayView: View {
    let snapshot: Snapshot
    let fanCount: Int
    let chip: ChipBadge
    var unit: TemperatureUnit = .celsius
    var storageUsed: UInt64?
    var storageTotal: UInt64?
    /// The clicked part and where it is in this view (for anchoring a popover to it).
    var onSelect: (MacComponent, CGRect) -> Void = { _, _ in }
    /// Small previews (welcome screen): no labels, no label button, nothing clickable.
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    @State private var hovered: MacComponent?
    /// Airflow progress per fan, advanced frame by frame (in path lengths, ×360) so a new rpm
    /// reading eases the speed instead of making every streak jump.
    @State private var flow = [SpinPhase(), SpinPhase()]
    @State private var steady = [SteadyRPM(), SteadyRPM()]
    /// Settings: the component labels and their pointer lines.
    @AppStorage("cutawayLabels") private var showLabels = true

    private var fans: [Fan] { Array((snapshot.thermal?.fans ?? []).prefix(fanCount)) }
    private var spinning: Bool { !(systemReduceMotion || animationsPaused) && fans.contains { $0.rpm >= 1 } }
    private var layout: Layout { Layout(fanCount: fanCount) }

    var body: some View {
        GeometryReader { geo in
            let plane = Plane(size: geo.size, margin: compact ? 24 : 70)
            ZStack {
                // Static parts: redrawn only when readings change.
                Canvas { ctx, _ in draw(in: &ctx, plane: plane) }
                // Fans: the same rotor as the Temperatures page (smooth spin, motion blur).
                ForEach(Array(layout.fans.enumerated()), id: \.offset) { i, center in
                    let fan = i < fans.count ? fans[i] : nil
                    let size = layout.fanRadius * plane.width * 2.08
                    FanRotor(rpm: fan?.rpm ?? 0, minRPM: fan?.minRPM ?? 0, maxRPM: fan?.maxRPM ?? 6_000)
                        .frame(width: size, height: size)
                        .overlay(Circle().strokeBorder(Theme.brand.opacity(hovered == .fan(i) ? 0.9 : ((fan?.rpm ?? 0) >= 1 ? 0.45 : 0)),
                                                       lineWidth: 2))
                        .position(plane.p(center))
                        .allowsHitTesting(false)
                }
                // Airflow: only while a fan spins.
                if spinning {
                    TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                        let phases = flowPhases(at: context.date)
                        Canvas { ctx, _ in drawAirflow(in: &ctx, plane: plane, phases: phases) }
                    }
                    .allowsHitTesting(false)
                }
                if !compact {
                    hitTargets(plane)
                    if showLabels { callouts(plane) }
                }
            }
            .overlay(alignment: .topTrailing) {
                if !compact { labelsButton }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cutaway of your Mac with live readings")
    }

    private var labelsButton: some View {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showLabels.toggle() }
                } label: {
                    Image(systemName: showLabels ? "tag.fill" : "tag.slash")
                        .font(.callout)
                        .foregroundStyle(showLabels ? Theme.brand : Theme.secondaryText)
                        .frame(width: 30, height: 30)
                        .background(.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain)
                .help(showLabels ? "Hide labels" : "Show labels")
                .padding(6)
    }

    // MARK: Layout (unit coordinates on the base plate: u left→right, v hinge→front)

    struct Layout {
        let fanCount: Int

        var fanRadius: CGFloat { fanCount > 1 ? 0.11 : 0.13 }
        var fans: [CGPoint] {
            switch fanCount {
            case 0: []
            case 1: [CGPoint(x: 0.26, y: 0.3)]
            default: [CGPoint(x: 0.18, y: 0.27), CGPoint(x: 0.82, y: 0.27)]
            }
        }
        var soc: CGPoint {
            switch fanCount {
            case 1: CGPoint(x: 0.6, y: 0.3)
            default: CGPoint(x: 0.5, y: 0.27)
            }
        }
        /// Memory packages beside the chip: both sides when the chip is centred.
        var memory: [CGRect] {
            let w: CGFloat = 0.05, h: CGFloat = 0.06
            func pair(_ x: CGFloat) -> [CGRect] {
                // Below the heat-pipe line so the pipes never cross them.
                [CGRect(x: x - w / 2, y: soc.y - 0.025, width: w, height: h), CGRect(x: x - w / 2, y: soc.y + 0.045, width: w, height: h)]
            }
            return fanCount == 1 ? pair(soc.x + 0.12) : pair(soc.x - 0.13) + pair(soc.x + 0.13)
        }
        var ssd: [CGRect] {
            let y: CGFloat = fanCount > 1 ? 0.49 : 0.47
            let x: CGFloat = fanCount > 1 ? 0.66 : 0.74
            return [CGRect(x: x, y: y, width: 0.05, height: 0.055), CGRect(x: x + 0.06, y: y, width: 0.05, height: 0.055)]
        }
        /// Other parts on the board, mirrored to keep the 2-fan layout symmetrical.
        var decor: [CGRect] {
            fanCount > 1 ? [CGRect(x: 0.23, y: 0.49, width: 0.05, height: 0.055), CGRect(x: 0.29, y: 0.49, width: 0.05, height: 0.055)] : []
        }
        var board: CGRect {
            switch fanCount {
            case 0: CGRect(x: 0.14, y: 0.08, width: 0.72, height: 0.45)
            case 1: CGRect(x: 0.1, y: 0.08, width: 0.8, height: 0.47)
            default: CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.45)
            }
        }
        let battery = CGRect(x: 0.2, y: 0.58, width: 0.6, height: 0.32)
    }

    /// Top-down plane: unit coordinates map straight onto the view, keeping the MacBook's
    /// proportions (about 1.5 : 1) so circles stay round.
    struct Plane {
        let size: CGSize
        /// Room left for labels and airflow outside the base plate.
        var margin: CGFloat = 70
        var width: CGFloat { min(size.width * (margin < 70 ? 0.8 : 0.84), (size.height - margin) * 1.5) }
        var depth: CGFloat { width / 1.5 }
        var left: CGFloat { (size.width - width) / 2 }
        var top: CGFloat { (size.height - depth) / 2 }

        func p(_ u: CGFloat, _ v: CGFloat) -> CGPoint { CGPoint(x: left + u * width, y: top + v * depth) }
        func p(_ point: CGPoint) -> CGPoint { p(point.x, point.y) }

        func rect(_ r: CGRect) -> CGRect {
            CGRect(x: left + r.minX * width, y: top + r.minY * depth, width: r.width * width, height: r.height * depth)
        }

        func quad(_ r: CGRect, corner: CGFloat = 0) -> Path {
            corner > 0 ? Path(roundedRect: rect(r), cornerRadius: corner) : Path(rect(r))
        }

        /// A circle whose radius is given in u units.
        func ellipse(center c: CGPoint, radius: CGFloat, start: Double = 0, end: Double = 360, steps: Int = 48) -> Path {
            let r = radius * width
            return Path(ellipseIn: CGRect(x: p(c).x - r, y: p(c).y - r, width: 2 * r, height: 2 * r))
        }

        /// `u` units expressed in v units (so shapes stay round).
        func vUnits(_ u: CGFloat) -> CGFloat { u * width / depth }
    }

    // MARK: Drawing

    private func heat(_ c: Double?) -> Color { GaugeColorScale.heat.color(at: ((c ?? 45) - 30) / 80) }

    private func draw(in ctx: inout GraphicsContext, plane: Plane) {
        let cpuTemp = snapshot.thermal?.cpuCelsius
        let l = layout

        // Chassis: aluminium rim with depth, then the dark tray.
        let outer = plane.quad(CGRect(x: 0, y: 0, width: 1, height: 1), corner: plane.width * 0.035)
        var shadow = ctx
        shadow.addFilter(.shadow(color: .black.opacity(0.6), radius: 18, y: 10))
        shadow.fill(outer, with: .linearGradient(Gradient(colors: [Color(white: 0.72), Color(white: 0.5)]),
                                                 startPoint: plane.p(0, 0), endPoint: plane.p(1, 1)))
        ctx.fill(plane.quad(CGRect(x: 0.018, y: 0.027, width: 0.964, height: 0.946), corner: plane.width * 0.028),
                 with: .linearGradient(Gradient(colors: [Color(white: 0.1), Color(white: 0.05)]),
                                       startPoint: plane.p(0, 0), endPoint: plane.p(0, 1)))

        // Logic board.
        ctx.fill(plane.quad(l.board), with: .color(Color(red: 0.05, green: 0.11, blue: 0.09)))
        ctx.stroke(plane.quad(l.board), with: .color(Theme.brand.opacity(0.25)), lineWidth: 1)
        drawBoardComponents(&ctx, plane: plane)

        // Fan casings sit under the pipes and fans.
        for center in l.fans { drawCasing(&ctx, plane: plane, center: center) }

        // Heat pipes: copper, with a core that warms with the CPU. Fanless: a spreader instead.
        // Straight copper heat pipe from the chip to each fan's casing (fans sit level with the chip).
        for fan in l.fans {
            let side: CGFloat = fan.x < l.soc.x ? -1 : 1
            var pipe = Path()
            pipe.move(to: plane.p(l.soc.x + side * 0.07, l.soc.y - 0.055))
            pipe.addLine(to: plane.p(fan.x - side * l.fanRadius * 1.15, l.soc.y - 0.055))
            ctx.stroke(pipe, with: .color(Color(red: 0.72, green: 0.44, blue: 0.25)), style: StrokeStyle(lineWidth: plane.width * 0.026, lineCap: .butt))
            ctx.stroke(pipe, with: .color(heat(cpuTemp).opacity(0.85)), style: StrokeStyle(lineWidth: plane.width * 0.01, lineCap: .butt))
        }
        if l.fans.isEmpty {
            let spreader = CGRect(x: l.soc.x - 0.17, y: 0.12, width: 0.34, height: 0.34)
            ctx.fill(plane.quad(spreader), with: .color(heat(cpuTemp).opacity(0.12)))
            ctx.stroke(plane.quad(spreader), with: .color(Color(red: 0.72, green: 0.45, blue: 0.25).opacity(0.6)), lineWidth: 1.5)
        }

        drawSoC(&ctx, plane: plane)
        drawMemory(&ctx, plane: plane)
        for r in l.decor {
            ctx.fill(plane.quad(r), with: .color(Color(white: 0.15)))
            ctx.stroke(plane.quad(r), with: .color(Color(white: 0.3)), lineWidth: 1)
        }
        drawSSD(&ctx, plane: plane)
        drawVents(&ctx, plane: plane)
        drawBattery(&ctx, plane: plane)

        // Speaker grilles beside the battery, mirrored.
        for u in [0.07, 0.87] as [CGFloat] {
            let grille = CGRect(x: u, y: 0.6, width: 0.06, height: 0.3)
            ctx.fill(plane.quad(grille), with: .color(Color(white: 0.13)))
            for row in 0..<10 {
                ctx.fill(plane.ellipse(center: CGPoint(x: u + 0.03, y: 0.62 + CGFloat(row) * 0.027), radius: 0.004, steps: 8),
                         with: .color(Color(white: 0.32)))
            }
        }
    }

    private func drawBoardComponents(_ ctx: inout GraphicsContext, plane: Plane) {
        // Deterministic sprinkle of small parts so the board reads as a PCB (kept clear of the big parts).
        let l = layout
        var seed: UInt64 = 0x5EED
        func next() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
        }
        let keepClear = [CGRect(x: l.soc.x - 0.2, y: l.soc.y - 0.12, width: 0.4, height: 0.24)]
            + l.fans.map { CGRect(x: $0.x - 0.17, y: $0.y - 0.25, width: 0.34, height: 0.5) }
        for _ in 0..<80 {
            let w = 0.008 + next() * 0.018, h = 0.008 + next() * 0.022
            let r = CGRect(x: l.board.minX + next() * (l.board.width - w), y: l.board.minY + next() * (l.board.height - h), width: w, height: h)
            if keepClear.contains(where: { $0.intersects(r) }) { continue }
            ctx.fill(plane.quad(r), with: .color(Color(white: 0.12 + next() * 0.1)))
        }
    }

    /// Blower housing around a fan: a rounded body hugging the impeller with an outlet tab at
    /// the lower outer corner, like the real MacBook Pro fan. Mirrored for a right-hand fan.
    private func drawCasing(_ ctx: inout GraphicsContext, plane: Plane, center c: CGPoint) {
        let r = layout.fanRadius * plane.width
        let o = plane.p(c)
        let flip: CGFloat = c.x < 0.5 ? 1 : -1
        var body = Path(roundedRect: CGRect(x: o.x - r * 1.16, y: o.y - r * 1.16, width: r * 2.32, height: r * 2.22),
                        cornerRadius: r * 0.55)
        // Outlet tab at the lower outer corner.
        let tabX = flip > 0 ? o.x - r * 1.16 : o.x + r * 1.16 - r * 0.62
        body.addPath(Path(roundedRect: CGRect(x: tabX, y: o.y + r * 0.55, width: r * 0.62, height: r * 0.78), cornerRadius: r * 0.14))
        ctx.fill(body, with: .color(Color(white: 0.13)))
        ctx.stroke(body, with: .color(Color(white: 0.24)), lineWidth: 1.5)
        // Recessed ring around the impeller opening.
        ctx.stroke(Path(ellipseIn: CGRect(x: o.x - r * 1.04, y: o.y - r * 1.04, width: r * 2.08, height: r * 2.08)),
                   with: .color(Color(white: 0.07)), lineWidth: r * 0.08)
    }

    // MARK: Vents and airflow

    /// Intake vents: on the lower side edges beside the battery pack (the side nearest each fan).
    /// Exhaust vents: on the hinge edge above each fan.
    private var intakeRange: ClosedRange<CGFloat> { 0.62...0.88 }

    private func drawVents(_ ctx: inout GraphicsContext, plane: Plane) {
        let r = layout.fanRadius
        for fan in layout.fans {
            let edgeU: CGFloat = fan.x < 0.5 ? 0.009 : 0.991
            for k in 0..<11 {
                let v = intakeRange.lowerBound + CGFloat(k) * (intakeRange.upperBound - intakeRange.lowerBound) / 10
                var slot = Path()
                slot.move(to: plane.p(edgeU, v))
                slot.addLine(to: plane.p(edgeU, v + 0.014))
                ctx.stroke(slot, with: .color(Color(white: 0.16)), style: StrokeStyle(lineWidth: plane.width * 0.006, lineCap: .round))
            }
            for k in 0..<9 {
                let u = fan.x - r * 0.9 + CGFloat(k) * r * 0.225
                var slot = Path()
                slot.move(to: plane.p(u, 0.012))
                slot.addLine(to: plane.p(u + 0.012, 0.012))
                ctx.stroke(slot, with: .color(Color(white: 0.16)), style: StrokeStyle(lineWidth: plane.width * 0.006, lineCap: .round))
            }
        }
    }

    /// A smooth curve through unit-space control points, sampled for streaks.
    private struct AirPath {
        let p0, p1, p2, p3: CGPoint
        func at(_ t: CGFloat) -> CGPoint {
            let u = 1 - t
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            return CGPoint(x: a * p0.x + b * p1.x + c * p2.x + d * p3.x, y: a * p0.y + b * p1.y + c * p2.y + d * p3.y)
        }
    }

    /// Airflow as soft streaks gliding along curved paths. Air starts outside the case, enters
    /// through the side intake beside the battery and curves up into the fan (always blue); it
    /// leaves the fan through the hinge exhaust and out past the case, coloured by CPU
    /// temperature: blue below 60 °C, yellow to 80 °C, red above. Speed follows the fan.
    /// Speed of air along the paths for a fan, in path lengths per second.
    private func flowSpeed(_ fan: Fan) -> Double {
        0.22 + 0.55 * FanSpeed.fraction(rpm: fan.rpm, minRPM: fan.minRPM ?? 0, maxRPM: fan.maxRPM ?? 6_000)
    }

    private func flowPhases(at date: Date) -> [Double] {
        (0..<2).map { i in
            guard i < fans.count, fans[i].rpm >= 1 else { return 0 }
            var fan = fans[i]
            fan.rpm = steady[i].filter(fan.rpm)
            return flow[i].angle(at: date, degreesPerSecond: flowSpeed(fan) * 360) / 360
        }
    }

    private func drawAirflow(in ctx: inout GraphicsContext, plane: Plane, phases: [Double]) {
        let r = layout.fanRadius
        let intake = Color(red: 0.36, green: 0.68, blue: 1.0)
        let cpu = snapshot.thermal?.cpuCelsius ?? 50
        let exhaust: Color = cpu >= 80 ? GaugeColorScale.red : (cpu >= 60 ? GaugeColorScale.yellow : intake)

        func streak(_ path: AirPath, head: CGFloat, color: Color) {
            // One polyline from tail to head, shaded transparent → colour; fades at the path ends.
            let length: CGFloat = 0.16
            let edgeFade = Double(min(1, head / 0.15, (1 - head) / 0.15))
            guard edgeFade > 0.01 else { return }
            let tail = max(0, head - length)
            var line = Path()
            for i in 0...6 {
                let pt = plane.p(path.at(tail + (head - tail) * CGFloat(i) / 6))
                if i == 0 { line.move(to: pt) } else { line.addLine(to: pt) }
            }
            let a = plane.p(path.at(tail)), b = plane.p(path.at(head))
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.22 * edgeFade)]), startPoint: a, endPoint: b),
                       style: StrokeStyle(lineWidth: plane.width * 0.014, lineCap: .round, lineJoin: .round))
            ctx.stroke(line, with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.9 * edgeFade)]), startPoint: a, endPoint: b),
                       style: StrokeStyle(lineWidth: plane.width * 0.0045, lineCap: .round, lineJoin: .round))
        }

        for (i, fan) in layout.fans.enumerated() {
            guard i < fans.count, fans[i].rpm >= 1 else { continue }
            let phase = i < phases.count ? phases[i] : 0
            let side: CGFloat = fan.x < 0.5 ? -1 : 1
            let edge: CGFloat = side < 0 ? 0 : 1
            let rv = plane.vUnits(r)

            // Intake: three lanes entering beside the battery, curving up along the edge into the fan's underside.
            for (lane, v) in [0.68, 0.75, 0.82].enumerated() {
                let entry = CGPoint(x: fan.x + side * r * (0.15 + 0.25 * CGFloat(lane)), y: fan.y + rv * 0.85)
                let path = AirPath(p0: CGPoint(x: edge + side * 0.07, y: v),
                                   p1: CGPoint(x: edge - side * 0.06, y: v),
                                   p2: CGPoint(x: entry.x + side * 0.02, y: entry.y + 0.2),
                                   p3: entry)
                for k in 0..<4 {
                    let head = CGFloat((phase + Double(k) / 4 + Double(lane) * 0.13).truncatingRemainder(dividingBy: 1))
                    streak(path, head: head, color: intake)
                }
            }
            // Exhaust: three lanes from the fan's top out through the hinge vents and past the case.
            for (lane, du) in [-0.55, 0.0, 0.55].enumerated() {
                let x = fan.x + r * CGFloat(du)
                let path = AirPath(p0: CGPoint(x: x, y: fan.y - rv * 0.7),
                                   p1: CGPoint(x: x, y: fan.y - rv * 1.1),
                                   p2: CGPoint(x: x, y: 0.0),
                                   p3: CGPoint(x: x, y: -0.12))
                for k in 0..<3 {
                    let head = CGFloat((phase * 1.2 + Double(k) / 3 + Double(lane) * 0.19).truncatingRemainder(dividingBy: 1))
                    streak(path, head: head, color: exhaust)
                }
            }
        }
    }

    private func drawSoC(_ ctx: inout GraphicsContext, plane: Plane) {
        let c = layout.soc
        let package = CGRect(x: c.x - 0.07, y: c.y - 0.085, width: 0.14, height: 0.17)
        let temp = snapshot.thermal?.cpuCelsius
        var glow = ctx
        glow.addFilter(.blur(radius: 16))
        glow.fill(plane.quad(package.insetBy(dx: -0.015, dy: -0.015)), with: .color(heat(temp).opacity(0.5)))
        ctx.fill(plane.quad(package), with: .color(Color(white: 0.08)))
        ctx.stroke(plane.quad(package), with: .color(heat(temp)), lineWidth: hovered == .soc ? 3 : 2)

        // Cores: P cores on top, E cores below; each block coloured by its own load.
        let cores = snapshot.cpu?.cores ?? []
        let rows = [cores.filter { $0.kind == .performance }, cores.filter { $0.kind == .efficiency }].filter { !$0.isEmpty }
        let area = CGRect(x: package.minX + 0.012, y: package.minY + 0.07, width: package.width - 0.024, height: package.height - 0.085)
        for (r, row) in rows.enumerated() {
            let cellW = area.width / CGFloat(max(row.count, 1)), cellH = area.height / CGFloat(max(rows.count, 1))
            for (i, core) in row.enumerated() {
                let cell = CGRect(x: area.minX + CGFloat(i) * cellW + 0.002, y: area.minY + CGFloat(r) * cellH + 0.003,
                                  width: cellW - 0.004, height: cellH - 0.006)
                let tempBias = max(0, ((temp ?? 50) - 70) / 60)
                ctx.fill(plane.quad(cell), with: .color(GaugeColorScale.heat.color(at: min(1, core.load + tempBias)).opacity(0.4 + 0.55 * core.load)))
            }
        }
        let label = Text(chip.family + (chip.tier.map { " \($0)" } ?? ""))
            .font(.system(size: plane.width * 0.02, weight: .bold, design: .rounded))
            .foregroundColor(.white)
        ctx.draw(label, at: plane.p(c.x, package.minY + 0.035))
    }

    private func drawMemory(_ ctx: inout GraphicsContext, plane: Plane) {
        let used = snapshot.memory?.usedFraction ?? 0
        let color = (snapshot.memory?.pressure ?? .normal) == .normal ? Theme.brand : GaugeColorScale.orange
        for r in layout.memory {
            ctx.fill(plane.quad(r), with: .color(Color(white: 0.13)))
            ctx.fill(plane.quad(CGRect(x: r.minX, y: r.maxY - r.height * used, width: r.width, height: r.height * used)),
                     with: .color(color.opacity(0.45)))
            ctx.stroke(plane.quad(r), with: .color(color.opacity(hovered == .memory ? 1 : 0.7)), lineWidth: 1.2)
        }
    }

    private func drawSSD(_ ctx: inout GraphicsContext, plane: Plane) {
        for r in layout.ssd {
            ctx.fill(plane.quad(r), with: .color(Color(white: 0.15)))
            ctx.stroke(plane.quad(r), with: .color(heat(snapshot.thermal?.ssdCelsius).opacity(hovered == .ssd ? 1 : 0.6)), lineWidth: 1.2)
        }
    }

    private func drawBattery(_ ctx: inout GraphicsContext, plane: Plane) {
        let b = layout.battery
        let level = snapshot.battery?.level
        let charging = snapshot.battery?.state == .charging
        let cellW = b.width / 3, cellH = b.height / 2
        let color = GaugeColorScale.charge.color(at: level ?? 0)
        for r in 0..<2 {
            for c in 0..<3 {
                let cell = CGRect(x: b.minX + CGFloat(c) * cellW + 0.006, y: b.minY + CGFloat(r) * cellH + 0.01,
                                  width: cellW - 0.012, height: cellH - 0.02)
                ctx.fill(plane.quad(cell), with: .color(Color(white: 0.09)))
                if let level {
                    let fill = CGRect(x: cell.minX, y: cell.maxY - cell.height * level, width: cell.width, height: cell.height * level)
                    ctx.fill(plane.quad(fill), with: .linearGradient(Gradient(colors: [color.opacity(charging ? 0.55 : 0.42), color.opacity(0.14)]),
                                                                     startPoint: plane.p(0, cell.maxY), endPoint: plane.p(0, cell.minY)))
                }
                ctx.stroke(plane.quad(cell), with: .color((level == nil ? Color(white: 0.3) : color).opacity(hovered == .battery ? 1 : 0.55)),
                           lineWidth: 1.2)
            }
        }
    }

    // MARK: Interaction

    private func center(of rects: [CGRect]) -> CGPoint {
        let u = rects.map(\.midX).reduce(0, +) / CGFloat(max(rects.count, 1))
        let v = rects.map(\.midY).reduce(0, +) / CGFloat(max(rects.count, 1))
        return CGPoint(x: u, y: v)
    }

    private func hitTargets(_ plane: Plane) -> some View {
        let l = layout
        var list: [(MacComponent, CGPoint, CGFloat)] = l.fans.enumerated().map { (.fan($0.offset), plane.p($0.element), plane.width * l.fanRadius) }
        list.append((.soc, plane.p(l.soc), plane.width * 0.07))
        for r in l.memory { list.append((.memory, plane.p(r.midX, r.midY), plane.width * 0.03)) }
        list.append((.ssd, plane.p(center(of: l.ssd)), plane.width * 0.06))
        list.append((.battery, plane.p(l.battery.midX, l.battery.midY), plane.width * 0.17))
        return ForEach(Array(list.enumerated()), id: \.offset) { _, item in
            let (component, point, radius) = item
            Ellipse()
                .fill(.white.opacity(0.001))
                .frame(width: radius * 2, height: radius * 1.4)
                .position(point)
                .onHover { inside in hovered = inside ? component : (hovered == component ? nil : hovered) }
                .onTapGesture {
                    onSelect(component, CGRect(x: point.x - radius, y: point.y - radius * 0.7, width: radius * 2, height: radius * 1.4))
                }
                .help("Show details")
        }
    }

    /// Labels sit outside the busy parts: fans and chip above the case, memory and SSD to the
    /// side (or under the chip when two fans fill the top), battery below.
    private func callouts(_ plane: Plane) -> some View {
        let s = snapshot, l = layout
        let above = plane.top - 30
        var items: [(MacComponent, String, String, String, CGPoint, CGPoint)] = []
        for (i, c) in l.fans.enumerated() {
            let rpm = i < fans.count ? fans[i].rpm : 0
            items.append((.fan(i), "fan", "Fan", rpm < 1 ? "Off" : "\(Int(rpm.rounded()).formatted()) rpm",
                          plane.p(c), CGPoint(x: plane.p(c).x, y: above)))
        }
        let soc = plane.p(l.soc)
        items.append((.soc, "cpu", "SoC (\(chip.family)\(chip.tier.map { " \($0)" } ?? ""))",
                      s.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) } ?? "–",
                      plane.p(l.soc.x, l.soc.y - 0.085), CGPoint(x: soc.x, y: above)))
        let memoryText = s.memory.map { "\(Format.bytes($0.usedBytes)) / \(Format.bytes($0.totalBytes))" } ?? "–"
        if l.fanCount > 1 {
            items.append((.memory, "memorychip", "Memory", memoryText, plane.p(l.soc.x, l.soc.y + 0.085),
                          CGPoint(x: soc.x, y: plane.p(0, 0.47).y)))
        } else {
            // Top row, right of the chip label, so it never covers the memory chips.
            let anchor = plane.p(center(of: l.memory))
            items.append((.memory, "memorychip", "Memory", memoryText, plane.p(l.memory[0].midX, l.memory[0].minY),
                          CGPoint(x: plane.p(0.88, 0).x, y: above)))
        }
        let ssdText = storageUsed.flatMap { used in storageTotal.map { "\(Format.storageBytes(used)) / \(Format.storageBytes($0))" } } ?? "–"
        let ssd = plane.p(center(of: l.ssd))
        items.append((.ssd, "internaldrive", "SSD", ssdText, ssd, CGPoint(x: plane.p(1, 0.8).x + 20, y: plane.p(0, 0.82).y)))
        let battery = plane.p(l.battery.midX, l.battery.maxY - 0.08)
        let batteryText = s.battery.map {
            "\(Format.percent($0.level))\($0.state == .charging ? " · charging" : ($0.state == .acNotCharging ? " · on power" : ""))"
        } ?? "No battery"
        items.append((.battery, "battery.75percent", "Battery", batteryText, battery, CGPoint(x: battery.x, y: plane.p(0, 1).y + 4)))

        return ZStack {
            ForEach(items, id: \.0) { component, icon, title, value, anchor, labelPoint in
                let label = clamp(labelPoint, in: plane.size)
                Path { p in
                    p.move(to: anchor)
                    p.addLine(to: label)
                }
                .stroke(Theme.brand.opacity(0.75), lineWidth: 1.2)
                Circle().fill(Theme.brand).frame(width: 7, height: 7).position(anchor)
                Button { onSelect(component, CGRect(x: label.x - 90, y: label.y - 22, width: 180, height: 44)) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Theme.brand)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(title).font(.caption).foregroundStyle(.white.opacity(0.75))
                            Text(value).font(.system(size: 13, weight: .bold)).monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(red: 0.04, green: 0.1, blue: 0.09).opacity(0.94), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.brand.opacity(hovered == component ? 1 : 0.6),
                                                                              lineWidth: hovered == component ? 2 : 1))
                    .shadow(color: Theme.brand.opacity(0.25), radius: 8)
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .position(label)
                .onHover { inside in hovered = inside ? component : nil }
            }
        }
    }

    private func clamp(_ p: CGPoint, in size: CGSize) -> CGPoint {
        // Labels are up to ~210 pt wide: keep them fully inside the cutaway's own area.
        CGPoint(x: min(max(p.x, 105), size.width - 110), y: min(max(p.y, 24), size.height - 24))
    }
}
