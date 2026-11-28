import Foundation

/// Stylized schematic of the chip: one block per CPU core, grouped by cluster, plus one
/// GPU block. Generated from the real core list, so it adapts to any chip.
/// Not a real die floorplan.
///
/// Units are scene units (meters in RealityKit). The layout is centered on x = 0, z = 0.
public struct ChipLayout: Sendable, Equatable {
    public enum SlotKind: String, Sendable {
        case performance
        case efficiency
        case gpu
    }

    public struct Slot: Sendable, Equatable {
        /// CPU core index for core slots, nil for the GPU.
        public let coreIndex: Int?
        public let kind: SlotKind
        public let x: Float
        public let z: Float
        public let width: Float
        public let depth: Float
    }

    public struct Cluster: Sendable, Equatable {
        public let kind: SlotKind
        public let minX: Float
        public let maxX: Float
        public let minZ: Float
        public let maxZ: Float
    }

    public static let cell: Float = 1.0
    public static let blockSize: Float = 0.8
    public static let clusterGap: Float = 0.6

    public let slots: [Slot]
    public let clusters: [Cluster]
    public let width: Float
    public let depth: Float
    /// False when any core's kind is unknown (e.g. Intel). Show a flat 2D grid instead.
    public let is3D: Bool

    public init(cores: [CoreLoad], includeGPU: Bool) {
        let pCores = cores.filter { $0.kind == .performance }.map(\.index).sorted()
        let eCores = cores.filter { $0.kind == .efficiency }.map(\.index).sorted()
        is3D = !cores.isEmpty && !cores.contains { $0.kind == .unknown }

        var groups: [(SlotKind, [Int?], columns: Int, rows: Int)] = []
        for (kind, indices) in [(SlotKind.performance, pCores), (.efficiency, eCores)] where !indices.isEmpty {
            let (columns, rows) = Self.grid(for: indices.count)
            groups.append((kind, indices.map { Optional($0) }, columns, rows))
        }
        if includeGPU {
            // One wide block, as tall as the deepest CPU cluster.
            let rows = max(groups.map(\.rows).max() ?? 1, 1)
            groups.append((.gpu, [nil], 2, rows))
        }

        // Lay clusters left to right, then center everything on the origin.
        var rawSlots: [Slot] = []
        var rawClusters: [Cluster] = []
        var cursorX: Float = 0
        let maxRows = groups.map(\.rows).max() ?? 0
        let totalDepth = Float(maxRows) * Self.cell

        for (kind, indices, columns, rows) in groups {
            let clusterWidth = Float(columns) * Self.cell
            let clusterDepth = Float(rows) * Self.cell
            let zOffset = (totalDepth - clusterDepth) / 2

            if kind == .gpu {
                rawSlots.append(Slot(
                    coreIndex: nil, kind: .gpu,
                    x: cursorX + clusterWidth / 2, z: zOffset + clusterDepth / 2,
                    width: clusterWidth - (Self.cell - Self.blockSize),
                    depth: clusterDepth - (Self.cell - Self.blockSize)
                ))
            } else {
                for (i, index) in indices.enumerated() {
                    let column = i % columns
                    let row = i / columns
                    rawSlots.append(Slot(
                        coreIndex: index, kind: kind,
                        x: cursorX + (Float(column) + 0.5) * Self.cell,
                        z: zOffset + (Float(row) + 0.5) * Self.cell,
                        width: Self.blockSize, depth: Self.blockSize
                    ))
                }
            }
            rawClusters.append(Cluster(kind: kind, minX: cursorX, maxX: cursorX + clusterWidth,
                                       minZ: zOffset, maxZ: zOffset + clusterDepth))
            cursorX += clusterWidth + Self.clusterGap
        }

        let totalWidth = groups.isEmpty ? 0 : cursorX - Self.clusterGap
        let dx = totalWidth / 2
        let dz = totalDepth / 2
        slots = rawSlots.map {
            Slot(coreIndex: $0.coreIndex, kind: $0.kind, x: $0.x - dx, z: $0.z - dz, width: $0.width, depth: $0.depth)
        }
        clusters = rawClusters.map {
            Cluster(kind: $0.kind, minX: $0.minX - dx, maxX: $0.maxX - dx, minZ: $0.minZ - dz, maxZ: $0.maxZ - dz)
        }
        width = totalWidth
        depth = totalDepth
    }

    /// Near-square grid, wider than deep: 4 -> 2x2, 6 -> 3x2, 12 -> 4x3.
    static func grid(for count: Int) -> (columns: Int, rows: Int) {
        guard count > 0 else { return (0, 0) }
        let columns = Int(Double(count).squareRoot().rounded(.up))
        let rows = (count + columns - 1) / columns
        return (columns, rows)
    }

    /// Block height for a load value: a visible stub at idle, tallest at 100%.
    public static func height(for load: Double) -> Float {
        0.15 + 2.0 * Float(min(max(load, 0), 1))
    }
}

/// Colorblind-safe sequential scale for load (viridis: dark purple, teal, green, yellow).
public enum LoadColor {
    private static let stops: [(r: Double, g: Double, b: Double)] = [
        (0.267, 0.005, 0.329),
        (0.229, 0.322, 0.546),
        (0.128, 0.567, 0.551),
        (0.369, 0.789, 0.383),
        (0.993, 0.906, 0.144),
    ]

    /// RGB components 0...1 for a load 0...1 (clamped).
    public static func rgb(_ load: Double) -> (r: Double, g: Double, b: Double) {
        let t = min(max(load.isFinite ? load : 0, 0), 1) * Double(stops.count - 1)
        let i = min(Int(t), stops.count - 2)
        let f = t - Double(i)
        let a = stops[i], b = stops[i + 1]
        return (a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f)
    }
}
