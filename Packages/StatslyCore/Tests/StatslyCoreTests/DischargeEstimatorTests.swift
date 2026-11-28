import Foundation
import Testing
@testable import StatslyCore

@Suite struct DischargeEstimatorTests {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func waitsForMinimumDuration() {
        var e = DischargeEstimator(timeConstant: 120, minimumDuration: 60)
        #expect(e.update(date: t0, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000) == nil)
        #expect(e.update(date: t0 + 30, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000) == nil)
        // Steady 1000 mA with 3000 mAh left: 3 h.
        #expect(e.update(date: t0 + 60, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000) == 180)
    }

    @Test func smoothsSpikes() throws {
        var e = DischargeEstimator(timeConstant: 120, minimumDuration: 0)
        _ = e.update(date: t0, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000)
        // A 2 s spike to 4000 mA barely moves the estimate.
        let result = e.update(date: t0 + 2, isDischarging: true, currentMilliamps: -4000, remainingMilliampHours: 3000)
        let spiked = try #require(result)
        #expect(spiked > 170 && spiked < 180)
    }

    @Test func convergesToNewLoad() throws {
        var e = DischargeEstimator(timeConstant: 60, minimumDuration: 0)
        _ = e.update(date: t0, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000)
        var minutes: Int?
        for i in 1...300 {
            minutes = e.update(date: t0 + Double(i * 2), isDischarging: true, currentMilliamps: -2000, remainingMilliampHours: 3000)
        }
        // Converged on 2000 mA: 90 min.
        #expect(try #require(minutes) == 90)
    }

    @Test func chargingResets() {
        var e = DischargeEstimator(timeConstant: 120, minimumDuration: 0)
        #expect(e.update(date: t0, isDischarging: true, currentMilliamps: -1000, remainingMilliampHours: 3000) == 180)
        #expect(e.update(date: t0 + 2, isDischarging: false, currentMilliamps: 1500, remainingMilliampHours: 3000) == nil)
        // Fresh start: uses the new reading only, not the old average.
        #expect(e.update(date: t0 + 4, isDischarging: true, currentMilliamps: -3000, remainingMilliampHours: 3000) == 60)
    }

    @Test func ignoresNonsenseReadings() {
        var e = DischargeEstimator(minimumDuration: 0)
        #expect(e.update(date: t0, isDischarging: true, currentMilliamps: 0, remainingMilliampHours: 3000) == nil)
        #expect(e.update(date: t0, isDischarging: true, currentMilliamps: -500, remainingMilliampHours: 0) == nil)
    }
}
