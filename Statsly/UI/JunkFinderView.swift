import AppKit
import QuickLookThumbnailing
import SwiftUI
import StatslyCore

// Junk Finder page (Health › Junk Finder): storage discovery. Shows what takes space and why,
// with search, filters and previews. Nothing is changed unless you choose Move to Trash for a
// file, and the Trash keeps it until you empty it.

struct JunkFinderPage: View {
    @State private var store = FileDiscoveryStore.shared
    @AppStorage(Pref.junkExcluded) private var excludedRaw = "iCloudDrive,externalDrives"
    @AppStorage(Pref.junkCustomFolders) private var customRaw = ""

    @State private var category: DiscoveryCategory?
    @State private var search = ""
    @State private var formats: Set<String> = []
    @State private var folderFilter: String?
    @State private var sort: DiscoverySort = .size
    @State private var byFolder = false
    @State private var selection: String?
    @State private var confirmTrash: [DiscoveredFile] = []
    @State private var askingAccess = false
    @State private var stillDenied: [String]?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let result = store.result {
                ForEach(DiscoveryCategory.Group.allCases) { group in
                    categoryGroup(group, result)
                }
                browser(result)
            } else if !store.isScanning {
                emptyState
            }
        }
        .confirmationDialog(trashTitle, isPresented: Binding(get: { !confirmTrash.isEmpty }, set: { if !$0 { confirmTrash = [] } }),
                            titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { trash(confirmTrash) }
        } message: {
            Text("They go to the Trash, where you can put them back. Statsly never deletes anything itself.")
        }
    }

    // MARK: Header

    private var header: some View {
        DashCard(padding: 22) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "sparkle.magnifyingglass")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 48, height: 48)
                        .background(Theme.accentDim, in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Find what's taking space").font(.title2.weight(.bold))
                        Text(subtitle).font(.callout).foregroundStyle(Theme.secondaryText)
                    }
                    Spacer()
                    if store.isScanning {
                        Button("Stop") { store.cancel() }
                    } else {
                        Button { store.scan() } label: {
                            Label(store.result == nil ? "Scan" : "Scan again", systemImage: "magnifyingglass")
                                .padding(.horizontal, 6)
                        }
                        .buttonStyle(AccentButtonStyle())
                        .disabled(FileDiscoveryStore.roots().isEmpty)
                    }
                }
                if store.isScanning { progress }
                if let blocked = store.result?.unreadable, !blocked.isEmpty, !store.isScanning {
                    accessBanner(blocked)
                }
                locations
                if FileDiscoveryStore.roots().isEmpty {
                    Label("Every folder is switched off. Turn on at least one to scan.", systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(GaugeColorScale.yellow)
                }
            }
        }
    }

    // MARK: Folder access

    /// Folders macOS didn't let Statsly read, with Ask Again (brings back macOS's prompt).
    private func accessBanner(_ paths: [String]) -> some View {
        let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }
        let canAsk = paths.contains { FolderAccess.service(for: URL(fileURLWithPath: $0)) != nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "lock.fill").foregroundStyle(GaugeColorScale.yellow)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Statsly can't look in \(ListFormatter.localizedString(byJoining: names))")
                        .font(.callout.weight(.semibold))
                    Text(stillDenied.map { $0.isEmpty ? "Access allowed. Scanning again…" : "Still not allowed. Turn Statsly on in System Settings › Privacy & Security › Files and Folders, or give it Full Disk Access." }
                         ?? "macOS asked earlier and access wasn't allowed, so macOS won't ask again by itself. Ask Again shows the macOS prompt once more. Statsly only reads these folders.")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 10) {
                if canAsk {
                    Button {
                        askAgain(paths)
                    } label: {
                        Label(askingAccess ? "Waiting for your answer…" : "Ask Again", systemImage: "hand.raised")
                    }
                    .buttonStyle(AccentButtonStyle())
                    .disabled(askingAccess)
                }
                Button("Open System Settings") { FolderAccess.openSettings(fullDiskAccess: !canAsk) }
                    .controlSize(.small)
            }
            .padding(.leading, 26)
        }
        .padding(12)
        .background(GaugeColorScale.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(GaugeColorScale.yellow.opacity(0.4)))
    }

    private func askAgain(_ paths: [String]) {
        askingAccess = true
        stillDenied = nil
        let urls = paths.map { URL(fileURLWithPath: $0, isDirectory: true) }
        Task {
            // Off the main thread: reading the folder waits while macOS shows its prompt.
            let denied = await Task.detached(priority: .userInitiated) { FolderAccess.askAgain(for: urls) }.value
            askingAccess = false
            stillDenied = denied.map(\.path)
            if denied.count < urls.count { store.scan() }
        }
    }

    private var subtitle: String {
        guard let r = store.result else {
            return "Screenshots, large and old files, duplicates and forgotten documents in the folders you choose. Read-only."
        }
        return "Scanned \(r.scannedFiles.formatted()) files \(r.finishedAt.formatted(.relative(presentation: .named))). Read-only: nothing changes unless you choose to."
    }

    private var progress: some View {
        let text: String
        var fraction: Double?
        switch store.phase {
        case .scanning(let files, let folder):
            text = "Looking through \(folder.isEmpty ? "your folders" : folder)… \(files.formatted()) files checked"
        case .checkingDuplicates(let done, let of):
            text = "Comparing possible duplicates… \(done) of \(of)"
            fraction = of > 0 ? Double(done) / Double(of) : nil
        case .idle:
            text = ""
        }
        return VStack(alignment: .leading, spacing: 6) {
            if let fraction {
                ProgressView(value: fraction).tint(Theme.accent)
            } else {
                ProgressView().progressViewStyle(.linear).tint(Theme.accent)
            }
            Text(text).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: Locations

    private var excluded: Set<JunkLocation> {
        Set(excludedRaw.split(separator: ",").compactMap { JunkLocation(rawValue: String($0)) })
    }

    private var locations: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LOOK IN").font(.caption2.weight(.semibold)).tracking(1.5).foregroundStyle(Theme.tertiaryText)
            FlowRow(spacing: 8) {
                ForEach(JunkLocation.allCases) { location in
                    chip(location.title, symbol: location.symbol, on: !excluded.contains(location)) { toggle(location) }
                }
                ForEach(FileDiscoveryStore.customFolders(), id: \.path) { url in
                    chip(url.lastPathComponent, symbol: "folder", on: true, removable: true) { removeFolder(url) }
                        .help(url.path)
                }
                Button { addFolder() } label: {
                    Label("Add folder…", systemImage: "plus")
                        .font(.callout)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(Theme.border, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func chip(_ title: String, symbol: String, on: Bool, removable: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: removable ? "xmark.circle.fill" : (on ? "checkmark.circle.fill" : symbol))
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .foregroundStyle(on ? Theme.accent : Theme.secondaryText)
                .background(on ? Theme.accentDim : .white.opacity(0.03), in: Capsule())
                .overlay(Capsule().strokeBorder(on ? Theme.accent.opacity(0.5) : Theme.border))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func toggle(_ location: JunkLocation) {
        var set = excluded
        if set.contains(location) { set.remove(location) } else { set.insert(location) }
        excludedRaw = JunkLocation.allCases.filter(set.contains).map(\.rawValue).joined(separator: ",")
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders for Junk Finder to look in. It only reads them."
        guard panel.runModal() == .OK else { return }
        let current = FileDiscoveryStore.customFolders()
        FileDiscoveryStore.setCustomFolders(current + panel.urls.filter { u in !current.contains { $0.path == u.path } })
        customRaw = UserDefaults.standard.string(forKey: Pref.junkCustomFolders) ?? ""
    }

    private func removeFolder(_ url: URL) {
        FileDiscoveryStore.setCustomFolders(FileDiscoveryStore.customFolders().filter { $0.path != url.path })
        customRaw = UserDefaults.standard.string(forKey: Pref.junkCustomFolders) ?? ""
    }

    // MARK: Empty state

    private var emptyState: some View {
        DashCard(padding: 40) {
            VStack(spacing: 14) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 44))
                    .foregroundStyle(Theme.accent.opacity(0.8))
                Text("No scan yet").font(.title3.weight(.bold))
                Text("Choose where to look, then Scan. Junk Finder sorts what it finds into images, documents and other files, and explains each group.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: 460)
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: Category cards

    private func categoryGroup(_ group: DiscoveryCategory.Group, _ result: DiscoveryResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(group.title.uppercased())
                .font(.system(size: 11, weight: .semibold)).tracking(2)
                .foregroundStyle(Theme.secondaryText)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                ForEach(DiscoveryCategory.allCases.filter { $0.group == group }) { c in
                    categoryCard(c, result.summary(c), rule: c.rule(result.rules))
                }
            }
        }
    }

    private func categoryCard(_ c: DiscoveryCategory, _ summary: (count: Int, bytes: UInt64), rule: String) -> some View {
        let selected = category == c
        let empty = summary.count == 0
        return Button {
            withAnimation(.snappy) {
                category = selected ? nil : c
                selection = nil
                formats = []
                folderFilter = nil
            }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: c.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(empty ? Theme.tertiaryText : Theme.accent)
                        .frame(width: 32, height: 32)
                        .background((empty ? Color.white.opacity(0.04) : Theme.accentDim), in: RoundedRectangle(cornerRadius: 8))
                    Spacer()
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) }
                }
                Text(c.title).font(.callout.weight(.semibold)).lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(empty ? "None" : Format.storageBytes(summary.bytes))
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    if !empty {
                        Text("\(summary.count.formatted()) file\(summary.count == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
                Text(c == .duplicates && !empty ? "Space used by extra copies" : " ")
                    .font(.caption2).foregroundStyle(Theme.tertiaryText)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.accentDim : Theme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent.opacity(0.6) : Theme.border))
            .opacity(empty ? 0.6 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .help(rule)
        .accessibilityLabel("\(c.title): \(empty ? "none" : "\(summary.count) files, \(Format.storageBytes(summary.bytes))")")
        .accessibilityHint(rule)
    }

    // MARK: Browser

    private func listed(_ result: DiscoveryResult) -> [DiscoveredFile] {
        var list = category.map { result.files(in: $0) } ?? result.files
        if !formats.isEmpty { list = list.filter { formats.contains($0.format) } }
        if let folderFilter { list = list.filter { $0.path.hasPrefix(folderFilter + "/") } }
        let query = search.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty { list = list.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.folder.localizedCaseInsensitiveContains(query) } }
        return sort.sorted(list)
    }

    private func browser(_ result: DiscoveryResult) -> some View {
        let base = category.map { result.files(in: $0) } ?? result.files
        let list = listed(result)
        let availableFormats = Dictionary(grouping: base, by: \.format).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
        let selected = selection.flatMap { id in result.files.first { $0.id == id } }
        return DashCard(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(category?.title ?? "All found files").font(.title3.weight(.bold))
                            Text(category.map { $0.rule(result.rules) } ?? "Every file Junk Finder kept from the scan. Pick a card above to narrow it down.")
                                .font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(2)
                        }
                        Spacer()
                        Text("\(list.count.formatted()) · \(Format.storageBytes(list.reduce(0) { $0 + $1.bytes }))")
                            .font(.callout.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                    }
                    toolbar(availableFormats, result)
                }
                .padding(18)
                Rectangle().fill(Theme.border).frame(height: 1)
                HStack(alignment: .top, spacing: 0) {
                    fileList(list, result)
                        .frame(maxWidth: .infinity)
                    Rectangle().fill(Theme.border).frame(width: 1)
                    FileInspector(file: selected, result: result, onTrash: { confirmTrash = [$0] })
                        .frame(width: 300)
                }
                .frame(height: 520)
            }
        }
    }

    private func toolbar(_ availableFormats: [(String, Int)], _ result: DiscoveryResult) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.tertiaryText)
                TextField("Search names and folders", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Theme.tertiaryText)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
            .frame(maxWidth: 280)

            Menu {
                Button("All formats") { formats = [] }
                Divider()
                ForEach(availableFormats, id: \.0) { format, count in
                    Toggle("\(format) (\(count))", isOn: Binding(
                        get: { formats.contains(format) },
                        set: { on in if on { formats.insert(format) } else { formats.remove(format) } }))
                }
            } label: {
                Label(formats.isEmpty ? "All formats" : formats.sorted().joined(separator: ", "), systemImage: "line.3.horizontal.decrease.circle")
            }
            .fixedSize()

            Menu {
                Button("All folders") { folderFilter = nil }
                Divider()
                ForEach(FileDiscoveryStore.roots(), id: \.path) { root in
                    Button(root.lastPathComponent) { folderFilter = root.standardizedFileURL.path }
                }
            } label: {
                Label(folderFilter.map { ($0 as NSString).lastPathComponent } ?? "All folders", systemImage: "folder")
            }
            .fixedSize()

            Picker("Sort", selection: $sort) {
                ForEach(DiscoverySort.allCases) { Text($0.title).tag($0) }
            }
            .fixedSize()

            Toggle("By folder", isOn: $byFolder).toggleStyle(.switch).controlSize(.small)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func fileList(_ list: [DiscoveredFile], _ result: DiscoveryResult) -> some View {
        if list.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: category == nil ? "checkmark.seal" : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 30)).foregroundStyle(Theme.accent.opacity(0.7))
                Text(search.isEmpty && formats.isEmpty && folderFilter == nil ? "Nothing in this group." : "No files match these filters.")
                    .foregroundStyle(Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                    if byFolder {
                        let folders = Dictionary(grouping: list.prefix(2_000), by: \.folder)
                            .map { ($0.key, $0.value) }
                            .sorted { $0.1.reduce(0) { $0 + $1.bytes } > $1.1.reduce(0) { $0 + $1.bytes } }
                        ForEach(folders, id: \.0) { folder, files in
                            Section {
                                ForEach(files) { row($0, result) }
                            } header: {
                                folderHeader(folder, files)
                            }
                        }
                    } else {
                        ForEach(list.prefix(2_000)) { row($0, result) }
                    }
                    if list.count > 2_000 {
                        Text("Showing the first 2,000 of \(list.count.formatted()). Search or filter to see others.")
                            .font(.caption).foregroundStyle(Theme.tertiaryText).padding(14)
                    }
                }
            }
        }
    }

    private func folderHeader(_ folder: String, _ files: [DiscoveredFile]) -> some View {
        HStack {
            Image(systemName: "folder.fill").foregroundStyle(Theme.accent.opacity(0.8))
            Text(folder.replacingOccurrences(of: URL.homeDirectory.path, with: "~"))
                .font(.caption.weight(.semibold)).lineLimit(1).truncationMode(.head)
            Spacer()
            Text("\(files.count) · \(Format.storageBytes(files.reduce(0) { $0 + $1.bytes }))")
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondaryText)
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(Theme.card)
    }

    private func row(_ f: DiscoveredFile, _ result: DiscoveryResult) -> some View {
        let selected = selection == f.id
        let extra = result.duplicatePaths.contains(f.path)
        return Button { selection = f.id } label: {
            HStack(spacing: 12) {
                FileThumbnail(url: f.url, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(f.name).lineLimit(1).truncationMode(.middle)
                        if extra { tag("Copy") }
                        if f.isScreenCapture { tag("Screenshot") }
                    }
                    Text(f.folder.replacingOccurrences(of: URL.homeDirectory.path, with: "~"))
                        .font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1).truncationMode(.head)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Format.storageBytes(f.bytes)).monospacedDigit()
                    Text(dateLine(f)).font(.caption).foregroundStyle(Theme.tertiaryText)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(selected ? Theme.accentDim : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
            Button("Move to Trash…", role: .destructive) { confirmTrash = [f] }
        }
    }

    /// The date that matters for the current sort; "opened" only when Spotlight recorded it.
    private func dateLine(_ f: DiscoveredFile) -> String {
        if sort == .lastOpened {
            return f.lastOpened.map { "Opened \($0.formatted(.relative(presentation: .named)))" } ?? "Open date not recorded"
        }
        return f.modified.map { "Modified \($0.formatted(date: .abbreviated, time: .omitted))" } ?? ""
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 9.5, weight: .semibold))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .foregroundStyle(Theme.accent)
            .background(Theme.accentDim, in: Capsule())
    }

    // MARK: Trash (only when the user asks)

    private var trashTitle: String {
        guard let first = confirmTrash.first else { return "" }
        return confirmTrash.count == 1 ? "Move \"\(first.name)\" (\(Format.storageBytes(first.bytes))) to the Trash?"
                                       : "Move \(confirmTrash.count) files to the Trash?"
    }

    private func trash(_ files: [DiscoveredFile]) {
        var moved = Set<String>()
        for f in files where (try? FileManager.default.trashItem(at: f.url, resultingItemURL: nil)) != nil {
            moved.insert(f.path)
        }
        withAnimation(.snappy) { store.remove(paths: moved) }
        if let selection, moved.contains(selection) { self.selection = nil }
        confirmTrash = []
        DiagnosticsLog.info("junk finder: moved \(moved.count) files to Trash")
    }
}

// MARK: - Inspector

private struct FileInspector: View {
    let file: DiscoveredFile?
    let result: DiscoveryResult
    let onTrash: (DiscoveredFile) -> Void

    var body: some View {
        if let f = file {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FileThumbnail(url: f.url, size: 260)
                        .frame(maxWidth: .infinity)
                    Text(f.name).font(.headline).lineLimit(3).textSelection(.enabled)
                    VStack(alignment: .leading, spacing: 8) {
                        meta("Location", f.folder.replacingOccurrences(of: URL.homeDirectory.path, with: "~"))
                        meta("Size on disk", Format.storageBytes(f.bytes))
                        meta("Format", "\(f.format) · \(f.kind.title.lowercased())")
                        if let w = f.pixelWidth, let h = f.pixelHeight { meta("Dimensions", "\(w) × \(h)") }
                        meta("Created", f.created.map(full) ?? "Not available")
                        meta("Modified", f.modified.map(full) ?? "Not available")
                        meta("Last opened", f.lastOpened.map(full) ?? "Not recorded by Spotlight")
                        if let copies = duplicateCount(f) { meta("Duplicates", "\(copies) identical cop\(copies == 1 ? "y" : "ies") elsewhere") }
                        meta("Why it's listed", reasons(f))
                    }
                    HStack {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f.url]) }
                        Button("Open") { NSWorkspace.shared.open(f.url) }
                    }
                    .controlSize(.small)
                    Button("Move to Trash…", role: .destructive) { onTrash(f) }
                        .controlSize(.small)
                }
                .padding(16)
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: "sidebar.right").font(.system(size: 26)).foregroundStyle(Theme.tertiaryText)
                Text("Select a file to see its preview and details.")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(Theme.secondaryText)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func full(_ d: Date) -> String { d.formatted(date: .abbreviated, time: .shortened) }

    private func meta(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(Theme.tertiaryText)
            Text(value).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func duplicateCount(_ f: DiscoveredFile) -> Int? {
        result.duplicateGroups.first { $0.contains(f.path) }.map { $0.count - 1 }
    }

    private func reasons(_ f: DiscoveredFile) -> String {
        var list = DiscoveryCategory.allCases.filter { $0 != .pdfs && $0.matches(f, rules: result.rules, now: result.finishedAt) }.map(\.title)
        if duplicateCount(f) != nil { list.append("Duplicates") }
        return list.isEmpty ? "Large enough to be worth knowing about." : list.joined(separator: ", ")
    }
}

// MARK: - Thumbnails

/// Quick Look thumbnail (falls back to the Finder icon). Cached; loaded only when shown.
struct FileThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?

    private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
            } else {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().aspectRatio(contentMode: .fit)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 60 ? 10 : 5))
        .task(id: url) { await load() }
    }

    private func load() async {
        let key = "\(url.path)#\(Int(size))" as NSString
        if let hit = Self.cache.object(forKey: key) { image = hit; return }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: scale,
                                                   representationTypes: .thumbnail)
        guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
        Self.cache.setObject(rep.nsImage, forKey: key)
        image = rep.nsImage
    }
}

// MARK: - Storage page summary

/// Storage page card: the latest Junk Finder result in brief, with a way in.
struct JunkFinderSummaryCard: View {
    @State private var store = FileDiscoveryStore.shared
    @AppStorage("dashboardPage") private var page: DashboardPage = .storage

    var body: some View {
        DashCard(padding: 22) {
            HStack(spacing: 16) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 46, height: 46)
                    .background(Theme.accentDim, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Junk Finder").font(.title3.weight(.bold))
                    Text(summary).font(.callout).foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Button("Open Junk Finder") { page = .junk }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
            }
        }
    }

    private var summary: String {
        guard let r = store.result else {
            return "Find screenshots, large and old files, duplicates and forgotten documents. Read-only."
        }
        let big = r.summary(.largeFiles)
        let dup = r.summary(.duplicates)
        return "Last scan: \(Format.storageBytes(big.bytes)) in large files, \(Format.storageBytes(dup.bytes)) in duplicate copies."
    }
}
