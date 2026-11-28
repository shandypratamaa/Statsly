import RealityKit
import SwiftUI
import StatslyCore

/// Signature view: rotatable 3D blocks, one per CPU core, height and color following live load.
/// Layout comes from the Mac's real core list (`ChipLayout`). Falls back to the flat
/// `CoreGridView` when the core types are unknown (e.g. Intel).
///
/// Self-cost: RealityKit only renders while this view is on screen. The idle spin forces
/// continuous rendering, so it is off with Reduce Motion and can be turned off in Settings.
struct ChipSceneView: View {
    let cpu: CPUStats
    let gpu: GPUStats?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(SettingsKey.chipSpin) private var spinSetting = true
    @State private var spin = SpinState()

    private var layout: ChipLayout { ChipLayout(cores: cpu.cores, includeGPU: gpu != nil) }

    var body: some View {
        if layout.is3D {
            InstrumentPanel { scene.padding(-12) }
                .accessibilityElement()
                .accessibilityLabel("Chip view")
                .accessibilityValue(summary)
        } else {
            CoreGridView(cpu: cpu)
        }
    }

    private var scene: some View {
        let layout = layout
        return RealityView { content in
            let root = ChipSceneBuilder.build(layout: layout)
            content.add(root)
            content.add(ChipSceneBuilder.camera(for: layout))
            content.add(ChipSceneBuilder.light())
            content.cameraTarget = root
            ChipSceneBuilder.apply(cpu: cpu, gpu: gpu, to: root, animated: false)

            let spin = spin
            spin.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                guard spin.isEnabled else { return }
                let step = simd_quatf(angle: Float(event.deltaTime) * 0.2, axis: [0, 1, 0])
                root.orientation = step * root.orientation
            }
        } update: { content in
            guard let root = content.entities.first(where: { $0.name == ChipSceneBuilder.rootName }) else { return }
            ChipSceneBuilder.apply(cpu: cpu, gpu: gpu, to: root, animated: !reduceMotion)
            spin.isEnabled = spinSetting && !reduceMotion
        }
        .realityViewCameraControls(.orbit)
        // Rebuild when the block set changes (e.g. GPU data appears).
        .id(layout.slots.count)
        .onAppear { spin.isEnabled = spinSetting && !reduceMotion }
        .onDisappear { spin.isEnabled = false }
    }

    private var summary: String {
        var parts = [
            "Performance cores \(Format.percent(CPULoad.total(cpu.performanceCores.map(\.load))))",
            "efficiency cores \(Format.percent(CPULoad.total(cpu.efficiencyCores.map(\.load))))",
        ]
        if let gpu { parts.append("GPU \(Format.percent(gpu.utilization))") }
        return parts.joined(separator: ", ")
    }
}

/// Holds the per-frame subscription. A class so the RealityView closures share one instance.
@MainActor
private final class SpinState {
    var isEnabled = false
    var subscription: EventSubscription?
}

@MainActor
enum ChipSceneBuilder {
    static let rootName = "chip"

    static func build(layout: ChipLayout) -> Entity {
        let root = Entity()
        root.name = rootName

        // Substrate: dark metal plate on a thin glowing rim.
        let plateWidth = layout.width + 0.8
        let plateDepth = layout.depth + 1.2
        let rim = ModelEntity(
            mesh: .generateBox(width: plateWidth + 0.08, height: 0.06, depth: plateDepth + 0.08, cornerRadius: 0.06),
            materials: [glow(NSColor(srgbRed: 0.2, green: 0.85, blue: 0.9, alpha: 1), intensity: 1.2)]
        )
        rim.position = [0, -0.1, 0.2]
        root.addChild(rim)

        var plateMaterial = PhysicallyBasedMaterial()
        plateMaterial.baseColor = .init(tint: NSColor(srgbRed: 0.06, green: 0.07, blue: 0.1, alpha: 1))
        plateMaterial.metallic = 0.9
        plateMaterial.roughness = 0.35
        let plate = ModelEntity(
            mesh: .generateBox(width: plateWidth, height: 0.12, depth: plateDepth, cornerRadius: 0.06),
            materials: [plateMaterial]
        )
        plate.position = [0, -0.06, 0.2]
        root.addChild(plate)

        // Cluster pads: slightly raised, faintly lit footprints under each cluster.
        for cluster in layout.clusters {
            let pad = ModelEntity(
                mesh: .generateBox(width: cluster.maxX - cluster.minX + 0.1, height: 0.02,
                                   depth: cluster.maxZ - cluster.minZ + 0.1, cornerRadius: 0.02),
                materials: [glow(NSColor(srgbRed: 0.25, green: 0.3, blue: 0.45, alpha: 1), intensity: 0.25)]
            )
            pad.position = [(cluster.minX + cluster.maxX) / 2, 0.005, (cluster.minZ + cluster.maxZ) / 2]
            root.addChild(pad)
        }

        for slot in layout.slots {
            let block = ModelEntity(
                mesh: .generateBox(width: slot.width, height: 1, depth: slot.depth, cornerRadius: 0.03),
                materials: [material(load: 0)]
            )
            block.name = name(for: slot)
            block.position = [slot.x, ChipLayout.height(for: 0) / 2, slot.z]
            block.scale = [1, ChipLayout.height(for: 0), 1]
            root.addChild(block)
        }

        for cluster in layout.clusters {
            let label = ModelEntity(
                mesh: .generateText(title(for: cluster.kind), extrusionDepth: 0.01,
                                    font: .systemFont(ofSize: 0.28, weight: .semibold)),
                materials: [UnlitMaterial(color: NSColor(srgbRed: 0.55, green: 0.9, blue: 0.95, alpha: 1))]
            )
            // Lie flat on the plate, in front of the cluster.
            label.orientation = simd_quatf(angle: -.pi / 2, axis: [1, 0, 0])
            label.position = [cluster.minX + 0.05, 0.01, cluster.maxZ + 0.45]
            root.addChild(label)
        }
        return root
    }

    static func camera(for layout: ChipLayout) -> Entity {
        let camera = PerspectiveCamera()
        let distance = max(layout.width, layout.depth) * 0.75 + 2.2
        camera.position = [0, distance * 0.7, distance]
        camera.look(at: [0, 0.5, 0.3], from: camera.position, relativeTo: nil)
        return camera
    }

    static func light() -> Entity {
        let light = DirectionalLight()
        light.light.intensity = 2_500
        light.orientation = simd_quatf(angle: -.pi / 3, axis: [1, 0.4, 0])
        return light
    }

    static func apply(cpu: CPUStats, gpu: GPUStats?, to root: Entity, animated: Bool) {
        for core in cpu.cores {
            if let block = root.findEntity(named: "core-\(core.index)") as? ModelEntity {
                set(block, load: core.load, animated: animated)
            }
        }
        if let gpu, let block = root.findEntity(named: "gpu") as? ModelEntity {
            set(block, load: gpu.utilization, animated: animated)
        }
    }

    private static func set(_ block: ModelEntity, load: Double, animated: Bool) {
        let height = ChipLayout.height(for: load)
        var transform = block.transform
        transform.scale = [1, height, 1]
        transform.translation.y = height / 2
        if animated {
            block.move(to: transform, relativeTo: block.parent, duration: 0.5, timingFunction: .easeOut)
        } else {
            block.transform = transform
        }
        block.model?.materials = [material(load: load)]
    }

    /// Load color that glows brighter as the core gets busier.
    private static func material(load: Double) -> PhysicallyBasedMaterial {
        let c = LoadColor.rgb(load)
        var m = glow(NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1),
                     intensity: 0.35 + 1.4 * Float(min(max(load, 0), 1)))
        m.roughness = 0.25
        m.metallic = 0.15
        m.clearcoat = 0.6
        return m
    }

    private static func glow(_ color: NSColor, intensity: Float) -> PhysicallyBasedMaterial {
        var m = PhysicallyBasedMaterial()
        m.baseColor = .init(tint: color)
        m.emissiveColor = .init(color: color)
        m.emissiveIntensity = intensity
        return m
    }

    private static func name(for slot: ChipLayout.Slot) -> String {
        slot.coreIndex.map { "core-\($0)" } ?? "gpu"
    }

    private static func title(for kind: ChipLayout.SlotKind) -> String {
        switch kind {
        case .performance: "P cores"
        case .efficiency: "E cores"
        case .gpu: "GPU"
        }
    }
}

/// Load-to-color legend for the chip view and core bars.
struct LoadLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("0%")
            LinearGradient(
                colors: stride(from: 0.0, through: 1.0, by: 0.25).map { Color(load: $0) },
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: 80, height: 6)
            .clipShape(Capsule())
            Text("100%")
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}

extension Color {
    /// Colorblind-safe load color (viridis), shared by the 3D and 2D views.
    init(load: Double) {
        let c = LoadColor.rgb(load)
        self.init(.sRGB, red: c.r, green: c.g, blue: c.b)
    }
}

#Preview("M4: 4P + 6E") {
    ChipSceneView(cpu: Snapshot.mock.cpu!, gpu: Snapshot.mock.gpu)
        .frame(width: 360, height: 240)
}

#Preview("Pro/Max size: 12P + 4E") {
    ChipSceneView(
        cpu: .mock(pLoads: (0..<12).map { Double($0) / 11 }, eLoads: [0.1, 0.2, 0.15, 0.05]),
        gpu: GPUStats(utilization: 0.6)
    )
    .frame(width: 420, height: 260)
}

#Preview("Hot, no GPU") {
    ChipSceneView(cpu: Snapshot.hot.cpu!, gpu: nil)
        .frame(width: 360, height: 240)
}

#Preview("Unknown cores: 2D fallback") {
    let cores = (0..<8).map { CoreLoad(index: $0, kind: .unknown, load: Double($0) / 8) }
    return ChipSceneView(cpu: CPUStats(totalLoad: 0.44, cores: cores), gpu: nil)
        .padding()
}

#Preview("Legend") {
    LoadLegend().padding()
}
