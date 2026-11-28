import Foundation
import Observation
import StatslyCore

/// Every temperature sensor the SMC exposes, for the Temperatures page.
/// Separate from the sampler (which reads a small sample per kind): this reads all keys,
/// ~200 on M4 (~30 ms), and only every few seconds while the page is open.
nonisolated final class AllSensorsReader: @unchecked Sendable {
    private let smc: SMCKit?
    private let keys: [String]
    private let lock = NSLock()

    init() {
        let smc = SMCKit()
        self.smc = smc
        keys = (smc?.allKeys() ?? []).filter { key in
            key.count == 4 && key.hasPrefix("T")
                && (smc?.keyInfo(key)?.type).map(ChipFamily.current.temperatureTypes.contains) == true
        }
    }

    func read() -> [SensorReading] {
        lock.lock()
        defer { lock.unlock() }
        guard let smc else { return [] }
        return keys.compactMap { key in smc.number(key).map { SensorReading(key: key, celsius: $0) } }
    }
}

@MainActor
@Observable
final class SensorBrowser {
    private(set) var groups: [SensorGroupReadings] = []
    private(set) var count = 0
    private(set) var loaded = false

    @ObservationIgnored private var reader: AllSensorsReader?

    /// Reads now and then every `interval` seconds until the calling task is cancelled
    /// (use from `.task` so it stops when the page closes).
    func run(interval: Duration = .seconds(3)) async {
        while !Task.isCancelled {
            let reader = reader ?? AllSensorsReader()
            self.reader = reader
            let readings = await Task.detached(priority: .utility) { reader.read() }.value
            groups = SensorCatalog.group(readings)
            count = groups.map(\.sensors.count).reduce(0, +)
            loaded = true
            try? await Task.sleep(for: interval)
        }
    }

    /// For previews and screenshots.
    func setSample(_ readings: [SensorReading]) {
        groups = SensorCatalog.group(readings)
        count = groups.map(\.sensors.count).reduce(0, +)
        loaded = true
    }
}
