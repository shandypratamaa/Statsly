import SwiftUI
import StatslyCore

/// "Temperatures" page: a cutaway of the Mac (with its fans, if it has any), fan details,
/// and every temperature sensor the SMC exposes.
struct TemperaturesPageView: View {
    let snapshot: Snapshot
    /// "MacBook Pro", "MacBook Air", "Mac mini"…
    var model: String?
    /// Fixed readings for previews and screenshots; nil reads the SMC live.
    var sampleReadings: [SensorReading]? = nil
    /// false: skip the case-off intro (screenshots).
    var playsIntro = true

    @State private var browser = SensorBrowser()
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    /// Settings › System › Show available thermal sensors (also skips reading them).
    @AppStorage(Pref.thermalSensors) private var showSensors = true
    @Environment(\.playground) private var playground
    @State private var sensorSearch = ""
    @State private var sensorFilter: SensorFilter = .all
    @State private var sensorSort: SensorSort = .hottest
    /// Groups start collapsed except the performance cores; expanded ones show the hottest few.
    @State private var expandedGroups: Set<SensorCategory> = [.performanceCores]
    @State private var showAllGroups: Set<SensorCategory> = []

    private var fans: [Fan] { snapshot.thermal?.fans ?? [] }
    private var isLaptop: Bool { model?.contains("MacBook") ?? (snapshot.battery != nil) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 18) {
                if isLaptop {
                    DashCard(padding: 0) {
                        LaptopCutaway(model: model ?? "MacBook", fans: fans, thermal: snapshot.thermal, unit: unit,
                                      playsIntro: playsIntro)
                            .frame(height: 420)
                    }
                    .layoutPriority(1)
                }
                summaryCard
                    .frame(width: isLaptop ? 300 : nil)
                    .frame(maxWidth: isLaptop ? 300 : .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
            fansCard
            if playground?.enabled == true {
                DashCard {
                    VStack(spacing: 8) {
                        Image(systemName: "sensor.tag.radiowaves.forward")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.secondaryText)
                        Text("All sensor readings · unavailable").font(.headline)
                        Text("Not available in Playground mode. Turn Playground off to see every sensor in this Mac.")
                            .font(.callout)
                            .foregroundStyle(Theme.secondaryText)
                            .multilineTextAlignment(.center)
                        if let playground {
                            Button("Turn off Playground") { playground.enabled = false }
                                .controlSize(.small)
                                .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120)
                }
            } else if showSensors {
                sensorsSection
            }
        }
        .task(id: showSensors && playground?.enabled != true) {
            if let sampleReadings {
                browser.setSample(sampleReadings)
            } else if showSensors && playground?.enabled != true {
                await browser.run()
            }
        }
    }

    // MARK: Summary

    private var summaryCard: some View {
        let t = snapshot.thermal
        return DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Right now").font(.title2.weight(.bold))
                if let t {
                    StatusPill(text: "macOS: \(stateText(t.state))",
                               systemImage: t.state < .serious ? "checkmark.circle" : "exclamationmark.triangle",
                               color: stateColor(t.state))
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                VStack(alignment: .leading, spacing: 14) {
                    if let c = t?.cpuCelsius { reading("CPU", c, .thermometer(celsius: c)) }
                    if let g = t?.gpuCelsius { reading("GPU", g, .gpu(load: (g - 30) / 80)) }
                    if let s = t?.ssdCelsius { reading("SSD", s, .storage(usedFraction: 0)) }
                    if let b = t?.batteryCelsius {
                        reading("Battery", b, .battery(level: snapshot.battery?.level ?? 1,
                                                       charging: snapshot.battery?.state == .charging))
                    }
                }
                if let hottest = browser.groups.compactMap(\.hottest).max(by: { $0.celsius < $1.celsius }) {
                    Rectangle().fill(Theme.border).frame(height: 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hottest sensor").font(.callout).foregroundStyle(Theme.secondaryText)
                        Text("\(Format.temperature(hottest.celsius, unit: unit)) · \(SensorCategory.category(for: hottest.key).title)")
                            .font(.headline)
                            .lineLimit(2)
                        Text(hottest.key).font(.caption.monospaced()).foregroundStyle(Theme.tertiaryText)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func reading(_ title: String, _ celsius: Double, _ icon: LiveIcon.Kind) -> some View {
        HStack(spacing: 12) {
            LiveIcon(kind: icon, size: 20)
            Text(title).font(.title3).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Text(Format.temperature(celsius, unit: unit))
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(heat(celsius))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Fans

    @ViewBuilder
    private var fansCard: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Label(fans.count > 1 ? "Fans" : "Fan", systemImage: "fan").font(.title2.weight(.bold))
                    Spacer()
                    if !fans.isEmpty {
                        let running = fans.contains { $0.rpm >= 1 }
                        StatusPill(text: running ? "Running" : "Off", systemImage: running ? "wind" : "moon.zzz",
                                   color: running ? Theme.accent : Theme.secondaryText)
                    }
                }
                if fans.isEmpty {
                    HStack(spacing: 16) {
                        Image(systemName: "leaf")
                            .font(.system(size: 30))
                            .foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model?.contains("Air") == true ? "Fanless design" : "No fans reported")
                                .font(.title3.weight(.semibold))
                            Text("This Mac is cooled passively and is completely silent. When it gets too warm, macOS slows the chip down a little instead of spinning up a fan.")
                                .foregroundStyle(Theme.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    HStack(spacing: 28) {
                        ForEach(fans) { fan in
                            fanDetail(fan)
                        }
                    }
                }
            }
        }
    }

    private func fanDetail(_ fan: Fan) -> some View {
        let maxRPM = fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000
        let fraction = min(max(fan.rpm / maxRPM, 0), 1)
        return HStack(spacing: 22) {
            FanRotor(rpm: fan.rpm, minRPM: fan.minRPM ?? 0, maxRPM: maxRPM)
                .frame(width: 150, height: 150)
            VStack(alignment: .leading, spacing: 8) {
                Text(fans.count > 1 ? (fan.id == 0 ? "Left fan" : "Right fan") : "Fan")
                    .font(.callout).foregroundStyle(Theme.secondaryText)
                Text(fan.rpm < 1 ? "Off" : "\(Int(fan.rpm.rounded()).formatted()) rpm")
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.08))
                        .overlay(alignment: .leading) {
                            Capsule().fill(GaugeColorScale.heat.color(at: fraction))
                                .frame(width: max(6, geo.size.width * fraction))
                        }
                }
                .frame(width: 200, height: 8)
                Text(fan.rpm < 1
                     ? "Stopped; temperatures are low enough without it."
                     : "\(Format.percent(fraction)) of maximum")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                if let min = fan.minRPM, let max = fan.maxRPM, max > 0 {
                    Text("Range \(Int(min).formatted())–\(Int(max).formatted()) rpm")
                        .font(.caption).foregroundStyle(Theme.tertiaryText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: All sensors

    @ViewBuilder
    private var sensorsSection: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("All sensors").font(.title2.weight(.bold))
            if browser.loaded {
                Text("\(browser.count) readings").foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Text("Updates every 3 s while this page is open")
                .font(.callout).foregroundStyle(Theme.tertiaryText)
        }
        if !browser.loaded {
            ProgressView("Reading sensors…").frame(maxWidth: .infinity, minHeight: 120)
        } else if browser.groups.isEmpty {
            DashCard {
                Label("This Mac doesn't expose individual temperature sensors.", systemImage: "thermometer.medium")
                    .foregroundStyle(Theme.secondaryText)
            }
        } else {
            sensorToolbar
            let shown = SensorCatalog.browse(browser.groups, filter: sensorFilter, search: sensorSearch, sort: sensorSort)
            if shown.isEmpty {
                Text("No sensors match \u{201C}\(sensorSearch)\u{201D}.")
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                // Two columns, filled alternately so the order reads left-right, top-down.
                HStack(alignment: .top, spacing: 16) {
                    ForEach(0..<2, id: \.self) { column in
                        VStack(spacing: 12) {
                            ForEach(Array(shown.enumerated()).filter { $0.offset % 2 == column }, id: \.element.id) { item in
                                sensorCard(item.element)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .top)
                    }
                }
            }
            Label("Names are Apple's internal sensor keys, which Apple doesn't document. The CPU, GPU, SSD and battery groups are confirmed; the others are grouped by key prefix as a best guess.",
                  systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var sensorToolbar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                TextField("Search sensor name or key", text: $sensorSearch)
                    .textFieldStyle(.plain)
                if !sensorSearch.isEmpty {
                    Button { sensorSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.tertiaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .frame(width: 260, height: 32)
            .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border))

            ForEach(SensorFilter.allCases) { filter in
                let selected = sensorFilter == filter
                Button { sensorFilter = filter } label: {
                    Text(filter.title)
                        .font(.callout.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? .black : .white.opacity(0.85))
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(selected ? Theme.accent : .white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? .clear : Theme.border))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }

            Spacer(minLength: 0)

            Menu {
                Picker("Sort by", selection: $sensorSort) {
                    ForEach(SensorSort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 6) {
                    Text(sensorSort.title)
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .font(.callout)
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func sensorCard(_ group: SensorGroupReadings) -> some View {
        let searching = !sensorSearch.trimmingCharacters(in: .whitespaces).isEmpty
        let isExpanded = searching || expandedGroups.contains(group.category)
        let showsAll = searching || showAllGroups.contains(group.category)
        let tiles = showsAll ? group.sensors : SensorCatalog.highlights(group)
        let hidden = group.sensors.count - tiles.count
        return DashCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    withAnimation(.snappy(duration: 0.25)) {
                        if expandedGroups.contains(group.category) {
                            expandedGroups.remove(group.category)
                            showAllGroups.remove(group.category)
                        } else {
                            expandedGroups.insert(group.category)
                        }
                    }
                } label: {
                    HStack(spacing: 14) {
                        Image(systemName: group.category.symbol)
                            .font(.title2)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.category.title).font(.headline).lineLimit(1)
                            Text(group.sensors.count == 1 ? "1 sensor" : "\(group.sensors.count) sensors")
                                .font(.callout).foregroundStyle(Theme.secondaryText)
                        }
                        Spacer(minLength: 8)
                        Rectangle().fill(Theme.border).frame(width: 1, height: 30)
                        HStack(spacing: 14) {
                            Text("avg \(Format.temperature(group.average, unit: unit))")
                                .foregroundStyle(.white.opacity(0.85))
                            if let hottest = group.hottest {
                                Text("max \(Format.temperature(hottest.celsius, unit: unit))")
                                    .fontWeight(.semibold)
                                    .foregroundStyle(heat(hottest.celsius))
                            }
                        }
                        .font(.body.monospacedDigit())
                        .fixedSize()
                        Image(systemName: "chevron.down")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.secondaryText)
                            .rotationEffect(.degrees(isExpanded ? 180 : 0))
                    }
                    .padding(.horizontal, 18)
                    .frame(height: 68)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(searching)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

                if isExpanded {
                    Rectangle().fill(Theme.border).frame(height: 1).padding(.horizontal, 18)
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 82, maximum: 120), spacing: 8)],
                                  alignment: .leading, spacing: 8) {
                            ForEach(tiles) { sensor in sensorTile(sensor) }
                        }
                        if hidden > 0 || (showsAll && !searching && group.sensors.count > 6) {
                            Button {
                                withAnimation(.snappy(duration: 0.25)) {
                                    if showsAll { showAllGroups.remove(group.category) }
                                    else { showAllGroups.insert(group.category) }
                                }
                            } label: {
                                Label(showsAll ? "Show hottest only" : "Show all \(group.sensors.count) sensors",
                                      systemImage: showsAll ? "arrow.up" : "arrow.right")
                                    .labelStyle(TrailingIconLabelStyle())
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(Theme.accent)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                    .transition(.opacity)
                }
            }
        }
    }

    private func sensorTile(_ sensor: SensorReading) -> some View {
        let color = heat(sensor.celsius)
        let warm = sensor.celsius >= 55
        return VStack(alignment: .leading, spacing: 2) {
            Text(sensor.key)
                .font(.caption.monospaced())
                .foregroundStyle(.white.opacity(0.65))
            Text(Format.temperature(sensor.celsius, unit: unit))
                .font(.system(size: 19, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(warm ? color : .white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(color.opacity(0.4)))
        .help("\(sensor.key): \(Format.temperature(sensor.celsius, unit: unit))")
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private func heat(_ celsius: Double) -> Color {
        GaugeColorScale.heat.color(at: (celsius - 30) / 80)
    }

    private func stateText(_ s: ThermalState) -> String {
        switch s {
        case .nominal: "Normal"
        case .fair: "Warm"
        case .serious: "Throttling"
        case .critical: "Critical"
        }
    }

    private func stateColor(_ s: ThermalState) -> Color {
        switch s {
        case .nominal: Theme.accent
        case .fair: .yellow
        case .serious: .orange
        case .critical: .red
        }
    }
}

/// Title then icon ("Show all 39 sensors →").
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.title
            configuration.icon
        }
    }
}

// MARK: - Fan rotor

/// Top-down fan: housing, curved blades and hub. Turns at a speed that follows the real RPM,
/// slowed down so it stays readable (real fans turn 40–110 times a second).
struct FanRotor: View {
    let rpm: Double
    var minRPM: Double = 0
    let maxRPM: Double
    var blades = 13

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }
    @State private var phase = SpinPhase()
    @State private var steady = SteadyRPM()

    var body: some View {
        // Small reading wobbles don't change the spin (see SteadyRPM).
        let rpm = steady.filter(self.rpm)
        let fraction = FanSpeed.fraction(rpm: rpm, minRPM: minRPM, maxRPM: maxRPM)
        let spinning = rpm >= 1 && !reduceMotion
        let degreesPerSecond = FanSpeed.turnsPerSecond(rpm: rpm, minRPM: minRPM, maxRPM: maxRPM) * 360
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.13), Color(white: 0.05)], center: .center,
                                     startRadius: 0, endRadius: 80))
            Circle().strokeBorder(Color(white: 0.3), lineWidth: 2)
            Group {
                if spinning {
                    // Every display frame (120 Hz on ProMotion): small steps per frame read as smooth motion.
                    TimelineView(.animation(minimumInterval: 1.0 / 60)) { context in
                        let angle = phase.angle(at: context.date, degreesPerSecond: degreesPerSecond)
                        rotor(blur: 0.35 + 0.65 * fraction, trail: degreesPerSecond / 120)
                            .rotationEffect(.degrees(angle))
                    }
                } else {
                    rotor(blur: 0, trail: 0)
                }
            }
            .padding(6)
            Circle()
                .fill(RadialGradient(colors: [Color(white: 0.35), Color(white: 0.15)], center: .center,
                                     startRadius: 0, endRadius: 20))
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(.white.opacity(0.2)))
        }
        .accessibilityHidden(true)
    }

    /// Spinning fans look smeared: two faint trailing copies of the blades (motion blur),
    /// slightly faded blades and a faint disc. `trail` is the gap between copies in degrees.
    private func rotor(blur: Double, trail: Double) -> some View {
        ZStack {
            Circle().fill(.white.opacity(0.06 * blur))
            if trail > 0 {
                blade(opacity: 0.18 * blur).rotationEffect(.degrees(-2 * trail))
                blade(opacity: 0.32 * blur).rotationEffect(.degrees(-trail))
            }
            blade(opacity: 1 - 0.35 * blur)
        }
        .drawingGroup()
    }

    private func blade(opacity: Double) -> some View {
        ZStack {
            ForEach(0..<blades, id: \.self) { i in
                BladeShape()
                    .fill(LinearGradient(colors: [Color(white: 0.75), Color(white: 0.45)],
                                         startPoint: .leading, endPoint: .trailing))
                    .rotationEffect(.degrees(Double(i) * 360 / Double(blades)))
            }
        }
        .opacity(opacity)
    }
}

/// One swept blade, from the hub to the rim, pointing up; rotated into place.
nonisolated private struct BladeShape: Shape {
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        func point(_ radius: CGFloat, _ degrees: CGFloat) -> CGPoint {
            let a = (degrees - 90) * .pi / 180
            return CGPoint(x: c.x + cos(a) * radius, y: c.y + sin(a) * radius)
        }
        return Path { p in
            p.move(to: point(r * 0.22, -6))
            p.addQuadCurve(to: point(r * 0.97, 22), control: point(r * 0.62, -4))
            p.addLine(to: point(r * 0.97, 34))
            p.addQuadCurve(to: point(r * 0.22, 10), control: point(r * 0.6, 14))
            p.closeSubpath()
        }
    }
}

// MARK: - Laptop cutaway

/// Bottom view of a MacBook with the case taken off: fans, logic board, chip, SSD and battery,
/// each tinted by its temperature. On appear the case lifts off and the view zooms in on the
/// fan (or the chip on a fanless Mac), then settles back.
struct LaptopCutaway: View {
    let model: String
    let fans: [Fan]
    let thermal: ThermalStats?
    let unit: TemperatureUnit
    var playsIntro = true

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.animationsPaused) private var animationsPaused
    private var reduceMotion: Bool { systemReduceMotion || animationsPaused }
    @State private var caseOff = false
    @State private var zoomed = false
    @State private var labels = false

    /// Fan centers in the chassis (0…1). One fan sits on the left; two sit in both top corners.
    private var fanCenters: [UnitPoint] {
        switch fans.count {
        case 0: []
        case 1: [UnitPoint(x: 0.17, y: 0.25)]
        default: [UnitPoint(x: 0.17, y: 0.25), UnitPoint(x: 0.83, y: 0.25)]
        }
    }

    private static let chip = UnitPoint(x: 0.5, y: 0.25)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inside your \(model)").font(.title2.weight(.bold))
                    Text(fans.isEmpty ? "Fanless: cooled through the case"
                         : (fans.count == 1 ? "1 fan" : "\(fans.count) fans") + " · live temperatures")
                        .font(.callout)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button {
                    Task { await playIntro() }
                } label: {
                    Label("Replay", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.secondaryText)
                .opacity(labels ? 1 : 0)
            }
            .padding([.horizontal, .top], 22)
            GeometryReader { geo in
                // MacBook footprint is about 1.42 : 1.
                let width = min(geo.size.width - 48, (geo.size.height - 24) * 1.42)
                let size = CGSize(width: width, height: width / 1.42)
                let focus = fanCenters.first ?? Self.chip
                ZStack {
                    internals(size)
                    bottomCase(size)
                        .opacity(caseOff ? 0 : 1)
                        .offset(y: caseOff ? -size.height * 0.12 : 0)
                        .scaleEffect(caseOff ? 1.04 : 1)
                    callouts(size)
                        .opacity(labels ? 1 : 0)
                }
                .frame(width: size.width, height: size.height)
                .scaleEffect(zoomed ? 2.1 : 1, anchor: focus)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .clipped()
        }
        .task { await playIntro() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cutaway of your \(model) showing live temperatures")
    }

    private func playIntro() async {
        if reduceMotion || !playsIntro {
            caseOff = true
            labels = true
            return
        }
        caseOff = false
        zoomed = false
        labels = false
        try? await Task.sleep(for: .milliseconds(450))
        withAnimation(.easeInOut(duration: 0.9)) { caseOff = true }
        try? await Task.sleep(for: .milliseconds(800))
        withAnimation(.easeInOut(duration: 1.0)) { zoomed = true }
        try? await Task.sleep(for: .milliseconds(2_000))
        withAnimation(.easeInOut(duration: 0.9)) { zoomed = false }
        try? await Task.sleep(for: .milliseconds(700))
        withAnimation(.easeOut(duration: 0.4)) { labels = true }
    }

    // MARK: Parts

    private func internals(_ size: CGSize) -> some View {
        let w = size.width, h = size.height
        let cpu = thermal?.cpuCelsius ?? 45
        let ssd = thermal?.ssdCelsius ?? 40
        let battery = thermal?.batteryCelsius ?? 32
        return ZStack(alignment: .topLeading) {
            // Inner tray
            RoundedRectangle(cornerRadius: w * 0.035)
                .fill(LinearGradient(colors: [Color(white: 0.17), Color(white: 0.1)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: w * 0.035).strokeBorder(Color(white: 0.35), lineWidth: 2))

            // Logic board between the fans
            RoundedRectangle(cornerRadius: 8)
                .fill(Color(red: 0.08, green: 0.2, blue: 0.16))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(red: 0.2, green: 0.45, blue: 0.35).opacity(0.7)))
                .frame(width: w * (fans.count > 1 ? 0.5 : 0.62), height: h * 0.36)
                .position(x: w * (fans.count > 1 ? 0.5 : 0.56), y: h * 0.25)

            // Heat pipe from chip to fan(s)
            ForEach(Array(fanCenters.enumerated()), id: \.offset) { _, fan in
                Path { p in
                    p.move(to: CGPoint(x: w * Self.chip.x, y: h * Self.chip.y))
                    p.addLine(to: CGPoint(x: w * fan.x, y: h * fan.y))
                }
                .stroke(LinearGradient(colors: [heat(cpu), Color(red: 0.75, green: 0.5, blue: 0.3)],
                                       startPoint: .center, endPoint: fan.x < 0.5 ? .leading : .trailing),
                        style: StrokeStyle(lineWidth: h * 0.035, lineCap: .round))
            }

            // Chip with heat glow
            Circle()
                .fill(RadialGradient(colors: [heat(cpu).opacity(0.7), .clear], center: .center,
                                     startRadius: 0, endRadius: w * 0.11))
                .frame(width: w * 0.22, height: w * 0.22)
                .position(x: w * Self.chip.x, y: h * Self.chip.y)
            RoundedRectangle(cornerRadius: 5)
                .fill(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.18)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(heat(cpu), lineWidth: 2))
                .overlay(Image(systemName: "apple.logo").font(.system(size: w * 0.025)).foregroundStyle(.white.opacity(0.5)))
                .frame(width: w * 0.085, height: w * 0.085)
                .position(x: w * Self.chip.x, y: h * Self.chip.y)

            // SSD packages
            ForEach(0..<2, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color(white: 0.2))
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(heat(ssd).opacity(0.9), lineWidth: 1.5))
                    .frame(width: w * 0.05, height: h * 0.07)
                    .position(x: w * (0.65 + Double(i) * 0.065), y: h * 0.33)
            }

            // Fans
            ForEach(Array(zip(fans, fanCenters)), id: \.0.id) { fan, center in
                FanRotor(rpm: fan.rpm, minRPM: fan.minRPM ?? 0, maxRPM: fan.maxRPM.flatMap { $0 > 0 ? $0 : nil } ?? 6_000)
                    .frame(width: w * 0.2, height: w * 0.2)
                    .position(x: w * center.x, y: h * center.y)
            }

            // Battery cells
            ForEach(0..<6, id: \.self) { i in
                let column = i % 3, row = i / 3
                let x = [0.2, 0.5, 0.8][column]
                RoundedRectangle(cornerRadius: 6)
                    .fill(LinearGradient(colors: [Color(white: 0.24), Color(white: 0.17)], startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: 6).fill(heat(battery).opacity(0.18)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(heat(battery).opacity(0.6), lineWidth: 1.2))
                    .frame(width: w * 0.26, height: h * 0.2)
                    .position(x: w * x, y: h * (0.6 + Double(row) * 0.22))
            }

            // Speakers along the sides
            ForEach([0.035, 0.965], id: \.self) { x in
                Capsule()
                    .fill(Color(white: 0.08))
                    .overlay(Capsule().strokeBorder(Color(white: 0.3)))
                    .frame(width: w * 0.025, height: h * 0.4)
                    .position(x: w * x, y: h * 0.7)
            }
        }
        .frame(width: w, height: h)
    }

    private func bottomCase(_ size: CGSize) -> some View {
        let w = size.width, h = size.height
        return ZStack {
            RoundedRectangle(cornerRadius: w * 0.035)
                .fill(LinearGradient(colors: [Color(white: 0.78), Color(white: 0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: w * 0.035).strokeBorder(.white.opacity(0.6), lineWidth: 1.5))
            ForEach(Array([UnitPoint(x: 0.06, y: 0.08), UnitPoint(x: 0.94, y: 0.08),
                           UnitPoint(x: 0.06, y: 0.92), UnitPoint(x: 0.94, y: 0.92)].enumerated()), id: \.offset) { _, p in
                Circle().fill(Color(white: 0.25)).frame(width: w * 0.04, height: w * 0.04)
                    .position(x: w * p.x, y: h * p.y)
            }
            if !fans.isEmpty {
                // Intake vents along the hinge edge.
                Capsule().fill(Color(white: 0.4)).frame(width: w * 0.7, height: h * 0.015).position(x: w / 2, y: h * 0.05)
            }
            Text(model)
                .font(.system(size: w * 0.035, weight: .medium))
                .foregroundStyle(Color(white: 0.35))
        }
        .frame(width: w, height: h)
    }

    private func callouts(_ size: CGSize) -> some View {
        let w = size.width, h = size.height
        return ZStack {
            if let c = thermal?.cpuCelsius {
                callout("Chip \(Format.temperature(c, unit: unit))", color: heat(c))
                    .position(x: w * Self.chip.x, y: h * Self.chip.y - w * 0.085)
            }
            if let s = thermal?.ssdCelsius {
                callout("SSD \(Format.temperature(s, unit: unit))", color: heat(s))
                    .position(x: w * 0.68, y: h * 0.43)
            }
            if let b = thermal?.batteryCelsius {
                callout("Battery \(Format.temperature(b, unit: unit))", color: heat(b))
                    .position(x: w * 0.5, y: h * 0.71)
            }
            ForEach(Array(zip(fans, fanCenters)), id: \.0.id) { fan, center in
                callout(fan.rpm < 1 ? "Fan off" : "\(Int(fan.rpm.rounded()).formatted()) rpm", color: .white)
                    .position(x: w * center.x, y: h * center.y + w * 0.125)
            }
        }
        .frame(width: w, height: h)
    }

    private func callout(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.callout.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.75), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.6)))
            .fixedSize()
    }

    private func heat(_ celsius: Double) -> Color {
        GaugeColorScale.heat.color(at: (celsius - 30) / 80)
    }
}

// MARK: - Samples

enum TemperatureSamples {
    static let readings: [SensorReading] = {
        var r: [SensorReading] = []
        for i in 0..<16 { r.append(.init(key: String(format: "Tp%02X", i), celsius: 58 + Double(i % 5) * 1.3)) }
        for i in 0..<8 { r.append(.init(key: String(format: "Te%02X", i), celsius: 50 + Double(i % 3))) }
        for i in 0..<10 { r.append(.init(key: String(format: "Tg%02X", i), celsius: 47 + Double(i % 4) * 0.8)) }
        for i in 0..<12 { r.append(.init(key: String(format: "TD%02d", i), celsius: 41 + Double(i % 4) * 0.6)) }
        r += [.init(key: "TH0A", celsius: 39), .init(key: "TH0B", celsius: 38),
              .init(key: "TB0T", celsius: 31), .init(key: "TB1T", celsius: 31.4), .init(key: "TB2T", celsius: 30.8),
              .init(key: "TVMS", celsius: 72), .init(key: "TVS0", celsius: 45), .init(key: "TW0P", celsius: 52),
              .init(key: "TaLR", celsius: 36), .init(key: "TAOL", celsius: 33), .init(key: "TMVR", celsius: 48)]
        return r
    }()
}

#Preview("Temperatures, MacBook Pro") {
    var s = Snapshot.mock
    s.thermal?.fans = [Fan(id: 0, rpm: 3_200, minRPM: 2_317, maxRPM: 6_550)]
    return ScrollView {
        TemperaturesPageView(snapshot: s, model: "MacBook Pro", sampleReadings: TemperatureSamples.readings)
            .padding(28)
    }
    .frame(width: 1010, height: 1300)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}

#Preview("Temperatures, MacBook Air") {
    ScrollView {
        TemperaturesPageView(snapshot: .fanless, model: "MacBook Air", sampleReadings: TemperatureSamples.readings)
            .padding(28)
    }
    .frame(width: 1010, height: 1100)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}
