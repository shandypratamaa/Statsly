import Foundation
import Testing
@testable import StatslyCore

@Suite struct InsightEngineTests {
    private func at(_ seconds: TimeInterval, _ base: Snapshot) -> Snapshot {
        var s = base
        s.timestamp = Date(timeIntervalSince1970: 1_000_000 + seconds)
        return s
    }

    private func ids(_ suggestions: [Suggestion]) -> Set<String> { Set(suggestions.map(\.id)) }

    @Test func calmMacHasNoSuggestions() {
        var engine = InsightEngine()
        #expect(engine.evaluate(at(0, .idle)).isEmpty)
        #expect(engine.evaluate(at(600, .idle)).isEmpty)
    }

    @Test func hotNeedsToBeSustainedAndNamesTheCulprit() throws {
        var engine = InsightEngine()
        #expect(!ids(engine.evaluate(at(0, .hot))).contains("hot"))
        #expect(!ids(engine.evaluate(at(30, .hot))).contains("hot"))
        let fired = engine.evaluate(at(60, .hot))
        let hot = try #require(fired.first { $0.id == "hot" })
        #expect(hot.reason.contains("Google Chrome"))
        #expect(hot.reason.contains("460%"))
        #expect(hot.reason.contains("99°C"))
    }

    @Test func hotHasHysteresis() {
        var engine = InsightEngine()
        _ = engine.evaluate(at(0, .hot))
        #expect(ids(engine.evaluate(at(60, .hot))).contains("hot"))

        // 88 °C: below trigger (90) but above clear (85): stays on.
        var warm = Snapshot.hot
        warm.thermal?.cpuCelsius = 88
        warm.thermal?.state = .fair
        #expect(ids(engine.evaluate(at(62, warm))).contains("hot"))

        // 80 °C and nominal: clears.
        var cool = warm
        cool.thermal?.cpuCelsius = 80
        cool.thermal?.state = .nominal
        #expect(!ids(engine.evaluate(at(64, cool))).contains("hot"))
    }

    @Test func briefSpikeDoesNotFire() {
        var engine = InsightEngine()
        _ = engine.evaluate(at(0, .hot))
        _ = engine.evaluate(at(30, .idle)) // dropped before 60 s
        #expect(!ids(engine.evaluate(at(70, .hot))).contains("hot"))
    }

    @Test func memoryPressure() throws {
        var s = Snapshot.mock
        s.memory = .mock(usedGB: 15, pressure: .warning)
        var engine = InsightEngine()
        _ = engine.evaluate(at(0, s))
        let memory = try #require(engine.evaluate(at(30, s)).first { $0.id == "memory" })
        #expect(memory.reason.contains("Xcode"))
    }

    @Test func fastDrain() {
        var s = Snapshot.hot
        s.battery?.state = .discharging
        var engine = InsightEngine()
        _ = engine.evaluate(at(0, s))
        #expect(!ids(engine.evaluate(at(60, s))).contains("drain"))
        #expect(ids(engine.evaluate(at(120, s))).contains("drain"))
    }

    @Test func lowBatteryAndHealthAreImmediate() {
        var engine = InsightEngine()
        let result = ids(engine.evaluate(at(0, .lowBattery)))
        #expect(result.contains("lowpower"))
        // 81% health is above the 80% service threshold.
        #expect(!result.contains("health"))
    }

    @Test func wornBattery() {
        var s = Snapshot.mock
        s.battery?.health = 0.72
        var engine = InsightEngine()
        #expect(ids(engine.evaluate(at(0, s))).contains("health"))
    }

    @Test func lowPowerModeOnSuppressesHint() {
        var s = Snapshot.lowBattery
        s.power?.lowPowerMode = true
        var engine = InsightEngine()
        #expect(!ids(engine.evaluate(at(0, s))).contains("lowpower"))
    }

    @Test func nearlyFullDisk() {
        var s = Snapshot.mock
        s.storage = StorageStats(totalBytes: 500_000_000_000, availableBytes: 20_000_000_000)
        var engine = InsightEngine()
        #expect(ids(engine.evaluate(at(0, s))).contains("disk"))
    }

    @Test func mostSevereFirst() throws {
        var s = Snapshot.hot
        s.thermal?.state = .critical
        s.battery?.health = 0.7
        var engine = InsightEngine()
        _ = engine.evaluate(at(0, s))
        let result = engine.evaluate(at(60, s))
        #expect(result.first?.severity == .critical)
        #expect(result.last?.severity == .info)
    }

    @Test func desktopWithoutBatteryIsFine() {
        var engine = InsightEngine()
        #expect(engine.evaluate(at(0, .desktop)).allSatisfy { !["drain", "lowpower", "health"].contains($0.id) })
    }
}
