import AppKit
import Testing
@testable import Pixegen

@MainActor
struct MoreFilterTests {
    private static let size = 64

    /// Opaque gray, or whatever `draw` puts on it.
    private func source(_ gray: CGFloat = 0.5, _ draw: (CGContext) -> Void = { _ in }) throws -> CGImage {
        let context = try BrushRaster.context(width: Self.size, height: Self.size, mask: false)
        context.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
        draw(context)
        return try #require(context.makeImage())
    }

    private func apply(_ kind: FilterKind, to image: CGImage, _ more: MoreFilterSettings = .init(),
                       seed: UInt32 = 1) throws -> [UInt8] {
        var settings = FilterSettings()
        settings.more = more
        let result = try PixelFilter.run(FilterJob(kind: kind, image: image, settings: settings, scale: 1, selection: nil,
                                                   mapping: .identity, seed: seed))
        let context = try BrushRaster.copy(result)
        return Array(UnsafeBufferPointer(start: try #require(context.data).assumingMemoryBound(to: UInt8.self),
                                         count: result.width * result.height * 4))
    }

    private func red(_ pixels: [UInt8], _ x: Int, _ y: Int) -> Int { Int(pixels[(y * Self.size + x) * 4]) }

    private func speck() throws -> CGImage {
        try source { $0.setFillColor(.white); $0.fill(CGRect(x: 30, y: 30, width: 1, height: 1)) }
    }

    @Test(arguments: [FilterKind.median, .despeckle, .dustAndScratches])
    func noiseFiltersRemoveASpeck(kind: FilterKind) throws {
        #expect(abs(red(try apply(kind, to: speck()), 30, 30) - 128) <= 2)
    }

    @Test func dustThresholdKeepsSmallDifferences() throws {
        var more = MoreFilterSettings()
        more.dustThreshold = 200
        #expect(red(try apply(.dustAndScratches, to: speck(), more), 30, 30) == 255)
    }

    @Test func despeckleKeepsAnEdge() throws {
        let edge = try source(0) { $0.setFillColor(.white); $0.fill(CGRect(x: 32, y: 0, width: 32, height: 64)) }
        let result = try apply(.despeckle, to: edge)
        #expect(red(result, 31, 20) == 0 && red(result, 32, 20) == 255)
    }

    @Test func reduceNoiseFlattensGrain() throws {
        let noisy = try source { context in
            for y in 0..<64 { for x in 0..<64 where (x + y) % 2 == 0 {
                context.setFillColor(CGColor(srgbRed: 0.53, green: 0.53, blue: 0.53, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: 1, height: 1))
            } }
        }
        let result = try apply(.reduceNoise, to: noisy)
        #expect(abs(red(result, 20, 20) - red(result, 21, 20)) < 4)
    }

    @Test func mosaicAveragesEachCell() throws {
        let image = try source(0) { $0.setFillColor(.white); $0.fill(CGRect(x: 0, y: 0, width: 4, height: 8)) }
        let result = try apply(.mosaic, to: image)
        #expect(abs(red(result, 0, 0) - 128) <= 1 && red(result, 7, 7) == red(result, 0, 0))
        #expect(red(result, 8, 0) == 0)
    }

    @Test(arguments: [FilterKind.colorHalftone, .mezzotint])
    func screensLeaveBlackAndWhiteAlone(kind: FilterKind) throws {
        #expect(red(try apply(kind, to: source(0)), 20, 20) == 0)
        #expect(red(try apply(kind, to: source(1)), 20, 20) == 255)
    }

    @Test(arguments: [FilterKind.crystallize, .facet, .fragment])
    func cellFiltersKeepAFlatColor(kind: FilterKind) throws {
        let result = try apply(kind, to: source())
        #expect(stride(from: 0, to: result.count, by: 4).allSatisfy { abs(Int(result[$0]) - 128) <= 1 && result[$0 + 3] == 255 })
    }

    @Test func pointillizeShowsTheBackgroundBetweenDots() throws {
        var more = MoreFilterSettings()
        more.pointSize = 20
        more.background = AdjustmentColor(red: 1, green: 1, blue: 1)
        let result = try apply(.pointillize, to: source(0), more)
        let reds = stride(from: 0, to: result.count, by: 4).map { result[$0] }
        #expect(reds.contains(0) && reds.contains(255))
    }

    @Test(arguments: [FilterKind.clouds, .fibers])
    func patternsRunBetweenTheTwoColorsAndFollowTheSeed(kind: FilterKind) throws {
        var more = MoreFilterSettings()
        more.foreground = AdjustmentColor(red: 1, green: 0, blue: 0)
        more.background = AdjustmentColor(red: 0, green: 0, blue: 1)
        let image = try source()
        let first = try apply(kind, to: image, more, seed: 1)
        #expect(first == (try apply(kind, to: image, more, seed: 1)))
        #expect(first != (try apply(kind, to: image, more, seed: 2)))
        // Red to blue has no green, and what one of the others gains the other loses. Written out in steps for CI's
        // Xcode 26.6, which can't type-check it as one expression in time.
        let between = stride(from: 0, to: first.count, by: 4).allSatisfy { (index: Int) -> Bool in
            let red = Int(first[index])
            let blue = Int(first[index + 2])
            return first[index + 1] == 0 && abs(red + blue - 255) <= 1
        }
        #expect(between)
    }

    @Test func differenceCloudsAreTheCloudsAgainstWhatIsThere() throws {
        let clouds = try apply(.clouds, to: source(), seed: 3)
        let difference = try apply(.differenceClouds, to: source(1), seed: 3)
        #expect(abs(red(difference, 10, 10) - (255 - red(clouds, 10, 10))) <= 1)
    }

    @Test(arguments: LensType.allCases)
    func lensFlareAddsLightAtItsCenter(lens: LensType) throws {
        var more = MoreFilterSettings()
        more.lens = lens
        more.flareCenter = CGPoint(x: 16, y: 48)
        let result = try apply(.lensFlare, to: source(0), more)
        #expect(red(result, 16, 48) > 240)
        #expect(red(result, 16, 48) > red(result, 16, 16))
    }

    @Test func theSubmenusHoldTheFiltersTheirTicketsList() {
        #expect(FilterMenu.noise.filters.map(\.rawValue) == ["Add Noise", "Despeckle", "Dust & Scratches", "Median", "Reduce Noise"])
        #expect(FilterMenu.pixelate.filters.count == 7 && FilterMenu.render.filters.count == 4)
        #expect(FilterKind.clouds.menuTitle == "Clouds" && FilterKind.fibers.menuTitle == "Fibers…")
    }

    @Test func cloudsStartAnEmptyLayerAndCoverTheCanvas() async throws {
        let session = EditorSession()
        session.createDocument(width: 60, height: 40)
        session.addBlankLayer()
        await session.applyFilter(.clouds)
        let layer = try #require(session.activeLayer)
        #expect(session.brushError == nil)
        #expect(layer.asset?.image.width == 60 && layer.asset?.image.height == 40)
    }
}
