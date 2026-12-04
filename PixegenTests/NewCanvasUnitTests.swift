import CoreGraphics
import Foundation
import Testing
@testable import Pixegen

@MainActor struct NewCanvasUnitTests {
    /// Print sizes turn into pixels at the DPI: US Letter at 300 DPI is 2550 × 3300.
    @Test func printSizesBecomePixelsAtTheDPI() {
        #expect(NewCanvasUnit.inches.pixels("8.5", resolution: 300) == 2550)
        #expect(NewCanvasUnit.inches.pixels("11", resolution: 300) == 3300)
        #expect(NewCanvasUnit.millimeters.pixels("210", resolution: 300) == 2480, "A4's width")
        #expect(NewCanvasUnit.centimeters.pixels("2,54", resolution: 72) == 72, "a comma works as the decimal point")
        #expect(NewCanvasUnit.pixels.pixels("1920", resolution: 300) == 1920, "pixels ignore the DPI")
        #expect(NewCanvasUnit.pixels.pixels("19.5", resolution: 72) == nil, "pixels are whole")
        #expect(NewCanvasUnit.inches.pixels("200", resolution: 300) == nil, "60,000 pixels is past the side limit")
        #expect(NewCanvasUnit.inches.pixels("0", resolution: 300) == nil)
    }

    /// Switching units writes the same canvas another way, and the pill steps px → in → cm → mm → px.
    @Test func unitsRoundTripAndCycle() {
        #expect(NewCanvasUnit.inches.text(1920, resolution: 72) == "26.67")
        #expect(NewCanvasUnit.inches.text(2550, resolution: 300) == "8.5")
        #expect(NewCanvasUnit.millimeters.text(2480, resolution: 300) == "209.97")
        for unit in NewCanvasUnit.allCases where unit != .pixels {
            #expect(unit.pixels(unit.text(2550, resolution: 300), resolution: 300) == 2550, "\(unit)")
        }
        #expect(NewCanvasUnit.allCases.map(\.next) == [.inches, .centimeters, .millimeters, .pixels])
    }

    /// Resolution is typed in pixels per inch or per centimeter and kept per inch: 72 per inch is 28.35 per cm.
    @Test func resolutionConvertsBetweenInchesAndCentimeters() {
        #expect(ResolutionUnit.perInch.pixelsPerInch("72") == 72)
        #expect(ResolutionUnit.perCentimeter.text(72) == "28.35")
        #expect(ResolutionUnit.perInch.text(300) == "300")
        #expect(abs((ResolutionUnit.perCentimeter.pixelsPerInch("118,11") ?? 0) - 300) < 0.01, "a comma works as the decimal point")
        #expect(ResolutionUnit.perInch.pixelsPerInch("0") == nil)
        #expect(ResolutionUnit.perInch.pixelsPerInch("9601") == nil)
        #expect(ResolutionUnit.perCentimeter.pixelsPerInch("3780") == nil, "past 9,600 per inch")
        #expect(ResolutionUnit.perCentimeter.pixelsPerInch("0.4") != nil && ResolutionUnit.perCentimeter.pixelsPerInch("3779") != nil,
                "the limits the message gives are allowed")
    }

    /// Screens, devices, social, then square app icons. Studio Display sits with the screens; YouTube is 720p.
    @Test func presetsAreGroupedLikeTheNewCanvasTabs() throws {
        #expect(CanvasPreset.groups.map { $0.map(\.title) } == [
            ["4K UHD", "1440p", "1080p", "Studio Display"],
            ["iPhone 18 Pro", "iPhone 18 Pro Max", "MacBook Pro 14″", "MacBook Pro 16″"],
            ["Instagram Square", "Instagram Portrait", "Instagram Story", "YouTube Thumb"],
            ["Mac Icon 1024", "Mac Icon 512", "Mac Icon 256"],
        ])
        #expect(CanvasPreset.groups.last?.allSatisfy { $0.width == $0.height } == true)
        let youtube = try #require(CanvasPreset.all.first { $0.id == "youtube" })
        #expect(youtube.width == 1280 && youtube.height == 720)
        #expect(CanvasPresetCategory.all.builtInGroups == [.screens, .devices, .social, .icons])
        #expect(CanvasPresetCategory.mine.builtInGroups.isEmpty)
        #expect(CanvasPresetCategory.all.showsCustom && CanvasPresetCategory.all.showsMine)
        #expect(!CanvasPresetCategory.screens.showsMine && CanvasPresetCategory.mine.showsCustom == false)
    }

    /// The preview names a tidy ratio and fits the page into the well. An awkward phone size stays unnamed.
    @Test func canvasFormatDescribesThePreview() {
        #expect(CanvasSizeFormat.orientationLabel(width: 1920, height: 1080) == "Landscape · 16:9")
        #expect(CanvasSizeFormat.orientationLabel(width: 1080, height: 1920) == "Portrait · 9:16")
        #expect(CanvasSizeFormat.orientationLabel(width: 1080, height: 1080) == "Square · 1:1")
        #expect(CanvasSizeFormat.aspect(width: 1206, height: 2622) == nil)
        #expect(CanvasSizeFormat.previewSize(width: 1920, height: 1080) == CGSize(width: 228, height: 128))
    }

    /// Typing a size selects Custom and remembers it. A preset fills the fields without forgetting that size,
    /// and turning the preset on its side keeps the card selected.
    @Test func choosingAPresetKeepsTheCustomSize() throws {
        var draft = NewCanvasDraft.initial
        #expect(draft.selection == .builtIn("1080p"))
        #expect(draft.summary == "1920 × 1080 px · 72 ppi · Transparent")
        #expect(NewCanvasDraft.startingCustomColor.hex == "E8553D")
        draft.editWidth("800")
        draft.editHeight("400")
        #expect(draft.selection == .custom)
        #expect(draft.customWidth == 800 && draft.customHeight == 400)
        let phone = try #require(CanvasPreset.all.first { $0.id == "iphone" })
        draft.choose(phone)
        #expect(draft.widthText == "1206" && draft.customWidth == 800 && draft.customHeight == 400)
        draft.chooseCustom()
        #expect(draft.widthText == "800" && draft.heightText == "400")
        draft.makePortrait()
        #expect(draft.widthText == "400" && draft.heightText == "800")
        draft.choose(phone)
        draft.makePortrait()
        #expect(draft.widthText == "1206", "already portrait, so the button does nothing")
        draft.makeLandscape()
        #expect(draft.widthText == "2622" && draft.heightText == "1206")
        #expect(draft.selection == .builtIn("iphone"))
        draft.editWidth("0")
        #expect(!draft.canCreate)
    }

    /// A finished hex color becomes the custom background. A partial entry only changes the field.
    @Test func backgroundHexWaitsForSixDigits() {
        var draft = NewCanvasDraft.initial
        draft.choose(background: .gray)
        #expect(draft.hexText == "808080" && draft.background.name == "Mid gray")
        draft.editHex("#ff00zz")
        #expect(draft.background == .gray)
        #expect(draft.hexText == "FF00")
        draft.editHex("ff0000")
        #expect(draft.hexText == "FF0000")
        guard case .custom(let color) = draft.background else {
            Issue.record("Expected a custom color")
            return
        }
        #expect(color.hex == "FF0000")
    }

    /// Removing the selected saved size falls back to Custom and remembers the size that was showing.
    @Test func removingTheSelectedPresetFallsBackToCustom() {
        var draft = NewCanvasDraft.initial
        let id = UUID()
        draft.choose(CanvasSizePreset(id: id, name: "Banner", width: 1600, height: 400))
        draft.removedUserPreset(UUID())
        #expect(draft.selection == .user(id))
        draft.removedUserPreset(id)
        #expect(draft.selection == .custom)
        #expect(draft.customWidth == 1600 && draft.customHeight == 400)
        #expect(draft.customDetail == "1600 × 400")
    }

    /// A blank name takes the size. Saved presets come back from the defaults they were written to.
    @Test func myPresetsAreRemembered() {
        let suite = "MyCanvasPresets-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CanvasSizePresetStore(defaults: defaults)
        let preset = store.add(name: "  ", width: 800, height: 600)
        #expect(preset.name == "800 × 600")
        let named = store.add(name: " Banner ", width: 1600, height: 400)
        #expect(named.name == "Banner")
        let reloaded = CanvasSizePresetStore(defaults: defaults)
        #expect(reloaded.presets == [preset, named])
        reloaded.remove(preset.id)
        #expect(CanvasSizePresetStore(defaults: defaults).presets == [named])
        reloaded.rename(named.id, to: "  Poster  ")
        #expect(CanvasSizePresetStore(defaults: defaults).presets.first?.name == "Poster")
        reloaded.rename(named.id, to: "   ")
        #expect(CanvasSizePresetStore(defaults: defaults).presets.first?.name == "Poster")
        reloaded.rename(named.id, to: String(repeating: "A", count: 250))
        #expect(CanvasSizePresetStore(defaults: defaults).presets.first?.name.count == 200)
    }

    /// The chosen DPI is the document's, and goes into the saved project and exports.
    @Test func newProjectKeepsItsResolution() throws {
        let session = EditorSession()
        session.createNewProject(width: 2550, height: 3300, resolution: 300)
        #expect(session.document?.resolution == 300)
        #expect(try #require(session.projectSnapshot()).manifest.resolution == 300)
    }

    /// White, black, gray, and a custom color start the canvas with a Background layer of that color, in full-size
    /// pixels; transparent with an empty layer.
    @Test func backgroundFillsTheFirstLayer() throws {
        for (background, value) in [(NewCanvasBackground.white, UInt8(255)), (.black, 0), (.gray, 128)] {
            let session = EditorSession()
            session.createNewProject(width: 40, height: 30, background: background.color)
            let layer = try #require(session.document?.layers.first)
            #expect(layer.name == "Background")
            let image = try #require(layer.asset?.image)
            #expect(image.width == 40 && image.height == 30)
            let pixels = try BrushRaster.copy(image)
            let data = try #require(pixels.data).assumingMemoryBound(to: UInt8.self)
            #expect(data[0] == value && data[3] == 255 && data[(29 * pixels.bytesPerRow) + 39 * 4] == value)
        }
        let custom = EditorSession()
        custom.createNewProject(width: 40, height: 30, background: NewCanvasBackground.custom(PaletteColor(red: 1, green: 0, blue: 0)).color)
        let customPixels = try BrushRaster.copy(try #require(custom.document?.layers.first?.asset?.image))
        let customData = try #require(customPixels.data).assumingMemoryBound(to: UInt8.self)
        #expect(customData[0] == 255 && customData[1] == 0 && customData[2] == 0 && customData[3] == 255)
        let session = EditorSession()
        session.createNewProject(width: 40, height: 30, background: NewCanvasBackground.transparent.color)
        #expect(session.document?.layers.first?.asset == nil, "an empty layer, with no pixels until painted")
    }
}
