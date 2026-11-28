import Darwin
import Foundation
import StatslyCore

/// Fallback temperature source: the IOHID event system's temperature sensors
/// (private SPI in IOKit, loaded with `dlsym` so nothing breaks if it disappears).
/// Used only when the SMC gives no CPU temperatures. Read-only.
///
/// Sensors are named by product string, e.g. "PMU tdie1" (CPU die), "NAND CH0 temp" (SSD),
/// "gas gauge battery". GPU sensors can't be told apart here.
nonisolated final class HIDTemperatures {
    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, CFDictionary) -> Int32
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> Unmanaged<CFArray>?
    private typealias CopyPropertyFn = @convention(c) (UnsafeRawPointer, CFString) -> Unmanaged<CFTypeRef>?
    private typealias CopyEventFn = @convention(c) (UnsafeRawPointer, Int64, Int32, Int64) -> UnsafeMutableRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Double

    private static let temperatureEventType: Int64 = 15 // kIOHIDEventTypeTemperature

    private let client: UnsafeMutableRawPointer
    private let copyServices: CopyServicesFn
    private let copyProperty: CopyPropertyFn
    private let copyEvent: CopyEventFn
    private let getFloat: GetFloatFn

    init?() {
        func symbol<T>(_ name: String, as: T.Type) -> T? {
            guard let pointer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) else { return nil } // RTLD_DEFAULT
            return unsafeBitCast(pointer, to: T.self)
        }
        guard let create = symbol("IOHIDEventSystemClientCreate", as: CreateFn.self),
              let setMatching = symbol("IOHIDEventSystemClientSetMatching", as: SetMatchingFn.self),
              let copyServices = symbol("IOHIDEventSystemClientCopyServices", as: CopyServicesFn.self),
              let copyProperty = symbol("IOHIDServiceClientCopyProperty", as: CopyPropertyFn.self),
              let copyEvent = symbol("IOHIDServiceClientCopyEvent", as: CopyEventFn.self),
              let getFloat = symbol("IOHIDEventGetFloatValue", as: GetFloatFn.self),
              let client = create(kCFAllocatorDefault)
        else { return nil }

        // Apple vendor usage page 0xff00, usage 5 = temperature sensors.
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = setMatching(client, matching)

        self.client = client
        self.copyServices = copyServices
        self.copyProperty = copyProperty
        self.copyEvent = copyEvent
        self.getFloat = getFloat
    }

    deinit {
        Unmanaged<AnyObject>.fromOpaque(client).release()
    }

    func readings() -> [(kind: SensorKind, celsius: Double)] {
        guard let services = copyServices(client)?.takeRetainedValue() as? [AnyObject] else { return [] }
        var result: [(SensorKind, Double)] = []
        for service in services {
            let ref = UnsafeRawPointer(Unmanaged.passUnretained(service).toOpaque())
            guard let name = copyProperty(ref, "Product" as CFString)?.takeRetainedValue() as? String,
                  let kind = Self.kind(forProduct: name),
                  let event = copyEvent(ref, Self.temperatureEventType, 0, 0)
            else { continue }
            let celsius = getFloat(event, Int32(Self.temperatureEventType << 16))
            Unmanaged<AnyObject>.fromOpaque(event).release()
            result.append((kind, celsius))
        }
        return result
    }

    static func kind(forProduct name: String) -> SensorKind? {
        let lower = name.lowercased()
        if lower.contains("tdie") { return .cpuDie }
        if lower.contains("nand") { return .ssd }
        if lower.contains("battery") { return .battery }
        return nil
    }
}
