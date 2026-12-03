//
//  StatslyWidgetBundle.swift
//  StatslyWidget
//
//  Created by Shandy Putra Pratama on 11/26/26.
//

import WidgetKit
import SwiftUI

@main
struct StatslyWidgetBundle: WidgetBundle {
    var body: some Widget {
        StatslyWidget()
        TemperaturesWidget()
        PowerWidget()
        SmallTemplates().body
        LargerTemplates().body
        if #available(macOS 26.0, *) {
            StatslyControls().body
        }
    }
}

/// A bundle body holds at most 10 widgets, so the templates are split in two.
struct SmallTemplates: WidgetBundle {
    var body: some Widget {
        TemplateWidget<CPUTemplate>()
        TemplateWidget<CPUHeatTemplate>()
        TemplateWidget<NetworkTemplate>()
        TemplateWidget<GamingHeatTemplate>()
        TemplateWidget<BatteryTemplate>()
        TemplateWidget<FanWatchTemplate>()
    }
}

struct LargerTemplates: WidgetBundle {
    var body: some Widget {
        TemplateWidget<LoadTrioTemplate>()
        TemplateWidget<ThermalsTemplate>()
        TemplateWidget<GamingGaugesTemplate>()
        TemplateWidget<PowerDetailTemplate>()
        TemplateWidget<ChargingTemplate>()
        TemplateWidget<CreatorTemplate>()
        TemplateWidget<EverythingTemplate>()
    }
}
