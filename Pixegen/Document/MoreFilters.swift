import CoreGraphics

/// The Filter menu's submenus.
nonisolated enum FilterMenu: String, CaseIterable, Sendable {
    case noise = "Noise"
    case render = "Render"
    case pixelate = "Pixelate"

    var filters: [FilterKind] {
        switch self {
        case .noise: [.addNoise, .despeckle, .dustAndScratches, .median, .reduceNoise]
        case .pixelate: [.colorHalftone, .crystallize, .facet, .fragment, .mezzotint, .mosaic, .pointillize]
        case .render: [.clouds, .differenceClouds, .fibers, .lensFlare]
        }
    }
}

nonisolated enum MezzotintType: String, CaseIterable, Sendable {
    case fineDots = "Fine Dots", mediumDots = "Medium Dots", grainyDots = "Grainy Dots", coarseDots = "Coarse Dots"
    case shortLines = "Short Lines", mediumLines = "Medium Lines", longLines = "Long Lines"
    case shortStrokes = "Short Strokes", mediumStrokes = "Medium Strokes", longStrokes = "Long Strokes"
}

nonisolated enum LensType: String, CaseIterable, Sendable {
    case zoom = "50-300mm Zoom", wide = "35mm Prime", tele = "105mm Prime", movie = "Movie Prime"
}

/// The settings of the Noise, Pixelate and Render filters, with Photoshop's ranges and starting values.
nonisolated struct MoreFilterSettings: Equatable, Sendable {
    // Dust & Scratches, and Median.
    var dustRadius: Double = 1
    var dustThreshold: Double = 0
    var medianRadius: Double = 1
    // Reduce Noise.
    var strength: Double = 6
    var preserveDetails: Double = 60
    var reduceColorNoise: Double = 45
    var sharpenDetails: Double = 25
    var removeJPEGArtifact = false
    // Color Halftone. Channel 4 is CMYK's black, which an RGB picture doesn't have, as in Photoshop.
    var maxRadius: Double = 8
    var channel1: Double = 108
    var channel2: Double = 162
    var channel3: Double = 90
    var channel4: Double = 45
    var crystalSize: Double = 10
    var mosaicSize: Double = 8
    var pointSize: Double = 5
    var mezzotint = MezzotintType.fineDots
    // Fibers, and Randomize.
    var variance: Double = 16
    var fiberStrength: Double = 4
    var variation: UInt32 = 0
    // Lens Flare; the center in document coordinates, nil until the filter places it.
    var brightness: Double = 100
    var lens = LensType.zoom
    var flareCenter: CGPoint?
    /// The foreground and background colors when the filter was chosen, for Clouds, Fibers and Pointillize.
    var foreground = AdjustmentColor(red: 0, green: 0, blue: 0)
    var background = AdjustmentColor(red: 1, green: 1, blue: 1)

    var normalized: Self {
        func clamp(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
            value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
        }
        var result = self
        result.dustRadius = clamp(dustRadius, 1...100, 1).rounded()
        result.dustThreshold = clamp(dustThreshold, 0...255, 0).rounded()
        result.medianRadius = clamp(medianRadius, 1...500, 1).rounded()
        result.strength = clamp(strength, 0...10, 6)
        result.preserveDetails = clamp(preserveDetails, 0...100, 60)
        result.reduceColorNoise = clamp(reduceColorNoise, 0...100, 45)
        result.sharpenDetails = clamp(sharpenDetails, 0...100, 25)
        result.maxRadius = clamp(maxRadius, 4...127, 8).rounded()
        result.channel1 = clamp(channel1, -360...360, 108)
        result.channel2 = clamp(channel2, -360...360, 162)
        result.channel3 = clamp(channel3, -360...360, 90)
        result.channel4 = clamp(channel4, -360...360, 45)
        result.crystalSize = clamp(crystalSize, 3...300, 10).rounded()
        result.mosaicSize = clamp(mosaicSize, 2...200, 8).rounded()
        result.pointSize = clamp(pointSize, 3...300, 5).rounded()
        result.variance = clamp(variance, 1...64, 16).rounded()
        result.fiberStrength = clamp(fiberStrength, 1...64, 4).rounded()
        result.brightness = clamp(brightness, 10...300, 100).rounded()
        result.foreground = foreground.clamped
        result.background = background.clamped
        return result
    }
}

nonisolated extension FilterKind {
    /// The submenu it sits in, or nil for the Filter menu itself.
    var menu: FilterMenu? { FilterMenu.allCases.first { $0.filters.contains(self) } }
    /// Photoshop's filters with no settings: choosing one applies it.
    var appliesAtOnce: Bool {
        self == .despeckle || self == .facet || self == .fragment || self == .clouds || self == .differenceClouds
    }
    /// The Render filters draw on an empty layer too, and cover the canvas.
    var isRender: Bool { menu == .render }
    /// Clouds and Fibers fill the whole canvas, whatever the layer covers.
    var fillsCanvas: Bool { self == .clouds || self == .differenceClouds || self == .fibers }
    /// The name in a menu: an ellipsis when it asks for settings first.
    var menuTitle: String { appliesAtOnce ? rawValue : rawValue + "…" }
    /// Filters whose result isn't a smooth function of the pixels' values, which a 16-bit layer can't run in parts
    /// (`DeepLayer.run`): they work on it at 8 bits.
    var needsEightBits: Bool {
        switch self {
        case .despeckle, .dustAndScratches, .colorHalftone, .mezzotint, .pointillize, .clouds, .differenceClouds, .fibers: true
        default: false
        }
    }
}

nonisolated extension PixelFilter {
    /// Runs one of the Noise, Pixelate or Render filters over `job.image`.
    static func runMore(_ job: FilterJob, settings: MoreFilterSettings, usesGPU: Bool = true) throws -> CGImage {
        let width = job.image.width, height = job.image.height
        let source = try BrushRaster.copy(job.image)
        let destination = try BrushRaster.context(width: width, height: height, mask: false)
        guard let from = source.data?.assumingMemoryBound(to: UInt8.self),
              let into = destination.data?.assumingMemoryBound(to: UInt8.self) else { throw ExportError.render }
        let stride = source.bytesPerRow
        func inks(_ color: AdjustmentColor) -> [Float] { [Float(color.red), Float(color.green), Float(color.blue)] }
        let foreground = inks(settings.foreground), background = inks(settings.background)
        let seed = job.seed &+ settings.variation
        // The heavy ones on the GPU; the rest, and any the GPU can't take, below.
        if usesGPU, stride == width * 4, destination.bytesPerRow == stride,
           MetalFilters.shared?.draw(job.kind, from: from, into: into, width: width, height: height,
                                     parameters: parameters(job, settings, seed: seed)) == true {
            guard let result = destination.makeImage() else { throw ExportError.render }
            return result
        }
        switch job.kind {
        case .despeckle: filter_despeckle(from, into, width, height, stride)
        case .dustAndScratches:
            filter_median(from, into, width, height, stride, Int32(settings.dustRadius), Int32(settings.dustThreshold))
        case .median: filter_median(from, into, width, height, stride, Int32(settings.medianRadius), 0)
        case .reduceNoise:
            filter_reduce_noise(from, into, width, height, stride, Float(settings.strength), Float(settings.preserveDetails),
                                Float(settings.reduceColorNoise), Float(settings.sharpenDetails), settings.removeJPEGArtifact ? 1 : 0)
        case .colorHalftone:
            filter_color_halftone(from, into, width, height, stride, Float(settings.maxRadius),
                                  [Float(settings.channel1), Float(settings.channel2), Float(settings.channel3)])
        case .crystallize: filter_crystallize(from, into, width, height, stride, Int32(settings.crystalSize), seed)
        case .facet: filter_facet(from, into, width, height, stride)
        case .fragment: filter_fragment(from, into, width, height, stride)
        case .mezzotint:
            filter_mezzotint(from, into, width, height, stride,
                             Int32(MezzotintType.allCases.firstIndex(of: settings.mezzotint) ?? 0), seed)
        case .mosaic: filter_mosaic(from, into, width, height, stride, Int32(settings.mosaicSize))
        case .pointillize: filter_pointillize(from, into, width, height, stride, Int32(settings.pointSize), background, seed)
        case .clouds, .differenceClouds:
            filter_clouds(from, into, width, height, stride, foreground, background, job.kind == .differenceClouds ? 1 : 0, seed)
        case .fibers:
            filter_fibers(into, width, height, stride, Float(settings.variance), Float(settings.fiberStrength),
                          foreground, background, seed)
        case .lensFlare:
            let center = flareCenter(job, settings)
            filter_lens_flare(from, into, width, height, stride, center.x, center.y, settings.brightness,
                              Int32(LensType.allCases.firstIndex(of: settings.lens) ?? 0))
        default: throw ExportError.render
        }
        guard let result = destination.makeImage() else { throw ExportError.render }
        return result
    }

    /// `job`'s settings as the GPU reads them, each filter's in the places its kernel looks.
    private static func parameters(_ job: FilterJob, _ settings: MoreFilterSettings, seed: UInt32) -> MetalFilters.Parameters {
        var result = MetalFilters.Parameters()
        result.seed = seed
        func ink(_ color: AdjustmentColor) -> SIMD4<Float> { SIMD4(Float(color.red), Float(color.green), Float(color.blue), 1) }
        result.foreground = ink(settings.foreground)
        result.background = ink(settings.background)
        switch job.kind {
        case .dustAndScratches: result.size = Int32(settings.dustRadius); result.mode = Int32(settings.dustThreshold)
        case .median: result.size = Int32(settings.medianRadius)
        case .reduceNoise:
            result.values = SIMD4(Float(settings.strength), Float(settings.preserveDetails), Float(settings.reduceColorNoise),
                                  Float(settings.sharpenDetails))
            result.mode = settings.removeJPEGArtifact ? 1 : 0
        case .colorHalftone:
            result.values.x = Float(settings.maxRadius)
            result.angles = SIMD4(Float(settings.channel1), Float(settings.channel2), Float(settings.channel3), 0)
        case .crystallize: result.size = Int32(settings.crystalSize)
        case .mezzotint: result.mode = Int32(MezzotintType.allCases.firstIndex(of: settings.mezzotint) ?? 0)
        case .pointillize: result.size = Int32(settings.pointSize)
        case .differenceClouds: result.mode = 1
        case .fibers: result.values = SIMD4(Float(settings.variance), Float(settings.fiberStrength), 0, 0)
        case .lensFlare:
            let center = flareCenter(job, settings)
            result.values = SIMD4(Float(center.x), Float(center.y), Float(settings.brightness), 0)
            result.mode = Int32(LensType.allCases.firstIndex(of: settings.lens) ?? 0)
        default: break
        }
        return result
    }

    /// Where Lens Flare's center falls in `job`'s pixels.
    private static func flareCenter(_ job: FilterJob, _ settings: MoreFilterSettings) -> CGPoint {
        settings.flareCenter?.applying(job.mapping.inverted())
            ?? CGPoint(x: Double(job.image.width) * 0.4, y: Double(job.image.height) * 0.4)
    }
}
