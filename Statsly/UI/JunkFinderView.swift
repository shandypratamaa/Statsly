import AppKit
import SwiftUI
import StatslyCore

/// Storage › Junk finder: lists old screenshots, unused PDFs and images, and old installers in
/// the folders you leave switched on. Nothing is removed unless you choose Move to Trash, and
/// the Trash keeps it until you empty it.
struct JunkFinderCard: View {
    @AppStorage(Pref.junkExcluded) private var excludedRaw = "iCloudDrive,externalDrives"
    @State private var results: [JunkItem]?
    @State private var scanning = false
    @State private var expanded: JunkKind?
    @State private var confirmKind: JunkKind?
    @State private var worker: Task<[JunkItem], Never>?

    private var excluded: Set<JunkLocation> {
        Set(excludedRaw.split(separator: ",").compactMap { JunkLocation(rawValue: String($0)) })
    }

    private var included: Set<JunkLocation> { Set(JunkLocation.allCases).subtracting(excluded) }

    var body: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                header
                locations
                if let results { resultsView(results) }
                Label("Statsly never removes files on its own. Move to Trash puts them in the Trash, so you can put them back.",
                      systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { confirmKind != nil }, set: { if !$0 { confirmKind = nil } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) {
                if let kind = confirmKind { trash(items(of: kind)) }
            }
        } message: {
            Text("They go to the Trash. Empty the Trash later to free the space, or put them back from there.")
        }
        .onDisappear { worker?.cancel() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "sparkles")
                .font(.system(size: 22))
                .foregroundStyle(Theme.accent)
                .frame(width: 46, height: 46)
                .background(Theme.accentDim, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("Junk finder").font(.title3.weight(.bold))
                Text("Old screenshots, PDFs and images you haven't opened in months, and leftover installers.")
                    .font(.callout)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if scanning {
                ProgressView().controlSize(.small)
                Button("Stop") { worker?.cancel() }
            } else {
                Button { scan() } label: {
                    Label(results == nil ? "Scan" : "Scan again", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(included.isEmpty)
            }
        }
    }

    // MARK: Locations

    private var locations: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Look in").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondaryText)
            FlowRow(spacing: 8) {
                ForEach(JunkLocation.allCases) { location in
                    let on = !excluded.contains(location)
                    Button { toggle(location) } label: {
                        Label(location.title, systemImage: on ? "checkmark.circle.fill" : location.symbol)
                            .font(.callout)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(on ? Theme.accent : Theme.secondaryText)
                            .background(on ? Theme.accentDim : .white.opacity(0.03), in: Capsule())
                            .overlay(Capsule().strokeBorder(on ? Theme.accent.opacity(0.6) : Theme.border))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(on ? "Skip \(location.title)" : "Include \(location.title)")
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private func toggle(_ location: JunkLocation) {
        var set = excluded
        if set.contains(location) { set.remove(location) } else { set.insert(location) }
        excludedRaw = JunkLocation.allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")
    }

    // MARK: Results

    @ViewBuilder
    private func resultsView(_ results: [JunkItem]) -> some View {
        if results.isEmpty {
            Label("Nothing to clean up in the folders you chose.", systemImage: "checkmark.seal")
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 60)
        } else {
            let total = results.reduce(UInt64(0)) { $0 + $1.bytes }
            Text("\(Format.storageBytes(total)) in \(results.count) files")
                .font(.headline)
            VStack(spacing: 0) {
                ForEach(JunkKind.allCases) { kind in
                    let list = items(of: kind)
                    if !list.isEmpty {
                        kindRow(kind, list)
                        if kind != JunkKind.allCases.last { Divider().overlay(Theme.border) }
                    }
                }
            }
            .background(.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border))
        }
    }

    private func kindRow(_ kind: JunkKind, _ list: [JunkItem]) -> some View {
        let bytes = list.reduce(UInt64(0)) { $0 + $1.bytes }
        let open = expanded == kind
        return VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.snappy) { expanded = open ? nil : kind } } label: {
                HStack(spacing: 14) {
                    Image(systemName: kind.symbol).font(.system(size: 18)).foregroundStyle(Theme.accent).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(.body.weight(.semibold))
                        Text(kind.explanation).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(Format.storageBytes(bytes)).font(.body.weight(.semibold)).monospacedDigit()
                        Text("\(list.count) files").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    Image(systemName: "chevron.right").rotationEffect(.degrees(open ? 90 : 0)).foregroundStyle(Theme.secondaryText)
                }
                .padding(14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(spacing: 0) {
                    ForEach(list.prefix(100)) { item in fileRow(item) }
                    HStack {
                        if list.count > 100 {
                            Text("Showing the largest 100 of \(list.count).").font(.caption).foregroundStyle(Theme.tertiaryText)
                        }
                        Spacer()
                        Button("Move all \(list.count) to Trash…", role: .destructive) { confirmKind = kind }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .transition(.opacity)
            }
        }
    }

    private func fileRow(_ item: JunkItem) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                .resizable()
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                Text("\(item.url.deletingLastPathComponent().path(percentEncoded: false)) · used \(item.lastUsed.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Text(Format.storageBytes(item.bytes)).monospacedDigit().foregroundStyle(Theme.secondaryText)
            Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.borderless)
                .help("Show in Finder")
            Button { trash([item]) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .help("Move to Trash")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    // MARK: Actions

    private func items(of kind: JunkKind) -> [JunkItem] { (results ?? []).filter { $0.kind == kind } }

    private var confirmTitle: String {
        guard let kind = confirmKind else { return "" }
        let list = items(of: kind)
        return "Move \(list.count) files (\(Format.storageBytes(list.reduce(0) { $0 + $1.bytes }))) to the Trash?"
    }

    private func scan() {
        let locations = included
        scanning = true
        // Detached so the walk stays off the main thread; Stop cancels it (it checks between files).
        let task = Task.detached(priority: .userInitiated) { JunkScanner.scan(locations) }
        worker = task
        Task {
            results = await task.value
            scanning = false
        }
    }

    /// Moves the chosen files to the Trash (put back is possible from there).
    private func trash(_ chosen: [JunkItem]) {
        var moved = Set<URL>()
        for item in chosen where (try? FileManager.default.trashItem(at: item.url, resultingItemURL: nil)) != nil {
            moved.insert(item.url)
        }
        withAnimation(.snappy) { results?.removeAll { moved.contains($0.url) } }
        DiagnosticsLog.info("junk finder: moved \(moved.count) files to Trash")
    }
}
