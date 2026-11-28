import Testing
@testable import StatslyCore

@Suite struct CPULoadTests {
    @Test func basicDelta() throws {
        let prev = [CoreTicks(user: 100, system: 50, idle: 850, nice: 0)]
        let curr = [CoreTicks(user: 130, system: 60, idle: 910, nice: 0)]
        // busy 40, idle 60
        let loads = try #require(CPULoad.loads(previous: prev, current: curr))
        #expect(abs(loads[0] - 0.4) < 1e-9)
    }

    @Test func niceCountsAsBusy() throws {
        let prev = [CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        let curr = [CoreTicks(user: 0, system: 0, idle: 75, nice: 25)]
        let loads = try #require(CPULoad.loads(previous: prev, current: curr))
        #expect(abs(loads[0] - 0.25) < 1e-9)
    }

    @Test func counterWraparound() throws {
        let prev = [CoreTicks(user: UInt32.max - 9, system: 0, idle: UInt32.max - 9, nice: 0)]
        let curr = [CoreTicks(user: 10, system: 0, idle: 10, nice: 0)]
        // 20 user ticks, 20 idle ticks across the wrap.
        let loads = try #require(CPULoad.loads(previous: prev, current: curr))
        #expect(abs(loads[0] - 0.5) < 1e-9)
    }

    @Test func noElapsedTicksIsZero() throws {
        let t = [CoreTicks(user: 5, system: 5, idle: 5, nice: 5)]
        let loads = try #require(CPULoad.loads(previous: t, current: t))
        #expect(loads == [0])
    }

    @Test func mismatchedCoreCountsReturnNil() {
        let one = [CoreTicks(user: 0, system: 0, idle: 0, nice: 0)]
        #expect(CPULoad.loads(previous: one, current: one + one) == nil)
        #expect(CPULoad.loads(previous: [], current: []) == nil)
    }

    @Test func totalIsMean() {
        #expect(abs(CPULoad.total([0.2, 0.4, 0.6]) - 0.4) < 1e-9)
        #expect(CPULoad.total([]) == 0)
    }
}

@Suite struct MemoryMathTests {
    @Test func usedMatchesActivityMonitorFormula() {
        let page: UInt64 = 16_384
        let m = MemoryMath.stats(
            totalBytes: 16 * 1_073_741_824,
            pageSize: page,
            internalPages: 400_000,
            purgeablePages: 10_000,
            wiredPages: 150_000,
            compressedPages: 50_000,
            swapUsedBytes: 123,
            pressureLevel: 2
        )
        #expect(m.usedBytes == (390_000 + 150_000 + 50_000) * page)
        #expect(m.wiredBytes == 150_000 * page)
        #expect(m.compressedBytes == 50_000 * page)
        #expect(m.freeBytes == m.totalBytes - m.usedBytes)
        #expect(m.swapUsedBytes == 123)
        #expect(m.pressure == .warning)
    }

    @Test func usedIsClampedToTotal() {
        let m = MemoryMath.stats(
            totalBytes: 1_000, pageSize: 100,
            internalPages: 50, purgeablePages: 0, wiredPages: 0, compressedPages: 0,
            swapUsedBytes: 0, pressureLevel: 1
        )
        #expect(m.usedBytes == 1_000)
        #expect(m.freeBytes == 0)
    }

    @Test func pressureLevels() {
        #expect(MemoryMath.pressure(fromKernelLevel: 1) == .normal)
        #expect(MemoryMath.pressure(fromKernelLevel: 2) == .warning)
        #expect(MemoryMath.pressure(fromKernelLevel: 4) == .critical)
        #expect(MemoryMath.pressure(fromKernelLevel: 0) == .normal)
    }
}

@Suite struct HistoryTests {
    @Test func fillsThenWraps() {
        var h = History<Int>(capacity: 3)
        #expect(h.isEmpty)
        #expect(h.last == nil)
        h.append(1); h.append(2)
        #expect(h.elements == [1, 2])
        #expect(h.last == 2)
        h.append(3); h.append(4); h.append(5)
        #expect(h.elements == [3, 4, 5])
        #expect(h.count == 3)
        #expect(h.last == 5)
        #expect(h.suffix(2) == [4, 5])
    }

    @Test func wrapsManyTimes() {
        var h = History<Int>(capacity: 4)
        for i in 1...10 { h.append(i) }
        #expect(h.elements == [7, 8, 9, 10])
        #expect(h.last == 10)
    }
}

@Suite struct RateTests {
    @Test func basicRate() {
        #expect(Rate.perSecond(previous: 1_000, current: 5_000, interval: 2) == 2_000)
    }

    @Test func counterResetOrBadIntervalIsNil() {
        #expect(Rate.perSecond(previous: 5_000, current: 1_000, interval: 2) == nil)
        #expect(Rate.perSecond(previous: 0, current: 10, interval: 0) == nil)
    }

    @Test func redactedDropsPrivateNetworkFields() {
        let r = Snapshot.mock.redacted
        #expect(r.network?.localIPv4 == nil)
        #expect(r.network?.interfaceName == nil)
        #expect(r.network?.kind == .wifi)
        #expect(Snapshot.mock.network?.localIPv4 != nil)
    }

    @Test func storageUsed() throws {
        let s = try #require(Snapshot.mock.storage)
        #expect(s.usedBytes == s.totalBytes - s.availableBytes)
        #expect(s.usedFraction > 0.6 && s.usedFraction < 0.8)
    }
}
