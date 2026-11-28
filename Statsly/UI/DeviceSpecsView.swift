import SwiftUI
import StatslyCore

/// "Device" page: the hardware report inside the dashboard.
/// Serial number: masked until revealed, left out of copy/export unless opted in.
struct DeviceSpecsView: View {
    let report: HardwareReport
    /// Current readings, used only for the exported image card.
    var live: Snapshot? = nil

    @State private var revealSerial = false
    @State private var includeSerial = false
    @State private var copied = false
    /// Read when the page opens (and on Refresh), not every tick.
    @State private var usb: [USBDevices.Device]?
    /// Previews/screenshots can supply devices instead of reading the real ones.
    var sampleUSB: [USBDevices.Device]? = nil

    private let tileColumns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 4)
    @State private var selectedTab = "Chip"
    @State private var showCaches = false
    @Namespace private var tabNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            hero
            keyTiles
            hardwareDetails
            usbCard
            DashCard(padding: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Include serial number when copying or exporting", isOn: $includeSerial)
                    Text("Clock speeds come from the chip's frequency tables and may differ from marketing figures. Memory bandwidth is Apple's published spec, not a measurement.")
                        .font(.caption)
                        .foregroundStyle(Theme.tertiaryText)
                }
            }
        }
    }

    // MARK: USB

    private var usbCard: some View {
        DashCard(padding: 18) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("USB DEVICES")
                        .font(.caption.weight(.bold))
                        .tracking(1.2)
                        .foregroundStyle(Theme.accent)
                    Spacer()
                    Button {
                        loadUSB()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.secondaryText)
                }
                .padding(.bottom, 10)
                let devices = sampleUSB ?? usb ?? []
                if devices.isEmpty {
                    Text(usb == nil && sampleUSB == nil ? "Reading…" : "No USB devices connected.")
                        .foregroundStyle(Theme.secondaryText)
                        .padding(.vertical, 8)
                }
                ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                    if index > 0 { Rectangle().fill(Theme.border).frame(height: 1) }
                    HStack(spacing: 14) {
                        Image(systemName: "cable.connector")
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.name)
                            if let vendor = device.vendor {
                                Text(vendor).font(.caption).foregroundStyle(Theme.tertiaryText)
                            }
                        }
                        Spacer()
                        if let speed = device.speed {
                            Text(speed).font(.callout).foregroundStyle(Theme.secondaryText)
                        }
                        if let mA = device.powerMA {
                            Text("\(mA) mA")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                                .frame(width: 70, alignment: .trailing)
                        }
                    }
                    .font(.callout)
                    .padding(.vertical, 8)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .onAppear { if usb == nil { loadUSB() } }
    }

    private func loadUSB() {
        Task {
            usb = await Task.detached(priority: .utility) { USBDevices.read() }.value
        }
    }

    // MARK: Hero

    private var hero: some View {
        DashCard(padding: 0) {
            HStack(alignment: .center, spacing: 32) {
                ChipBadgeView(badge: ChipBadge.parse(report.chipName))
                    .frame(width: 170, height: 170)
                Rectangle().fill(Theme.border).frame(width: 1, height: 110)
                VStack(alignment: .leading, spacing: 10) {
                    Text(report.chipName ?? report.modelName ?? "Mac")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text(subtitle)
                        .font(.title3)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    HStack(spacing: 14) {
                        Button {
                            HardwareExport.copyText(report, includeSerial: includeSerial)
                            copied = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.5))
                                copied = false
                            }
                        } label: {
                            heroButtonLabel(copied ? "Copied" : "Copy as Text",
                                            icon: copied ? "checkmark" : "doc.on.doc", chevron: false)
                        }
                        .buttonStyle(.plain)
                        Menu {
                            Button("JSON…") { HardwareExport.exportJSON(report, includeSerial: includeSerial) }
                            Button("Image (PNG)…") { HardwareExport.exportPNG(report, includeSerial: includeSerial, live: live) }
                        } label: {
                            heroButtonLabel("Export", icon: "square.and.arrow.up", chevron: true)
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plain)
                        .menuIndicator(.hidden)
                        .fixedSize()
                    }
                    .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 24)
            .background(alignment: .trailing) { HeroWave().allowsHitTesting(false) }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        }
    }

    private func heroButtonLabel(_ title: String, icon: String, chevron: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
            Text(title)
            if chevron { Image(systemName: "chevron.down").font(.caption.weight(.semibold)) }
        }
        .font(.body)
        .padding(.horizontal, 18)
        .frame(height: 38)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.12)))
        .contentShape(Rectangle())
    }

    private var subtitle: String {
        let os = report.osVersion.map { v in "macOS " + (report.osBuild.map { "\(v) (\($0))" } ?? v) }
        return [report.modelName, report.modelIdentifier, os].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Key tiles

    private var keyTiles: some View {
        LazyVGrid(columns: tileColumns, spacing: 18) {
            tile("CPU", "cpu",
                 report.totalCores.map { "\($0) cores" },
                 [[report.performanceCores.map { "\($0)P" }, report.efficiencyCores.map { "\($0)E" }]
                    .compactMap { $0 }.joined(separator: " + "),
                  report.performanceMaxMHz.map { "up to \(Format.clock(mhz: Double($0)))" } ?? ""]
                    .filter { !$0.isEmpty }.joined(separator: " / "))
            if UserDefaults.standard.bool(forKey: Pref.gpuInfo) {
                tile("Graphics", "square.grid.2x2",
                     report.gpuCores.map { "\($0) cores" },
                     report.metalSupport ?? "")
            }
            tile("Memory", "memorychip",
                 report.memoryBytes.map { Format.bytes($0) },
                 [report.memoryType, report.memoryBandwidthGBps.map { "\(Int($0.rounded())) GB/s" }]
                    .compactMap { $0 }.joined(separator: " / "))
            tile("Storage", "internaldrive",
                 report.storageCapacity,
                 report.storageHealth.map { "S.M.A.R.T. \($0.lowercased())" } ?? "")
        }
    }

    private func tile(_ title: String, _ icon: String, _ value: String?, _ detail: String) -> some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 22))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 28)
                    Text(title).font(.title3).foregroundStyle(.white.opacity(0.85))
                }
                Text(value ?? "n/a")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(detail.isEmpty ? " " : detail)
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Hardware details (tabs)

    private struct DetailTab: Identifiable, Hashable {
        var section: HardwareReport.Section
        var id: String { section.title }
        var title: String { section.title == "Chip" ? "Processor" : section.title }
        var icon: String {
            switch section.title {
            case "Chip": "cpu"
            case "Graphics": "square.grid.2x2"
            case "Memory": "memorychip"
            case "Storage": "internaldrive"
            case "System": "laptopcomputer"
            default: "display"
            }
        }
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    private var detailTabs: [DetailTab] {
        let order = ["Chip", "Graphics", "Memory", "Storage", "System"]
            .filter { $0 != "Graphics" || UserDefaults.standard.bool(forKey: Pref.gpuInfo) }
        let sections = report.sections(includeSerial: false)
        let main = order.compactMap { title in sections.first { $0.title == title } }
        let displays = sections.filter { $0.title.hasPrefix("Display") }
        return (main + displays).map(DetailTab.init)
    }

    private var hardwareDetails: some View {
        let tabs = detailTabs
        let current = tabs.first { $0.id == selectedTab } ?? tabs.first
        return DashCard(padding: 24) {
            VStack(alignment: .leading, spacing: 18) {
                Text("Hardware details").font(.title2.weight(.bold))
                HStack(spacing: 4) {
                    ForEach(tabs) { tab in
                        let selected = tab.id == current?.id
                        Button {
                            withAnimation(.snappy(duration: 0.2)) { selectedTab = tab.id }
                        } label: {
                            Label(tab.title, systemImage: tab.icon)
                                .font(.body.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .white : .white.opacity(0.75))
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(Theme.accent.opacity(0.35))
                                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent.opacity(0.6)))
                                            .shadow(color: Theme.accent.opacity(0.35), radius: 8)
                                            .matchedGeometryEffect(id: "tab", in: tabNamespace)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.border))

                if let current {
                    detailRows(current.section)
                        .id(current.id)
                        .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private func detailRows(_ section: HardwareReport.Section) -> some View {
        let cacheLabels = Set(report.caches.map(\.label))
        let rows = section.title == "Chip" ? section.rows.filter { !cacheLabels.contains($0.label) } : section.rows
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { divider }
                specRow(row.label) {
                    HStack(spacing: 8) {
                        if let note = row.note {
                            Text(note).font(.caption).foregroundStyle(Theme.tertiaryText)
                        }
                        Text(row.value)
                            .foregroundStyle(row.value == "n/a" ? Theme.tertiaryText : .white)
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if section.title == "Chip", !report.caches.isEmpty {
                divider
                specRow("Cache details") {
                    Button {
                        showCaches.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Text("View cache sizes")
                            Image(systemName: "chevron.right").font(.callout.weight(.semibold))
                        }
                        .foregroundStyle(Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $showCaches, arrowEdge: .trailing) { cachePopover }
                }
            }
            if section.title == "System" {
                divider
                specRow("Serial number") {
                    HStack(spacing: 8) {
                        Text(revealSerial ? (report.serialNumber ?? "n/a") : "••••••••••")
                            .monospaced()
                            .textSelection(.enabled)
                        Button {
                            revealSerial.toggle()
                        } label: {
                            Image(systemName: revealSerial ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.secondaryText)
                        .help(revealSerial ? "Hide serial number" : "Show serial number")
                        .accessibilityLabel(revealSerial ? "Hide serial number" : "Show serial number")
                    }
                }
            }
        }
    }

    private var cachePopover: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Cache sizes").font(.headline).padding(.bottom, 8)
            ForEach(Array(report.caches.enumerated()), id: \.offset) { index, cache in
                if index > 0 { Rectangle().fill(.separator).frame(height: 1) }
                HStack {
                    Text(cache.label).foregroundStyle(.secondary)
                    Spacer(minLength: 24)
                    Text(Format.bytes(cache.bytes)).monospacedDigit()
                }
                .padding(.vertical, 6)
            }
        }
        .padding(16)
        .frame(minWidth: 260)
    }

    private var divider: some View {
        Rectangle().fill(Theme.border).frame(height: 1)
    }

    private func specRow(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).foregroundStyle(.white.opacity(0.85))
            Spacer(minLength: 8)
            value()
                .multilineTextAlignment(.trailing)
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Chip badge

/// The chip as a package with pins: Apple logo and family ("M4"), with the tier ("PRO", "MAX",
/// "ULTRA") underneath when there is one. Intel and unknown chips show a plain chip glyph.
struct ChipBadgeView: View {
    let badge: ChipBadge

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            let body = side * 0.62
            let pinLength = side * 0.1
            let pinCount = 5
            ZStack {
                pins(count: pinCount, length: pinLength, span: body * 0.72)
                    .offset(y: -(body / 2 + pinLength / 2 + 2))
                pins(count: pinCount, length: pinLength, span: body * 0.72)
                    .offset(y: body / 2 + pinLength / 2 + 2)
                pins(count: pinCount, length: pinLength, span: body * 0.72)
                    .rotationEffect(.degrees(90))
                    .offset(x: -(body / 2 + pinLength / 2 + 2))
                pins(count: pinCount, length: pinLength, span: body * 0.72)
                    .rotationEffect(.degrees(90))
                    .offset(x: body / 2 + pinLength / 2 + 2)

                RoundedRectangle(cornerRadius: body * 0.16)
                    .fill(LinearGradient(colors: [Color(white: 0.16), Color(white: 0.08)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay(RoundedRectangle(cornerRadius: body * 0.16)
                        .strokeBorder(Theme.accent.opacity(0.85), lineWidth: 2.5))
                    .shadow(color: Theme.accent.opacity(0.45), radius: 10)
                    .frame(width: body, height: body)

                VStack(spacing: body * 0.02) {
                    HStack(spacing: body * 0.03) {
                        if badge.isAppleSilicon {
                            Image(systemName: "apple.logo")
                                .font(.system(size: body * 0.24, weight: .regular))
                        }
                        Text(badge.family)
                            .font(.system(size: body * (badge.family.count > 3 ? 0.17 : 0.24), weight: .semibold, design: .rounded))
                    }
                    if let tier = badge.tier {
                        Text(tier.uppercased())
                            .font(.system(size: body * 0.1, weight: .bold, design: .rounded))
                            .tracking(body * 0.02)
                            .foregroundStyle(Theme.accent)
                    }
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .frame(width: body * 0.86)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityElement()
        .accessibilityLabel(["Apple", badge.family, badge.tier].compactMap { $0 }.joined(separator: " "))
    }

    private func pins(count: Int, length: CGFloat, span: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(Theme.accent.opacity(0.85))
                    .frame(width: 3, height: length)
                if i < count - 1 { Spacer(minLength: 0) }
            }
        }
        .frame(width: span, height: length)
    }
}

/// Soft green wave in the hero's right corner.
private struct HeroWave: View {
    var body: some View {
        Canvas { context, size in
            func wave(lift: CGFloat) -> Path {
                var p = Path()
                p.move(to: CGPoint(x: size.width * 0.45, y: size.height))
                p.addCurve(to: CGPoint(x: size.width, y: size.height * (0.05 + lift)),
                           control1: CGPoint(x: size.width * 0.72, y: size.height * 0.95),
                           control2: CGPoint(x: size.width * 0.78, y: size.height * (0.15 + lift)))
                p.addLine(to: CGPoint(x: size.width, y: size.height))
                p.closeSubpath()
                return p
            }
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [Theme.accent.opacity(0), Theme.accent.opacity(0.28)]),
                startPoint: CGPoint(x: size.width * 0.5, y: size.height),
                endPoint: CGPoint(x: size.width, y: 0))
            context.fill(wave(lift: 0.25), with: shading)
            context.opacity = 0.7
            context.fill(wave(lift: 0), with: shading)
        }
        .frame(width: 560)
    }
}

#Preview("Device") {
    ScrollView {
        DeviceSpecsView(report: .mock, live: .mock).padding(28)
    }
    .frame(width: 1000, height: 1100)
    .background(Theme.background)
    .foregroundStyle(.white)
    .environment(\.colorScheme, .dark)
}

#Preview("Nothing readable") {
    DeviceSpecsView(report: HardwareReport()).padding(28)
        .frame(width: 1000)
        .background(Theme.background)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
}
