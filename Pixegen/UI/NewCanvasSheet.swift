import SwiftUI
import AppKit
import ImageIO

/// The units New Canvas sizes can be typed in. Print units turn into pixels at the chosen DPI.
nonisolated enum NewCanvasUnit: String, CaseIterable, Sendable {
    case pixels = "px", inches = "in", centimeters = "cm", millimeters = "mm"

    /// The unit written out.
    var name: String {
        switch self {
        case .pixels: "Pixels"
        case .inches: "Inches"
        case .centimeters: "Centimeters"
        case .millimeters: "Millimeters"
        }
    }
    /// The next unit: px → in → cm → mm → px.
    var next: NewCanvasUnit { Self.allCases[(Self.allCases.firstIndex(of: self)! + 1) % Self.allCases.count] }
    private var perInch: Double? {
        switch self {
        case .pixels: nil
        case .inches: 1
        case .centimeters: 2.54
        case .millimeters: 25.4
        }
    }
    /// Whole pixels for a typed size, or nil when it isn't a size a canvas can have.
    func pixels(_ text: String, resolution: Double) -> Int? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              value.isFinite, value > 0 else { return nil }
        let pixels = perInch.map { (value / $0 * resolution).rounded() } ?? value
        guard pixels == pixels.rounded(), (1...Double(DocumentLimits.maxSide)).contains(pixels) else { return nil }
        return Int(pixels)
    }
    /// A pixel size written in this unit: whole pixels, or print sizes to two decimals at most.
    func text(_ pixels: Int, resolution: Double) -> String {
        guard let perInch else { return String(pixels) }
        return (Double(pixels) / resolution * perInch).formatted(.number.precision(.fractionLength(0...2)).grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX")))
    }
}

/// The units New Canvas's resolution can be typed in. The document keeps it in pixels per inch.
nonisolated enum ResolutionUnit: String, CaseIterable, Sendable {
    case perInch = "pixels/inch", perCentimeter = "pixels/cm"

    private var perInch: Double { self == .perInch ? 1 : 2.54 }
    /// Pixels per inch for a typed resolution, or nil when it isn't one a document can have (1 to 9,600 per inch).
    func pixelsPerInch(_ text: String) -> Double? {
        guard let value = Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")),
              value.isFinite, value > 0 else { return nil }
        let resolution = value * perInch
        return (1...9600).contains(resolution) ? resolution : nil
    }
    /// The resolutions a document can have, written for a message, rounded inward.
    var limits: String { self == .perInch ? "1 to 9,600 pixels/inch" : "0.4 to 3,779 pixels/cm" }
    /// A resolution written in this unit, to two decimals at most.
    func text(_ pixelsPerInch: Double) -> String {
        (pixelsPerInch / perInch).formatted(.number.precision(.fractionLength(0...2)).grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX")))
    }
}

/// What a new canvas starts as. A color fills the first layer; transparent leaves it empty.
nonisolated enum NewCanvasBackground: Equatable, Sendable {
    case transparent, white, black, gray
    case custom(PaletteColor)

    /// The color named under the swatches and in the summary.
    var name: String {
        switch self {
        case .transparent: "Transparent"
        case .white: "White"
        case .black: "Black"
        case .gray: "Mid gray"
        case .custom: "Custom color"
        }
    }
    /// Six hex digits, or nil for a see-through canvas. The field shows this without a `#`.
    var hex: String? {
        switch self {
        case .transparent: nil
        case .white: "FFFFFF"
        case .black: "000000"
        case .gray: "808080"
        case .custom(let color): color.hex
        }
    }
    var color: CGColor? {
        switch self {
        case .transparent: nil
        case .white: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        case .black: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
        case .gray: CGColor(srgbRed: 128 / 255.0, green: 128 / 255.0, blue: 128 / 255.0, alpha: 1)
        case .custom(let color): CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        }
    }
    /// The swatches beside the custom color well, in the order they appear.
    static let swatches: [NewCanvasBackground] = [.transparent, .white, .black, .gray]
}

/// The tabs above the preset gallery. All shows every group; the others show one.
nonisolated enum CanvasPresetCategory: String, CaseIterable, Identifiable, Sendable {
    case all, screens, devices, social, icons, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .screens: "Screens"
        case .devices: "Devices"
        case .social: "Social"
        case .icons: "App icons"
        case .mine: "My Presets"
        }
    }
    /// Built-in groups this tab shows, in gallery order. My Presets has none of them.
    var builtInGroups: [CanvasPresetCategory] {
        switch self {
        case .all: [.screens, .devices, .social, .icons]
        case .screens, .devices, .social, .icons: [self]
        case .mine: []
        }
    }
    /// Custom, the blank page, leads the All tab only.
    var showsCustom: Bool { self == .all }
    /// Saved sizes appear on All and on their own tab.
    var showsMine: Bool { self == .all || self == .mine }
}

/// New Canvas sizes: screens, devices, social formats, then app icons, in pixels, upright as usually held.
nonisolated struct CanvasPreset: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let width: Int
    let height: Int
    let category: CanvasPresetCategory

    static let screens: [CanvasPreset] = [
        CanvasPreset(id: "4k", title: "4K UHD", width: 3840, height: 2160, category: .screens),
        CanvasPreset(id: "1440p", title: "1440p", width: 2560, height: 1440, category: .screens),
        CanvasPreset(id: "1080p", title: "1080p", width: 1920, height: 1080, category: .screens),
        CanvasPreset(id: "studio", title: "Studio Display", width: 5120, height: 2880, category: .screens),
    ]
    static let devices: [CanvasPreset] = [
        CanvasPreset(id: "iphone", title: "iPhone 18 Pro", width: 1206, height: 2622, category: .devices),
        CanvasPreset(id: "iphone-max", title: "iPhone 18 Pro Max", width: 1320, height: 2868, category: .devices),
        CanvasPreset(id: "mbp14", title: "MacBook Pro 14″", width: 3024, height: 1964, category: .devices),
        CanvasPreset(id: "mbp16", title: "MacBook Pro 16″", width: 3456, height: 2234, category: .devices),
    ]
    static let social: [CanvasPreset] = [
        CanvasPreset(id: "ig-square", title: "Instagram Square", width: 1080, height: 1080, category: .social),
        CanvasPreset(id: "ig-portrait", title: "Instagram Portrait", width: 1080, height: 1350, category: .social),
        CanvasPreset(id: "ig-story", title: "Instagram Story", width: 1080, height: 1920, category: .social),
        CanvasPreset(id: "youtube", title: "YouTube Thumb", width: 1280, height: 720, category: .social),
    ]
    static let icons: [CanvasPreset] = [
        CanvasPreset(id: "icon1024", title: "Mac Icon 1024", width: 1024, height: 1024, category: .icons),
        CanvasPreset(id: "icon512", title: "Mac Icon 512", width: 512, height: 512, category: .icons),
        CanvasPreset(id: "icon256", title: "Mac Icon 256", width: 256, height: 256, category: .icons),
    ]
    /// Screens, devices, social, then app icons. The gallery and the tests share this order.
    static let groups: [[CanvasPreset]] = [screens, devices, social, icons]
    static let all: [CanvasPreset] = groups.flatMap { $0 }

    static func presets(in category: CanvasPresetCategory) -> [CanvasPreset] {
        switch category {
        case .screens: screens
        case .devices: devices
        case .social: social
        case .icons: icons
        case .all, .mine: []
        }
    }
}

/// How a pixel size is described beside the preview: Landscape · 16:9, or just Portrait when the ratio is awkward.
nonisolated enum CanvasSizeFormat {
    static func orientation(width: Int, height: Int) -> String {
        if width > height { "Landscape" } else if height > width { "Portrait" } else { "Square" }
    }
    /// A reduced ratio, when both sides stay readable. 1206 × 2622 is left off; 1920 × 1080 is 16:9.
    static func aspect(width: Int, height: Int) -> String? {
        guard width > 0, height > 0 else { return nil }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let divisor = gcd(width, height)
        let across = width / divisor
        let down = height / divisor
        guard across <= 32, down <= 32 else { return nil }
        return "\(across):\(down)"
    }
    static func orientationLabel(width: Int, height: Int) -> String {
        let name = orientation(width: width, height: height)
        guard let aspect = aspect(width: width, height: height) else { return name }
        return "\(name) · \(aspect)"
    }
    /// The page in the preview well, fitted to a 228 × 136 box and never smaller than 8 points.
    static func previewSize(width: Int, height: Int, fitting box: CGSize = CGSize(width: 228, height: 136)) -> CGSize {
        guard width > 0, height > 0, box.width > 0, box.height > 0 else { return CGSize(width: 8, height: 8) }
        let scale = min(box.width / CGFloat(width), box.height / CGFloat(height))
        return CGSize(width: max(8, (CGFloat(width) * scale).rounded()), height: max(8, (CGFloat(height) * scale).rounded()))
    }
}

/// A size the person saved from New Canvas. It shows on My Presets and under All.
nonisolated struct CanvasSizePreset: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var width: Int
    var height: Int

    /// A blank name takes the size, "800 × 600". A very long name is cut off so the card can still ellipsize it.
    static func named(_ name: String, width: Int, height: Int) -> CanvasSizePreset {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolved = trimmed.isEmpty ? "\(width) × \(height)" : trimmed
        return CanvasSizePreset(id: UUID(), name: String(resolved.prefix(200)), width: width, height: height)
    }
}

/// The person's saved canvas sizes, kept across launches the way slice export presets are.
@Observable final class CanvasSizePresetStore {
    static let shared = CanvasSizePresetStore()
    private static let key = "newCanvas.sizePresets"
    private(set) var presets: [CanvasSizePreset]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        presets = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([CanvasSizePreset].self, from: $0) } ?? []
    }

    @discardableResult
    func add(name: String, width: Int, height: Int) -> CanvasSizePreset {
        let preset = CanvasSizePreset.named(name, width: width, height: height)
        presets.append(preset)
        save()
        return preset
    }
    func remove(_ id: UUID) {
        presets.removeAll { $0.id == id }
        save()
    }
    /// A blank name is left as it was. A very long one is cut off, the same way a new preset's name is.
    func rename(_ id: UUID, to name: String) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        presets[index].name = String(trimmed.prefix(200))
        save()
    }
    private func save() {
        if let data = try? JSONEncoder().encode(presets) { defaults.set(data, forKey: Self.key) }
    }
}

/// The New Canvas fields and which preset card is selected. Editing a size leaves the built-in card and
/// remembers that size for Custom; turning a preset on its side keeps the card selected.
nonisolated struct NewCanvasDraft: Equatable, Sendable {
    var widthText: String
    var heightText: String
    /// The size Custom returns to. A built-in card doesn't overwrite it.
    var customWidth: Int
    var customHeight: Int
    var selection: Selection
    var resolution: Double
    var resolutionText: String
    var resolutionUnit: ResolutionUnit
    var background: NewCanvasBackground
    /// The color well's color, whether or not that well is the selected background.
    var customColor: PaletteColor
    var hexText: String

    enum Selection: Equatable, Sendable {
        case custom
        case builtIn(String)
        case user(UUID)
    }

    static let startingCustomColor = PaletteColor(red: 232 / 255.0, green: 85 / 255.0, blue: 61 / 255.0)
    static let initial = NewCanvasDraft(
        widthText: "1920", heightText: "1080", customWidth: 1920, customHeight: 1080, selection: .builtIn("1080p"),
        resolution: 72, resolutionText: "72", resolutionUnit: .perInch, background: .transparent,
        customColor: startingCustomColor, hexText: "")

    var pixelWidth: Int? { NewCanvasUnit.pixels.pixels(widthText, resolution: resolution) }
    var pixelHeight: Int? { NewCanvasUnit.pixels.pixels(heightText, resolution: resolution) }
    var resolutionIsValid: Bool { resolutionUnit.pixelsPerInch(resolutionText) != nil }
    var canCreate: Bool { pixelWidth != nil && pixelHeight != nil && resolutionIsValid }

    var dimensionLabel: String {
        guard let width = pixelWidth, let height = pixelHeight else { return "— × —" }
        return "\(width) × \(height) px"
    }
    var orientationLabel: String {
        CanvasSizeFormat.orientationLabel(width: pixelWidth ?? customWidth, height: pixelHeight ?? customHeight)
    }
    var previewSize: CGSize {
        CanvasSizeFormat.previewSize(width: pixelWidth ?? customWidth, height: pixelHeight ?? customHeight)
    }
    var summary: String {
        if !resolutionIsValid { return "Enter a resolution from \(resolutionUnit.limits)." }
        guard let width = pixelWidth, let height = pixelHeight else {
            return "Enter whole numbers from 1 to \(DocumentLimits.maxSide.formatted()) pixels."
        }
        let ppi = resolution.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)
            .locale(Locale(identifier: "en_US_POSIX")))
        return "\(width) × \(height) px · \(ppi) ppi · \(background.name)"
    }
    var summaryIsError: Bool { !canCreate }
    /// What the Custom card says: the size while it's selected, otherwise that it's any size.
    var customDetail: String {
        guard selection == .custom else { return "Any size" }
        if let width = pixelWidth, let height = pixelHeight { return "\(width) × \(height)" }
        return "\(customWidth) × \(customHeight)"
    }
    var previewLabel: String {
        let facing = CanvasSizeFormat.orientation(width: pixelWidth ?? customWidth, height: pixelHeight ?? customHeight)
        return "\(facing) document, \(dimensionLabel), background \(background.name.lowercased())"
    }

    mutating func editWidth(_ text: String) { edit(\.widthText, text) }
    mutating func editHeight(_ text: String) { edit(\.heightText, text) }
    private mutating func edit(_ keyPath: WritableKeyPath<NewCanvasDraft, String>, _ text: String) {
        self[keyPath: keyPath] = text
        selection = .custom
        if let width = pixelWidth, let height = pixelHeight {
            customWidth = width
            customHeight = height
        }
    }
    mutating func choose(_ preset: CanvasPreset) {
        selection = .builtIn(preset.id)
        widthText = String(preset.width)
        heightText = String(preset.height)
    }
    mutating func choose(_ preset: CanvasSizePreset) {
        selection = .user(preset.id)
        widthText = String(preset.width)
        heightText = String(preset.height)
    }
    mutating func chooseCustom() {
        selection = .custom
        widthText = String(customWidth)
        heightText = String(customHeight)
    }
    mutating func applySaved(_ preset: CanvasSizePreset) { choose(preset) }
    /// Removing the selected saved size falls back to Custom, remembering the size that was showing.
    mutating func removedUserPreset(_ id: UUID) {
        guard case .user(let selected) = selection, selected == id else { return }
        selection = .custom
        if let width = pixelWidth, let height = pixelHeight {
            customWidth = width
            customHeight = height
        }
    }
    mutating func swapOrientation() {
        swap(&widthText, &heightText)
        swap(&customWidth, &customHeight)
    }
    mutating func makePortrait() {
        guard let width = pixelWidth, let height = pixelHeight, width > height else { return }
        swapOrientation()
    }
    mutating func makeLandscape() {
        guard let width = pixelWidth, let height = pixelHeight, height > width else { return }
        swapOrientation()
    }
    /// An image on the clipboard fills the fields and becomes the Custom size.
    mutating func applyClipboard(width: Int, height: Int) {
        widthText = String(width)
        heightText = String(height)
        customWidth = width
        customHeight = height
        selection = .custom
    }
    mutating func editResolution(_ text: String) {
        resolutionText = text
        if let value = resolutionUnit.pixelsPerInch(text) { resolution = value }
    }
    mutating func choose(resolutionUnit unit: ResolutionUnit) {
        resolutionUnit = unit
        resolutionText = unit.text(resolution)
    }
    mutating func choose(background: NewCanvasBackground) {
        self.background = background
        hexText = background.hex ?? ""
    }
    /// A finished hex color becomes the custom background. A partial entry only changes the field.
    mutating func editHex(_ raw: String) {
        let cleaned = String(raw.uppercased().filter(\.isHexDigit).prefix(6))
        hexText = cleaned
        guard cleaned.count == 6, let color = PaletteColor(hex: cleaned) else { return }
        customColor = color.quantized
        background = .custom(customColor)
    }
    mutating func chooseCustomColor(_ color: PaletteColor) {
        let color = color.quantized
        customColor = color
        background = .custom(color)
        hexText = color.hex
    }
}

private enum NewCanvasField: Hashable { case width, height, presetName, presetWidth, presetHeight }

private struct PresetForm: Equatable {
    var name = ""
    var width: String
    var height: String
}

/// The colors of the New Canvas card. The app is dark, and the mock spells these out.
private enum NewCanvasChrome {
    private static func rgb(_ red: Double, _ green: Double, _ blue: Double) -> Color {
        Color(red: red / 255, green: green / 255, blue: blue / 255)
    }
    static let sheet = rgb(38, 38, 38)
    static let border = rgb(56, 56, 56)
    static let hairline = rgb(51, 51, 51)
    static let panel = rgb(34, 34, 34)
    static let field = rgb(46, 46, 46)
    static let fieldBorder = rgb(58, 58, 58)
    static let ink = rgb(242, 242, 242)
    static let cardInk = rgb(236, 236, 236)
    static let secondary = rgb(154, 154, 154)
    static let label = rgb(181, 181, 181)
    static let muted = rgb(143, 143, 143)
    static let tabSelected = rgb(58, 58, 58)
    static let tabIdle = rgb(168, 168, 168)
    static let tabTrack = rgb(30, 30, 30)
    static let previewWell = rgb(26, 26, 26)
    static let previewBorder = rgb(48, 48, 48)
    static let card = rgb(42, 42, 42)
    static let cardSelected = rgb(43, 52, 70)
    static let accent = rgb(37, 99, 235)
    static let accentRing = rgb(59, 130, 246)
    static let button = rgb(54, 54, 54)
    static let formField = rgb(31, 38, 51)
    static let formBorder = rgb(68, 80, 106)
    static let formLabel = rgb(196, 207, 224)
    static let formCancel = rgb(58, 67, 88)
    static let dash = rgb(74, 74, 74)
}

struct NewCanvasSheet: View {
    let session: EditorSession
    var onCreate: ((Int, Int, Double, CGColor?) -> Void)? = nil
    var onOpen: (() -> Void)? = nil
    @State private var draft = NewCanvasDraft.initial
    @State private var category = CanvasPresetCategory.all
    @State private var store = CanvasSizePresetStore.shared
    @State private var form: PresetForm?
    /// A saved preset's name is being edited, so Return renames it instead of creating the canvas.
    @State private var renamingPreset = false
    /// The clipboard's change count when its size was last offered, so one copy fills the fields only once and a size
    /// typed over it stays.
    @State private var offeredClipboard: Int?
    @FocusState private var focusedField: NewCanvasField?

    private var formVisible: Bool { form != nil && category.showsMine }
    /// Return creates the canvas only when a name isn't being typed.
    private var returnCreatesCanvas: Bool { !formVisible && !renamingPreset }
    private var formWidth: Int? { form.flatMap { NewCanvasUnit.pixels.pixels($0.width, resolution: 72) } }
    private var formHeight: Int? { form.flatMap { NewCanvasUnit.pixels.pixels($0.height, resolution: 72) } }
    private var formCanSave: Bool { formWidth != nil && formHeight != nil }
    private var formPlaceholder: String {
        guard let width = formWidth, let height = formHeight else { return "Preset name" }
        return "\(width) × \(height)"
    }

    var body: some View {
        GeometryReader { geo in
            let width = min(1000, max(0, geo.size.width - 48))
            let height = max(0, geo.size.height - 40)
            card(width: width, height: height)
                .frame(width: width, height: height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .disabled(session.isImporting || session.showsBusy)
        .onAppear(perform: appear)
        // Something copied in another app while this screen was up.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            offerClipboardSize()
        }
    }

    private func card(width: CGFloat, height: CGFloat) -> some View {
        let sideBySide = width >= 680
        return VStack(spacing: 0) {
            NewCanvasHeader(category: $category).fixedSize(horizontal: false, vertical: true)
            GeometryReader { proxy in
                if sideBySide {
                    HStack(spacing: 0) {
                        ScrollView { settings.padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24)) }
                            .frame(width: 332, height: proxy.size.height)
                            .background(NewCanvasChrome.panel)
                        NewCanvasDivider()
                        ScrollView { gallery.padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24)) }
                            .frame(width: max(0, proxy.size.width - 333), height: proxy.size.height)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            settings.padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(NewCanvasChrome.panel)
                            gallery.padding(EdgeInsets(top: 18, leading: 24, bottom: 24, trailing: 24))
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                }
            }
            footer.fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: width, height: height)
        .background(NewCanvasChrome.sheet)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(NewCanvasChrome.border, lineWidth: 1) }
        .shadow(color: .black.opacity(0.55), radius: 32, y: 24)
    }

    private var settings: some View { NewCanvasSettings(draft: $draft, focusedField: $focusedField) }

    private var gallery: some View {
        NewCanvasGallery(draft: $draft, form: $form, renamingPreset: $renamingPreset, category: category, store: store,
                         focusedField: $focusedField, placeholder: formPlaceholder, canSave: formCanSave,
                         onAdd: openForm, onSave: saveForm)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Open project") { onOpen?() }
                .buttonStyle(NewCanvasPillStyle())
                .accessibilityIdentifier("openProject")
            Button("Import image") { session.showsImporter = true }
                .buttonStyle(NewCanvasPillStyle())
                .accessibilityIdentifier("importImage")
            Spacer(minLength: 12)
            Text(draft.summary)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(draft.summaryIsError ? Color.orange : NewCanvasChrome.secondary)
                .lineLimit(1)
            createButton
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(NewCanvasChrome.sheet)
        .overlay(alignment: .top) { NewCanvasDivider(axis: .horizontal) }
    }

    @ViewBuilder private var createButton: some View {
        let button = Button("Create canvas", action: create)
            .buttonStyle(NewCanvasPillStyle(prominent: true))
            .disabled(!draft.canCreate)
            .opacity(draft.canCreate ? 1 : 0.45)
            .accessibilityIdentifier("createCanvas")
        if returnCreatesCanvas { button.configuredNativeShortcut(.return) } else { button }
    }

    private func appear() {
        offerClipboardSize()
        focusedField = .width
    }
    private func offerClipboardSize() {
        let pasteboard = EditorSession.pasteboard
        guard offeredClipboard != pasteboard.changeCount else { return }
        offeredClipboard = pasteboard.changeCount
        if let size = Self.clipboardDimensions(pasteboard) { draft.applyClipboard(width: size.width, height: size.height) }
    }
    private func create() {
        guard let width = draft.pixelWidth, let height = draft.pixelHeight, draft.resolutionIsValid else { return }
        if let onCreate { onCreate(width, height, draft.resolution, draft.background.color) }
        else { session.createDocument(width: width, height: height, emptyLayer: true, resolution: draft.resolution, background: draft.background.color) }
    }
    private func openForm() {
        let width = draft.pixelWidth ?? draft.customWidth
        let height = draft.pixelHeight ?? draft.customHeight
        form = PresetForm(width: String(width), height: String(height))
        if !category.showsMine { category = .mine }
        focusedField = .presetName
    }
    private func saveForm() {
        guard let form, let width = formWidth, let height = formHeight else { return }
        let preset = store.add(name: form.name, width: width, height: height)
        draft.applySaved(preset)
        self.form = nil
    }

    /// The pixel size of what's on the clipboard: an image file copied in the Finder, or else image data.
    static func clipboardDimensions(_ pasteboard: NSPasteboard = .general) -> (width: Int, height: Int)? {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        // A copied file also puts its icon on the clipboard as an image, whose size would mean nothing.
        if !urls.isEmpty {
            return urls.lazy.compactMap { CGImageSourceCreateWithURL($0 as CFURL, nil).flatMap(dimensions) }.first
        }
        // PNG and TIFF first, then whatever else is there that ImageIO reads (a JPEG or HEIC copied on its own).
        let readable = Set(CGImageSourceCopyTypeIdentifiers() as? [String] ?? [])
        let others = (pasteboard.types ?? []).filter { readable.contains($0.rawValue) }
        for type in [NSPasteboard.PasteboardType.png, .tiff] + others {
            if let data = pasteboard.data(forType: type),
               let source = CGImageSourceCreateWithData(data as CFData, nil), let size = dimensions(source) { return size }
        }
        return nil
    }

    /// An image's size as it's shown, turned by its orientation, when a canvas can be that size.
    private static func dimensions(_ source: CGImageSource) -> (width: Int, height: Int)? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = properties[kCGImagePropertyPixelWidth] as? Int,
              var height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        if let orientation = properties[kCGImagePropertyOrientation] as? Int, (5...8).contains(orientation) {
            swap(&width, &height)
        }
        guard CanvasDocument.validDimension(String(width)) != nil,
              CanvasDocument.validDimension(String(height)) != nil else { return nil }
        return (width, height)
    }
}

private struct NewCanvasDivider: View {
    var axis: Axis = .vertical
    var body: some View {
        Rectangle().fill(NewCanvasChrome.hairline)
            .frame(width: axis == .vertical ? 1 : nil, height: axis == .horizontal ? 1 : nil)
    }
}

private struct NewCanvasHeader: View {
    @Binding var category: CanvasPresetCategory
    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar(stacked: false)
            bar(stacked: true)
        }
        .padding(.horizontal, 24)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }
    private func bar(stacked: Bool) -> some View {
        let titles = VStack(alignment: .leading, spacing: 4) {
            Text("New canvas").font(.system(size: 20, weight: .semibold)).foregroundStyle(NewCanvasChrome.ink)
            Text("Pick a preset or set your own size.").font(.system(size: 13)).foregroundStyle(NewCanvasChrome.secondary)
        }
        let tabs = HStack(spacing: 2) {
            ForEach(CanvasPresetCategory.allCases) { item in
                let selected = category == item
                Button { category = item } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(selected ? Color.white : NewCanvasChrome.tabIdle)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(selected ? NewCanvasChrome.tabSelected : Color.clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("presetCategory." + item.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(NewCanvasChrome.tabTrack, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preset categories")
        return Group {
            if stacked {
                VStack(alignment: .leading, spacing: 12) {
                    titles
                    ScrollView(.horizontal) { tabs }.scrollIndicators(.hidden)
                }
            } else {
                HStack(alignment: .bottom, spacing: 16) { titles; Spacer(minLength: 12); tabs.fixedSize() }
            }
        }
    }
}

private struct NewCanvasSettings: View {
    @Binding var draft: NewCanvasDraft
    var focusedField: FocusState<NewCanvasField?>.Binding
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                preview
                HStack {
                    Text(draft.dimensionLabel).font(.system(size: 13, weight: .semibold).monospacedDigit()).foregroundStyle(NewCanvasChrome.ink)
                    Spacer(minLength: 8)
                    Text(draft.orientationLabel).font(.system(size: 13)).foregroundStyle(NewCanvasChrome.secondary).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .bottom, spacing: 10) {
                    dimension("Width", text: widthText, field: .width, identifier: "widthInput")
                    dimension("Height", text: heightText, field: .height, identifier: "heightInput")
                }
                HStack {
                    Text("Orientation").font(.system(size: 12)).foregroundStyle(NewCanvasChrome.label)
                    Spacer(minLength: 8)
                    orientationControl
                }
                HStack {
                    Text("Resolution").font(.system(size: 12)).foregroundStyle(NewCanvasChrome.label)
                    Spacer(minLength: 8)
                    resolutionControl
                }
            }
            .help("72 pixels/inch for screens, 300 for print. In pixels the resolution is only stored with the file.")
            VStack(alignment: .leading, spacing: 8) {
                Text("Background").font(.system(size: 12)).foregroundStyle(NewCanvasChrome.label)
                backgroundRow
                Text(draft.background.name).font(.system(size: 12)).foregroundStyle(NewCanvasChrome.secondary)
            }
            .padding(.top, 16)
            .overlay(alignment: .top) { NewCanvasDivider(axis: .horizontal) }
        }
    }

    private var preview: some View {
        ZStack {
            let size = draft.previewSize
            ZStack {
                if let color = draft.background.color { Color(cgColor: color) } else { Checkerboard(square: 12) }
            }
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 2, style: .continuous).strokeBorder(Color.white.opacity(0.18), lineWidth: 1) }
            .shadow(color: .black.opacity(0.55), radius: 14, y: 10)
            .animation(.easeInOut(duration: 0.25), value: size.width)
            .animation(.easeInOut(duration: 0.25), value: size.height)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 176)
        .background(NewCanvasChrome.previewWell, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NewCanvasChrome.previewBorder, lineWidth: 1) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(draft.previewLabel)
    }

    private var widthText: Binding<String> { Binding(get: { draft.widthText }, set: { draft.editWidth($0) }) }
    private var heightText: Binding<String> { Binding(get: { draft.heightText }, set: { draft.editHeight($0) }) }

    private func dimension(_ title: String, text: Binding<String>, field: NewCanvasField, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(NewCanvasChrome.label)
            HStack(spacing: 4) {
                TextField(title, text: text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(NewCanvasChrome.ink)
                    .focused(focusedField, equals: field)
                    .focusEffectDisabled()
                    .accessibilityIdentifier(identifier)
                Text("px").font(.system(size: 13)).foregroundStyle(NewCanvasChrome.muted)
            }
            .padding(.horizontal, 9)
            .frame(width: 92, height: 34)
            .background(NewCanvasChrome.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(NewCanvasChrome.fieldBorder, lineWidth: 1) }
        }
    }

    private var facing: String { CanvasSizeFormat.orientation(width: draft.pixelWidth ?? draft.customWidth, height: draft.pixelHeight ?? draft.customHeight) }

    private var orientationControl: some View {
        HStack(spacing: 2) {
            orientationButton("Portrait", selected: facing == "Portrait", wide: false) { draft.makePortrait() }
            orientationButton("Landscape", selected: facing == "Landscape", wide: true) { draft.makeLandscape() }
        }
        .padding(3)
        .background(NewCanvasChrome.previewWell, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Orientation")
    }
    private func orientationButton(_ label: String, selected: Bool, wide: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .strokeBorder(selected ? Color.white : NewCanvasChrome.muted, lineWidth: 1.5)
                .frame(width: wide ? 16 : 12, height: wide ? 12 : 16)
                .frame(width: 44, height: 28)
                .background(selected ? NewCanvasChrome.tabSelected : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var resolutionText: Binding<String> { Binding(get: { draft.resolutionText }, set: { draft.editResolution($0) }) }
    private var resolutionControl: some View {
        HStack(spacing: 6) {
            TextField("Resolution", text: resolutionText)
                .textFieldStyle(.plain)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(NewCanvasChrome.ink)
                .focusEffectDisabled()
                .padding(.horizontal, 8)
                .frame(width: 64, height: 30)
                .background(NewCanvasChrome.field, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NewCanvasChrome.fieldBorder, lineWidth: 1) }
                .accessibilityIdentifier("resolutionInput")
            Menu {
                ForEach(ResolutionUnit.allCases, id: \.self) { unit in
                    Button { draft.choose(resolutionUnit: unit) } label: {
                        if unit == draft.resolutionUnit { Label(unit.rawValue, systemImage: "checkmark") } else { Text(unit.rawValue) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(draft.resolutionUnit.rawValue)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(NewCanvasChrome.muted)
                }
                .font(.system(size: 13))
                .foregroundStyle(NewCanvasChrome.ink)
                .padding(.horizontal, 8)
                .frame(height: 30)
                .background(NewCanvasChrome.field, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NewCanvasChrome.fieldBorder, lineWidth: 1) }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("resolutionUnit")
            .accessibilityLabel("Resolution unit")
        }
    }

    private var customSelected: Bool { if case .custom = draft.background { true } else { false } }
    private var backgroundRow: some View {
        HStack(spacing: 8) {
            ForEach(NewCanvasBackground.swatches, id: \.name) { swatch in
                BackgroundSwatch(background: swatch, selected: draft.background == swatch) { draft.choose(background: swatch) }
            }
            CustomColorSwatch(color: draft.customColor, selected: customSelected) { draft.chooseCustomColor($0) }
            Spacer(minLength: 4)
            hexField
        }
    }
    private var hexText: Binding<String> { Binding(get: { draft.hexText }, set: { draft.editHex($0) }) }
    private var hexField: some View {
        HStack(spacing: 6) {
            Text("#").font(.system(size: 13, design: .monospaced)).foregroundStyle(NewCanvasChrome.muted)
            TextField("", text: hexText)
                .textFieldStyle(.plain)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(NewCanvasChrome.ink)
                .focusEffectDisabled()
                .accessibilityLabel("Background hex")
                .accessibilityIdentifier("backgroundHex")
        }
        .padding(.horizontal, 8)
        .frame(width: 86, height: 30)
        .background(NewCanvasChrome.field, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NewCanvasChrome.fieldBorder, lineWidth: 1) }
    }
}

private struct NewCanvasGallery: View {
    @Binding var draft: NewCanvasDraft
    @Binding var form: PresetForm?
    @Binding var renamingPreset: Bool
    let category: CanvasPresetCategory
    let store: CanvasSizePresetStore
    var focusedField: FocusState<NewCanvasField?>.Binding
    let placeholder: String
    let canSave: Bool
    let onAdd: () -> Void
    let onSave: () -> Void

    private var showingForm: Bool { form != nil }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if category.showsCustom { customSection }
            ForEach(category.builtInGroups) { group in builtInSection(group) }
            if category.showsMine { mineSection }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PresetSectionHeader(title: "Start blank")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 8)], alignment: .leading, spacing: 8) {
                PresetCard(title: "Custom", detail: draft.customDetail, portrait: draft.customHeight > draft.customWidth,
                           dashed: true, selected: draft.selection == .custom) { draft.chooseCustom() }
            }
        }
    }
    private func builtInSection(_ group: CanvasPresetCategory) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            PresetSectionHeader(title: group.title)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(CanvasPreset.presets(in: group)) { preset in
                    PresetCard(title: preset.title, detail: "\(preset.width) × \(preset.height)",
                               portrait: preset.height > preset.width, dashed: false,
                               selected: draft.selection == .builtIn(preset.id)) { draft.choose(preset) }
                }
            }
        }
    }
    private var mineSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            PresetSectionHeader(title: "My Presets", add: showingForm ? nil : onAdd)
            if showingForm { presetForm }
            if !showingForm, store.presets.isEmpty, category == .mine {
                Text("Save the sizes you use often. They'll show up here and under All.")
                    .font(.system(size: 13)).foregroundStyle(NewCanvasChrome.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 196), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(store.presets) { preset in
                    PresetCard(title: preset.name, detail: "\(preset.width) × \(preset.height)",
                               portrait: preset.height > preset.width, dashed: false,
                               selected: draft.selection == .user(preset.id), removable: true,
                               pick: { draft.choose(preset) },
                               remove: {
                                   store.remove(preset.id)
                                   draft.removedUserPreset(preset.id)
                               },
                               rename: { store.rename(preset.id, to: $0) },
                               onEditingChange: { renamingPreset = $0 })
                    .accessibilityIdentifier("userPreset." + preset.id.uuidString)
                }
                if !showingForm { NewPresetCard(action: onAdd) }
            }
        }
    }

    private var presetForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                formName
                formDimension("Width", key: \.width, field: .presetWidth)
                formDimension("Height", key: \.height, field: .presetHeight)
            }
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { form = nil }
                    .buttonStyle(NewCanvasPillStyle(fill: NewCanvasChrome.formCancel))
                    .configuredNativeShortcut(.escape)
                Button("Save preset", action: onSave)
                    .buttonStyle(NewCanvasPillStyle(prominent: true))
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.45)
                    .configuredNativeShortcut(.return)
                    .accessibilityIdentifier("savePreset")
            }
        }
        .padding(12)
        .background(NewCanvasChrome.cardSelected, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(NewCanvasChrome.accentRing, lineWidth: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("New preset")
    }
    private var formName: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Name").font(.system(size: 12)).foregroundStyle(NewCanvasChrome.formLabel)
            TextField(placeholder, text: formText(\.name))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(NewCanvasChrome.ink)
                .focused(focusedField, equals: .presetName)
                .focusEffectDisabled()
                .padding(.horizontal, 10)
                .frame(height: 32)
                .frame(maxWidth: .infinity)
                .background(NewCanvasChrome.formField, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NewCanvasChrome.formBorder, lineWidth: 1) }
        }
    }
    private func formDimension(_ title: String, key: WritableKeyPath<PresetForm, String>, field: NewCanvasField) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12)).foregroundStyle(NewCanvasChrome.formLabel)
            HStack(spacing: 4) {
                TextField(title, text: formText(key))
                    .textFieldStyle(.plain)
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(NewCanvasChrome.ink)
                    .focused(focusedField, equals: field)
                    .focusEffectDisabled()
                Text("px").font(.system(size: 13)).foregroundStyle(NewCanvasChrome.formLabel.opacity(0.7))
            }
            .padding(.horizontal, 9)
            .frame(width: 84, height: 32)
            .background(NewCanvasChrome.formField, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(NewCanvasChrome.formBorder, lineWidth: 1) }
        }
    }
    private func formText(_ key: WritableKeyPath<PresetForm, String>) -> Binding<String> {
        Binding(get: { form?[keyPath: key] ?? "" }, set: { text in
            guard var copy = form else { return }
            copy[keyPath: key] = text
            form = copy
        })
    }
}

private struct PresetSectionHeader: View {
    let title: String
    var add: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.7)
                .textCase(.uppercase)
                .foregroundStyle(NewCanvasChrome.secondary)
            Spacer(minLength: 8)
            if let add {
                Button(action: add) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 10, weight: .semibold))
                        Text("Add preset").font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(NewCanvasChrome.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(NewCanvasChrome.button, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("addPreset")
                .help("Save a size you use often")
            }
        }
        .frame(minHeight: 26)
    }
}

private struct PresetCard: View {
    let title: String
    let detail: String
    let portrait: Bool
    let dashed: Bool
    let selected: Bool
    var removable = false
    let pick: () -> Void
    var remove: () -> Void = {}
    /// Saved presets only. A double-click on the name edits it; a blank name is ignored.
    var rename: ((String) -> Void)? = nil
    var onEditingChange: (Bool) -> Void = { _ in }
    @State private var renaming = false
    @State private var renameText = ""
    @FocusState private var renameFocused: Bool
    var body: some View {
        ZStack(alignment: .topTrailing) {
            card
            Button(action: remove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(NewCanvasChrome.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .padding(6)
            .opacity(removable ? 1 : 0)
            .allowsHitTesting(removable)
            .accessibilityHidden(!removable)
            .accessibilityLabel("Remove \(title)")
            .help("Remove preset")
        }
    }

    /// A tap chooses the preset. The name is a separate control so a double-click can rename a saved one
    /// without the card's tap taking the click.
    private var card: some View {
        HStack(spacing: 14) {
            PresetMark(portrait: portrait, selected: selected, dashed: dashed)
            VStack(alignment: .leading, spacing: 3) {
                name
                Text(detail).font(.system(size: 12).monospacedDigit()).foregroundStyle(NewCanvasChrome.secondary).lineLimit(1)
            }
            .padding(.trailing, removable ? 14 : 0)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .background(selected ? NewCanvasChrome.cardSelected : NewCanvasChrome.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(selected ? NewCanvasChrome.accentRing : NewCanvasChrome.hairline, lineWidth: selected ? 2 : 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .modifier(PresetCardTap(enabled: !renaming, pick: pick))
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .modifier(PresetRenameAction(enabled: rename != nil, begin: beginRename))
        .onDisappear { if renaming { finishRename(commit: false) } }
    }

    @ViewBuilder private var name: some View {
        if renaming {
            TextField("Name", text: $renameText)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NewCanvasChrome.cardInk)
                .focused($renameFocused)
                .onSubmit { finishRename(commit: true) }
                .onExitCommand { finishRename(commit: false) }
                .onChange(of: renameFocused) { _, focused in if !focused { finishRename(commit: true) } }
        } else {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NewCanvasChrome.cardInk)
                .lineLimit(1)
                .contentShape(Rectangle())
                .highPriorityGesture(TapGesture(count: 2).onEnded { beginRename() })
        }
    }

    private func beginRename() {
        guard rename != nil, !renaming else { return }
        renameText = title
        renaming = true
        onEditingChange(true)
        DispatchQueue.main.async { renameFocused = true }
    }

    private func finishRename(commit: Bool) {
        guard renaming else { return }
        renaming = false
        onEditingChange(false)
        if commit { rename?(renameText) }
    }
}

/// The card chooses a preset on click, except while its name is a text field.
private struct PresetCardTap: ViewModifier {
    var enabled: Bool
    let pick: () -> Void
    func body(content: Content) -> some View {
        if enabled { content.onTapGesture(perform: pick) } else { content }
    }
}

/// VoiceOver's rename, only on a preset the person saved.
private struct PresetRenameAction: ViewModifier {
    var enabled: Bool
    let begin: () -> Void
    func body(content: Content) -> some View {
        if enabled { content.accessibilityAction(named: "Rename", begin) } else { content }
    }
}

private struct NewPresetCard: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ZStack {
                    Circle().fill(NewCanvasChrome.hairline).frame(width: 30, height: 30)
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(NewCanvasChrome.ink)
                }
                .frame(width: 48, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text("New preset").font(.system(size: 14, weight: .semibold)).foregroundStyle(NewCanvasChrome.ink)
                    Text("From the current size").font(.system(size: 12)).foregroundStyle(NewCanvasChrome.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(NewCanvasChrome.dash, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newPreset")
    }
}

private struct PresetMark: View {
    let portrait: Bool
    let selected: Bool
    let dashed: Bool
    var body: some View {
        let box = portrait ? CGSize(width: 22, height: 34) : CGSize(width: 40, height: 24)
        ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Color.white)
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(edge, style: StrokeStyle(lineWidth: 1, dash: dashed ? [3, 2] : []))
            DimensionArrows()
                .stroke(Color(white: 0.48), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
                .padding(.horizontal, portrait ? 3 : 4)
                .padding(.vertical, portrait ? 4 : 3)
        }
        .frame(width: box.width, height: box.height)
        .frame(width: 48, height: 44)
        .accessibilityHidden(true)
    }
    private var edge: Color {
        if selected { NewCanvasChrome.accentRing }
        else if dashed { Color(white: 0.54) }
        else { Color.white }
    }
}

private struct DimensionArrows: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let head: CGFloat = 2.5
        let y = rect.minY + rect.height * 0.38
        path.move(to: CGPoint(x: rect.minX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        path.move(to: CGPoint(x: rect.minX + head, y: y - head))
        path.addLine(to: CGPoint(x: rect.minX, y: y))
        path.addLine(to: CGPoint(x: rect.minX + head, y: y + head))
        path.move(to: CGPoint(x: rect.maxX - head, y: y - head))
        path.addLine(to: CGPoint(x: rect.maxX, y: y))
        path.addLine(to: CGPoint(x: rect.maxX - head, y: y + head))
        let x = rect.minX + rect.width * 0.28
        path.move(to: CGPoint(x: x, y: rect.minY))
        path.addLine(to: CGPoint(x: x, y: rect.maxY))
        path.move(to: CGPoint(x: x - head, y: rect.minY + head))
        path.addLine(to: CGPoint(x: x, y: rect.minY))
        path.addLine(to: CGPoint(x: x + head, y: rect.minY + head))
        path.move(to: CGPoint(x: x - head, y: rect.maxY - head))
        path.addLine(to: CGPoint(x: x, y: rect.maxY))
        path.addLine(to: CGPoint(x: x + head, y: rect.maxY - head))
        return path
    }
}

private struct BackgroundSwatch: View {
    let background: NewCanvasBackground
    let selected: Bool
    let pick: () -> Void
    var body: some View {
        Button(action: pick) {
            SwatchFace(selected: selected) {
                if background == .transparent { Checkerboard(square: 8) } else if let color = background.color { Color(cgColor: color) }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(background.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(background.name)
    }
}

/// The same 28-point chip as the other swatches. The color well only receives the click: its own drawing
/// is wider than the chip and was closing the gap against the swatch beside it.
private struct CustomColorSwatch: View {
    var color: PaletteColor
    var selected: Bool
    let onPick: (PaletteColor) -> Void
    var body: some View {
        SwatchFace(selected: selected) { Color(nsColor: color.nsColor) }
            .frame(width: 28, height: 28)
            .overlay {
                CanvasColorWell(color: color, onPick: onPick)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .accessibilityLabel("Custom background color")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("Custom color")
    }
}

private struct SwatchFace<Fill: View>: View {
    var selected: Bool
    @ViewBuilder var fill: () -> Fill
    var body: some View {
        fill()
            .frame(width: 28, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1) }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(NewCanvasChrome.accentRing, lineWidth: 2)
                        .padding(-4)
                }
            }
    }
}

/// The custom color well. A click selects it immediately; the panel then changes the color.
private struct CanvasColorWell: NSViewRepresentable {
    var color: PaletteColor
    let onPick: (PaletteColor) -> Void

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClickingColorWell, context: Context) -> CGSize? {
        CGSize(width: 28, height: 28)
    }
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }
    func makeNSView(context: Context) -> ClickingColorWell {
        let well = ClickingColorWell()
        well.colorWellStyle = .minimal
        well.color = color.nsColor
        well.setAccessibilityLabel("Custom background color")
        well.onColor = { context.coordinator.picked($0) }
        return well
    }
    func updateNSView(_ well: ClickingColorWell, context: Context) {
        context.coordinator.onPick = onPick
        well.onColor = { context.coordinator.picked($0) }
        let next = color.nsColor
        if !well.isActive, well.color != next { well.color = next }
    }
    final class Coordinator {
        var onPick: (PaletteColor) -> Void
        init(onPick: @escaping (PaletteColor) -> Void) { self.onPick = onPick }
        func picked(_ color: NSColor) {
            guard let parsed = PaletteColor(color)?.quantized else { return }
            onPick(parsed)
        }
    }
}

private final class ClickingColorWell: NSColorWell {
    var onColor: ((NSColor) -> Void)?
    /// The chip behind this well is the visible swatch. The well itself stays the click target.
    override var intrinsicContentSize: NSSize { NSSize(width: 28, height: 28) }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {}
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        // After the well's own tracking, so a SwiftUI update doesn't tear the well down mid-click.
        // Read the color then, not before: the panel may already have changed it.
        let pick = onColor
        DispatchQueue.main.async { [weak self] in
            guard let self, let pick else { return }
            pick(self.color)
        }
    }
    override func activate(_ exclusive: Bool) {
        super.activate(exclusive)
        target = self
        action = #selector(changed)
    }
    @objc private func changed() { onColor?(color) }
}

private struct Checkerboard: View {
    var square: CGFloat = 8
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            let light = GraphicsContext.Shading.color(Color(white: 0.85))
            var y: CGFloat = 0
            var row = 0
            while y < size.height {
                var x = row.isMultiple(of: 2) ? square : 0
                while x < size.width {
                    context.fill(Path(CGRect(x: x, y: y, width: square, height: square)), with: light)
                    x += square * 2
                }
                y += square
                row += 1
            }
        }
    }
}

private struct NewCanvasPillStyle: ButtonStyle {
    var prominent = false
    var fill: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: prominent ? .semibold : .regular))
            .foregroundStyle(prominent ? Color.white : NewCanvasChrome.ink)
            .padding(.horizontal, prominent ? 18 : 14)
            .frame(height: 32)
            .background(fill ?? (prominent ? NewCanvasChrome.accent : NewCanvasChrome.button), in: Capsule())
            .opacity(configuration.isPressed ? 0.84 : 1)
    }
}
