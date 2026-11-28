import Foundation
import IOKit

/// Minimal read-only client for the System Management Controller (`AppleSMC`).
/// Reads keys only; never writes (no fan control). Every failure returns nil.
nonisolated final class SMCKit {
    /// Mirrors `SMCKeyData_t` from Apple's smc.h. Must be exactly 80 bytes.
    private struct Param {
        struct Version { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
        struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
        struct KeyInfo { var dataSize: UInt32 = 0, dataType: UInt32 = 0, attributes: UInt8 = 0 }

        var key: UInt32 = 0
        var version = Version()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                    UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) =
            (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private enum Command: UInt8 {
        case readBytes = 5
        case readIndex = 8
        case readKeyInfo = 9
    }

    struct KeyInfo: Hashable, Sendable {
        let size: UInt32
        let type: String
    }

    private var connection: io_connect_t = 0
    private var infoCache: [String: KeyInfo] = [:]

    init?() {
        guard MemoryLayout<Param>.stride == 80 else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }

    deinit {
        if connection != 0 { IOServiceClose(connection) }
    }

    // MARK: Reading

    func keyInfo(_ key: String) -> KeyInfo? {
        if let cached = infoCache[key] { return cached }
        var input = Param()
        input.key = Self.fourCC(key)
        input.command = Command.readKeyInfo.rawValue
        guard let output = call(&input), output.result == 0 else { return nil }
        let info = KeyInfo(size: output.keyInfo.dataSize, type: Self.string(output.keyInfo.dataType))
        infoCache[key] = info
        return info
    }

    func bytes(_ key: String) -> (info: KeyInfo, data: [UInt8])? {
        guard let info = keyInfo(key), info.size > 0, info.size <= 32 else { return nil }
        var input = Param()
        input.key = Self.fourCC(key)
        input.keyInfo.dataSize = info.size
        input.command = Command.readBytes.rawValue
        guard let output = call(&input), output.result == 0 else { return nil }
        let all = withUnsafeBytes(of: output.bytes) { Array($0) }
        return (info, Array(all.prefix(Int(info.size))))
    }

    /// Numeric value of a key, decoded from its SMC data type. nil for unknown types.
    func number(_ key: String) -> Double? {
        guard let (info, data) = bytes(key) else { return nil }
        return Self.decode(type: info.type, data: data)
    }

    /// Every key name the SMC knows (a few thousand on Apple Silicon). Slow-ish: call once.
    func allKeys() -> [String] {
        guard let count = number("#KEY").map(Int.init), count > 0, count < 20_000 else { return [] }
        var keys: [String] = []
        keys.reserveCapacity(count)
        for index in 0..<count {
            var input = Param()
            input.command = Command.readIndex.rawValue
            input.data32 = UInt32(index)
            if let output = call(&input), output.result == 0 {
                keys.append(Self.string(output.key))
            }
        }
        return keys
    }

    private func call(_ input: inout Param) -> Param? {
        var output = Param()
        var outputSize = MemoryLayout<Param>.stride
        let result = IOConnectCallStructMethod(connection, 2, &input, MemoryLayout<Param>.stride, &output, &outputSize)
        return result == KERN_SUCCESS ? output : nil
    }

    // MARK: Encoding

    static func fourCC(_ key: String) -> UInt32 {
        key.utf8.prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    static func string(_ code: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
        return String(decoding: bytes, as: UTF8.self)
    }

    static func decode(type: String, data: [UInt8]) -> Double? {
        func be(_ n: Int) -> UInt64? {
            guard data.count >= n else { return nil }
            return data.prefix(n).reduce(0) { $0 << 8 | UInt64($1) }
        }
        switch type {
        case "flt ":
            // Apple Silicon stores floats little-endian.
            guard data.count >= 4 else { return nil }
            let bits = UInt32(data[0]) | UInt32(data[1]) << 8 | UInt32(data[2]) << 16 | UInt32(data[3]) << 24
            return Double(Float(bitPattern: bits))
        case "ui8 ": return be(1).map { Double($0) }
        case "ui16": return be(2).map { Double($0) }
        case "ui32": return be(4).map { Double($0) }
        case "si8 ": return be(1).map { Double(Int8(truncatingIfNeeded: $0)) }
        case "si16": return be(2).map { Double(Int16(truncatingIfNeeded: $0)) }
        case "fpe2": return be(2).map { Double($0) / 4 }      // Intel fan speeds
        case "sp78": return be(2).map { Double(Int16(truncatingIfNeeded: $0)) / 256 } // Intel temperatures
        default: return nil
        }
    }
}
