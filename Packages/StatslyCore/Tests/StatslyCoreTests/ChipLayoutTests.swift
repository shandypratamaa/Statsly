import Testing
@testable import StatslyCore

@Suite struct ChipLayoutTests {
    private func cores(p: Int, e: Int) -> [CoreLoad] {
        CPUStats.mock(pLoads: Array(repeating: 0.5, count: p), eLoads: Array(repeating: 0.5, count: e)).cores
    }

    @Test func gridShapes() {
        #expect(ChipLayout.grid(for: 4) == (2, 2))
        #expect(ChipLayout.grid(for: 6) == (3, 2))
        #expect(ChipLayout.grid(for: 12) == (4, 3))
        #expect(ChipLayout.grid(for: 1) == (1, 1))
        #expect(ChipLayout.grid(for: 0) == (0, 0))
    }

    @Test func m4Layout() {
        let layout = ChipLayout(cores: cores(p: 4, e: 6), includeGPU: true)
        #expect(layout.is3D)
        #expect(layout.slots.filter { $0.kind == .performance }.count == 4)
        #expect(layout.slots.filter { $0.kind == .efficiency }.count == 6)
        #expect(layout.slots.filter { $0.kind == .gpu }.count == 1)
        #expect(layout.clusters.map(\.kind) == [.performance, .efficiency, .gpu])
    }

    @Test func everyCoreHasExactlyOneSlot() {
        let input = cores(p: 12, e: 4)
        let layout = ChipLayout(cores: input, includeGPU: false)
        let indices = layout.slots.compactMap(\.coreIndex).sorted()
        #expect(indices == input.map(\.index).sorted())
    }

    @Test func slotsDoNotOverlap() {
        let layout = ChipLayout(cores: cores(p: 12, e: 4), includeGPU: true)
        for (i, a) in layout.slots.enumerated() {
            for b in layout.slots[(i + 1)...] {
                let overlapX = abs(a.x - b.x) < (a.width + b.width) / 2
                let overlapZ = abs(a.z - b.z) < (a.depth + b.depth) / 2
                #expect(!(overlapX && overlapZ))
            }
        }
    }

    @Test func centeredOnOrigin() {
        let layout = ChipLayout(cores: cores(p: 4, e: 6), includeGPU: true)
        let minX = layout.clusters.map(\.minX).min()!
        let maxX = layout.clusters.map(\.maxX).max()!
        #expect(abs(minX + maxX) < 1e-4)
        #expect(abs(maxX - minX - layout.width) < 1e-4)
    }

    @Test func unknownKindsFallBackTo2D() {
        let unknown = (0..<8).map { CoreLoad(index: $0, kind: .unknown, load: 0.1) }
        #expect(!ChipLayout(cores: unknown, includeGPU: false).is3D)
        #expect(!ChipLayout(cores: [], includeGPU: false).is3D)
    }

    @Test func heightIsClamped() {
        #expect(ChipLayout.height(for: -1) == ChipLayout.height(for: 0))
        #expect(ChipLayout.height(for: 2) == ChipLayout.height(for: 1))
        #expect(ChipLayout.height(for: 0.5) > ChipLayout.height(for: 0.1))
    }
}

@Suite struct LoadColorTests {
    @Test func endpointsAndClamping() {
        let low = LoadColor.rgb(0), high = LoadColor.rgb(1)
        #expect(abs(low.r - 0.267) < 1e-9 && abs(low.b - 0.329) < 1e-9)
        #expect(abs(high.r - 0.993) < 1e-9 && abs(high.g - 0.906) < 1e-9)
        #expect(LoadColor.rgb(-5) == low)
        #expect(LoadColor.rgb(5) == high)
        #expect(LoadColor.rgb(.nan) == low)
    }

    @Test func brightnessIncreasesWithLoad() {
        func luminance(_ c: (r: Double, g: Double, b: Double)) -> Double { 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
        let samples = stride(from: 0.0, through: 1.0, by: 0.1).map { luminance(LoadColor.rgb($0)) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 < $1 })
    }
}
