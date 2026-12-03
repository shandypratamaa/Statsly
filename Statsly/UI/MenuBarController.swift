import AppKit
import Observation
import SwiftUI
import StatslyCore

/// The menu bar items (Settings › Menu Bar), as AppKit status items.
///
/// SwiftUI's MenuBarExtra only picks up a new number of items after a relaunch, so the items
/// are managed here instead: changes in Settings apply at once. Each item's image is redrawn
/// only when what it shows changes, and a popover's views exist only while it is open.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    static private(set) var shared: MenuBarController?

    private let sampler: Sampler
    private let hardware: HardwareStore

    private final class Slot {
        let key: String
        let statusItem: NSStatusItem
        var items: [MenuBarItemConfig]
        var popover: NSPopover?
        weak var image: NSImage?

        init(key: String, statusItem: NSStatusItem, items: [MenuBarItemConfig]) {
            self.key = key
            self.statusItem = statusItem
            self.items = items
        }
    }

    /// Left to right.
    private var slots: [Slot] = []
    private var shown = false
    private var applied: (raw: String?, enabled: Bool)?

    static func install(sampler: Sampler, hardware: HardwareStore) {
        guard shared == nil else { return }
        shared = MenuBarController(sampler: sampler, hardware: hardware)
    }

    private init(sampler: Sampler, hardware: HardwareStore) {
        self.sampler = sampler
        self.hardware = hardware
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged),
                                               name: UserDefaults.didChangeNotification, object: nil)
    }

    /// Called once the app is ready (after the launch screens).
    func show() {
        guard !shown else { return }
        shown = true
        reconcile()
        observeReadings()
    }

    func closePopovers() {
        for slot in slots { slot.popover?.performClose(nil) }
    }

    // MARK: Layout

    @objc private func defaultsChanged() {
        // Posted for any setting; only act when the menu bar settings changed.
        let raw = UserDefaults.standard.string(forKey: Pref.menuBarLayout)
        let enabled = Pref.flag(Pref.menuBarEnabled)
        guard applied.map({ $0.raw != raw || $0.enabled != enabled }) ?? true else { return }
        reconcile()
    }

    private func reconcile() {
        guard shown else { return }
        let raw = UserDefaults.standard.string(forKey: Pref.menuBarLayout)
        let enabled = Pref.flag(Pref.menuBarEnabled)
        applied = (raw, enabled)

        let layout = MenuBarLayout.current
        let wanted: [(key: String, items: [MenuBarItemConfig])] = enabled
            ? layout.slots().map { (layout.combined ? "combined" : $0[0].id, $0) }
            : []

        if wanted.map(\.key) == slots.map(\.key) {
            // Same items in the same order: just update what they show.
            for (slot, want) in zip(slots, wanted) where slot.items != want.items {
                slot.items = want.items
                slot.popover?.performClose(nil)
            }
        } else {
            rebuild(wanted)
        }
        sampler.refreshMenuBar()
        redraw()
    }

    /// Recreates every item so the menu bar order matches Settings. New status items appear to
    /// the left of existing ones, so they're added right to left.
    private func rebuild(_ wanted: [(key: String, items: [MenuBarItemConfig])]) {
        for slot in slots {
            slot.popover?.close()
            NSStatusBar.system.removeStatusItem(slot.statusItem)
        }
        let defaults = UserDefaults.standard
        for i in 0..<MenuBarLayout.maxItems {
            // Forget ⌘-drag positions from the old order, or macOS would put items back there.
            for prefix in ["NSStatusItem Preferred Position", "NSStatusItem Visible", "NSStatusItem VisibleCC"] {
                defaults.removeObject(forKey: "\(prefix) statsly.item\(i)")
            }
        }
        var built: [Slot] = []
        for (index, want) in wanted.enumerated().reversed() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.autosaveName = "statsly.item\(index)"
            item.isVisible = true
            item.button?.target = self
            item.button?.action = #selector(clicked(_:))
            item.button?.imagePosition = .imageOnly
            built.insert(Slot(key: want.key, statusItem: item, items: want.items), at: 0)
        }
        slots = built
        applied = (defaults.string(forKey: Pref.menuBarLayout), Pref.flag(Pref.menuBarEnabled))
    }

    // MARK: Drawing

    private func observeReadings() {
        withObservationTracking {
            _ = sampler.menuBar
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.redraw()
                self?.observeReadings()
            }
        }
    }

    private func redraw() {
        let state = sampler.menuBar
        for slot in slots {
            guard let button = slot.statusItem.button else { continue }
            let dark = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let image = MenuBarImage.make(slot.items, state: state, dark: dark)
            if image !== slot.image {
                button.image = image
                slot.image = image
            }
            button.setAccessibilityLabel(slot.items.map { item in
                item.module == .statsly ? "Statsly" : "\(item.module.title) \(state.readings[item.id]?.text ?? "")"
            }.joined(separator: ", "))
        }
    }

    // MARK: Popovers

    @objc private func clicked(_ sender: NSStatusBarButton) {
        guard let slot = slots.first(where: { $0.statusItem.button === sender }) else { return }
        if let open = slot.popover, open.isShown {
            open.performClose(nil)
            return
        }
        closePopovers()

        let content = MenuBarPopoverContent(sampler: sampler, hardware: hardware, items: slot.items)
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        let popover = NSPopover()
        // Stays open while you use other apps; closes on Esc, a second click on the item, or
        // when a button in it opens a window.
        popover.behavior = .applicationDefined
        popover.contentViewController = host
        popover.delegate = self
        slot.popover = popover

        hardware.loadIfNeeded()
        sampler.setLive("menu.\(slot.key)", true)
        NSApp.activate()
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
        if let window = popover.contentViewController?.view.window {
            window.hidesOnDeactivate = false
            window.makeKey()
        }
        installEscapeMonitor()
    }

    /// Esc closes the open popover (when Statsly has keyboard focus).
    private var escapeMonitor: Any?

    private func installEscapeMonitor() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, let self,
                  let open = self.slots.first(where: { $0.popover?.isShown == true })?.popover else { return event }
            open.performClose(nil)
            return nil
        }
    }

    private func removeEscapeMonitorIfIdle() {
        guard let escapeMonitor, !slots.contains(where: { $0.popover?.isShown == true }) else { return }
        NSEvent.removeMonitor(escapeMonitor)
        self.escapeMonitor = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let popover = notification.object as? NSPopover,
              let slot = slots.first(where: { $0.popover === popover }) else { return }
        sampler.setLive("menu.\(slot.key)", false)
        // Free the views: nothing of a closed popover stays in memory.
        popover.contentViewController = nil
        slot.popover = nil
        removeEscapeMonitorIfIdle()
    }
}

/// What a menu bar item opens: its own dropdown, or the Statsly popover (3D Mac or gauges).
struct MenuBarPopoverContent: View {
    let sampler: Sampler
    let hardware: HardwareStore
    let items: [MenuBarItemConfig]
    @State private var showStatsly: Bool

    init(sampler: Sampler, hardware: HardwareStore, items: [MenuBarItemConfig]) {
        self.sampler = sampler
        self.hardware = hardware
        self.items = items
        let single = items.count == 1 ? items.first : nil
        _showStatsly = State(initialValue: single.map { $0.module == .statsly || $0.opens == .statsly } ?? true)
    }

    var body: some View {
        if showStatsly || items.count != 1 {
            MenuBarView(snapshot: sampler.latest,
                        topSuggestion: sampler.suggestions.first,
                        recordingSince: sampler.recordingSince,
                        toggleRecording: { sampler.recordingSince == nil ? sampler.startRecording() : sampler.stopRecording() },
                        hardware: hardware.report)
        } else if let item = items.first {
            ModuleDropdown(module: item.module, snapshot: sampler.latest,
                           history: Array(sampler.history.elements.suffix(60)), hardware: hardware.report,
                           showStatsly: { showStatsly = true })
        }
    }
}

/// Opening windows from AppKit-hosted views (menu bar popovers), which have no SwiftUI
/// `openWindow`. Uses the one captured from the dashboard window, else a statsly:// link.
@MainActor
enum AppActions {
    static var openWindow: OpenWindowAction?

    static func openDashboard(page: DashboardPage? = nil) {
        if let page { UserDefaults.standard.set(page.rawValue, forKey: "dashboardPage") }
        MenuBarController.shared?.closePopovers()
        if let openWindow {
            openWindow(id: WindowID.dashboard)
        } else if let url = URL(string: "statsly://dashboard") {
            NSWorkspace.shared.open(url)
        }
        NSApp.activate()
    }

    static func openMini() {
        MenuBarController.shared?.closePopovers()
        if let openWindow {
            openWindow(id: WindowID.mini)
        } else if let url = URL(string: "statsly://mini") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Settings live on the dashboard's Settings page; `tab` picks the tab.
    static func openSettings(tab: SettingsPageView.Tab? = nil) {
        if let tab { UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab") }
        openDashboard(page: .settings)
    }
}
