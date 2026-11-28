import Foundation

public enum TemperatureUnit: String, Codable, Sendable, CaseIterable {
    case celsius
    case fahrenheit
}

/// Display strings shared by the app and the widget. Locale is fixed to POSIX
/// in tests; pass `.current` for the UI.
public enum Format {
    /// 42 -> "42s", 252 -> "4m 12s", 3780 -> "1h 03m"
    public static func duration(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        if m > 0 { return "\(m)m \(String(format: "%02d", s))s" }
        return "\(s)s"
    }

    /// 0.423 -> "42%"
    public static func percent(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    /// 52.4 °C -> "52°C" or "126°F"
    public static func temperature(_ celsius: Double, unit: TemperatureUnit = .celsius) -> String {
        switch unit {
        case .celsius:
            return "\(Int(celsius.rounded()))°C"
        case .fahrenheit:
            return "\(Int((celsius * 9 / 5 + 32).rounded()))°F"
        }
    }

    /// Per-process CPU like Activity Monitor, not capped at 100%: 1.45 -> "145%".
    public static func processCPU(_ coreFraction: Double) -> String {
        "\(Int((max(coreFraction, 0) * 100).rounded()))%"
    }

    /// 9.83 -> "9.8 W"
    public static func watts(_ watts: Double) -> String {
        String(format: "%.1f W", locale: Locale(identifier: "en_US_POSIX"), watts)
    }

    /// 3120 -> "3.12 GHz", 912 -> "912 MHz"
    public static func clock(mhz: Double) -> String {
        mhz >= 1000
            ? String(format: "%.2f GHz", locale: Locale(identifier: "en_US_POSIX"), mhz / 1000)
            : "\(Int(mhz.rounded())) MHz"
    }

    /// 5400 -> "5400 rpm"
    public static func rpm(_ rpm: Double) -> String {
        "\(Int(rpm.rounded())) rpm"
    }

    /// Binary units, as Activity Monitor shows memory: 17179869184 -> "16.0 GB"
    public static func bytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var i = 0
        while value >= 1024, i < units.count - 1 {
            value /= 1024
            i += 1
        }
        if i == 0 { return "\(bytes) B" }
        return String(format: "%.1f %@", locale: Locale(identifier: "en_US_POSIX"), value, units[i])
    }

    /// Disk sizes in decimal units, like Finder and System Settings: 173_000_000_000 -> "173.0 GB".
    /// (Memory uses binary units via `bytes`, like Activity Monitor.)
    public static func storageBytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var i = 0
        while value >= 1000, i < units.count - 1 {
            value /= 1000
            i += 1
        }
        if i == 0 { return "\(bytes) B" }
        return String(format: "%.1f %@", locale: Locale(identifier: "en_US_POSIX"), value, units[i])
    }

    /// Per-second throughput, decimal units like network tools: 1_250_000 -> "1.3 MB/s"
    public static func rate(bytesPerSecond: Double) -> String {
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = max(bytesPerSecond, 0)
        var i = 0
        while value >= 1000, i < units.count - 1 {
            value /= 1000
            i += 1
        }
        if i == 0 { return "\(Int(value.rounded())) B/s" }
        return String(format: "%.1f %@", locale: Locale(identifier: "en_US_POSIX"), value, units[i])
    }

    /// Spelled out for sentences: 120 -> "2 hr 0 min", 52 -> "52 min", nil -> nil.
    public static func longMinutes(_ minutes: Int?) -> String? {
        guard let minutes, minutes >= 0 else { return nil }
        let h = minutes / 60
        let m = minutes % 60
        return h > 0 ? "\(h) hr \(m) min" : "\(m) min"
    }

    /// 395 -> "6h 35m", 22 -> "22m", nil -> "calculating..."
    public static func minutes(_ minutes: Int?) -> String {
        guard let minutes, minutes >= 0 else { return "calculating..." }
        let h = minutes / 60
        let m = minutes % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}
