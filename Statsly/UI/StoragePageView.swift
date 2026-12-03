import AppKit
import Charts
import SwiftUI
import StatslyCore

/// "Storage" page: startup disk capacity, a measured breakdown of where the space goes,
/// live disk activity, and a read-only large-file finder.
struct StoragePageView: View {
    let snapshot: Snapshot
    var hardware: HardwareReport?
    var diskHistory: [RatePoint]
    var scanner: StorageScanner

    @State private var largeFiles: [LargeFileFinder.Item]?
    @State private var largeFolder: URL?
    @State private var findingLarge = false

    @AppStorage(Pref.availableStorage) private var showAvailable = true
    @AppStorage(Pref.diskUsage) private var showUsage = true
    @AppStorage(Pref.externalDrives) private var showExternal = true
    @State private var externalDrives: [ExternalDrive] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if showAvailable, let storage = snapshot.storage {
                capacityCard(storage)
            }
            if showExternal, !externalDrives.isEmpty {
                externalCard
            }
            HStack(alignment: .top, spacing: 18) {
                if showUsage { breakdownCard }
                VStack(alignment: .leading, spacing: 14) {
                    RateHistoryCard(
                        title: "Disk activity",
                        subtitle: "Current disk read and write speeds with history.",
                        symbol: "internaldrive",
                        points: diskHistory,
                        first: ("Read", "arrow.down.doc", snapshot.storage?.readBytesPerSecond),
                        second: ("Write", "arrow.up.doc", snapshot.storage?.writeBytesPerSecond))
                    Label("Network rates are on the Network page.", systemImage: "info.circle")
                        .font(.callout)
                        .foregroundStyle(Theme.tertiaryText)
                        .padding(.leading, 6)
                }
                .frame(width: 470)
            }
            JunkFinderSummaryCard()
        }
        .sheet(isPresented: Binding(get: { largeFiles != nil }, set: { if !$0 { largeFiles = nil } })) {
            largeFilesSheet
        }
        .task(id: showExternal) {
            // Re-read mounted volumes every 10 s while the page is open (cheap: no disk scan).
            while showExternal, !Task.isCancelled {
                externalDrives = await Task.detached(priority: .utility) { ExternalDrive.read() }.value
                try? await Task.sleep(for: .seconds(10))
            }
        }
        .onAppear {
            // Refresh a stale breakdown in the background; the first scan waits for the button
            // because macOS asks for access to Documents, Desktop and Downloads.
            if scanner.breakdown != nil, scanner.isStale { scanner.scan() }
        }
    }

    // MARK: External drives

    private var externalCard: some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                Label("External drives", systemImage: "externaldrive").font(.title3.weight(.bold))
                ForEach(externalDrives) { drive in
                    HStack(spacing: 14) {
                        Image(systemName: drive.isRemovable ? "externaldrive.fill" : "externaldrive.connected.to.line.below")
                            .font(.title2)
                            .foregroundStyle(Theme.accent)
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(drive.name).font(.headline)
                                Spacer()
                                Text("\(Format.storageBytes(drive.available)) free of \(Format.storageBytes(drive.total))")
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.08))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(drive.usedFraction >= 0.9 ? GaugeColorScale.red : Theme.accent)
                                            .frame(width: max(8, geo.size.width * drive.usedFraction))
                                    }
                            }
                            .frame(height: 8)
                        }
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([drive.url])
                        } label: { Image(systemName: "magnifyingglass") }
                            .buttonStyle(.borderless)
                            .help("Show in Finder")
                    }
                }
            }
        }
    }

    // MARK: Capacity

    private func capacityCard(_ storage: StorageStats) -> some View {
        let used = storage.usedFraction
        return DashCard(padding: 24) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 22) {
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 50, weight: .light))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 80)
                    VStack(alignment: .leading, spacing: 4) {
                        Text((hardware?.storageModel ?? "Startup disk").uppercased())
                            .font(.title3)
                            .foregroundStyle(Theme.secondaryText)
                        HStack(alignment: .firstTextBaseline, spacing: 14) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Format.storageBytes(storage.availableBytes))
                                    .font(.system(size: 42, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .contentTransition(.numericText())
                                Text("free").font(.system(size: 30, weight: .medium))
                            }
                            Rectangle().fill(Theme.border).frame(width: 1, height: 30)
                            Text("of \(Format.storageBytes(storage.totalBytes)) total")
                                .font(.title2)
                                .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    Spacer(minLength: 12)
                    if let health = hardware?.storageHealth {
                        Rectangle().fill(Theme.border).frame(width: 1, height: 70)
                        smartBadge(health)
                    }
                }
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.08))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(used >= 0.9 ? GaugeColorScale.red : (used >= 0.8 ? GaugeColorScale.yellow : Theme.accent))
                                .frame(width: max(10, geo.size.width * used))
                        }
                }
                .frame(height: 14)
                Text("\(Format.percent(used)) used · \(Format.percent(1 - used)) free")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
    }

    private func smartBadge(_ health: String) -> some View {
        let ok = health.localizedCaseInsensitiveContains("verified")
        return HStack(spacing: 14) {
            Image(systemName: ok ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.system(size: 30))
                .foregroundStyle(ok ? Theme.accent : GaugeColorScale.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("S.M.A.R.T. \(health.capitalized)").font(.title3.weight(.bold))
                Text("Pass/fail only.").foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    // MARK: Breakdown

    private var breakdownCard: some View {
        DashCard(padding: 24) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Where your space is used").font(.title2.weight(.bold))
                    Spacer()
                    if scanner.breakdown != nil {
                        Button {
                            scanner.scan()
                        } label: {
                            Label(scanner.scanning ? "Scanning…" : "Rescan", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.secondaryText)
                        .disabled(scanner.scanning)
                    }
                }
                if let breakdown = scanner.breakdown {
                    Group {
                        if scanner.scanning, let progress = scanner.progress {
                            Label(progress, systemImage: "hourglass")
                        } else {
                            Text("Measured on this Mac \(breakdown.scannedAt.formatted(.relative(presentation: .named))). Parts add up to the space used on the disk.")
                        }
                    }
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    breakdownRows(breakdown)
                } else {
                    firstScanPrompt
                }
                largeFilesButton
            }
        }
    }

    private var firstScanPrompt: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Statsly measures your folders and APFS volumes to show exactly what takes up space. Nothing leaves this Mac.")
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text("macOS will ask once for access to Documents, Desktop and Downloads. If you decline, that space is counted under System Data.")
                .font(.callout)
                .foregroundStyle(Theme.tertiaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                scanner.scan()
            } label: {
                Label(scanner.scanning ? (scanner.progress ?? "Scanning…") : "Scan storage", systemImage: "magnifyingglass")
                    .fontWeight(.semibold)
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
            .disabled(scanner.scanning)
            if scanner.failed {
                Text("Couldn't read the disk layout.").font(.callout).foregroundStyle(GaugeColorScale.red)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
    }

    private func breakdownRows(_ b: StorageBreakdown) -> some View {
        let total = Double(max(b.capacityBytes, 1))
        let largest = Double(b.items.first?.bytes ?? 1)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(b.items) { item in
                HStack(spacing: 16) {
                    Image(systemName: item.category.symbol)
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 46, height: 46)
                        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(item.category.title).font(.title3.weight(.semibold))
                            Spacer()
                            Text(Format.storageBytes(item.bytes))
                                .font(.title3.monospacedDigit())
                        }
                        GeometryReader { geo in
                            Capsule().fill(.white.opacity(0.08))
                                .overlay(alignment: .leading) {
                                    Capsule().fill(item.category == .purgeable ? Theme.accent.opacity(0.45) : Theme.accent)
                                        .frame(width: max(8, geo.size.width * Double(item.bytes) / largest))
                                }
                        }
                        .frame(height: 10)
                    }
                    Text(String(format: "%.1f%%", Double(item.bytes) / total * 100))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 56, alignment: .trailing)
                }
                .help(item.category.detail)
            }
            Rectangle().fill(Theme.border).frame(height: 1)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Total used").font(.title3.weight(.semibold))
                    if b.items.contains(where: { $0.category == .purgeable }) {
                        Text("Includes purgeable space, which the free figure above counts as free.")
                            .font(.caption)
                            .foregroundStyle(Theme.tertiaryText)
                    }
                }
                Spacer()
                Text(Format.storageBytes(b.usedBytes))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text(String(format: "%.1f%%", Double(b.usedBytes) / total * 100))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 56, alignment: .trailing)
            }
            if !b.unreadable.isEmpty {
                Label("Couldn't fully read \(b.unreadable.joined(separator: ", ")); that space is counted in System Data. Give Statsly Full Disk Access in System Settings › Privacy & Security for an exact split.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Large files

    private var largeFilesButton: some View {
        Button(action: pickFolder) {
            HStack(spacing: 16) {
                Image(systemName: "folder")
                    .font(.system(size: 26))
                VStack(alignment: .leading, spacing: 2) {
                    Text(findingLarge ? "Looking for large files…" : "Review large files")
                        .font(.title3.weight(.bold))
                    Text("Scan a folder you choose. Statsly only lists files; it never deletes anything.")
                        .font(.callout)
                }
                Spacer()
                if findingLarge { ProgressView().controlSize(.small) }
                else { Image(systemName: "chevron.right").font(.title3.weight(.semibold)) }
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(findingLarge)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Scan"
        panel.message = "Choose a folder to look for large files in."
        panel.directoryURL = URL.homeDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        findingLarge = true
        largeFolder = url
        Task {
            let items = await Task.detached(priority: .userInitiated) { LargeFileFinder.largest(in: url) }.value
            largeFiles = items
            findingLarge = false
        }
    }

    private var largeFilesSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Largest files").font(.title2.weight(.bold))
                    Text(largeFolder?.path(percentEncoded: false) ?? "")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Done") { largeFiles = nil }.keyboardShortcut(.defaultAction)
            }
            if largeFiles?.isEmpty ?? true {
                Text("No files found.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List(largeFiles ?? []) { item in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                            .resizable()
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.url.lastPathComponent).lineLimit(1)
                            Text(item.url.deletingLastPathComponent().path(percentEncoded: false))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text(Format.storageBytes(item.bytes)).monospacedDigit()
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([item.url])
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .buttonStyle(.borderless)
                        .help("Show in Finder")
                    }
                }
                .frame(minHeight: 360)
            }
            Text("Review in Finder and delete only what you're sure you don't need.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(20)
        .frame(width: 640)
    }
}

// MARK: - Rate history card

/// Two live rates (disk read/write or network down/up) with sparkline tiles and a chart
/// over the last minute, 5 minutes or hour.
struct RateHistoryCard: View {
    let title: String
    let subtitle: String
    let symbol: String
    let points: [RatePoint]
    let first: (label: String, symbol: String, value: Double?)
    let second: (label: String, symbol: String, value: Double?)
    /// `.inline`: big values in one row above a taller chart (Network page).
    var layout: Layout = .tiles
    var chartHeight: CGFloat = 200

    enum Layout { case tiles, inline }

    enum Range: Double, CaseIterable, Identifiable {
        case minute = 60, fiveMinutes = 300, hour = 3600
        var id: Double { rawValue }
        var title: String {
            switch self {
            case .minute: "Last minute"
            case .fiveMinutes: "5 minutes"
            case .hour: "1 hour"
            }
        }
    }

    @State private var range: Range = .minute

    private static let secondColor = Color(red: 0.55, green: 0.85, blue: 0.95)

    var body: some View {
        let window = visible
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Image(systemName: symbol)
                        .font(.system(size: layout == .inline ? 34 : 26))
                        .foregroundStyle(.white.opacity(0.85))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(layout == .inline ? .title.weight(.bold) : .title2.weight(.bold))
                        Text(subtitle).font(layout == .inline ? .title3 : .body).foregroundStyle(Theme.secondaryText)
                    }
                }
                if layout == .inline {
                    Rectangle().fill(Theme.border).frame(height: 1)
                    HStack(spacing: 0) {
                        inlineValue(first, color: Theme.accent)
                        Rectangle().fill(Theme.border).frame(width: 1, height: 44)
                        inlineValue(second, color: Self.secondColor)
                            .padding(.leading, 40)
                    }
                    Rectangle().fill(Theme.border).frame(height: 1)
                }
                HStack(spacing: 4) {
                    ForEach(Range.allCases) { r in
                        let selected = r == range
                        Button { range = r } label: {
                            Text(r.title)
                                .font(.callout.weight(selected ? .semibold : .regular))
                                .frame(maxWidth: .infinity)
                                .frame(height: 32)
                                .background(selected ? Theme.accent.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? Theme.accent.opacity(0.6) : .clear))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border))

                if layout == .tiles {
                    HStack(spacing: 12) {
                        tile(first.label, first.symbol, first.value, values: window.map(\.first), color: Theme.accent)
                        tile(second.label, second.symbol, second.value, values: window.map(\.second), color: Self.secondColor)
                    }
                }
                chart(window)
                HStack(spacing: 18) {
                    legend(first.label, Theme.accent)
                    legend(second.label, Self.secondColor)
                }
            }
        }
    }

    private var visible: [RatePoint] {
        guard let last = points.last?.date else { return [] }
        let start = last.addingTimeInterval(-range.rawValue)
        let window = points.filter { $0.date >= start }
        // Keep charts light: at most ~240 points.
        guard window.count > 240 else { return window }
        let step = Double(window.count) / 240
        return (0..<240).map { window[Int(Double($0) * step)] }
    }

    private func tile(_ label: String, _ symbol: String, _ value: Double?, values: [Double], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.85))
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).foregroundStyle(Theme.secondaryText)
                    Text(value.map { Format.rate(bytesPerSecond: $0) } ?? "–")
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            Sparkline(values: values, color: color)
                .frame(height: 26)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
    }

    private func chart(_ window: [RatePoint]) -> some View {
        let now = window.last?.date ?? .now
        return Chart {
            ForEach(window, id: \.date) { p in
                LineMark(x: .value("Seconds", -now.timeIntervalSince(p.date)), y: .value("Rate", p.first),
                         series: .value("Series", first.label))
                    .foregroundStyle(Theme.accent)
                LineMark(x: .value("Seconds", -now.timeIntervalSince(p.date)), y: .value("Rate", p.second),
                         series: .value("Series", second.label))
                    .foregroundStyle(Self.secondColor)
            }
        }
        .chartXScale(domain: -range.rawValue...0)
        .chartXAxis {
            AxisMarks(values: [-range.rawValue, -range.rawValue * 0.75, -range.rawValue * 0.5, -range.rawValue * 0.25, 0]) { value in
                AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundStyle(.white.opacity(0.08))
                let s = value.as(Double.self) ?? 0
                // Edge labels hang inward so "Now" and "1m ago" aren't clipped.
                AxisValueLabel(anchor: s >= -0.5 ? .topTrailing : (s <= -range.rawValue + 0.5 ? .topLeading : .top)) {
                    Text(s >= -0.5 ? "Now" : Self.ago(-s) + (s <= -range.rawValue + 0.5 ? " ago" : ""))
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.06))
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(Format.rate(bytesPerSecond: v)).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .frame(height: chartHeight)
        .overlay {
            if window.count < 2 {
                Text("Collecting data…").foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func inlineValue(_ item: (label: String, symbol: String, value: Double?), color: Color) -> some View {
        HStack(spacing: 18) {
            Image(systemName: item.symbol)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.white.opacity(0.85))
            Text(item.label)
                .font(.title2)
                .foregroundStyle(.white.opacity(0.8))
            Text(item.value.map { Format.rate(bytesPerSecond: $0) } ?? "–")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(color)
                .contentTransition(.numericText())
                .padding(.leading, 12)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func ago(_ seconds: Double) -> String {
        seconds >= 60 ? "\(Int((seconds / 60).rounded()))m" : "\(Int(seconds.rounded()))s"
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(label)
        }
    }
}

/// Minimal line for the rate tiles.
private struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        Canvas { context, size in
            guard values.count > 1 else { return }
            let top = max(values.max() ?? 1, 1)
            var path = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: size.width * Double(i) / Double(values.count - 1),
                                 y: size.height - size.height * v / top)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
        }
    }
}
