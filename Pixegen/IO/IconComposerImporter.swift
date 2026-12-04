import AppKit
import UniformTypeIdentifiers

/// An Icon Composer icon opened as a document: its 1,024-point canvas one pixel to a point, a Background layer painted
/// with its fill, and each of its layers placed as Icon Composer places them, its groups as folders when it has more
/// than one. What Icon Composer adds when it renders (glass, shadows, translucency, the dark and tinted versions)
/// has no Pixegen equivalent, so the light version comes in as it's drawn, without them.
nonisolated enum IconComposerReader {
    static func matches(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "icon"
            && FileManager.default.fileExists(atPath: url.appendingPathComponent("icon.json").path)
    }
}

/// `icon.json`, as far as it shapes the light macOS icon's pixels.
nonisolated struct IconComposerFile: Decodable {
    var fill: Fill?
    var groups: [Group]

    struct Group: Decodable {
        var name: String?
        var hidden: Bool?
        var layers: [Layer]
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            name = try values.decodeIfPresent(String.self, forKey: Key("name"))
            hidden = IconComposerFile.value("hidden", in: values)
            layers = try values.decodeIfPresent([Layer].self, forKey: Key("layers")) ?? []
        }
    }

    struct Layer: Decodable {
        var name: String?
        var imageName: String?
        var hidden: Bool?
        var opacity: Double?
        var blendMode: String?
        var fill: Fill?
        var position: Position?
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Key.self)
            name = try values.decodeIfPresent(String.self, forKey: Key("name"))
            imageName = IconComposerFile.value("image-name", in: values)
            hidden = IconComposerFile.value("hidden", in: values)
            opacity = IconComposerFile.value("opacity", in: values)
            blendMode = IconComposerFile.value("blend-mode", in: values)
            fill = IconComposerFile.value("fill", in: values)
            position = IconComposerFile.value("position", in: values)
        }
    }

    /// Any of icon.json's keys.
    struct Key: CodingKey {
        let stringValue: String
        init(_ string: String) { stringValue = string }
        init?(stringValue: String) { self.stringValue = stringValue }
        var intValue: Int? { nil }
        init?(intValue: Int) { nil }
    }

    /// One of a property's `-specializations`: its value for an appearance (light, dark, tinted), an idiom (square,
    /// macOS, watchOS…), or both.
    private struct Specialization<Value: Decodable>: Decodable {
        var appearance: String?
        var idiom: String?
        var value: Value
    }

    /// A property as the light macOS icon has it: its specialization for macOS, else for square icons, else for
    /// every icon, else the plain key. Dark and tinted versions, and other platforms', are passed over.
    static func value<Value: Decodable>(_ key: String, in values: KeyedDecodingContainer<Key>) -> Value? {
        let specializations = (try? values.decodeIfPresent([Specialization<Value>].self, forKey: Key(key + "-specializations"))) ?? []
        func rank(_ specialization: Specialization<Value>) -> Int? {
            guard specialization.appearance == nil || specialization.appearance == "light" else { return nil }
            switch specialization.idiom {
            case nil: return 1
            case "square": return 2
            case "macOS": return 3
            default: return nil
            }
        }
        let best = specializations.compactMap { specialization in rank(specialization).map { (rank: $0, value: specialization.value) } }
            .max { $0.rank < $1.rank }
        return best?.value ?? (try? values.decodeIfPresent(Value.self, forKey: Key(key))) ?? nil
    }

    /// Where a layer sits: its image drawn one point to a pixel, times `scale`, its center moved from the canvas's by
    /// `translation`, down for a positive y.
    struct Position: Decodable {
        var scale: Double?
        var translation: [Double]?
        private enum CodingKeys: String, CodingKey { case scale, translation = "translation-in-points" }
    }

    /// The icon's background, or a color a layer's shape is painted with instead of its own.
    enum Fill: Decodable {
        /// The layer's own colors; for the icon, the white Icon Composer starts with.
        case automatic
        case none
        case solid(CGColor)
        /// Colors evenly spaced from `start` to `stop`, in fractions of the area, y down.
        case gradient([CGColor], start: CGPoint, stop: CGPoint)

        private struct Point: Decodable { var x: Double; var y: Double }
        private struct Orientation: Decodable { var start: Point; var stop: Point }
        private enum CodingKeys: String, CodingKey {
            case solid, orientation
            case automaticGradient = "automatic-gradient", linearGradient = "linear-gradient"
        }

        init(from decoder: Decoder) throws {
            if let preset = try? decoder.singleValueContainer().decode(String.self) {
                switch preset {
                case "none": self = .none
                case "system-dark": self = .solid(CGColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1))
                case "system-light": self = .solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
                default: self = .automatic
                }
                return
            }
            let values = try decoder.container(keyedBy: CodingKeys.self)
            let orientation = try? values.decodeIfPresent(Orientation.self, forKey: .orientation)
            let start = orientation.map { CGPoint(x: $0.start.x, y: $0.start.y) } ?? CGPoint(x: 0.5, y: 0)
            let stop = orientation.map { CGPoint(x: $0.stop.x, y: $0.stop.y) } ?? CGPoint(x: 0.5, y: 0.7)
            if let solid = try values.decodeIfPresent(String.self, forKey: .solid).flatMap(IconComposerFile.color) {
                self = .solid(solid)
            } else if let base = try values.decodeIfPresent(String.self, forKey: .automaticGradient).flatMap(IconComposerFile.color) {
                // Icon Composer's own gradient from one color: a lighter tint at the top, the color itself below.
                self = .gradient([IconComposerFile.tint(base, toward: 1, by: 0.4), base], start: start, stop: stop)
            } else if let colors = try values.decodeIfPresent([String].self, forKey: .linearGradient)?.compactMap(IconComposerFile.color),
                      let first = colors.first {
                self = colors.count > 1 ? .gradient(colors, start: start, stop: stop) : .solid(first)
            } else {
                self = .automatic
            }
        }

        /// Whether it paints anything; `automatic` and `none` leave a layer its own colors.
        var paints: Bool {
            switch self {
            case .solid, .gradient: true
            case .automatic, .none: false
            }
        }

        /// Paints the fill over `rect` of a context whose y runs down.
        func paint(_ rect: CGRect, in context: CGContext) {
            switch self {
            case .automatic, .none: return
            case .solid(let color):
                context.setFillColor(color)
                context.fill(rect)
            case .gradient(let colors, let start, let stop):
                guard let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
                      let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil) else { return }
                func point(_ unit: CGPoint) -> CGPoint {
                    CGPoint(x: rect.minX + unit.x * rect.width, y: rect.minY + unit.y * rect.height)
                }
                context.saveGState()
                context.clip(to: rect)
                context.drawLinearGradient(gradient, start: point(start), end: point(stop),
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
            }
        }
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: Key.self)
        fill = IconComposerFile.value("fill", in: values)
        groups = try values.decodeIfPresent([Group].self, forKey: Key("groups")) ?? []
    }

    /// Icon Composer's colors: a color space, then its components and alpha, as in "display-p3:1.0,0.5,0.0,1.0".
    static func color(_ text: String) -> CGColor? {
        let parts = text.split(separator: ":", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let name: CFString
        switch parts[0].lowercased() {
        case "srgb": name = CGColorSpace.sRGB
        case "extended-srgb": name = CGColorSpace.extendedSRGB
        case "display-p3": name = CGColorSpace.displayP3
        case "extended-display-p3": name = CGColorSpace.extendedDisplayP3
        case "gray", "extended-gray": name = CGColorSpace.extendedGray
        default: return nil
        }
        let components = parts[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.map { CGFloat($0) }
        guard let space = CGColorSpace(name: name), components.count == space.numberOfComponents + 1,
              components.allSatisfy(\.isFinite) else { return nil }
        return CGColor(colorSpace: space, components: components)
    }

    /// `color` moved a fraction of the way toward `value` in each channel, keeping its alpha.
    static func tint(_ color: CGColor, toward value: CGFloat, by amount: CGFloat) -> CGColor {
        guard let space = color.colorSpace, var components = color.components, components.count > 1 else { return color }
        for index in components.indices.dropLast() { components[index] += (value - components[index]) * amount }
        return CGColor(colorSpace: space, components: components) ?? color
    }

    static func blendMode(_ name: String?) -> LayerBlendMode {
        switch name {
        case "multiply": .multiply
        case "screen": .screen
        case "overlay": .overlay
        case "darken": .darken
        case "lighten": .lighten
        case "color-dodge": .colorDodge
        case "color-burn": .colorBurn
        case "soft-light": .softLight
        case "hard-light": .hardLight
        case "difference": .difference
        case "exclusion": .exclusion
        case "hue": .hue
        case "saturation": .saturation
        case "color": .color
        case "luminosity": .luminosity
        case "plus-darker": .linearBurn
        case "plus-lighter": .linearDodge
        default: .normal
        }
    }
}

/// An icon's layers decoded for the canvas, bottom first; `makeImport` gives them identities on the main actor.
nonisolated struct IconComposerDocument: @unchecked Sendable {
    struct Layer {
        let name: String
        /// Nil for a folder.
        let asset: ImportedImage?
        let frame: CGRect
        let isVisible: Bool
        let opacity: Double
        let blendMode: LayerBlendMode
        /// The folder holding it, as an index into `layers`.
        let parent: Int?
    }
    let layers: [Layer]

    @MainActor
    func makeImport() -> PSDImport {
        let side = IconComposerLayers.side
        var ids: [UUID] = []
        var result: [ImageLayer] = []
        for layer in layers {
            let id = UUID()
            ids.append(id)
            result.append(ImageLayer(id: id, asset: layer.asset, name: layer.name, isVisible: layer.isVisible,
                                     transform: LayerTransform(origin: layer.frame.origin, size: layer.frame.size),
                                     parentID: layer.parent.map { ids[$0] }, isGroup: layer.asset == nil,
                                     opacity: layer.opacity, blendMode: layer.blendMode))
        }
        return PSDImport(width: side, height: side, resolution: 72, layers: result, conversions: [])
    }
}

extension ImageImporter {
    func loadIconComposer(_ url: URL, remainingPixels: Int = DocumentLimits.documentPixelBudget) throws -> IconComposerDocument {
        let icon: IconComposerFile
        do { icon = try JSONDecoder().decode(IconComposerFile.self, from: Data(contentsOf: url.appendingPathComponent("icon.json"))) }
        catch { throw ImageImportError.unreadable }
        let side = CGFloat(IconComposerLayers.side), canvas = CGRect(x: 0, y: 0, width: side, height: side)
        let assets = url.appendingPathComponent("Assets", isDirectory: true).standardizedFileURL
        var remaining = remainingPixels
        var layers: [IconComposerDocument.Layer] = []

        let fill = icon.fill ?? .automatic
        if case .none = fill {} else {
            // Without a fill of its own, an icon is white.
            let background = fill.paints ? fill : .solid(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            let image = try painted(width: Int(side), height: Int(side)) { background.paint(canvas, in: $0) }
            remaining -= Int(side * side)
            layers.append(.init(name: "Background", asset: try asset(image, name: "Background"), frame: canvas,
                                isVisible: true, opacity: 1, blendMode: .normal, parent: nil))
        }

        // icon.json lists groups and layers top first; the canvas stacks them bottom first.
        let folders = icon.groups.count > 1
        for (number, group) in icon.groups.enumerated().reversed() {
            var parent: Int?
            if folders {
                parent = layers.count
                layers.append(.init(name: group.name ?? "Group \(number + 1)", asset: nil, frame: canvas,
                                    isVisible: group.hidden != true, opacity: 1, blendMode: .normal, parent: nil))
            }
            for layer in group.layers.reversed() {
                try Task.checkCancellation()
                guard let imageName = layer.imageName else { continue }
                // Only images inside the icon's own Assets folder.
                let file = assets.appendingPathComponent(imageName).standardizedFileURL
                guard file.path.hasPrefix(assets.path + "/"), FileManager.default.fileExists(atPath: file.path) else { continue }
                let scale = CGFloat(layer.position?.scale ?? 1)
                let translation = layer.position?.translation ?? []
                guard scale.isFinite, scale > 0, translation.allSatisfy(\.isFinite) else { continue }
                let name = layer.name ?? file.deletingPathExtension().lastPathComponent
                var image: CGImage, size: CGSize
                if UTType(filenameExtension: file.pathExtension)?.conforms(to: .svg) == true {
                    // Drawn at the size it's shown, so it stays sharp.
                    guard let natural = NSImage(contentsOf: file)?.size, natural.width > 0, natural.height > 0 else { continue }
                    image = try decodeSVG(file, fitting: CGSize(width: natural.width * scale, height: natural.height * scale),
                                          remainingPixels: remaining).image
                    size = CGSize(width: image.width, height: image.height)
                } else {
                    image = try decode(file, remainingPixels: remaining).image
                    size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                }
                remaining -= image.width * image.height
                if let fill = layer.fill, fill.paints {
                    let source = image
                    image = try painted(width: source.width, height: source.height) { context in
                        // The shape keeps its coverage and takes the fill's color. Drawn unflipped, so it stays upright.
                        context.saveGState()
                        context.translateBy(x: 0, y: CGFloat(source.height))
                        context.scaleBy(x: 1, y: -1)
                        context.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
                        context.restoreGState()
                        context.setBlendMode(.sourceIn)
                        fill.paint(CGRect(x: 0, y: 0, width: source.width, height: source.height), in: context)
                    }
                }
                let center = CGPoint(x: side / 2 + CGFloat(translation.first ?? 0), y: side / 2 + CGFloat(translation.dropFirst().first ?? 0))
                layers.append(.init(name: name, asset: try asset(image, name: name),
                                    frame: CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height),
                                    isVisible: layer.hidden != true, opacity: min(1, max(0, layer.opacity ?? 1)),
                                    blendMode: IconComposerFile.blendMode(layer.blendMode), parent: parent))
            }
        }
        guard !layers.isEmpty else { throw ImageImportError.unreadable }
        return IconComposerDocument(layers: layers)
    }

    /// A layer's pixels, top row first, drawn by `draw` in a context whose y runs down (as `BrushRaster`'s do).
    private func painted(width: Int, height: Int, _ draw: (CGContext) -> Void) throws -> CGImage {
        let context = try BrushRaster.context(width: width, height: height, mask: false)
        draw(context)
        guard let image = context.makeImage() else { throw ImageImportError.unreadable }
        return image
    }

    private func asset(_ image: CGImage, name: String) throws -> ImportedImage {
        ImportedImage(image: image, thumbnail: try PixelAdjust.thumbnail(of: image), name: name)
    }
}
