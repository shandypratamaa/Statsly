import Foundation
import Testing
@testable import StatslyCore

@Suite struct ThrottleDetectorTests {
    private func sample(_ t: TimeInterval, load: Double, mhz: Double?, state: ThermalState = .nominal,
                        temp: Double = 70, top: String = "Xcode") -> Snapshot {
        var s = Snapshot.mock
        s.timestamp = Date(timeIntervalSince1970: 1_000_000 + t)
        s.cpu = CPUStats(totalLoad: load, cores: [], performanceMHz: mhz, efficiencyMHz: nil)
        s.thermal?.state = state
        s.thermal?.cpuCelsius = temp
        s.processes = [ProcessUsage(name: top, cpu: 3, memoryBytes: 0)]
        return s
    }

    @Test func noEventsWhenSteady() {
        let h = (0..<30).map { sample(Double($0) * 2, load: 0.9, mhz: 4400) }
        #expect(ThrottleDetector.events(in: h).isEmpty)
    }

    @Test func idleClockDropIsNotThrottling() {
        let busy: [Snapshot] = (0..<10).map { sample(Double($0) * 2, load: 0.9, mhz: 4400) }
        let idle: [Snapshot] = (10..<20).map { sample(Double($0) * 2, load: 0.1, mhz: 1200) }
        let h = busy + idle
        #expect(ThrottleDetector.events(in: h).isEmpty)
    }

    @Test func busyClockDropIsAnEvent() throws {
        let before: [Snapshot] = (0..<10).map { sample(Double($0) * 2, load: 0.9, mhz: 4400) }
        let slow: [Snapshot] = (10..<15).map { sample(Double($0) * 2, load: 0.95, mhz: 2800, temp: 98, top: "Blender") }
        let after: [Snapshot] = (15..<20).map { sample(Double($0) * 2, load: 0.9, mhz: 4300) }
        let h = before + slow + after
        let events = ThrottleDetector.events(in: h)
        #expect(events.count == 1)
        let e = try #require(events.first)
        #expect(e.reason == ThrottleEvent.Reason.clockDrop)
        #expect(e.topProcess == "Blender")
        #expect(e.peakCelsius == 98)
        #expect(e.end.timeIntervalSince(e.start) == 8)
    }

    @Test func thermalStateIsAnEventAndWins() throws {
        let h = [sample(0, load: 0.9, mhz: 4400),
                 sample(2, load: 0.9, mhz: 3000),
                 sample(4, load: 0.9, mhz: 3000, state: .serious),
                 sample(6, load: 0.9, mhz: 4400)]
        let e = try #require(ThrottleDetector.events(in: h).first)
        #expect(e.reason == ThrottleEvent.Reason.thermal)
    }

    @Test func gapsSplitEvents() {
        let h = [sample(0, load: 0.9, mhz: 4400, state: .serious),
                 sample(100, load: 0.9, mhz: 4400, state: .serious)]
        #expect(ThrottleDetector.events(in: h).count == 2)
    }
}

@Suite struct DrainAttributionTests {
    @Test func usesEnergyWhenAvailable() {
        let (shares, basis) = DrainAttribution.shares(Snapshot.hot.processes + Snapshot.mock.processes)
        #expect(basis == .energy)
        #expect(shares.first?.name == "Google Chrome")
        #expect(abs(shares.map(\.share).reduce(0, +) - 1) < 1e-9)
        #expect(shares.last?.name == "Other apps")
    }

    @Test func fallsBackToCPU() {
        let p = [ProcessUsage(name: "A", cpu: 3, memoryBytes: 0), ProcessUsage(name: "B", cpu: 1, memoryBytes: 0)]
        let (shares, basis) = DrainAttribution.shares(p)
        #expect(basis == .cpu)
        #expect(shares.map(\.share) == [0.75, 0.25])
    }

    @Test func sentence() {
        let s = DrainAttribution.sentence([DrainShare(name: "Chrome", share: 0.45), DrainShare(name: "Xcode", share: 0.15),
                                           DrainShare(name: "Other apps", share: 0.4)], basis: .energy)
        #expect(s == "Chrome and Xcode account for 60% of the power apps are using right now.")
        #expect(DrainAttribution.sentence([], basis: .cpu) == nil)
    }

    @Test func sameNameIsMerged() {
        let p = [ProcessUsage(name: "Xcode", cpu: 1, memoryBytes: 0), ProcessUsage(name: "Xcode", cpu: 1, memoryBytes: 0),
                 ProcessUsage(name: "Mail", cpu: 2, memoryBytes: 0)]
        let names = DrainAttribution.shares(p).shares.map(\.name)
        #expect(names.filter { $0 == "Xcode" }.count == 1)
    }

    @Test func energySharesUseWatts() throws {
        let shares = DrainAttribution.shares(energy: [
            AppEnergy(name: "Chrome", watts: 3), AppEnergy(name: "Xcode", watts: 1),
            AppEnergy(name: "Mail", watts: 0.5), AppEnergy(name: "Music", watts: 0.3), AppEnergy(name: "Idle", watts: 0),
        ])
        #expect(shares.map(\.name) == ["Chrome", "Xcode", "Mail", "Other apps"])
        let first = try #require(shares.first)
        #expect(abs(first.share - 3 / 4.8) < 1e-9)
        #expect(first.watts == 3)
        #expect(abs(shares.last!.watts! - 0.3) < 1e-9)
        #expect(DrainAttribution.shares(energy: []).isEmpty)
    }

    @Test func emptyIsEmpty() {
        #expect(DrainAttribution.shares([]).shares.isEmpty)
    }
}

@Suite struct SessionFileTests {
    @Test func roundTripSkipsCorruptLinesAndDropsIP() throws {
        var data = try SessionFile.encodeLine(.mock)
        data.append(Data("{garbage\n".utf8))
        data.append(try SessionFile.encodeLine(.hot))
        data.append(Data("{\"partial\":".utf8)) // crash mid-write
        let decoded = SessionFile.decode(data)
        #expect(decoded.count == 2)
        #expect(decoded[0].network?.localIPv4 == nil)
        #expect(decoded[0].processes == Snapshot.mock.processes)
        #expect(decoded[1].thermal == Snapshot.hot.thermal)
    }
}
