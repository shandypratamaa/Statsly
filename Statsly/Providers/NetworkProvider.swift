import Darwin
import Foundation
import Network
import StatslyCore
import Synchronization

/// Live up/down speed, active interface type and local IPv4.
///
/// - Speeds: 64-bit interface byte counters from `sysctl(NET_RT_IFLIST2)`, summed over
///   `en*` interfaces (Wi-Fi, Ethernet, Thunderbolt). `getifaddrs` counters are 32-bit
///   and wrap at 4 GB, so they are not used for speed.
/// - Interface type: `NWPathMonitor`.
/// - Local IP: `getifaddrs` on the active interface. Private: never logged or exported.
/// No network requests are made here.
nonisolated final class NetworkProvider: MetricProvider {
    private final class PathState: Sendable {
        let value = Mutex<(kind: NetworkInterfaceKind, name: String?)>((.offline, nil))
    }

    private let monitor = NWPathMonitor()
    private let path = PathState()
    private var previous: (rx: UInt64, tx: UInt64, date: Date)?
    private var cachedIP: (name: String, ip: String?, date: Date)?

    init() {
        let path = path
        monitor.pathUpdateHandler = { newPath in
            path.value.withLock { $0 = Self.describe(newPath) }
        }
        monitor.start(queue: DispatchQueue(label: "statsly.network-path", qos: .utility))
        if let counters = Self.counters() {
            previous = (counters.rx, counters.tx, .now)
        }
    }

    deinit {
        monitor.cancel()
    }

    func update(_ snapshot: inout Snapshot) {
        let now = snapshot.timestamp
        let (kind, name) = path.value.withLock { $0 }

        var down: Double?
        var up: Double?
        if let current = Self.counters() {
            if let previous {
                let interval = now.timeIntervalSince(previous.date)
                down = Rate.perSecond(previous: previous.rx, current: current.rx, interval: interval)
                up = Rate.perSecond(previous: previous.tx, current: current.tx, interval: interval)
            }
            previous = (current.rx, current.tx, now)
        }

        snapshot.network = NetworkStats(
            downloadBytesPerSecond: down,
            uploadBytesPerSecond: up,
            kind: kind,
            interfaceName: name,
            localIPv4: name.flatMap { localIP(for: $0, now: now) }
        )
    }

    /// Cached for 10 s; re-read at once if the interface changes.
    private func localIP(for name: String, now: Date) -> String? {
        if let cachedIP, cachedIP.name == name, now.timeIntervalSince(cachedIP.date) < 10 {
            return cachedIP.ip
        }
        let ip = Self.ipv4(interface: name)
        cachedIP = (name, ip, now)
        return ip
    }

    private static func describe(_ path: NWPath) -> (NetworkInterfaceKind, String?) {
        guard path.status == .satisfied else { return (.offline, nil) }
        let kind: NetworkInterfaceKind =
            path.usesInterfaceType(.wifi) ? .wifi
            : path.usesInterfaceType(.wiredEthernet) ? .ethernet
            : path.usesInterfaceType(.cellular) ? .cellular
            : .other
        return (kind, path.availableInterfaces.first?.name)
    }

    private static func counters() -> (rx: UInt64, tx: UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return nil }

        var rx: UInt64 = 0
        var tx: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2,
                   offset + MemoryLayout<if_msghdr2>.size <= length {
                    let info = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if interfaceName(index: info.ifm_index)?.hasPrefix("en") == true {
                        rx &+= info.ifm_data.ifi_ibytes
                        tx &+= info.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (rx, tx)
    }

    private static func interfaceName(index: UInt16) -> String? {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
        guard if_indextoname(UInt32(index), &name) != nil else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    private static func ipv4(interface: String) -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard let addr = entry.pointee.ifa_addr,
                  addr.pointee.sa_family == UInt8(AF_INET),
                  String(cString: entry.pointee.ifa_name) == interface
            else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            }
        }
        return nil
    }
}

/// Opt-in public IP lookup. Off by default; only runs when the user presses the button
/// with the setting enabled. The result is shown once and never stored or exported.
enum PublicIPLookup {
    static let endpoint = URL(string: "https://api.ipify.org")!

    static func fetch() async -> String? {
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Statsly", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              text.count <= 45
        else { return nil }
        return text
    }
}
