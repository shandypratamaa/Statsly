import Foundation
import IOKit

/// Connected USB devices from the IORegistry (public). Read on demand, not every tick.
nonisolated enum USBDevices {
    struct Device: Identifiable, Hashable, Sendable {
        let id: UInt64
        let name: String
        let vendor: String?
        let speed: String?
        /// Power the Mac allocated to the device, when reported.
        let powerMA: Int?
    }

    static func read() -> [Device] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
        else { return [] }
        defer { IOObjectRelease(iterator) }

        var devices: [Device] = []
        while true {
            let service = IOIteratorNext(iterator)
            guard service != IO_OBJECT_NULL else { break }
            defer { IOObjectRelease(service) }

            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            var entryID: UInt64 = 0
            IORegistryEntryGetRegistryEntryID(service, &entryID)
            let name = (property("USB Product Name") as? String) ?? (property("kUSBProductString") as? String) ?? "USB device"
            let vendor = (property("USB Vendor Name") as? String) ?? (property("kUSBVendorString") as? String)
            let speed = (property("Device Speed") as? NSNumber).flatMap { speedName($0.intValue) }
            let power = (property("UsbPowerSinkAllocation") as? NSNumber)?.intValue
            devices.append(Device(id: entryID, name: name, vendor: vendor, speed: speed, powerMA: power))
        }
        return devices.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// IOUSBHostDevice "Device Speed": 0 low, 1 full, 2 high, 3 super, 4 super+, 5 super+ 2x2.
    static func speedName(_ value: Int) -> String? {
        switch value {
        case 0: "USB 1 (1.5 Mbit/s)"
        case 1: "USB 1 (12 Mbit/s)"
        case 2: "USB 2 (480 Mbit/s)"
        case 3: "USB 3 (5 Gbit/s)"
        case 4: "USB 3 (10 Gbit/s)"
        case 5: "USB 3 (20 Gbit/s)"
        default: nil
        }
    }
}
