import Foundation
import Testing
@testable import StatslyCore

@Suite struct AppImpactTests {
    @Test func addsAndRanks() {
        var day = ImpactDay(day: "2026-12-05")
        let busy = AppImpactSample(name: "Xcode", cpu: 2.0, memoryBytes: 4_000_000_000, wakeupsPerSecond: 50, watts: 6)
        let idle = AppImpactSample(name: "Notes", cpu: 0.001, memoryBytes: 200_000_000, wakeupsPerSecond: 400, watts: 0.02)
        day.add([busy, idle], seconds: 3600, onBattery: true, systemWatts: 10)
        day.add([busy], seconds: 3600, onBattery: false)

        #expect(day.sampledSeconds == 7200)
        #expect(day.batterySeconds == 3600)
        #expect(day.batteryDrainWh == 10)

        let energy = day.ranked(.energy)
        #expect(energy.first?.name == "Xcode")
        #expect(energy.first?.value == 12)

        // Memory: average footprint while running, not the sum.
        let memory = day.ranked(.memory)
        #expect(memory.first?.value == 4_000_000_000)

        // Wake-ups rank the idle-but-chatty app first.
        #expect(day.ranked(.wakeups).first?.name == "Notes")

        // Active time needs 1% CPU or 0.1 W; Notes ran but wasn't active.
        #expect(day.apps["Notes"]?.runningSeconds == 3600)
        #expect(day.apps["Notes"]?.activeSeconds == 0)
        #expect(day.apps["Xcode"]?.batteryActiveSeconds == 3600)

        let battery = day.batteryRanking()
        #expect(battery.map(\.name) == ["Xcode", "Notes"])
        #expect(abs(battery.map(\.share).reduce(0, +) - 1) < 1e-9)
    }

    @Test func combinesDays() {
        var a = ImpactDay(day: "2026-12-04"), b = ImpactDay(day: "2026-12-05")
        a.add([AppImpactSample(name: "Safari", cpu: 0.5, memoryBytes: 1, wakeupsPerSecond: 1, watts: 1)], seconds: 100, onBattery: false)
        b.add([AppImpactSample(name: "Safari", cpu: 0.5, memoryBytes: 1, wakeupsPerSecond: 1, watts: 1)], seconds: 100, onBattery: false)
        let c = ImpactDay.combined([a, b])
        #expect(c.day == "2026-12-05")
        #expect(c.apps["Safari"]?.cpuSeconds == 100)
        #expect(c.sampledSeconds == 200)
    }

    @Test func compactKeepsHeaviest() {
        var d = ImpactDay(day: "x")
        d.add((0..<10).map { AppImpactSample(name: "p\($0)", cpu: Double($0), memoryBytes: 0, wakeupsPerSecond: 0) }, seconds: 1, onBattery: false)
        d.compact(keep: 3)
        #expect(Set(d.apps.keys) == ["p9", "p8", "p7"])
    }

    @Test func roundTrips() throws {
        var d = ImpactDay(day: "x")
        d.add([AppImpactSample(name: "A", bundlePath: "/Applications/A.app", cpu: 1, memoryBytes: 5, wakeupsPerSecond: 2, watts: 1)],
              seconds: 10, onBattery: true)
        #expect(try JSONDecoder().decode(ImpactDay.self, from: JSONEncoder().encode(d)) == d)
    }
}

@Suite struct StartupTests {
    let boot = Date(timeIntervalSince1970: 1_795_225_642)

    @Test func measures() {
        let r = StartupRecord.measure(boot: boot, windowServerStart: boot + 62, login: boot + 63, desktopStart: boot + 71)
        #expect(r.toLoginScreen == 62)
        #expect(r.loginToDesktop == 8)
    }

    /// FileVault: login is recorded before the login screen; desktop time counts from the screen.
    @Test func fileVaultLogin() {
        let r = StartupRecord.measure(boot: boot, windowServerStart: boot + 60, login: boot + 30, desktopStart: boot + 68)
        #expect(r.loginToDesktop == 8)
    }

    @Test func rejectsNonsense() {
        let r = StartupRecord.measure(boot: boot, windowServerStart: boot - 5, login: nil, desktopStart: boot + 5000)
        #expect(r.toLoginScreen == nil)
        #expect(r.loginToDesktop == nil)
    }

    @Test func historyAndSlower() {
        var h = StartupHistory()
        for (i, s) in [30.0, 32, 31, 60].enumerated() {
            h.record(StartupRecord(bootDate: boot + Double(i) * 86_400, toLoginScreen: s, loginDate: nil, loginToDesktop: nil))
        }
        // Same boot again replaces, not appends.
        h.record(StartupRecord(bootDate: boot + 3 * 86_400 + 0.5, toLoginScreen: 61, loginDate: nil, loginToDesktop: nil))
        #expect(h.records.count == 4)
        #expect(h.usual(\.toLoginScreen) == 31)
        #expect(h.isSlower(\.toLoginScreen))
    }
}

@Suite struct CrashReportTests {
    static let header = #"{"app_name":"Statsly","timestamp":"2026-11-28 22:36:03.00 +0700","app_version":"1.0","bug_type":"309","bundleID":"com.shandy.Statsly","name":"Statsly"}"#

    @Test func parsesCrash() throws {
        let body = #"{"exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV"},"procName":"Statsly"}"#
        let r = try #require(CrashReport.parse(Self.header + "\n" + body, path: "/x.ips"))
        #expect(r.appName == "Statsly")
        #expect(r.version == "1.0")
        #expect(r.exceptionType == "EXC_BAD_ACCESS")
        #expect(r.explanation.contains("memory"))
        #expect(r.date == Date(timeIntervalSince1970: 1_795_880_163))
    }

    @Test func launchFailureExplained() throws {
        let body = #"{"exception":{"type":"EXC_CRASH","signal":"SIGABRT"},"termination":{"namespace":"DYLD","indicator":"Library missing","reasons":["Library not loaded: Sparkle"]}}"#
        let r = try #require(CrashReport.parse(Self.header + "\n" + body, path: "/x.ips"))
        #expect(r.explanation.hasPrefix("Couldn't start"))
        #expect(r.reason == "Library not loaded: Sparkle")
        #expect(CrashGroup.group([r]).first?.advice().hasPrefix("Reinstall") == true)
    }

    @Test func ignoresOtherReports() {
        let hang = #"{"app_name":"X","timestamp":"2026-11-28 22:36:03.00 +0700","bug_type":"288"}"#
        #expect(CrashReport.parse(hang + "\n{}", path: "/h.ips") == nil)
        #expect(CrashReport.parse("not json", path: "/n.ips") == nil)
    }

    @Test func groupsAndAdvises() throws {
        let body = #"{"exception":{"type":"EXC_CRASH","signal":"SIGABRT"}}"#
        let now = try #require(CrashReport.date("2026-11-29 10:00:00.00 +0700"))
        var reports: [CrashReport] = []
        for i in 0..<3 {
            var r = try #require(CrashReport.parse(Self.header + "\n" + body, path: "/s\(i).ips"))
            r.date = now.addingTimeInterval(-Double(i) * 3600)
            reports.append(r)
        }
        var other = reports[0]
        other.appName = "Notes"
        other.date = now.addingTimeInterval(-86_400)
        let groups = CrashGroup.group(reports + [other])
        #expect(groups.map(\.appName) == ["Statsly", "Notes"])
        #expect(groups[0].reports.count == 3)
        #expect(groups[0].advice(now: now).hasPrefix("It keeps crashing"))
        #expect(groups[1].advice(now: now).hasPrefix("Happens once"))
    }
}
