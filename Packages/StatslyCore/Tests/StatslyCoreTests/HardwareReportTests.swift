import Foundation
import Testing
@testable import StatslyCore

@Suite struct HardwareReportTests {
    private let report = HardwareReport(
        chipName: "Apple M4", architecture: "arm64", totalCores: 10, performanceCores: 4, efficiencyCores: 6,
        caches: [.init(label: "L2 (P cluster)", bytes: 16_777_216)],
        performanceMaxMHz: 4464, efficiencyMaxMHz: 2892,
        memoryBytes: 17_179_869_184, memoryType: "LPDDR5", memoryBandwidthGBps: 120,
        gpuName: "Apple M4", gpuCores: 10, metalSupport: "Metal 4",
        modelName: "MacBook Pro", modelIdentifier: "Mac16,1", osVersion: "27.0", osBuild: "26A428",
        serialNumber: "SECRET123"
    )

    @Test func textExcludesSerialByDefault() {
        #expect(!report.text().contains("SECRET123"))
        #expect(!report.text().contains("Serial"))
        #expect(report.text(includeSerial: true).contains("Serial number: SECRET123"))
    }

    @Test func jsonExcludesSerialByDefault() throws {
        let json = try #require(String(data: report.json(), encoding: .utf8))
        #expect(!json.contains("SECRET123"))
        #expect(!json.contains("serialNumber"))
        let withSerial = try #require(String(data: report.json(includeSerial: true), encoding: .utf8))
        #expect(withSerial.contains("SECRET123"))
    }

    @Test func missingValuesShowNA() {
        let empty = HardwareReport()
        let rows = empty.sections(includeSerial: false).flatMap(\.rows)
        #expect(rows.allSatisfy { $0.value == "n/a" })
        // Provenance notes only appear next to real values.
        #expect(rows.allSatisfy { $0.note == nil })
    }

    @Test func displayName() {
        #expect(report.displayName == "MacBook Pro M4")
        #expect(HardwareReport().displayName == nil)
        #expect(HardwareReport(chipName: "Apple M2 Pro").displayName == "M2 Pro")
    }

    @Test func formatsValues() {
        let text = report.text()
        #expect(text.contains("CPU cores: 10 (4 performance + 6 efficiency)"))
        #expect(text.contains("P-core max clock: 4.46 GHz (from device tree)"))
        #expect(text.contains("Bandwidth: 120 GB/s (per Apple spec)"))
        #expect(text.contains("macOS: 27.0 (26A428)"))
        #expect(text.contains("L2 (P cluster): 16.0 MB"))
    }
}

@Suite struct ChipSpecsTests {
    @Test func bandwidthTable() {
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Apple M4", gpuCores: 10) == 120)
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Apple M1", gpuCores: 8) == 68.25)
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Apple M4 Max", gpuCores: 40) == 546)
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Apple M4 Max", gpuCores: 32) == 410)
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Apple M4 Max", gpuCores: nil) == nil)
        #expect(ChipSpecs.memoryBandwidthGBps(chip: "Intel Core i9", gpuCores: nil) == nil)
    }

    @Test func frequencyTableUnits() {
        // M4: kHz entries.
        #expect(ChipSpecs.maxMHz(fromFrequencyTable: [912_000, 4_464_000, 3_300_000]) == 4464)
        // Older chips: Hz entries.
        #expect(ChipSpecs.maxMHz(fromFrequencyTable: [600_000_000, 3_204_000_000]) == 3204)
        #expect(ChipSpecs.maxMHz(fromFrequencyTable: []) == nil)
        #expect(ChipSpecs.maxMHz(fromFrequencyTable: [1]) == nil)
    }
}
