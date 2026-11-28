import ServiceManagement
import SwiftUI
import StatslyCore

struct SettingsView: View {
    @AppStorage(SettingsKey.sampleInterval) private var sampleInterval = SettingsDefaults.sampleInterval
    @AppStorage(SettingsKey.menuBarLabel) private var menuBarLabel = SettingsDefaults.menuBarLabel
    @AppStorage(SettingsKey.temperatureUnit) private var temperatureUnit = SettingsDefaults.temperatureUnit
    @AppStorage(SettingsKey.chipSpin) private var chipSpin = true
    @AppStorage(SettingsKey.visualStyle) private var visualStyle = SettingsDefaults.visualStyle
    @AppStorage(SettingsKey.allowPublicIPLookup) private var allowPublicIPLookup = false

    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginItemError: String?

    var body: some View {
        Form {
            Picker("Menu bar shows", selection: $menuBarLabel) {
                ForEach(MenuBarLabelMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if menuBarLabel == .stats {
                MenuBarStatsPicker()
            }

            Picker("Update every", selection: $sampleInterval) {
                Text("1 second").tag(1.0)
                Text("2 seconds").tag(2.0)
                Text("5 seconds").tag(5.0)
            }

            Picker("Temperature", selection: $temperatureUnit) {
                Text("Celsius (°C)").tag(TemperatureUnit.celsius)
                Text("Fahrenheit (°F)").tag(TemperatureUnit.fahrenheit)
            }

            Picker("Visual style", selection: $visualStyle) {
                ForEach(VisualStyle.allCases) { style in
                    Text(style.title).tag(style)
                }
            }

            Toggle("Slowly rotate the 3D chip view", isOn: $chipSpin)

            Toggle("Allow public IP lookup", isOn: $allowPublicIPLookup)
            Text("Off by default. When on, the dashboard shows a button that asks \(PublicIPLookup.endpoint.host() ?? "a web service") for your public IP. Besides update checks, it is the only network request Statsly makes.")
                .font(.caption)
                .foregroundStyle(.secondary)

            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, enabled in
                    setLaunchAtLogin(enabled)
                }
            if let loginItemError {
                Text(loginItemError)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            UpdatesSettings()

            Text("With \"Icon only\", Statsly samples every \(Int(SettingsDefaults.backgroundInterval)) seconds while no Statsly window or popover is open, to save power.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            loginItemError = nil
        } catch {
            loginItemError = "Could not change login item: \(error.localizedDescription)"
            launchAtLogin = SMAppService.mainApp.status == .enabled
        }
    }
}

#Preview {
    SettingsView()
}

/// Pick which readings the menu bar shows in "Custom stats" mode. Order follows the list.
/// Narrow menu bars (notch Macs) hide items that don't fit, so 3–4 stats work best.
struct MenuBarStatsPicker: View {
    @AppStorage(SettingsKey.menuBarStats) private var stored = MenuBarStat.encode(MenuBarStat.defaultSelection)

    private var selected: Set<MenuBarStat> { Set(MenuBarStat.decode(stored)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(MenuBarStat.allCases) { stat in
                Toggle(isOn: Binding(
                    get: { selected.contains(stat) },
                    set: { on in
                        var set = selected
                        if on { set.insert(stat) } else if set.count > 1 { set.remove(stat) }
                        stored = MenuBarStat.encode(MenuBarStat.allCases.filter(set.contains))
                    })) {
                    Label(stat.title, systemImage: stat.symbol)
                }
            }
            Text(selected.count > 4
                 ? "That's a lot for the menu bar; on Macs with a notch, macOS may hide the item."
                 : "Readings a Mac doesn't have (like fan speed on a MacBook Air) are left out.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.leading, 12)
    }
}
