import Foundation

/// Statsly's own time-to-empty estimate: remaining charge divided by a smoothed
/// discharge current. Smoothing is an exponential moving average over time, so it
/// works with any sample interval.
public struct DischargeEstimator: Sendable {
    /// Larger = steadier estimate, slower to react to load changes.
    public var timeConstant: TimeInterval
    /// No estimate until the Mac has been discharging this long.
    public var minimumDuration: TimeInterval

    private var smoothedMilliamps: Double?
    private var dischargeStart: Date?
    private var lastDate: Date?

    public init(timeConstant: TimeInterval = 120, minimumDuration: TimeInterval = 60) {
        self.timeConstant = timeConstant
        self.minimumDuration = minimumDuration
    }

    /// Feed one sample. `currentMilliamps` is negative while discharging.
    /// Returns minutes remaining, or nil while charging or still warming up.
    public mutating func update(
        date: Date,
        isDischarging: Bool,
        currentMilliamps: Int,
        remainingMilliampHours: Int
    ) -> Int? {
        guard isDischarging, currentMilliamps < 0, remainingMilliampHours > 0 else {
            reset()
            return nil
        }
        let draw = Double(-currentMilliamps)

        if let smoothed = smoothedMilliamps, let last = lastDate {
            let dt = max(date.timeIntervalSince(last), 0)
            let alpha = 1 - exp(-dt / timeConstant)
            smoothedMilliamps = smoothed + alpha * (draw - smoothed)
        } else {
            smoothedMilliamps = draw
            dischargeStart = date
        }
        lastDate = date

        guard let start = dischargeStart, let smoothed = smoothedMilliamps, smoothed > 0,
              date.timeIntervalSince(start) >= minimumDuration
        else { return nil }
        return Int((Double(remainingMilliampHours) / smoothed * 60).rounded())
    }

    public mutating func reset() {
        smoothedMilliamps = nil
        dischargeStart = nil
        lastDate = nil
    }
}
