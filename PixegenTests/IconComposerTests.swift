import AppKit
import Testing
@testable import Pixegen

@MainActor
struct IconComposerTests {
    private func solid(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) throws -> CGImage {
        let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        return try #require(context.makeImage())
    }

    private func layer(_ name: String, visible: Bool = true, origin: CGPoint = .zero, size: CGSize = CGSize(width: 8, height: 8),
                       parent: UUID? = nil, group: Bool = false) -> ProjectLayerRecord {
        let id = UUID()
        return ProjectLayerRecord(id: id, name: name, isVisible: visible, transform: LayerTransform(origin: origin, size: size),
                                  imageFile: group ? nil : "\(id).png", parentID: parent, isGroup: group ? true : nil)
    }

    @Test func eachTopLevelLayerIsItsOwnImageUnlessItDrawsFromAnother() {
        let background = layer("Background"), glyph = layer("Glyph"), hidden = layer("Hidden", visible: false)
        let folder = layer("Folder", group: true), inside = layer("Inside", parent: folder.id)
        #expect(IconComposerLayers.pieces([background, glyph, hidden, folder, inside])
                == [[background.id], [glyph.id], [folder.id]])

        // An adjustment changes everything below it, so everything below flattens with it.
        var adjustment = layer("Levels")
        adjustment.adjustment = LayerAdjustment(kind: .levels)
        #expect(IconComposerLayers.pieces([background, glyph, adjustment]) == [[background.id, glyph.id, adjustment.id]])
        // So does a blend mode.
        var multiply = layer("Multiply")
        multiply.blendMode = .multiply
        #expect(IconComposerLayers.pieces([background, glyph, multiply]) == [[background.id, glyph.id, multiply.id]])

        // A live mask flattens with its source, wherever that is, and no further.
        var masked = layer("Masked")
        masked.maskSourceID = inside.id
        #expect(IconComposerLayers.pieces([background, folder, inside, glyph, masked])
                == [[background.id], [folder.id, glyph.id, masked.id]])
    }

    @Test func fileNamesAreSafeAndDistinct() {
        var used: Set<String> = []
        #expect(IconComposerLayers.fileName("Glyph", used: &used) == "Glyph")
        #expect(IconComposerLayers.fileName("glyph", used: &used) == "glyph 2")
        #expect(IconComposerLayers.fileName("a/b:c", used: &used) == "a-b-c")
        #expect(IconComposerLayers.fileName(" .. ", used: &used) == "Layer")
    }

    @Test func bundleHasAnImagePerLayerOnIconComposersCanvas() async throws {
        // A 4×8 canvas: red fills it, a blue square sits in its top half.
        let background = layer("Background", size: CGSize(width: 4, height: 8))
        let glyph = layer("Glyph", size: CGSize(width: 4, height: 4))
        let snapshot = ProjectSnapshot(manifest: ProjectManifest(documentID: UUID(), width: 4, height: 8, activeLayerID: nil,
                                                                 layers: [background, glyph]),
                                       images: [background.id: ImportedImage(image: try solid(1, 0, 0), thumbnail: try solid(1, 0, 0), name: "Red"),
                                                glyph.id: ImportedImage(image: try solid(0, 0, 1), thumbnail: try solid(0, 0, 1), name: "Blue")])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Icon-\(UUID()).icon")
        defer { try? FileManager.default.removeItem(at: url) }
        // Twice, so the second replaces the first.
        try await ImageExporter.shared.exportIconComposer(snapshot, to: url)
        try await ImageExporter.shared.exportIconComposer(snapshot, to: url)

        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url.appendingPathComponent("icon.json"))) as? [String: Any])
        let groups = try #require(json["groups"] as? [[String: Any]])
        let layers = try #require(groups.first?["layers"] as? [[String: Any]])
        #expect(layers.map { $0["name"] as? String } == ["Glyph", "Background"])
        #expect(layers.allSatisfy { $0["glass"] as? Bool == false })
        let assets = try FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Assets").path)
        #expect(Set(assets) == ["Glyph.png", "Background.png"])

        func bitmap(_ name: String) throws -> NSBitmapImageRep {
            try #require(NSBitmapImageRep(data: Data(contentsOf: url.appendingPathComponent("Assets/\(name).png"))))
        }
        let red = try bitmap("Background"), blue = try bitmap("Glyph")
        #expect(red.pixelsWide == 1024 && red.pixelsHigh == 1024)
        // The tall canvas is centered: 512 wide, with clear sides.
        #expect(try #require(red.colorAt(x: 512, y: 512)).redComponent > 0.99)
        #expect(try #require(red.colorAt(x: 100, y: 512)).alphaComponent == 0)
        #expect(try #require(blue.colorAt(x: 512, y: 256)).blueComponent > 0.99)
        #expect(try #require(blue.colorAt(x: 512, y: 768)).alphaComponent == 0)
    }

    @Test func nothingVisibleIsAnError() async throws {
        let hidden = layer("Hidden", visible: false)
        let snapshot = ProjectSnapshot(manifest: ProjectManifest(documentID: UUID(), width: 8, height: 8, activeLayerID: nil,
                                                                 layers: [hidden]),
                                       images: [hidden.id: ImportedImage(image: try solid(1, 0, 0), thumbnail: try solid(1, 0, 0), name: "Red")])
        await #expect(throws: IconComposerError.self) { try await ImageExporter.shared.iconComposerBundle(snapshot) }
    }
}

@MainActor
struct IconComposerOpenTests {
    /// A square PNG of one color, `side` pixels across.
    private func writePNG(_ url: URL, side: Int, _ color: CGColor) throws {
        let context = try #require(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    private func icon(_ json: String, assets: (URL) throws -> Void) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Open-\(UUID()).icon")
        try FileManager.default.createDirectory(at: url.appendingPathComponent("Assets"), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: url.appendingPathComponent("icon.json"))
        try assets(url.appendingPathComponent("Assets"))
        return url
    }

    /// The sRGB color at (x, y), counted from the top left, read from the pixels themselves.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> NSColor {
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        let alpha = CGFloat(bytes[3]) / 255
        func channel(_ value: UInt8) -> CGFloat { alpha > 0 ? CGFloat(value) / 255 / alpha : 0 }
        return NSColor(srgbRed: channel(bytes[0]), green: channel(bytes[1]), blue: channel(bytes[2]), alpha: alpha)
    }

    @Test func layersGroupsFillsAndPositionsComeInAsIconComposerDrawsThem() async throws {
        let url = try icon("""
        {
          "fill" : { "linear-gradient" : [ "srgb:1.00000,0.00000,0.00000,1.00000", "srgb:0.00000,0.00000,1.00000,1.00000" ],
                     "orientation" : { "start" : { "x" : 0.5, "y" : 0 }, "stop" : { "x" : 0.5, "y" : 1 } } },
          "groups" : [
            { "name" : "Front", "layers" : [
                { "image-name" : "glyph.png", "name" : "Glyph", "opacity" : 0.5, "blend-mode" : "multiply",
                  "fill" : { "solid" : "display-p3:0.00000,1.00000,0.00000,1.00000" },
                  "position" : { "scale" : 2, "translation-in-points" : [ 100, 200 ] } },
                { "image-name" : "shape.svg", "hidden" : true, "position" : { "scale" : 0.5 } },
                { "image-name" : "missing.png", "name" : "Missing" },
                { "image-name" : "../escape.png", "name" : "Escape" }
            ] },
            { "name" : "Back", "hidden" : true, "layers" : [ { "image-name" : "glyph.png", "name" : "Back Glyph" } ] }
          ]
        }
        """) { assets in
            try writePNG(assets.appendingPathComponent("glyph.png"), side: 100, CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            try writePNG(assets.deletingLastPathComponent().appendingPathComponent("escape.png"), side: 10,
                         CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"400\" height=\"200\"><rect width=\"400\" height=\"200\" fill=\"#000\"/></svg>".utf8)
                .write(to: assets.appendingPathComponent("shape.svg"))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(IconComposerReader.matches(url))

        let imported = try await ImageImporter.shared.loadIconComposer(url).makeImport()
        #expect(imported.width == 1024 && imported.height == 1024)
        // Bottom first: the background, then each group a folder, the last listed lowest.
        #expect(imported.layers.map(\.name) == ["Background", "Back", "Back Glyph", "Front", "shape", "Glyph"])
        let byName = Dictionary(uniqueKeysWithValues: imported.layers.map { ($0.name, $0) })
        let back = try #require(byName["Back"]), front = try #require(byName["Front"])
        #expect(back.isGroup && !back.isVisible && front.isGroup && front.isVisible)
        #expect(byName["Back Glyph"]?.parentID == back.id && byName["Glyph"]?.parentID == front.id)

        // Red at the top to blue at the bottom.
        let background = try #require(byName["Background"]?.asset?.image)
        #expect(pixel(background, 512, 2).redComponent > 0.95 && pixel(background, 512, 1021).blueComponent > 0.95)

        // 100 px drawn at twice its size, its center moved right 100 and down 200, green, half opacity, multiplying.
        let glyph = try #require(byName["Glyph"])
        #expect(glyph.transform.size == CGSize(width: 200, height: 200))
        #expect(glyph.transform.center == CGPoint(x: 612, y: 712))
        #expect(glyph.opacity == 0.5 && glyph.blendMode == .multiply)
        let green = pixel(try #require(glyph.asset?.image), 50, 50)
        #expect(green.greenComponent > 0.95 && green.redComponent < 0.05 && green.blueComponent < 0.05)

        // An SVG drawn at the size it's shown, hidden as it was.
        let shape = try #require(byName["shape"])
        #expect(!shape.isVisible && shape.transform.size == CGSize(width: 200, height: 100))
        #expect(shape.asset?.image.width == 200 && shape.transform.center == CGPoint(x: 512, y: 512))
    }

    @Test func aSavedIconOpensAgainWithItsLayers() async throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        func solid(_ color: CGColor) throws -> CGImage {
            let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(color)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            return try #require(context.makeImage())
        }
        let red = try solid(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), blue = try solid(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        let base = ProjectLayerRecord(id: UUID(), name: "Base", isVisible: true,
                                      transform: LayerTransform(origin: .zero, size: CGSize(width: 8, height: 8)), imageFile: "base.png")
        let mark = ProjectLayerRecord(id: UUID(), name: "Mark", isVisible: true,
                                      transform: LayerTransform(origin: .zero, size: CGSize(width: 4, height: 4)), imageFile: "mark.png")
        let snapshot = ProjectSnapshot(manifest: ProjectManifest(documentID: UUID(), width: 8, height: 8, activeLayerID: nil, layers: [base, mark]),
                                       images: [base.id: ImportedImage(image: red, thumbnail: red, name: "Base"),
                                                mark.id: ImportedImage(image: blue, thumbnail: blue, name: "Mark")])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RoundTrip-\(UUID()).icon")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ImageExporter.shared.exportIconComposer(snapshot, to: url)

        let imported = try await ImageImporter.shared.loadIconComposer(url).makeImport()
        // One group, so no folder: the layers sit at the top level over Icon Composer's white.
        #expect(imported.layers.map(\.name) == ["Background", "Base", "Mark"])
        #expect(imported.layers.allSatisfy { $0.parentID == nil && !$0.isGroup })
        let mark2 = try #require(imported.layers.last)
        #expect(mark2.transform == LayerTransform(origin: .zero, size: CGSize(width: 1024, height: 1024)))
        let image = try #require(mark2.asset?.image)
        #expect(pixel(image, 256, 256).blueComponent > 0.95 && pixel(image, 768, 768).alphaComponent == 0)
        #expect(pixel(try #require(imported.layers.first?.asset?.image), 10, 10).redComponent > 0.99)
    }

    @Test func aFilledLayerKeepsItsShapeTheRightWayUp() async throws {
        let url = try icon("""
        { "fill" : "none", "groups" : [ { "layers" : [
            { "image-name" : "top.png", "name" : "Top", "fill" : { "solid" : "srgb:0.00000,0.00000,1.00000,1.00000" } } ] } ] }
        """) { assets in
            // Opaque in its top half only.
            let context = try #require(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 40,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 5, width: 10, height: 5))
            let destination = try #require(CGImageDestinationCreateWithURL(assets.appendingPathComponent("top.png") as CFURL,
                                                                          "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let imported = try await ImageImporter.shared.loadIconComposer(url).makeImport()
        // No background with a fill of "none".
        #expect(imported.layers.map(\.name) == ["Top"])
        let image = try #require(imported.layers.first?.asset?.image)
        #expect(pixel(image, 5, 1).blueComponent > 0.95 && pixel(image, 5, 1).alphaComponent == 1)
        #expect(pixel(image, 5, 8).alphaComponent == 0)
    }

    @Test func specializationsGiveTheLightMacOSIcon() async throws {
        let url = try icon("""
        { "fill" : { "solid" : "srgb:1.00000,1.00000,1.00000,1.00000" },
          "fill-specializations" : [ { "appearance" : "dark", "value" : { "solid" : "srgb:0.00000,0.00000,0.00000,1.00000" } } ],
          "groups" : [ { "layers" : [
            { "image-name" : "dot.png", "name" : "Square Only Hidden",
              "hidden-specializations" : [ { "value" : false }, { "idiom" : "square", "value" : true } ] },
            { "image-name" : "dot.png", "name" : "Specialized",
              "opacity" : 1, "opacity-specializations" : [ { "appearance" : "dark", "value" : 0.2 } ],
              "fill-specializations" : [ { "value" : { "solid" : "srgb:1.00000,0.00000,0.00000,1.00000" } },
                                         { "appearance" : "tinted", "value" : { "solid" : "srgb:0.00000,0.00000,1.00000,1.00000" } } ],
              "position" : { "scale" : 1, "translation-in-points" : [ 0, 0 ] },
              "position-specializations" : [ { "idiom" : "watchOS", "value" : { "scale" : 3, "translation-in-points" : [ 50, 50 ] } },
                                             { "idiom" : "macOS", "value" : { "scale" : 2, "translation-in-points" : [ 10, 0 ] } },
                                             { "idiom" : "square", "value" : { "scale" : 4, "translation-in-points" : [ 0, 0 ] } } ] }
          ] } ] }
        """) { assets in
            try writePNG(assets.appendingPathComponent("dot.png"), side: 10, CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        }
        defer { try? FileManager.default.removeItem(at: url) }
        let imported = try await ImageImporter.shared.loadIconComposer(url).makeImport()
        let byName = Dictionary(uniqueKeysWithValues: imported.layers.map { ($0.name, $0) })
        // The light background, not the dark one.
        #expect(pixel(try #require(byName["Background"]?.asset?.image), 5, 5).redComponent > 0.99)
        // Hidden on square icons, though shown elsewhere.
        #expect(byName["Square Only Hidden"]?.isVisible == false)
        // The light opacity and fill; macOS's position over square's and watchOS's.
        let specialized = try #require(byName["Specialized"])
        #expect(specialized.opacity == 1)
        let red = pixel(try #require(specialized.asset?.image), 5, 5)
        #expect(red.redComponent > 0.99)
        #expect(red.greenComponent < 0.01)
        #expect(red.blueComponent < 0.01)
        #expect(specialized.transform.size == CGSize(width: 20, height: 20) && specialized.transform.center == CGPoint(x: 522, y: 512))
    }

    @Test func colorsReadTheirSpaceAndRejectWhatTheyCantRead() throws {
        let p3 = try #require(IconComposerFile.color("display-p3:1.00000,0.50000,0.00000,1.00000"))
        #expect(p3.colorSpace?.name == CGColorSpace.displayP3 && p3.components == [1, 0.5, 0, 1])
        #expect(IconComposerFile.color("srgb:1,0,0") == nil)
        #expect(IconComposerFile.color("cmyk:0,0,0,0,1") == nil)
        #expect(IconComposerFile.color("nonsense") == nil)
        #expect(IconComposerFile.blendMode("plus-lighter") == .linearDodge && IconComposerFile.blendMode("unknown") == .normal)
    }

    @Test func aDamagedIconIsntOpened() async throws {
        let url = try icon("{ not json") { _ in }
        defer { try? FileManager.default.removeItem(at: url) }
        await #expect(throws: ImageImportError.self) { try await ImageImporter.shared.loadIconComposer(url) }
    }
}

@MainActor
struct IconGuideTests {
    @Test func anySquareCanvasHasThem() {
        #expect(IconGuides.fits(CGSize(width: 1024, height: 1024)))
        #expect(IconGuides.fits(CGSize(width: 512, height: 512)) && IconGuides.fits(CGSize(width: 2048, height: 2048)))
        #expect(!IconGuides.fits(CGSize(width: 1024, height: 1023)))
        #expect(!IconGuides.fits(.zero))
    }

    @Test func theGuidesScaleWithTheCanvas() {
        for side: CGFloat in [512, 1024, 2048] {
            let canvas = CGRect(x: 0, y: 0, width: side, height: side)
            #expect(IconGuides.lines(side: side).boundingBoxOfPath.equalTo(canvas))
            let shape = IconGuides.shape(side: side)
            #expect(shape.boundingBoxOfPath.insetBy(dx: -0.5, dy: -0.5).contains(canvas.insetBy(dx: 0.5, dy: 0.5)))
            // The shape's corners are cut away; its edges' middles aren't.
            #expect(!shape.contains(CGPoint(x: side / 100, y: side / 100)))
            #expect(shape.contains(CGPoint(x: side / 2, y: 2)) && shape.contains(CGPoint(x: 2, y: side / 2)))
        }
        // On Icon Composer's own canvas, its circles.
        #expect(IconGuides.radii.map { ($0 * 1024).rounded() } == [411, 256, 102])
    }

    @Test func turningThemOnNeedsASquareCanvas() async {
        let session = EditorSession()
        let projects = ProjectController(session: session)
        session.createDocument(width: 512, height: 512)
        await projects.showIconGuides(true)
        #expect(session.showsIconGuides)
        await projects.showIconGuides(false)
        #expect(!session.showsIconGuides)
    }
}
