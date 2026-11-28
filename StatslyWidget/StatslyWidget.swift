//
//  StatslyWidget.swift
//  StatslyWidget
//
//  Created by Shandy Putra Pratama on 11/26/26.
//

import WidgetKit
import SwiftUI
import StatslyCore

// The widgets never read sensors. They read the snapshot and the last 10 minutes of history
// the app writes to the App Group (as often as Widgets › Refresh says). WidgetKit
// decides when to redraw, so every widget says when its data is from.
// The designs live in StatslyCore (WidgetUI.swift) so the app's Widgets page shows the same thing.

// MARK: - Timeline

struct StatslyEntry: TimelineEntry {
    let date: Date
    let data: WidgetData

    static let sample = StatslyEntry(date: .now, data: .sample)
}

private func loadData() -> WidgetData {
    guard let store = SharedStore.appGroup(), let snapshot = store.read() else { return .sample }
    return WidgetData(snapshot: snapshot, history: store.readHistory(), isSampleData: false)
}

struct StatslyProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatslyEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (StatslyEntry) -> Void) {
        // The gallery preview shows this Mac's real readings when Statsly has shared some.
        completion(StatslyEntry(date: .now, data: loadData()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StatslyEntry>) -> Void) {
        // The app asks WidgetKit to reload when it writes new data; this is only a fallback.
        completion(Timeline(entries: [StatslyEntry(date: .now, data: loadData())],
                            policy: .after(.now.addingTimeInterval(15 * 60))))
    }
}

extension WidgetFamily {
    var statslySize: WidgetSize {
        switch self {
        case .systemLarge, .systemExtraLarge: .large
        case .systemMedium: .medium
        default: .small
        }
    }
}

private struct BuiltInView: View {
    let widget: BuiltInWidget
    let entry: StatslyEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        StatslyWidgetContent(.builtIn(widget), size: family.statslySize, data: entry.data)
    }
}

// MARK: - Built-in widgets

struct StatslyWidget: Widget {
    // Same kind as before so widgets already on the desktop keep working.
    let kind = "StatslyWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StatslyProvider()) { entry in
            BuiltInView(widget: .overview, entry: entry)
                .containerBackground(for: .widget) { StatslyWidgetBackground() }
        }
        .configurationDisplayName("Overview")
        .description("CPU, GPU and memory gauges, temperatures, fan, battery and power.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct TemperaturesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StatslyTemperatures", provider: StatslyProvider()) { entry in
            BuiltInView(widget: .temperatures, entry: entry)
                .containerBackground(for: .widget) { StatslyWidgetBackground() }
        }
        .configurationDisplayName("Temperatures")
        .description("CPU, GPU, SSD and battery temperatures, fan speed and thermal state.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct PowerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "StatslyPower", provider: StatslyProvider()) { entry in
            BuiltInView(widget: .power, entry: entry)
                .containerBackground(for: .widget) { StatslyWidgetBackground() }
        }
        .configurationDisplayName("Battery & Power")
        .description("Battery level and health, battery draw or charging power, USB-C input and system power.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

// MARK: - Templates (one gallery widget each)

protocol TemplateSlug {
    static var slug: String { get }
}

/// One gallery widget per template in `WidgetTemplates`, found under Edit Widgets › Statsly.
struct TemplateWidget<T: TemplateSlug>: Widget {
    var body: some WidgetConfiguration {
        let preset = WidgetTemplates.template(T.slug)!
        return StaticConfiguration(kind: "StatslyTemplate.\(T.slug)", provider: StatslyProvider()) { entry in
            StatslyWidgetContent(.custom(preset), size: preset.size, data: entry.data)
                .containerBackground(for: .widget) { StatslyWidgetBackground() }
        }
        .configurationDisplayName(preset.name)
        .description(preset.slots.map(\.title).joined(separator: ", "))
        .supportedFamilies([preset.size.family])
    }
}

extension WidgetSize {
    var family: WidgetFamily {
        switch self {
        case .small: .systemSmall
        case .medium: .systemMedium
        case .large: .systemLarge
        }
    }
}

enum CPUTemplate: TemplateSlug { static let slug = "cpu" }
enum CPUHeatTemplate: TemplateSlug { static let slug = "cpu-heat" }
enum NetworkTemplate: TemplateSlug { static let slug = "network" }
enum GamingHeatTemplate: TemplateSlug { static let slug = "gaming-heat" }
enum BatteryTemplate: TemplateSlug { static let slug = "battery" }
enum FanWatchTemplate: TemplateSlug { static let slug = "fan-watch" }
enum LoadTrioTemplate: TemplateSlug { static let slug = "load-trio" }
enum ThermalsTemplate: TemplateSlug { static let slug = "thermals" }
enum GamingGaugesTemplate: TemplateSlug { static let slug = "gaming-gauges" }
enum PowerDetailTemplate: TemplateSlug { static let slug = "power-detail" }
enum ChargingTemplate: TemplateSlug { static let slug = "charging" }
enum CreatorTemplate: TemplateSlug { static let slug = "creator" }
enum EverythingTemplate: TemplateSlug { static let slug = "everything" }

// MARK: - Previews

#Preview("Overview small", as: .systemSmall) { StatslyWidget() } timeline: { StatslyEntry.sample }
#Preview("Overview large", as: .systemLarge) { StatslyWidget() } timeline: { StatslyEntry.sample }
#Preview("Power", as: .systemMedium) { PowerWidget() } timeline: { StatslyEntry.sample }
