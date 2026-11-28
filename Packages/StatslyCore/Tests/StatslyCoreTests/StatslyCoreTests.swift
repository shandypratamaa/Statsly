import Foundation
import Testing
@testable import StatslyCore

@Suite struct SnapshotTests {
    @Test func mockMatchesOwnerMacShape() throws {
        let cpu = try #require(Snapshot.mock.cpu)
        #expect(cpu.performanceCores.count == 4)
        #expect(cpu.efficiencyCores.count == 6)
    }

    @Test func mockVariantsDiffer() {
        #expect(Snapshot.fanless.thermal?.fans.isEmpty == true)
        #expect(Snapshot.noGPU.gpu == nil)
        #expect(Snapshot.desktop.battery == nil)
        #expect(Snapshot.hot.thermal!.state > Snapshot.mock.thermal!.state)
    }

    @Test(arguments: Snapshot.allMocks.map(\.snapshot))
    func codableRoundTrip(_ snapshot: Snapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Snapshot.self, from: encoder.encode(snapshot))
        #expect(decoded == snapshot)
    }
}

@Suite struct SharedStoreTests {
    @Test func writeThenRead() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatslyCoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SharedStore(directory: dir)
        #expect(store.read() == nil)
        try store.write(.hot)
        #expect(store.read() == .hot)
    }

    @Test func corruptFileReadsAsNil() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("StatslyCoreTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = SharedStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: store.fileURL)
        #expect(store.read() == nil)
    }
}

@Suite struct FormatTests {
    @Test func percent() {
        #expect(Format.percent(0.423) == "42%")
        #expect(Format.percent(1.4) == "100%")
        #expect(Format.percent(-0.2) == "0%")
    }

    @Test func temperature() {
        #expect(Format.temperature(52.4) == "52°C")
        #expect(Format.temperature(52.4, unit: .fahrenheit) == "126°F")
    }

    @Test func watts() {
        #expect(Format.watts(9.83) == "9.8 W")
    }

    @Test func bytes() {
        #expect(Format.bytes(512) == "512 B")
        #expect(Format.bytes(17_179_869_184) == "16.0 GB")
    }

    @Test func storageBytesAreDecimal() {
        // System Settings shows 173 GB for this many bytes; binary units would say 161.1 GB.
        #expect(Format.storageBytes(173_000_000_000) == "173.0 GB")
        #expect(Format.storageBytes(500_280_000_000) == "500.3 GB")
        #expect(Format.storageBytes(999) == "999 B")
    }

    @Test func rate() {
        #expect(Format.rate(bytesPerSecond: 999) == "999 B/s")
        #expect(Format.rate(bytesPerSecond: 1_260_000) == "1.3 MB/s")
    }

    @Test func clock() {
        #expect(Format.clock(mhz: 3120) == "3.12 GHz")
        #expect(Format.clock(mhz: 912.4) == "912 MHz")
    }

    @Test func longMinutes() {
        #expect(Format.longMinutes(120) == "2 hr 0 min")
        #expect(Format.longMinutes(52) == "52 min")
        #expect(Format.longMinutes(nil) == nil)
    }

    @Test func minutes() {
        #expect(Format.minutes(395) == "6h 35m")
        #expect(Format.minutes(22) == "22m")
        #expect(Format.minutes(nil) == "calculating...")
    }
}
