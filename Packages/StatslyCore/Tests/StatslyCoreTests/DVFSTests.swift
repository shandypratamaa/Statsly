import Testing
@testable import StatslyCore

@Suite struct DVFSTests {
    @Test func weightedAverageIgnoresIdle() throws {
        let channels: [[(state: String, residency: Int64)]] = [
            [("IDLE", 1_000_000), ("V0P2", 100), ("V1P1", 0), ("V2P0", 300)],
            [("IDLE", 5), ("V0P2", 0), ("V1P1", 100), ("V2P0", 0)],
        ]
        // (100*1000 + 300*3000 + 100*2000) / 500 = 2400
        let mhz = try #require(DVFS.averageMHz(channels: channels, tableMHz: [1000, 2000, 3000]))
        #expect(abs(mhz - 2400) < 1e-9)
    }

    @Test func mismatchedTableIsNil() {
        #expect(DVFS.averageMHz(channels: [[("V0", 1), ("V1", 1)]], tableMHz: [1000]) == nil)
    }

    @Test func allIdleIsNil() {
        #expect(DVFS.averageMHz(channels: [[("IDLE", 10), ("V0", 0)]], tableMHz: [1000]) == nil)
    }

    @Test func gpuStyleStates() throws {
        let mhz = try #require(DVFS.averageMHz(channels: [[("OFF", 99), ("P1", 1), ("P2", 1)]], tableMHz: [338, 618]))
        #expect(mhz == 478)
    }

    @Test func frequencyTableUnits() {
        #expect(ChipSpecs.frequencyTableMHz([0, 338_000_000, 618_000_000]) == [338, 618])
        #expect(ChipSpecs.frequencyTableMHz([912_000, 4_464_000]) == [912, 4464])
        #expect(ChipSpecs.frequencyTableMHz([]) == [])
    }
}
