import SwiftUI
import StatslyCore

/// Settings › Menu Bar: build the menu bar like iStat Menus. Add up to 8 items, pick each one's
/// style and options, reorder them, or merge them into one item. Changes apply at once.
struct MenuBarSettings: View {
    var snapshot: Snapshot?

    @AppStorage(Pref.menuBarLayout) private var stored = ""
    @AppStorage(Pref.menuBarEnabled) private var menuBarEnabled = true
    @AppStorage(Pref.menuBarInterval) private var interval = 2.0
    @AppStorage(SettingsKey.visualStyle) private var visualStyle = SettingsDefaults.visualStyle
    @State private var dragging: String?
    @State private var editing: String?

    private var layout: MenuBarLayout { MenuBarLayout.decode(stored) ?? .current }

    private func update(_ change: (inout MenuBarLayout) -> Void) {
        var l = layout
        change(&l)
        withAnimation(.snappy(duration: 0.25)) { stored = l.encoded() }
    }

    var body: some View {
        VStack(spacing: 18) {
            preview
            TwoColumns {
                itemsGroup
            } right: {
                optionsGroup
                presetsGroup
            }
        }
    }

    // MARK: Preview

    private var sample: Snapshot { snapshot ?? .mock }

    private var previewState: MenuBarState {
        var state = MenuBarState()
        let fahrenheit = UserDefaults.standard.string(forKey: SettingsKey.temperatureUnit) == TemperatureUnit.fahrenheit.rawValue
        for item in layout.visibleItems {
            let r = item.module.reading(sample, fahrenheit: fahrenheit, network: item.network)
            state.readings[item.id] = r
            let base = r.fraction ?? 0.4
            state.history[item.id] = (0..<MenuBarState.historyPoints).map { i in
                min(max(base + 0.18 * sin(Double(i) / 3.2) - 0.06, 0.02), 1)
            }
        }
        return state
    }

    private var preview: some View {
        DashCard(padding: 20) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Preview").font(.title3.weight(.bold))
                    Spacer()
                    Text(layout.combined ? "One item" : "\(layout.visibleItems.count) item\(layout.visibleItems.count == 1 ? "" : "s")")
                        .font(.callout).foregroundStyle(Theme.secondaryText)
                }
                menuBarStrip(dark: true)
                menuBarStrip(dark: false)
                Text(menuBarEnabled
                     ? "⌘-drag items in the menu bar to move them among your other icons. On Macs with a notch, macOS hides items that don't fit."
                     : "The menu bar is turned off. Switch it on to see these items.")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
        }
    }

    private func menuBarStrip(dark: Bool) -> some View {
        let state = previewState
        let ink: Color = dark ? .white : .black
        return HStack(spacing: layout.combined ? 0 : 14) {
            Spacer()
            ForEach(Array(layout.slots().enumerated()), id: \.offset) { _, items in
                HStack(spacing: 8) {
                    ForEach(items) { item in
                        MenuBarItemView(item: item, reading: state.readings[item.id], history: state.history[item.id] ?? [], ink: ink)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(layout.combined ? ink.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
            }
            Image(systemName: "wifi").foregroundStyle(ink)
            Image(systemName: "battery.75percent").foregroundStyle(ink)
            Text("Wed 9:41").font(.system(size: 13)).foregroundStyle(ink)
        }
        .padding(.horizontal, 14)
        .frame(height: 28)
        .background(dark ? Color(white: 0.13) : Color(white: 0.93), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border))
        .accessibilityLabel(dark ? "Dark menu bar preview" : "Light menu bar preview")
    }

    // MARK: Items

    private var itemsGroup: some View {
        SettingsGroup(icon: "square.stack.3d.up", title: "Items",
                      subtitle: "Drag to reorder. Each item has its own style and dropdown.") {
            VStack(spacing: 0) {
                ForEach(Array(layout.items.enumerated()), id: \.element.id) { index, item in
                    itemRow(item, index: index)
                    if index < layout.items.count - 1 { Rectangle().fill(Theme.border).frame(height: 1) }
                }
                if layout.items.isEmpty {
                    Text("No items: the Statsly icon shows instead.")
                        .font(.callout).foregroundStyle(Theme.secondaryText).padding(16)
                }
                Rectangle().fill(Theme.border).frame(height: 1)
                HStack {
                    Menu {
                        ForEach(MenuBarModule.allCases) { module in
                            Button { add(module) } label: { Label(module.title, systemImage: module.symbol) }
                        }
                    } label: {
                        Label("Add item", systemImage: "plus.circle.fill")
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(layout.items.count >= MenuBarLayout.maxItems)
                    Spacer()
                    Text("\(layout.items.count) of \(MenuBarLayout.maxItems)")
                        .font(.caption).foregroundStyle(Theme.tertiaryText)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private func itemRow(_ item: MenuBarItemConfig, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "line.3.horizontal")
                    .foregroundStyle(Theme.tertiaryText)
                    .help("Drag to reorder")
                Toggle("", isOn: Binding(get: { item.enabled }, set: { on in update { $0.items[index].enabled = on } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.mini).tint(Theme.accent)
                Image(systemName: item.module.symbol).frame(width: 20).foregroundStyle(Theme.accent)
                Text(item.module.title).font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 6)
                Picker("", selection: Binding(get: { item.style }, set: { style in update { $0.items[index].style = style } })) {
                    ForEach(item.module.styles) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .frame(width: 150)
                .disabled(item.module.styles.count < 2)
                Button { withAnimation(.snappy) { editing = editing == item.id ? nil : item.id } } label: {
                    Image(systemName: editing == item.id ? "chevron.up" : "slider.horizontal.3")
                }
                .buttonStyle(.borderless)
                .help("Options")
                Button(role: .destructive) { update { $0.items.remove(at: index) } } label: { Image(systemName: "minus.circle") }
                    .buttonStyle(.borderless)
                    .help("Remove")
            }
            if editing == item.id { itemOptions(item, index: index) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .opacity(item.enabled ? 1 : 0.5)
        .background(dragging == item.id ? Theme.accentDim : .clear)
        .contentShape(Rectangle())
        .draggable(item.id) { Label(item.module.title, systemImage: item.module.symbol).padding(6) }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, let from = layout.items.firstIndex(where: { $0.id == id }) else { return false }
            update { l in
                let moved = l.items.remove(at: from)
                l.items.insert(moved, at: min(index, l.items.count))
            }
            dragging = nil
            return true
        } isTargeted: { over in dragging = over ? item.id : (dragging == item.id ? nil : dragging) }
    }

    private func itemOptions(_ item: MenuBarItemConfig, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if item.style.canShowValue {
                Toggle("Show the number too", isOn: Binding(get: { item.showValue }, set: { v in update { $0.items[index].showValue = v } }))
            }
            if item.module != .statsly, item.module != .network, item.style != .icon {
                Toggle("Colour by level (green → yellow → red)",
                       isOn: Binding(get: { item.colored }, set: { v in update { $0.items[index].colored = v } }))
            }
            if item.module != .statsly, !layout.combined {
                Picker("Click opens", selection: Binding(get: { item.opens }, set: { v in update { $0.items[index].opens = v } })) {
                    ForEach(MenuBarClickAction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 300)
            }
            if item.module == .network {
                Picker("Show", selection: Binding(get: { item.network }, set: { v in update { $0.items[index].network = v } })) {
                    ForEach(MenuBarNetworkDirection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }
            HStack(spacing: 8) {
                Button { move(index, by: -1) } label: { Label("Move left", systemImage: "arrow.left") }.disabled(index == 0)
                Button { move(index, by: 1) } label: { Label("Move right", systemImage: "arrow.right") }
                    .disabled(index == layout.items.count - 1)
            }
            .controlSize(.small)
        }
        .toggleStyle(.checkbox)
        .font(.callout)
        .padding(.leading, 62)
    }

    private func add(_ module: MenuBarModule) {
        let style: MenuBarItemStyle = module == .statsly ? .icon : .iconValue
        let item = MenuBarItemConfig(module: module, style: style)
        guard layout.items.count < MenuBarLayout.maxItems else { return }
        update { $0.items.append(item) }
        editing = item.id
    }

    private func move(_ index: Int, by offset: Int) {
        update { l in
            let target = index + offset
            guard l.items.indices.contains(target) else { return }
            l.items.swapAt(index, target)
        }
    }

    // MARK: Options & presets

    private var optionsGroup: some View {
        SettingsGroup(icon: "menubar.rectangle", title: "Menu bar", subtitle: "How the items appear. Changes apply at once.") {
            ToggleRow(icon: "eye", title: "Show Statsly in the menu bar", isOn: $menuBarEnabled)
            ToggleRow(icon: "rectangle.compress.vertical", title: "Combine into one item",
                      detail: "One menu bar item showing everything, opening the Statsly popover. Separate items each open what you pick under their options.",
                      isOn: Binding(get: { layout.combined }, set: { v in update { $0.combined = v } }),
                      disabled: !menuBarEnabled)
            SettingRow(icon: "macbook", title: "Statsly popover shows",
                       detail: "What the Statsly icon, combined item and \"3D Mac / gauges\" items open.") {
                Picker("", selection: $visualStyle) {
                    ForEach(VisualStyle.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().frame(width: 150)
            }
            SettingRow(icon: "timer", title: "Update",
                       detail: "How often the items refresh while no Statsly window is open. Slower uses less battery.", last: true) {
                Picker("", selection: $interval) {
                    ForEach(Pref.menuBarIntervalOptions, id: \.seconds) { Text($0.title).tag($0.seconds) }
                }
                .labelsHidden().frame(width: 150)
            }
        }
    }

    private var presetsGroup: some View {
        SettingsGroup(icon: "wand.and.stars", title: "Presets", subtitle: "Start from a ready-made set, then adjust.") {
            ForEach(Array(MenuBarLayout.presets.enumerated()), id: \.element.id) { i, preset in
                SettingRow(icon: preset.layout.items.first?.module.symbol ?? "menubar.rectangle", title: preset.name,
                           detail: preset.detail, last: i == MenuBarLayout.presets.count - 1) {
                    Button("Use") {
                        // Fresh ids so the presets themselves never change.
                        var l = preset.layout
                        l.items = l.items.map {
                            MenuBarItemConfig(module: $0.module, style: $0.style, enabled: $0.enabled, showValue: $0.showValue,
                                              colored: $0.colored, network: $0.network, opens: $0.opens)
                        }
                        withAnimation(.snappy) { stored = l.encoded() }
                    }
                }
            }
        }
    }
}
