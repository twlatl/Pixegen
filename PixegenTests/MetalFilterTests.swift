import AppKit
import Testing
@testable import Pixegen

/// The GPU's filters against the CPU's, which they stand in for.
@MainActor
struct MetalFilterTests {
    /// A picture with edges, gradients, noise and a see-through corner.
    private func source(_ width: Int, _ height: Int) throws -> CGImage {
        let context = try BrushRaster.context(width: width, height: height, mask: false)
        let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let alpha = x < width / 4 && y < height / 4 ? 128 : 255
                let noise = (x &* 7919 &+ y &* 104729) % 41
                let values = [(x * 255 / width + noise) % 256, x > width / 2 ? 220 - noise : 30 + noise, y * 255 / height]
                for c in 0..<3 { data[i + c] = UInt8(values[c] * alpha / 255) }
                data[i + 3] = UInt8(alpha)
            }
        }
        return try #require(context.makeImage())
    }

    private func pixels(_ image: CGImage) throws -> [UInt8] {
        let context = try BrushRaster.copy(image)
        return Array(UnsafeBufferPointer(start: try #require(context.data).assumingMemoryBound(to: UInt8.self),
                                         count: image.width * image.height * 4))
    }

    private static let settings: [(FilterKind, MoreFilterSettings)] = {
        var wide = MoreFilterSettings()
        wide.medianRadius = 2; wide.dustRadius = 2; wide.dustThreshold = 12; wide.removeJPEGArtifact = true; wide.strength = 8
        wide.mezzotint = .mediumStrokes; wide.lens = .tele; wide.flareCenter = CGPoint(x: 60, y: 40)
        var movie = MoreFilterSettings()
        movie.lens = .movie; movie.mezzotint = .grainyDots; movie.flareCenter = CGPoint(x: 30, y: 70)
        let kinds: [FilterKind] = [.despeckle, .dustAndScratches, .median, .reduceNoise, .colorHalftone, .crystallize,
                                   .mezzotint, .pointillize, .clouds, .differenceClouds, .fibers, .lensFlare]
        return kinds.flatMap { [($0, wide), ($0, movie)] }
    }()

    @Test(arguments: 0..<settings.count)
    func theGPUDrawsWhatTheCPUDoes(index: Int) throws {
        try #require(MetalFilters.shared != nil)
        let (kind, more) = Self.settings[index]
        let job = FilterJob(kind: kind, image: try source(131, 97), settings: FilterSettings(), scale: 1, selection: nil,
                            mapping: .identity, seed: 12345)
        let gpu = try pixels(PixelFilter.runMore(job, settings: more))
        let cpu = try pixels(PixelFilter.runMore(job, settings: more, usesGPU: false))
        let differences = zip(gpu, cpu).map { abs(Int($0) - Int($1)) }
        let off = differences.filter { $0 > 2 }.count
        // A dot's edge or a threshold can land either side on a rounding; nothing more than that.
        #expect(off <= differences.count / 500, "\(kind.rawValue): \(off) of \(differences.count) values differ, worst \(differences.max() ?? 0)")
    }

    /// Photoshop's Fibers at its lowest settings is a pale wash, hardly any foreground; higher Variance is half and half.
    @Test(arguments: [(1.0, 1.0, 235.0...255.0), (20, 1, 100.0...160.0), (64, 20, 100.0...160.0)])
    func fibersGoFromAPaleWashToHardHairs(variance: Double, strength: Double, expected: ClosedRange<Double>) throws {
        var more = MoreFilterSettings()
        more.variance = variance; more.fiberStrength = strength
        more.foreground = AdjustmentColor(red: 0, green: 0, blue: 0)
        more.background = AdjustmentColor(red: 1, green: 1, blue: 1)
        let job = FilterJob(kind: .fibers, image: try source(256, 256), settings: FilterSettings(), scale: 1, selection: nil,
                            mapping: .identity, seed: 7)
        let drawn = try pixels(PixelFilter.runMore(job, settings: more))
        let mean = Double(stride(from: 0, to: drawn.count, by: 4).reduce(0) { $0 + Int(drawn[$1]) }) / Double(drawn.count / 4)
        #expect(expected.contains(mean), "mean \(mean)")
    }
}
