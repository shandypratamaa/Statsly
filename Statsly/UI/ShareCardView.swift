import AppKit
import SwiftUI
import StatslyCore
import UniformTypeIdentifiers

/// What goes on a share card. Never includes the serial number or network details.
struct ShareCardContent {
    var snapshot: Snapshot
    var hardware: HardwareReport?
    var modelName: String?
    /// Optional "this week" line from the weekly report.
    var week: WeeklyReport?
}

/// A 1200×675 image (fits X, Threads, Instagram landscape and Discord): your 3D Mac with live
/// stats in the current theme.
struct ShareCardImage: View {
    let content: ShareCardContent
    var showModel = true
    var showWeek = true
    var unit: TemperatureUnit = .celsius

    static let size = CGSize(width: 1200, height: 675)

    private var s: Snapshot { content.snapshot }
    private var chip: String? { content.hardware?.chipName }
    private var model: String { content.hardware?.modelName ?? content.modelName ?? "Mac" }
    private var fanCount: Int {
        FanLayout.fanCount(reported: s.thermal?.fans, model: content.hardware?.modelName ?? content.modelName, chipName: chip)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.card, Theme.background], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Theme.accent.opacity(0.22), .clear], center: UnitPoint(x: 0.78, y: 0.45),
                           startRadius: 0, endRadius: 520)
            RadialGradient(colors: [Theme.accent2.opacity(0.14), .clear], center: UnitPoint(x: 0.05, y: 1.0),
                           startRadius: 0, endRadius: 520)
            HStack(alignment: .center, spacing: 36) {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 14) {
                        StatslyLogo(lineWidth: 4).frame(width: 52, height: 52)
                        Text("STATSLY").font(.system(size: 30, weight: .heavy, design: .rounded)).tracking(4)
                    }
                    if showModel {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(model).font(.system(size: 40, weight: .bold))
                                .lineLimit(1).minimumScaleFactor(0.6)
                            if let chip {
                                Label(chip.replacingOccurrences(of: "Apple ", with: ""), systemImage: "apple.logo")
                                    .font(.system(size: 22, weight: .semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 6)
                                    .background(.white.opacity(0.08), in: Capsule())
                            }
                        }
                    }
                    Grid(alignment: .leading, horizontalSpacing: 26, verticalSpacing: 18) {
                        GridRow {
                            stat("cpu", "CPU", s.cpu.map { Format.percent($0.totalLoad) })
                            stat("thermometer.medium", "CPU temp", s.thermal?.cpuCelsius.map { Format.temperature($0, unit: unit) },
                                 tint: s.thermal?.cpuCelsius.map { GaugeColorScale.heat.color(at: ($0 - 30) / 80) })
                        }
                        GridRow {
                            stat("fan", "Fans", fanText)
                            stat("memorychip", "Memory", s.memory.map { Format.percent($0.usedFraction) })
                        }
                        GridRow {
                            stat("battery.75percent", "Battery", s.battery.map { b in
                                "\(Format.percent(b.level))\(b.health.map { " · \(Format.percent($0)) health" } ?? "")" })
                            stat("internaldrive", "Free space", s.storage.map { Format.storageBytes($0.availableBytes) })
                        }
                    }
                    if showWeek, let line = weekLine {
                        Label(line, systemImage: "calendar")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    Text("Made with Statsly · free Mac system monitor")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .frame(width: 520, alignment: .leading)
                MacCutawayView(snapshot: s, fanCount: fanCount, chip: ChipBadge.parse(chip), unit: unit, compact: true)
                    .frame(width: 560, height: 420)
            }
            .padding(48)
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        // A still image: no spinning, so the fans render crisply.
        .environment(\.animationsPaused, true)
    }

    private var fanText: String? {
        guard fanCount > 0 else { return "Fanless" }
        guard let top = s.thermal?.fans.map(\.rpm).max() else { return nil }
        return top < 1 ? "Idle" : "\(Int(top).formatted()) rpm"
    }

    private var weekLine: String? {
        guard let week = content.week, !week.isEmpty else { return nil }
        var parts: [String] = []
        if let hot = week.hottestDay {
            parts.append("Peak \(Format.temperature(hot.celsius, unit: unit)) on \(hot.day.date.formatted(.dateTime.weekday(.wide)))")
        }
        if let app = week.heatApp, app.whileHot { parts.append("\(app.name) made it hot") }
        parts.append(String(format: "%.0f h monitored", week.monitoredHours))
        return "This week: " + parts.joined(separator: " · ")
    }

    private func stat(_ icon: String, _ title: String, _ value: String?, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(title, systemImage: icon).font(.system(size: 16)).foregroundStyle(.white.opacity(0.6))
            Text(value ?? "–").font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(tint ?? .white)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(width: 247, alignment: .leading)
    }

    /// Renders at 2× for a sharp 2400×1350 PNG.
    @MainActor
    func render() -> NSImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 2
        renderer.proposedSize = ProposedViewSize(Self.size)
        return renderer.nsImage
    }
}

/// Sheet with a preview, a couple of options, and Copy / Save / Share.
struct ShareCardSheet: View {
    let content: ShareCardContent
    @Environment(\.dismiss) private var dismiss
    @AppStorage(SettingsKey.temperatureUnit) private var unit = SettingsDefaults.temperatureUnit
    @AppStorage("shareCard.showModel") private var showModel = true
    @AppStorage("shareCard.showWeek") private var showWeek = true
    @State private var copied = false

    private var card: ShareCardImage {
        ShareCardImage(content: content, showModel: showModel, showWeek: showWeek, unit: unit)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Share your Mac").font(.title2.weight(.bold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            card
                .scaleEffect(0.6, anchor: .topLeading)
                .frame(width: ShareCardImage.size.width * 0.6, height: ShareCardImage.size.height * 0.6, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
            HStack(spacing: 18) {
                Toggle("Show model and chip", isOn: $showModel)
                if content.week != nil { Toggle("Include this week", isOn: $showWeek) }
                Spacer()
            }
            .toggleStyle(.checkbox)
            Text("The image never includes your serial number, name or network details.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
            HStack(spacing: 10) {
                Spacer()
                Button { copy() } label: { Label(copied ? "Copied" : "Copy Image", systemImage: copied ? "checkmark" : "doc.on.doc") }
                Button { save() } label: { Label("Save…", systemImage: "square.and.arrow.down") }
                if let image = card.render() {
                    ShareLink(item: Image(nsImage: image), preview: SharePreview("Statsly", image: Image(nsImage: image))) {
                        Label("Share…", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                }
            }
            .controlSize(.large)
        }
        .padding(24)
        .frame(width: ShareCardImage.size.width * 0.6 + 48)
        .background(Theme.background)
        .environment(\.colorScheme, .dark)
    }

    private func png() -> Data? {
        guard let image = card.render(), let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private func copy() {
        guard let image = card.render() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        copied = true
    }

    private func save() {
        guard let data = png() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Statsly \(Date.now.formatted(.iso8601.year().month().day())).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? data.write(to: url, options: .atomic)
    }
}
