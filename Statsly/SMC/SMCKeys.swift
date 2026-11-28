import Foundation
import StatslyCore

/// Which SMC keys mean what. Apple does not document these; they differ per chip.
///
/// Verified on MacBook Pro Mac16,1 (Apple M4, macOS 27.0), 2026-11-26:
/// - `Tp??` P-cluster temperatures (39 keys), `Te??` E-cluster (16), `Tg??` GPU (18),
///   `TB?T` battery (3), `TH??` SSD/NAND (3). All `flt `, little-endian, °C.
/// - `FNum` fan count; `F<n>Ac` actual RPM, `F<n>Mn` / `F<n>Mx` min/max RPM (`flt `).
/// - `PSTR` total system power in watts (`flt `).
/// Other chips: grouping follows `SensorCategory.category(for:family:)` (M1/M2 share `Tp`
/// for both clusters, M3 moved P cores and GPU to `Tf`, Intel uses `TC`/`TG` with `sp78`).
/// Those layouts are unverified on real hardware here. Readings outside
/// `ThermalMath.validRange` are ignored.
nonisolated enum SMCKeys {
    static let fanCount = "FNum"
    static let systemPower = "PSTR"

    static func fanActual(_ i: Int) -> String { "F\(i)Ac" }
    static func fanMin(_ i: Int) -> String { "F\(i)Mn" }
    static func fanMax(_ i: Int) -> String { "F\(i)Mx" }

    /// Classifies a temperature key into the few groups the live snapshot tracks (CPU, GPU, SSD, battery), per chip family.
    static func sensorKind(for key: String, family: ChipFamily = .current) -> SensorKind? {
        switch SensorCategory.category(for: key, family: family) {
        case .performanceCores: .performanceCores
        case .efficiencyCores: .efficiencyCores
        case .cpu: .cpuDie
        case .gpu: .gpu
        case .ssd: .ssd
        case .battery: .battery
        default: nil
        }
    }
}
