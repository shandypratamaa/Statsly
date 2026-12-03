import Foundation
import Testing
@testable import StatslyCore

@Suite struct FileDiscoveryTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    func file(_ name: String, mb: Double, modified: Double? = nil, opened: Double? = nil, capture: Bool = false) -> DiscoveredFile {
        DiscoveredFile(path: "/Users/me/Downloads/\(name)", bytes: UInt64(mb * 1_000_000), created: modified.map(daysAgo),
                       modified: modified.map(daysAgo), lastOpened: opened.map(daysAgo), isScreenCapture: capture)
    }

    @Test func kindsFromExtension() {
        #expect(FileKind.kind(forExtension: "HEIC") == .image)
        #expect(FileKind.kind(forExtension: "pdf") == .pdf)
        #expect(FileKind.kind(forExtension: "docx") == .document)
        #expect(FileKind.kind(forExtension: "dmg") == .installer)
        #expect(FileKind.kind(forExtension: "xyz") == .other)
    }

    @Test func categories() {
        let r = DiscoveryRules.standard
        #expect(DiscoveryCategory.screenshots.matches(file("Screenshot 1.png", mb: 1, modified: 40, capture: true), rules: r, now: now))
        #expect(!DiscoveryCategory.screenshots.matches(file("Screenshot 1.png", mb: 1, modified: 3, capture: true), rules: r, now: now))
        #expect(DiscoveryCategory.largeImages.matches(file("a.png", mb: 12, modified: 1), rules: r, now: now))
        #expect(DiscoveryCategory.largePDFs.matches(file("a.pdf", mb: 25, modified: 1), rules: r, now: now))
        #expect(DiscoveryCategory.oldFiles.matches(file("a.zip", mb: 5, modified: 400), rules: r, now: now))
        #expect(!DiscoveryCategory.oldFiles.matches(file("a.zip", mb: 0.2, modified: 400), rules: r, now: now))
        #expect(DiscoveryCategory.largeFiles.matches(file("movie.mov", mb: 600, modified: 1), rules: r, now: now))
        #expect(DiscoveryCategory.installers.matches(file("Xcode.dmg", mb: 50, modified: 30), rules: r, now: now))
    }

    /// "Not opened" needs a real Spotlight open date: a missing one never counts, and the
    /// modified date is never used instead.
    @Test func notOpenedNeedsRealOpenDate() {
        let r = DiscoveryRules.standard
        #expect(DiscoveryCategory.unopenedDocuments.matches(file("a.pdf", mb: 1, modified: 10, opened: 300), rules: r, now: now))
        #expect(!DiscoveryCategory.unopenedDocuments.matches(file("a.pdf", mb: 1, modified: 900, opened: nil), rules: r, now: now))
        #expect(!DiscoveryCategory.unopenedImages.matches(file("a.png", mb: 3, modified: 900, opened: nil), rules: r, now: now))
    }

    @Test func duplicatesConfirmedByHash() {
        let a = file("a.mov", mb: 50, modified: 10), b = file("b.mov", mb: 50, modified: 5), c = file("c.mov", mb: 50, modified: 5)
        let d = file("d.mov", mb: 70, modified: 5)
        let groups = DuplicateFinder.sizeGroups([a, b, c, d])
        #expect(groups.count == 1 && groups[0].count == 3)
        let hashes = [a.path: "x", b.path: "x", c.path: "y"]
        let confirmed = DuplicateFinder.confirm(groups) { hashes[$0.path] }
        #expect(confirmed == [[a.path, b.path]])
        let result = DiscoveryResult(files: [a, b, c, d], duplicateGroups: confirmed, scannedFiles: 4, finishedAt: now)
        // Only the extra copy's space counts.
        #expect(result.summary(.duplicates).bytes == b.bytes)
        #expect(result.summary(.duplicates).count == 2)
    }

    @Test func sortPutsUnknownOpenDatesLast() {
        let known = file("a.pdf", mb: 1, modified: 10, opened: 50), unknown = file("b.pdf", mb: 1, modified: 10)
        #expect(DiscoverySort.lastOpened.sorted([unknown, known]).map(\.name) == ["a.pdf", "b.pdf"])
    }
}

@Suite struct HealthScoringTests {
    let perf = HealthInputs.Performance(averageCPU: 0.2, peakCPU: 0.5, averageGPU: 0.1, memoryUsedFraction: 0.5,
                                        memoryTotalBytes: 16_000_000_000, swapBytes: 0, pressure: .normal,
                                        topCPU: [], topMemory: [], seconds: 6)

    @Test func healthyMacScoresHigh() {
        let i = HealthInputs(performance: perf,
                             storage: .init(totalBytes: 1_000_000_000_000, availableBytes: 500_000_000_000, importantAvailableBytes: nil,
                                            smartStatus: "Verified", driveModel: nil),
                             battery: .init(health: 0.95, cycles: 100, level: 0.8, state: .discharging),
                             thermals: .init(state: .nominal, cpuAverage: 50, cpuPeak: 60, gpuPeak: nil, ssd: nil, fanFractions: [], fanRPMs: []),
                             system: .init(osVersion: "27.0", uptimeSeconds: 86_400, backgroundItems: [], lowPowerMode: false))
        let r = HealthScoring.evaluate(i)
        #expect(r.score == 100)
        #expect(r.status == .good)
        // Files skipped: shown as unavailable, left out of the score.
        #expect(r.category(.files)?.score == nil)
    }

    @Test func penaltiesAreApplied() {
        let busy = HealthInputs.Performance(averageCPU: 0.9, peakCPU: 1, averageGPU: nil, memoryUsedFraction: 0.95,
                                            memoryTotalBytes: 8_000_000_000, swapBytes: 3_000_000_000, pressure: .critical,
                                            topCPU: [("Chrome", 2.0)], topMemory: [], seconds: 6)
        let c = HealthScoring.performance(busy)
        // −30 CPU, −40 pressure, −15 swap, −10 app.
        #expect(c.score == 5)
        #expect(c.status == .critical)
        let disk = HealthScoring.storage(.init(totalBytes: 500_000_000_000, availableBytes: 40_000_000_000, importantAvailableBytes: nil,
                                               smartStatus: nil, driveModel: nil))
        #expect(disk.score == 75)
        #expect(disk.note != nil)  // no SMART: said so, not scored
    }

    @Test func desktopHasNoBatteryCategoryScore() {
        let r = HealthScoring.evaluate(HealthInputs(performance: perf, hasBattery: false))
        #expect(r.category(.battery)?.score == nil)
        #expect(r.category(.battery)?.note == "This Mac has no battery.")
        #expect(r.score == 100)
    }

    @Test func overallIsWeightedAverageOfAvailable() {
        let r = HealthReport(date: .now, categories: [
            CategoryReport(category: .performance, score: 100, findings: [], metrics: []),
            CategoryReport(category: .storage, score: 50, findings: [], metrics: []),
            CategoryReport(category: .files, score: nil, findings: [], metrics: []),
        ])
        let expected = (0.22 * 100 + 0.20 * 50) / 0.42
        #expect(r.score == Int(expected.rounded()))
    }

    @Test func comparison() {
        let old = HealthReport(date: .now, categories: [CategoryReport(category: .storage, score: 60, findings: [], metrics: [])])
        let new = HealthReport(date: .now, categories: [CategoryReport(category: .storage, score: 85, findings: [], metrics: [])])
        let change = new.change(since: old)
        #expect(change.overall == 25)
        #expect(change.categories[.storage] == 25)
    }

    @Test func reportRoundTrips() throws {
        let r = HealthScoring.evaluate(HealthInputs(performance: perf, hasBattery: false))
        let back = try JSONDecoder().decode(HealthReport.self, from: JSONEncoder().encode(r))
        #expect(back == r)
    }
}
