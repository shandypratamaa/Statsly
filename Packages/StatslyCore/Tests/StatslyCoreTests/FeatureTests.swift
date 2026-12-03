import Foundation
import Testing
@testable import StatslyCore

@Suite struct DiagnosisTests {
    @Test func calmMacIsAllClear() {
        for symptom in Symptom.allCases where symptom != .draining {
            let r = Diagnosis.diagnose(symptom, snapshot: .idle)
            #expect(r.allClear, "\(symptom)")
        }
    }

    @Test func hotNamesTheCulprit() {
        var s = Snapshot.hot
        s.appEnergy = [AppEnergy(name: "Google Chrome", watts: 14), AppEnergy(name: "Xcode", watts: 5)]
        let r = Diagnosis.diagnose(.hot, snapshot: s)
        #expect(r.headline.contains("Google Chrome"))
        #expect(!r.allClear)
        #expect(r.findings.contains { $0.id == "throttle" })
    }

    @Test func loudExplainsFanShare() {
        var s = Snapshot.hot
        s.appEnergy = [AppEnergy(name: "Blender", watts: 20)]
        let r = Diagnosis.diagnose(.loud, snapshot: s)
        #expect(r.headline.contains("Blender"))
        #expect(r.findings.first?.title.contains("92%") == true) // 5400 / 5900
    }

    @Test func fanlessAndQuiet() {
        #expect(Diagnosis.diagnose(.loud, snapshot: .fanless).headline.contains("no fan"))
        #expect(Diagnosis.diagnose(.loud, snapshot: .mock).headline.contains("quiet")) // fan at 0 rpm
    }

    @Test func slowFindsMemoryAndCPU() {
        var s = Snapshot.hot
        s.memory = .mock(usedGB: 15.5, pressure: .critical)
        let ids = Set(Diagnosis.diagnose(.slow, snapshot: s).findings.map(\.id))
        #expect(ids.isSuperset(of: ["cpu", "memory", "throttle"]))
    }

    @Test func webKitIsExplained() {
        var s = Snapshot.hot
        s.appEnergy = [AppEnergy(name: "Web pages (WebKit)", watts: 6)]
        #expect(Diagnosis.diagnose(.hot, snapshot: s).headline.contains("Web pages open in Safari"))
    }

    @Test func drainingSplitsAppsAndDisplay() {
        var s = Snapshot.mock
        s.power?.systemWatts = 12
        s.appEnergy = [AppEnergy(name: "Zoom", watts: 4), AppEnergy(name: "Mail", watts: 1)]
        let r = Diagnosis.diagnose(.draining, snapshot: s)
        #expect(r.findings.contains { $0.id == "apps" && $0.detail.contains("Zoom") })
        #expect(r.findings.contains { $0.id == "display" && $0.title.contains("7.0 W") })
        #expect(Diagnosis.diagnose(.draining, snapshot: .desktop).headline.contains("no battery"))
    }
}

@Suite struct EnergyDayTests {
    @Test func integratesWattHours() {
        var day = EnergyDay(day: "2026-11-26")
        day.add([AppEnergy(name: "Chrome", watts: 3600)], seconds: 1, onBattery: true, hour: 9)   // 1 Wh
        day.add([AppEnergy(name: "Chrome", watts: 1800)], seconds: 2, onBattery: false, hour: 10) // 1 Wh
        day.add([AppEnergy(name: "Mail", watts: 360)], seconds: 10, onBattery: true, hour: 10)    // 1 Wh
        #expect(abs(day.totalWh - 3) < 1e-9)
        #expect(abs(day.totalBatteryWh - 2) < 1e-9)
        #expect(day.ranked(batteryOnly: false).map(\.name) == ["Chrome", "Mail"])
        #expect(abs(day.ranked(batteryOnly: true).first!.wh - 1) < 1e-9)
        #expect(abs(day.hourlyWh[10] - 2) < 1e-9)
    }

    @Test func combinesDaysAndRoundTrips() throws {
        var a = EnergyDay(day: "2026-11-25"); a.add([AppEnergy(name: "X", watts: 3600)], seconds: 1, onBattery: false, hour: 1)
        var b = EnergyDay(day: "2026-11-26"); b.add([AppEnergy(name: "X", watts: 3600)], seconds: 2, onBattery: false, hour: 1)
        let c = EnergyDay.combined([a, b])
        #expect(abs(c.apps["X"]!.wh - 3) < 1e-9)
        #expect(c.day == "2026-11-26")
        let decoded = try JSONDecoder().decode(EnergyDay.self, from: JSONEncoder().encode(c))
        #expect(decoded == c)
    }

    @Test func dayKey() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        #expect(EnergyDay.key(for: Date(timeIntervalSince1970: 0), calendar: cal) == "1970-01-01")
    }
}

@Suite struct HealthHistoryTests {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    @Test func needsSpanBeforeProjecting() {
        var h = HealthHistory()
        h.record(day: "2026-01-01", maximumCapacity: 0.90, cycleCount: 300)
        #expect(h.projection(calendar: utc) == nil)
        h.record(day: "2026-01-05", maximumCapacity: 0.90, cycleCount: 305)
        #expect(h.projection(calendar: utc) == nil)
    }

    @Test func projectsWear() throws {
        var h = HealthHistory()
        // Loses 1 point per 100 days.
        h.record(day: "2026-01-01", maximumCapacity: 0.90, cycleCount: 300)
        h.record(day: "2026-04-11", maximumCapacity: 0.89, cycleCount: 340)
        let p = try #require(h.projection(calendar: utc))
        #expect(abs(p.perYear - (-0.0365)) < 0.001)
        let date = try #require(p.reachesThreshold)
        // 10 more points at 1 per 100 days ≈ 1000 days after Jan 1.
        let days = date.timeIntervalSince(HealthHistory.date("2026-01-01", calendar: utc)!) / 86_400
        #expect(abs(days - 1000) < 2)
    }

    @Test func sameDayReplaces() {
        var h = HealthHistory()
        h.record(day: "2026-01-01", maximumCapacity: 0.90, cycleCount: 1)
        h.record(day: "2026-01-01", maximumCapacity: 0.91, cycleCount: 1)
        #expect(h.records.count == 1)
        #expect(h.records[0].maximumCapacity == 0.91)
    }

    @Test func habitTips() {
        var h = HealthHistory()
        h.addHabits(day: "2026-01-01", seconds: 6 * 3600, atFullOnPower: true, chargingHot: false)
        h.addHabits(day: "2026-01-01", seconds: 3600, atFullOnPower: false, chargingHot: true)
        let tips = h.tips()
        #expect(tips.count == 2)
        #expect(tips[0].contains("6 h"))
        #expect(HealthHistory().tips().isEmpty)
    }
}

@Suite struct ChargerTests {
    @Test func verdicts() {
        #expect(ChargerInfo(connected: false).verdict(model: nil, level: 0.5).text == "No charger connected.")
        let slow = ChargerInfo(connected: true, watts: 96, isCharging: true, slowChargingReason: 4)
        #expect(slow.verdict(model: "MacBook Pro", level: 0.5).severity == .warning)
        let small = ChargerInfo(connected: true, watts: 30, isCharging: true)
        #expect(small.verdict(model: "MacBook Pro", level: 0.5).text.contains("higher-wattage"))
        #expect(small.verdict(model: "MacBook Air", level: 0.5).text == "Charging at full speed.")
        let full = ChargerInfo(connected: true, watts: 70, isCharging: false)
        #expect(full.verdict(model: nil, level: 1).text.contains("Fully charged"))
        let held = ChargerInfo(connected: true, watts: 70, isCharging: false, notChargingReason: 2)
        #expect(held.verdict(model: nil, level: 0.8).text.contains("holding"))
    }
}

@Suite("Charge log")
struct ChargeLogTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func recordsOncePerMinute() {
        var log = ChargeLog()
        log.record(.init(time: start, level: 0.5, charging: true))
        log.record(.init(time: start.addingTimeInterval(20), level: 0.5, charging: true))
        log.record(.init(time: start.addingTimeInterval(61), level: 0.51, charging: true))
        #expect(log.points.count == 2)
        // A state change is kept even within the minute.
        log.record(.init(time: start.addingTimeInterval(70), level: 0.51, charging: false))
        #expect(log.points.count == 3)
    }

    @Test func dropsReadingsOlderThanADay() {
        var log = ChargeLog()
        log.record(.init(time: start, level: 0.5, charging: false))
        log.record(.init(time: start.addingTimeInterval(25 * 3600), level: 0.4, charging: false))
        #expect(log.points.count == 1)
    }

    @Test func splitsAtGaps() {
        var log = ChargeLog()
        for i in 0..<3 { log.record(.init(time: start.addingTimeInterval(Double(i) * 60), level: 0.5, charging: false)) }
        for i in 0..<2 { log.record(.init(time: start.addingTimeInterval(3600 + Double(i) * 60), level: 0.5, charging: false)) }
        #expect(log.segments(since: start).map(\.count) == [3, 2])
    }

    @Test func timeTo80FromRecentRate() {
        var log = ChargeLog()
        // 1% per minute from 50%.
        for i in 0...10 {
            log.record(.init(time: start.addingTimeInterval(Double(i) * 60), level: 0.50 + Double(i) * 0.01, charging: true))
        }
        let now = start.addingTimeInterval(600)
        #expect(log.minutesToReach(0.8, now: now) == 20)
        #expect(log.minutesToReach(0.55, now: now) == nil)
    }

    @Test func noEstimateWithoutEnoughCharging() {
        var log = ChargeLog()
        log.record(.init(time: start, level: 0.5, charging: true))
        log.record(.init(time: start.addingTimeInterval(120), level: 0.52, charging: true))
        #expect(log.minutesToReach(0.8, now: start.addingTimeInterval(120)) == nil)
    }
}

@Suite("Sensor catalog")
struct SensorCatalogTests {
    @Test func browseFiltersSearchesAndSorts() {
        let groups = SensorCatalog.group([
            SensorReading(key: "Tp01", celsius: 60), SensorReading(key: "Tp02", celsius: 70),
            SensorReading(key: "Tg01", celsius: 80), SensorReading(key: "TB1T", celsius: 35),
        ])
        #expect(SensorCatalog.browse(groups, filter: .cpu).map(\.category) == [.performanceCores])
        #expect(SensorCatalog.browse(groups, filter: .power).map(\.category) == [.battery])
        #expect(SensorCatalog.browse(groups, sort: .hottest).first?.category == .gpu)
        #expect(SensorCatalog.browse(groups, sort: .count).first?.category == .performanceCores)
        let searched = SensorCatalog.browse(groups, search: "tp02")
        #expect(searched.count == 1)
        #expect(searched.first?.sensors.map(\.key) == ["Tp02"])
        #expect(SensorCatalog.browse(groups, search: "battery").first?.category == .battery)
        #expect(SensorCatalog.highlights(groups[0], limit: 1).map(\.key) == ["Tp02"])
    }

    @Test func categoriesFromPrefixes() {
        #expect(SensorCategory.category(for: "Tp01") == .performanceCores)
        #expect(SensorCategory.category(for: "Te05") == .efficiencyCores)
        #expect(SensorCategory.category(for: "Tg0A") == .gpu)
        #expect(SensorCategory.category(for: "TH0A") == .ssd)
        #expect(SensorCategory.category(for: "TB1T") == .battery)
        #expect(SensorCategory.category(for: "TPD3") == .socDie)
        #expect(SensorCategory.category(for: "TW0P") == .wireless)
        #expect(SensorCategory.category(for: "TZ99") == .other)
        #expect(SensorCategory.category(for: "F0Ac") == .other)
    }

    @Test func groupsDropImplausibleValues() {
        let groups = SensorCatalog.group([
            .init(key: "Tp02", celsius: 61), .init(key: "Tp01", celsius: 58),
            .init(key: "Ta01", celsius: 6.2), .init(key: "TB0T", celsius: 35),
        ])
        #expect(groups.map(\.category) == [.performanceCores, .battery])
        #expect(groups[0].sensors.map(\.key) == ["Tp01", "Tp02"])
        #expect(groups[0].hottest?.key == "Tp02")
        #expect(abs(groups[0].average - 59.5) < 0.001)
    }
}

struct ChipBadgeTests {
    @Test func parsesFamilyAndTier() {
        #expect(ChipBadge.parse("Apple M4") == ChipBadge(family: "M4", tier: nil, isAppleSilicon: true))
        #expect(ChipBadge.parse("Apple M4 Pro").tier == "Pro")
        #expect(ChipBadge.parse("Apple M3 Max") == ChipBadge(family: "M3", tier: "Max", isAppleSilicon: true))
        #expect(ChipBadge.parse("Apple M1 Ultra").family == "M1")
        #expect(ChipBadge.parse("Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz").family == "Intel")
        #expect(ChipBadge.parse(nil).family == "Mac")
    }
}

struct SessionAnalysisTests {
    private func snap(_ t: Double, load: Double, celsius: Double, mhz: Double, rpm: Double = 0,
                      state: ThermalState = .nominal, app: String = "Game") -> Snapshot {
        Snapshot(timestamp: Date(timeIntervalSince1970: t),
                 cpu: CPUStats(totalLoad: load, cores: [], performanceMHz: mhz),
                 thermal: ThermalStats(state: state, cpuCelsius: celsius,
                                       fans: [Fan(id: 0, rpm: rpm, minRPM: 2000, maxRPM: 6000)]),
                 power: PowerStats(systemWatts: 30),
                 processes: [ProcessUsage(name: app, cpu: 0.8, memoryBytes: 0),
                             ProcessUsage(name: "Safari", cpu: 0.2, memoryBytes: 0)])
    }

    @Test func comfortableSession() throws {
        let s = (0..<30).map { snap(Double($0) * 2, load: 0.3, celsius: $0 < 10 ? 50 + Double($0) * 2 : 70, mhz: 4400) }
        let a = try #require(SessionAnalysis.analyze(s))
        #expect(a.duration == 58)
        #expect(a.verdict == .comfortable)
        #expect(a.throttleEvents.isEmpty)
        #expect(a.apps.first?.name == "Game")
        #expect(abs((a.apps.first?.share ?? 0) - 0.8) < 0.001)
        #expect(a.notes.contains { $0.hasPrefix("CPU temperature rose early") })
        #expect(a.notes.contains("Fans stayed off the whole time."))
    }

    @Test func throttledSession() throws {
        var s = (0..<10).map { snap(Double($0) * 2, load: 0.9, celsius: 95, mhz: 4400, rpm: 5000) }
        s += (10..<20).map { snap(Double($0) * 2, load: 0.9, celsius: 100, mhz: 2500, rpm: 6000, state: .serious) }
        let a = try #require(SessionAnalysis.analyze(s))
        #expect(a.verdict == .throttled)
        #expect(!a.throttleEvents.isEmpty)
        #expect(a.worstThermalState == .serious)
        #expect(a.notes.contains { $0.hasPrefix("Slowed down") })
    }

    @Test func csvAndDuration() {
        let csv = SessionAnalysis.csv([snap(0, load: 0.5, celsius: 60, mhz: 4000, rpm: 2400)])
        #expect(csv.contains("50.0,60.0,4.00,2400,30.0"))
        #expect(!csv.contains("Game"))
        #expect(Format.duration(252) == "4m 12s")
        #expect(Format.duration(42) == "42s")
        #expect(Format.duration(3780) == "1h 03m")
        #expect(SessionAnalysis.analyze([]) == nil)
    }
}

struct StorageBreakdownTests {
    @Test func partsAddUpToUsedSpace() {
        let v = StorageBreakdown.Volumes(capacity: 500, free: 100, macOS: 30, data: 350, vm: 10, other: 10)
        let b = StorageBreakdown.compose(volumes: v, scanned: [.applications: 60, .documents: 40, .developer: 80], purgeable: 20)
        #expect(b.usedBytes == 400)
        #expect(b.items.map(\.bytes).reduce(0, +) == 400)
        #expect(b.items.first { $0.category == .systemData }?.bytes == 350 - 60 - 40 - 80 - 20 + 10)
        #expect(b.items.first?.category == .systemData)
        #expect(!b.items.contains { $0.category == .media })
    }

    @Test func scansNeverExceedDataVolume() {
        let v = StorageBreakdown.Volumes(capacity: 100, free: 0, macOS: 10, data: 90, vm: 0, other: 0)
        let b = StorageBreakdown.compose(volumes: v, scanned: [.applications: 80, .documents: 80], purgeable: 50)
        #expect(b.items.map(\.bytes).reduce(0, +) == 100)
        #expect(b.items.first { $0.category == .documents }?.bytes == 10)
    }

    @Test func parsesDiskutilPlist() throws {
        let plist: [String: Any] = ["Containers": [
            ["CapacityCeiling": 1000, "CapacityFree": 200, "Volumes": [["Roles": ["Preboot"], "CapacityInUse": 5]]],
            ["CapacityCeiling": 500, "CapacityFree": 100, "Volumes": [
                ["Roles": ["System"], "CapacityInUse": 13], ["Roles": ["Preboot"], "CapacityInUse": 11],
                ["Roles": ["Data"], "CapacityInUse": 360], ["Roles": ["VM"], "CapacityInUse": 9],
                ["Roles": [], "CapacityInUse": 4],
            ]],
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let v = try #require(StorageBreakdown.parseVolumes(plist: data))
        #expect(v == StorageBreakdown.Volumes(capacity: 500, free: 100, macOS: 24, data: 360, vm: 9, other: 4))
    }
}

struct ChargeMathTests {
    @Test func minutesToEightyPercent() {
        // 4,500 mAh battery at 50% charging at 4,500 mA: 30% of an hour = 18 min.
        #expect(ChargeMath.minutesToReach(0.8, currentMAh: 2_250, fullMAh: 4_500, chargingMA: 4_500) == 18)
        #expect(ChargeMath.minutesToReach(0.8, currentMAh: 4_000, fullMAh: 4_500, chargingMA: 4_500) == nil)
        #expect(ChargeMath.minutesToReach(0.8, currentMAh: 1_000, fullMAh: 4_500, chargingMA: 0) == nil)
        #expect(ChargeMath.minutesToReach(0.8, currentMAh: 1_000, fullMAh: 4_500, chargingMA: -900) == nil)
    }
}

struct ChipFamilyTests {
    @Test func detectsFamilies() {
        #expect(ChipFamily.detect(brand: "Apple M1 Max") == .appleSilicon(generation: 1))
        #expect(ChipFamily.detect(brand: "Apple M3 Pro") == .appleSilicon(generation: 3))
        #expect(ChipFamily.detect(brand: "Apple M4") == .appleSilicon(generation: 4))
        #expect(ChipFamily.detect(brand: "Intel(R) Core(TM) i7-9750H CPU @ 2.60GHz") == .intel)
        #expect(ChipFamily.intel.temperatureTypes.contains("sp78"))
    }

    @Test func groupsSensorsPerFamily() {
        let m1 = ChipFamily.appleSilicon(generation: 1), m2 = ChipFamily.appleSilicon(generation: 2)
        let m3 = ChipFamily.appleSilicon(generation: 3), m4 = ChipFamily.appleSilicon(generation: 4)
        #expect(SensorCategory.category(for: "Tp09", family: m1) == .efficiencyCores)
        #expect(SensorCategory.category(for: "Tp01", family: m1) == .performanceCores)
        #expect(SensorCategory.category(for: "Tp1h", family: m2) == .efficiencyCores)
        #expect(SensorCategory.category(for: "Tf04", family: m3) == .performanceCores)
        #expect(SensorCategory.category(for: "Tf14", family: m3) == .gpu)
        #expect(SensorCategory.category(for: "Te05", family: m3) == .efficiencyCores)
        #expect(SensorCategory.category(for: "Tf04", family: m4) == .socDie)
        #expect(SensorCategory.category(for: "Te05", family: m4) == .efficiencyCores)
        #expect(SensorCategory.category(for: "TC0P", family: .intel) == .cpu)
        #expect(SensorCategory.category(for: "TG0P", family: .intel) == .gpu)
        #expect(SensorCategory.category(for: "TB0T", family: .intel) == .battery)
    }
}

struct MenuBarStatTests {
    @Test func formatsStats() {
        let s = Snapshot.mock
        #expect(MenuBarStat.cpu.text(s) == Format.percent(s.cpu!.totalLoad))
        #expect(MenuBarStat.temperature.text(s)?.hasSuffix("°") == true)
        #expect(MenuBarStat.fan.text(Snapshot.fanless) == nil)
        #expect(MenuBarStat.decode("cpu,bogus,fan") == [.cpu, .fan])
        #expect(MenuBarStat.encode([.gpu, .power]) == "gpu,power")
        var net = Snapshot(timestamp: .now)
        net.network = NetworkStats(downloadBytesPerSecond: 1_500_000, uploadBytesPerSecond: 30_000, kind: .wifi)
        #expect(MenuBarStat.network.text(net, networkFormat: "both") == "↓1.5M ↑30K")
        #expect(MenuBarStat.network.text(net, networkFormat: "up") == "30K")
    }

    @Test func downsamplesHistory() {
        let snaps = (0..<100).map { Snapshot(timestamp: Date(timeIntervalSince1970: Double($0))) }
        let points = WidgetPoint.downsample(snaps, to: 10)
        #expect(points.count == 10)
        #expect(points.first?.date == snaps.first?.timestamp)
        #expect(points.last?.date == snaps.last?.timestamp)
    }
}

struct NetworkUsageTests {
    @Test func accumulatesAndPrunes() {
        var u = NetworkUsage()
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        u.add(download: 1_000, upload: 100, seconds: 2, at: t)
        u.add(download: 1_000, upload: 100, seconds: 2, at: t.addingTimeInterval(2))
        u.add(download: 500, upload: nil, seconds: 90, at: t.addingTimeInterval(4)) // gap ignored
        #expect(u.total(lastHours: 1, now: t.addingTimeInterval(10)) == (4_000, 400))
        u.add(download: 10, upload: 0, seconds: 1, at: t.addingTimeInterval(3 * 3600))
        #expect(u.hours.count == 2)
        u.prune(keepHours: 1, now: t.addingTimeInterval(3 * 3600))
        #expect(u.hours.count == 1)
    }
}

struct FanLayoutTests {
    @Test func fansPerModel() {
        #expect(FanLayout.expectedFans(model: "MacBook Air", chipName: "Apple M3") == 0)
        #expect(FanLayout.expectedFans(model: "MacBook Pro", chipName: "Apple M4") == 1)
        #expect(FanLayout.expectedFans(model: "MacBook Pro", chipName: "Apple M4 Pro") == 2)
        #expect(FanLayout.expectedFans(model: "MacBook Pro", chipName: "Apple M1 Max") == 2)
        #expect(FanLayout.fanCount(reported: [Fan(id: 0, rpm: 0)], model: "MacBook Pro", chipName: "Apple M4 Max") == 1)
        #expect(FanLayout.fanCount(reported: nil, model: "MacBook Pro", chipName: "Apple M4 Max") == 2)
    }
}

struct SteadyRPMTests {
    @Test func ignoresSmallWobble() {
        let s = SteadyRPM()
        #expect(s.filter(5_068) == 5_068)
        #expect(s.filter(5_080) == 5_068)
        #expect(s.filter(5_150) == 5_068)
        #expect(s.filter(5_300) == 5_300)
        #expect(s.filter(0) == 0)
        #expect(s.filter(2_400) == 2_400)
    }
}

struct PlaygroundTests {
    @Test func appliesChosenMac() {
        var c = PlaygroundConfig()
        c.mac = .pro16M4Max
        c.cpuLoad = 0.9
        c.fanRPM = 4_000
        let s = c.apply(to: .mock)
        #expect(s.thermal?.fans.count == 2)
        #expect(s.cpu?.cores.count == 16)
        #expect(s.processes.isEmpty)
        #expect(s.memory?.totalBytes == UInt64(48) * 1_073_741_824, "total \(String(describing: s.memory?.totalBytes))")
        #expect(c.hardware(base: .mock).chipName == "Apple M4 Max")
        c.mac = .air13M3
        #expect(c.apply(to: .mock).thermal?.fans.isEmpty == true)
        #expect(FanLayout.fanCount(reported: c.apply(to: .mock).thermal?.fans, model: c.mac.model, chipName: c.mac.chip) == 0)
    }

    @Test func presetsChangeReadings() {
        var c = PlaygroundConfig()
        PlaygroundConfig.presets.first { $0.name == "Heavy render" }!.apply(&c)
        #expect(c.thermalState == .serious)
        #expect(c.apply(to: .mock).thermal?.state == .serious)
    }

    @Test func batteryAndStorageStayReal() {
        let real = Snapshot.mock
        var c = PlaygroundConfig()
        c.systemWatts = 90
        let s = c.apply(to: real)
        #expect(s.battery == real.battery)
        #expect(s.charger == real.charger)
        #expect(s.storage == real.storage)
    }
}

@Suite struct WidgetTemplateTests {
    @Test func everyTemplateFitsTidilyAndIsUnique() {
        let all = WidgetTemplates.all
        #expect(Set(all.map(\.id)).count == all.count)
        for t in all { #expect(WidgetTemplates.isTidy(t), "\(t.name) leaves gaps") }
        #expect(WidgetTemplates.template("creator")?.size == .large)
    }
}

@Suite struct JunkRulesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    @Test func screenshots() {
        #expect(JunkRules.kind(name: "Screenshot 2026-01-02 at 10.00.png", bytes: 500_000, lastUsed: daysAgo(30), now: now) == .screenshots)
        #expect(JunkRules.kind(name: "Screenshot new.png", bytes: 500_000, lastUsed: daysAgo(2), now: now) == nil)
        #expect(JunkRules.kind(name: "clip.mov", bytes: 5_000_000, lastUsed: daysAgo(30), isScreenCapture: true, now: now) == .screenshots)
    }

    @Test func pdfsImagesInstallers() {
        #expect(JunkRules.kind(name: "Invoice.pdf", bytes: 100_000, lastUsed: daysAgo(120), now: now) == .pdfs)
        #expect(JunkRules.kind(name: "Invoice.pdf", bytes: 100_000, lastUsed: daysAgo(10), now: now) == nil)
        #expect(JunkRules.kind(name: "Photo.HEIC", bytes: 3_000_000, lastUsed: daysAgo(200), now: now) == .images)
        #expect(JunkRules.kind(name: "icon.png", bytes: 20_000, lastUsed: daysAgo(200), now: now) == nil)
        #expect(JunkRules.kind(name: "Xcode.dmg", bytes: 9_000_000, lastUsed: daysAgo(20), now: now) == .installers)
        #expect(JunkRules.kind(name: "notes.txt", bytes: 9_000_000, lastUsed: daysAgo(900), now: now) == nil)
    }
}

@Suite struct WeeklyReportTests {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func snapshot(_ time: Date, temp: Double, load: Double, app: String, cycles: Int, free: UInt64) -> Snapshot {
        var s = Snapshot.mock
        s.timestamp = time
        s.thermal?.cpuCelsius = temp
        s.thermal?.state = temp >= 95 ? .serious : .nominal
        s.cpu?.totalLoad = load
        s.processes = [ProcessUsage(name: app, cpu: 2, memoryBytes: 1)]
        s.battery?.cycleCount = cycles
        s.storage?.availableBytes = free
        return s
    }

    @Test func missingDaysHottestDayAndTotals() {
        let cal = calendar
        let monday = cal.date(from: DateComponents(year: 2026, month: 11, day: 23))!   // a Monday
        #expect(WeeklyReport.weekStart(containing: cal.date(byAdding: .day, value: 3, to: monday)!, calendar: cal) == monday)
        var log = DayLog()
        // Monday: cool, Safari. Wednesday: hot, Chrome. Other days: Statsly not running.
        for i in 0..<120 {
            let t = monday.addingTimeInterval(Double(i) * 5)
            let key = EnergyDay.key(for: t, calendar: cal)
            log.add(snapshot(t, temp: 55, load: 0.2, app: "Safari", cycles: 100, free: 200_000_000_000), seconds: 5, day: key)
        }
        let wednesday = cal.date(byAdding: .day, value: 2, to: monday)!
        for i in 0..<120 {
            let t = wednesday.addingTimeInterval(Double(i) * 5)
            let key = EnergyDay.key(for: t, calendar: cal)
            log.add(snapshot(t, temp: i == 60 ? 99 : 88, load: 0.9, app: "Chrome", cycles: 103, free: 190_000_000_000), seconds: 5, day: key)
        }
        let now = cal.date(byAdding: .day, value: 4, to: monday)!   // Friday
        let report = WeeklyReport.build(weekStarting: monday, log: log, energy: [:], health: HealthHistory(), now: now, calendar: cal)
        #expect(report.days.count == 7)
        #expect(report.recordedDays.map(\.key) == ["2026-11-23", "2026-11-25"])
        #expect(report.missedDays.map(\.key) == ["2026-11-24", "2026-11-26", "2026-11-27"])   // Sat, Sun still ahead
        #expect(report.days.filter(\.isFuture).count == 2)
        #expect(report.hottestDay?.day.key == "2026-11-25")
        #expect(report.hottestDay?.celsius == 99)
        #expect(report.heatApp?.name == "Chrome")
        #expect(report.heatApp?.whileHot == true)
        #expect(report.cyclesUsed == 3)
        #expect(report.storageGrowth == 10_000_000_000)
        #expect(abs(report.monitoredHours - 2 * 600.0 / 3600) < 0.01)
        let wed = report.days[2].record!
        #expect(wed.hotSeconds == 600)
        #expect(wed.throttledSeconds == 5)
    }

    @Test func emptyWeek() {
        let cal = calendar
        let monday = cal.date(from: DateComponents(year: 2026, month: 11, day: 23))!
        let report = WeeklyReport.build(weekStarting: monday, log: DayLog(), energy: [:], health: HealthHistory(),
                                        now: monday.addingTimeInterval(30 * 86_400), calendar: cal)
        #expect(report.isEmpty)
        #expect(report.missedDays.count == 7)
        #expect(report.heatApp == nil)
    }

    @Test func cyclesForecast() {
        var h = HealthHistory()
        h.record(day: "2026-11-01", maximumCapacity: 0.97, cycleCount: 100)
        h.record(day: "2026-11-29", maximumCapacity: 0.96, cycleCount: 112)
        let perWeek = h.cyclesPerWeek(calendar: calendar)!
        #expect(abs(perWeek - 3) < 0.01)
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 29))!
        let reach = h.reachesCycles(1_000, now: now, calendar: calendar)!
        #expect(abs(reach.timeIntervalSince(now) / 86_400 / 7 - 296) < 1)
    }
}

@Suite struct MenuBarLayoutTests {
    @Test func roundTripAndFallback() {
        let layout = MenuBarLayout.presets[1].layout
        #expect(MenuBarLayout.decode(layout.encoded()) == layout)
        var off = layout
        for i in off.items.indices { off.items[i].enabled = false }
        #expect(off.visibleItems.map(\.module) == [.statsly])
        #expect(MenuBarLayout(items: Array(repeating: MenuBarItemConfig(module: .cpu, style: .value), count: 12)).items.count == 8)
    }

    @Test func styleIsValidForModule() {
        #expect(MenuBarItemConfig(module: .network, style: .ring).style == .value)
        #expect(MenuBarItemConfig(module: .statsly, style: .graph).style == .icon)
        #expect(MenuBarItemConfig(module: .cpu, style: .ring).style == .ring)
    }

    @Test func migratesOldSettings() {
        let stats = MenuBarLayout.migrated(mode: "stats", stats: [.cpu, .temperature], networkSpeed: true, networkFormat: "down")
        #expect(stats.combined)
        #expect(stats.items.map(\.module) == [.cpu, .cpuTemp, .network])
        #expect(stats.items.last?.network == .down)
        #expect(MenuBarLayout.migrated(mode: "cpuPercent", stats: [], networkSpeed: false, networkFormat: nil).items.map(\.module) == [.cpu])
        #expect(MenuBarLayout.migrated(mode: "icon", stats: [], networkSpeed: false, networkFormat: nil).items.map(\.module) == [.statsly])
    }

    @Test func readings() {
        let s = Snapshot.mock
        let cpu = MenuBarModule.cpu.reading(s)
        #expect(cpu.text != nil && cpu.fraction != nil)
        #expect(MenuBarModule.battery.reading(s).highIsGood)
        let hot = MenuBarModule.cpuTemp.reading(s, fahrenheit: true)
        #expect(hot.text?.hasSuffix("°") == true)
        var none = s
        none.thermal?.fans = []
        #expect(MenuBarModule.fan.reading(none).text == nil)
    }
}
