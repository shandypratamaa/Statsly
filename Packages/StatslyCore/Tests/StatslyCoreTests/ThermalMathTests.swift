import Testing
@testable import StatslyCore

@Suite struct ThermalMathTests {
    @Test func groupsAndDropsImplausibleReadings() throws {
        let groups = ThermalMath.summarize([
            (.performanceCores, 60), (.performanceCores, 80), (.performanceCores, -40), (.performanceCores, 300),
            (.gpu, 50),
            (.battery, 0),
        ])
        #expect(groups.map(\.kind) == [.performanceCores, .gpu])
        let p = try #require(groups.first)
        #expect(p.averageCelsius == 70)
        #expect(p.maxCelsius == 80)
        #expect(p.count == 2)
    }

    @Test func cpuAverageUsesBothClusters() {
        #expect(ThermalMath.cpuAverage([(.performanceCores, 70), (.efficiencyCores, 50), (.gpu, 99)]) == 60)
        #expect(ThermalMath.cpuAverage([(.cpuDie, 45)]) == 45)
        #expect(ThermalMath.cpuAverage([(.gpu, 50)]) == nil)
    }

    @Test func thermalStateOrdering() {
        #expect(ThermalState.nominal < .fair)
        #expect(ThermalState.serious < .critical)
    }
}
