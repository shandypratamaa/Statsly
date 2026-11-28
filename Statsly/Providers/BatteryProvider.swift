import Foundation
import IOKit
import IOKit.ps
import StatslyCore

/// Battery level, state and time estimates from IOKit power sources (public API),
/// plus cycles, health and current from the `AppleSmartBattery` IORegistry entry.
/// Leaves `snapshot.battery` nil on Macs without a battery.
///
/// Keys verified on MacBook Pro Mac16,1 (M4), macOS 27.0:
/// - `AppleRawMaxCapacity` does NOT exist there. Health uses `NominalChargeCapacity`
///   (what System Settings calls Maximum Capacity), falling back to
///   `AppleRawMaxCapacity` or `BatteryData.FullChargeCapacity`, over `DesignCapacity`.
/// - `Amperage` is a signed value stored as unsigned 64-bit; negative = discharging (mA).
/// - Remaining charge (mAh) is `AppleRawCurrentCapacity` or `BatteryData.RemainingCapacity`.
nonisolated final class BatteryProvider: MetricProvider {
    private let service: io_service_t
    /// macOS's "Maximum Capacity" (System Settings › Battery), refreshed hourly.
    private var macOSHealth: Double?
    private var macOSHealthDate: Date?
    static let healthRefresh: TimeInterval = 3600
    /// Statsly's own estimate: 5-minute smoothing so momentary load doesn't swing it.
    private var estimator = DischargeEstimator(timeConstant: 300, minimumDuration: 120)

    init() {
        service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
    }

    deinit {
        if service != IO_OBJECT_NULL { IOObjectRelease(service) }
    }

    func update(_ snapshot: inout Snapshot) {
        snapshot.power = PowerStats(systemWatts: snapshot.power?.systemWatts,
                                    lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled)

        guard let source = internalBatteryDescription(),
              let current = source[kIOPSCurrentCapacityKey] as? Int,
              let max = source[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return }

        let onAC = (source[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
        let isCharging = (source[kIOPSIsChargingKey] as? Bool) ?? false
        let state: ChargeState = isCharging ? .charging : (onAC ? .acNotCharging : .discharging)

        let smart = SmartBattery(service: service)

        // macOS's own estimate, in order of preference:
        // 1. IOPSGetTimeRemainingEstimate (seconds; -1 unknown, -2 unlimited on AC)
        // 2. the power source's "Time to Empty" (minutes; -1 while calculating)
        // 3. the battery's AvgTimeToEmpty (minutes; 65535 = invalid)
        var systemMinutes: Int?
        if state == .discharging {
            let estimate = IOPSGetTimeRemainingEstimate()
            if estimate > 0 {
                systemMinutes = Int(estimate / 60)
            } else if let minutes = source[kIOPSTimeToEmptyKey] as? Int, minutes > 0 {
                systemMinutes = minutes
            } else if let minutes = smart.averageTimeToEmpty, minutes > 0, minutes < 65_535 {
                systemMinutes = minutes
            }
        }
        // Time to full: the power source's figure (-1 for a few minutes after plugging in),
        // else the battery's own AvgTimeToFull (65535 = invalid).
        let toFull = (source[kIOPSTimeToFullChargeKey] as? Int).flatMap { $0 > 0 ? $0 : nil }
            ?? smart.averageTimeToFull.flatMap { $0 > 0 && $0 < 65_535 ? $0 : nil }
        let to80: Int? = {
            guard state == .charging, let mA = smart.amperage, let now = smart.remainingCapacity,
                  let full = smart.fullCapacity else { return nil }
            return ChargeMath.minutesToReach(0.8, currentMAh: now, fullMAh: full, chargingMA: mA)
        }()

        let drawWatts: Double? = {
            guard let mA = smart.amperage, let mV = smart.voltage, mA < 0 else { return nil }
            return Double(-mA) * Double(mV) / 1_000_000
        }()

        let estimated = estimator.update(
            date: snapshot.timestamp,
            isDischarging: state == .discharging,
            currentMilliamps: smart.amperage ?? 0,
            remainingMilliampHours: smart.remainingCapacity ?? 0
        )

        if macOSHealthDate.map({ snapshot.timestamp.timeIntervalSince($0) >= Self.healthRefresh }) ?? true {
            macOSHealth = Self.maximumCapacityFromMacOS() ?? macOSHealth
            macOSHealthDate = snapshot.timestamp
        }

        snapshot.charger = Self.charger(onAC: onAC, isCharging: isCharging, smart: smart)

        snapshot.battery = BatteryStats(
            level: Double(current) / Double(max),
            state: state,
            cycleCount: smart.cycleCount,
            // Prefer macOS's own figure so Statsly matches System Settings; the raw
            // NominalChargeCapacity / DesignCapacity ratio reads ~2 points lower.
            health: macOSHealth ?? smart.health,
            drawWatts: drawWatts,
            systemMinutesRemaining: systemMinutes,
            estimatedMinutesRemaining: estimated,
            minutesToFull: state == .charging ? toFull : nil,
            minutesTo80: to80
        )
    }

    /// "Maximum Capacity" exactly as System Settings shows it. macOS computes it internally
    /// (it is not in the battery's registry entry), so it is read from
    /// `system_profiler SPPowerDataType` (~0.1 s), key `sppower_battery_health_maximum_capacity`.
    /// Verified on Mac16,1 / macOS 27.0: 90%, matching System Settings (raw ratio: 88%).
    static func maximumCapacityFromMacOS() -> Double? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-json", "SPPowerDataType"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return parseMaximumCapacity(data)
    }

    static func parseMaximumCapacity(_ data: Data) -> Double? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["SPPowerDataType"] as? [[String: Any]]
        else { return nil }
        for item in items {
            guard let health = item["sppower_battery_health_info"] as? [String: Any],
                  let text = health["sppower_battery_health_maximum_capacity"] as? String,
                  let percent = Double(text.filter { $0.isNumber || $0 == "." }),
                  percent > 0, percent <= 120
            else { continue }
            return percent / 100
        }
        return nil
    }

    /// Adapter details (public `IOPSCopyExternalPowerAdapterDetails`) plus the battery's
    /// `ChargerData` (charging current/voltage and macOS's slow / not-charging reason codes).
    static func charger(onAC: Bool, isCharging: Bool, smart: SmartBattery) -> ChargerInfo {
        guard onAC else { return ChargerInfo(connected: false) }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any] ?? [:]
        func int(_ key: String) -> Int? { (adapter[key] as? NSNumber)?.intValue }
        let data = smart.chargerData
        func dataInt(_ key: String) -> Int? { (data?[key] as? NSNumber)?.intValue }

        let telemetry = smart.telemetry
        func milli(_ key: String) -> Int? { (telemetry?[key] as? NSNumber).map { Int($0.int64Value) } }

        var chargingWatts: Double?
        if isCharging, let mW = milli("BatteryPower"), mW > 0 {
            // PowerTelemetryData (mW): what the battery actually receives.
            chargingWatts = Double(mW) / 1000
        } else if let mA = dataInt("ChargingCurrent"), let mV = dataInt("ChargingVoltage"), mA > 0, mV > 0 {
            chargingWatts = Double(mA) * Double(mV) / 1_000_000
        } else if isCharging, let mA = smart.amperage, let mV = smart.voltage, mA > 0, mV > 0 {
            // Recent macOS omits ChargingCurrent/ChargingVoltage; the battery's own current
            // (positive while charging) x pack voltage is the power going into it.
            chargingWatts = Double(mA) * Double(mV) / 1_000_000
        }
        return ChargerInfo(
            connected: true,
            watts: int(kIOPSPowerAdapterWattsKey).map(Double.init),
            name: (adapter["Name"] as? String)?.trimmingCharacters(in: .whitespaces),
            manufacturer: adapter["Manufacturer"] as? String,
            voltageMV: int("AdapterVoltage") ?? int("Voltage"),
            currentMA: int(kIOPSPowerAdapterCurrentKey),
            isWireless: adapter["IsWireless"] as? Bool,
            isCharging: isCharging,
            chargingWatts: chargingWatts,
            slowChargingReason: dataInt("SlowChargingReason"),
            notChargingReason: dataInt("NotChargingReason"),
            thermallyLimitedSeconds: dataInt("TimeChargingThermallyLimited"),
            inputWatts: milli("SystemPowerIn").flatMap { $0 > 0 ? Double($0) / 1000 : nil },
            inputVoltageMV: milli("SystemVoltageIn").flatMap { $0 > 0 ? $0 : nil },
            inputCurrentMA: milli("SystemCurrentIn").flatMap { $0 > 0 ? $0 : nil }
        )
    }

    private func internalBatteryDescription() -> [String: Any]? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            else { continue }
            if (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType {
                return description
            }
        }
        return nil
    }
}

/// Typed reads of the `AppleSmartBattery` entry. Every field is optional.
nonisolated struct SmartBattery {
    var cycleCount: Int?
    var health: Double?
    var amperage: Int?
    var voltage: Int?
    var remainingCapacity: Int?
    /// Full-charge capacity in mAh.
    var fullCapacity: Int?
    var averageTimeToFull: Int?
    var averageTimeToEmpty: Int?
    var chargerData: [String: Any]?
    /// Live power figures in mW / mV / mA (SystemPowerIn, BatteryPower, SystemLoad, …).
    var telemetry: [String: Any]?

    init(service: io_service_t) {
        guard service != IO_OBJECT_NULL else { return }

        func number(_ key: String) -> NSNumber? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
        }
        let batteryData = IORegistryEntryCreateCFProperty(service, "BatteryData" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        func dataNumber(_ key: String) -> NSNumber? { batteryData?[key] as? NSNumber }

        cycleCount = number("CycleCount")?.intValue
        // Stored as unsigned 64-bit; the bit pattern is a signed mA value.
        amperage = number("Amperage").map { Int($0.int64Value) }
        voltage = number("Voltage")?.intValue
        averageTimeToEmpty = number("AvgTimeToEmpty")?.intValue
        chargerData = IORegistryEntryCreateCFProperty(service, "ChargerData" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        telemetry = IORegistryEntryCreateCFProperty(service, "PowerTelemetryData" as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
        remainingCapacity = (number("AppleRawCurrentCapacity") ?? dataNumber("RemainingCapacity"))?.intValue

        let design = (number("DesignCapacity") ?? dataNumber("DesignCapacity"))?.doubleValue
        let full = (number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity")
            ?? dataNumber("NominalChargeCapacity") ?? dataNumber("FullChargeCapacity"))?.doubleValue
        fullCapacity = (number("AppleRawMaxCapacity") ?? full.map { NSNumber(value: $0) })?.intValue
        averageTimeToFull = number("AvgTimeToFull")?.intValue
        if let design, let full, design > 0, full > 0 {
            health = min(full / design, 1.2)
        }
    }
}
