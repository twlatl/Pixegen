import Foundation
import CoreGraphics
import UniformTypeIdentifiers

extension UTType {
    /// Icon Composer's bundle, which Xcode builds app icons from: `icon.json` and an Assets folder of images.
    nonisolated static let iconComposerIcon = UTType(importedAs: "com.apple.iconcomposer.icon", conformingTo: .package)
}

nonisolated enum IconComposerError: LocalizedError {
    case empty
    var errorDescription: String? {
        switch self {
        case .empty: "Nothing on the canvas is visible, so there’s no layer to save for Icon Composer."
        }
    }
}

/// How a document's layers become Icon Composer's: each top-level layer or folder an image of its own, so glass,
/// shadow and blending can be set on it there. Where one draws from another (a live mask from its source, an
/// adjustment or blend mode from everything below) they're flattened into one image, so it looks as it does here.
nonisolated enum IconComposerLayers {
    /// Icon Composer's canvas, in points; its images are drawn one pixel to a point.
    static let side = 1024

    /// The top-level layers making up each image, bottom first. Hidden ones are left out, and an image with nothing
    /// visible isn't made.
    static func pieces(_ layers: [ProjectLayerRecord]) -> [[UUID]] {
        let byID = Dictionary(layers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tops = layers.filter { $0.parentID == nil }
        let index = Dictionary(tops.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        func top(_ id: UUID) -> Int? {
            var current = id
            for _ in 0..<64 {
                guard let parent = byID[current]?.parentID else { break }
                current = parent
            }
            return index[current]
        }
        // Each top-level layer spans what it draws from, below it or above.
        var spans = tops.indices.map { (low: $0, high: $0) }
        for entry in LayerHierarchy.entries(layers) where entry.visible && entry.layer.isGroup != true {
            let layer = entry.layer
            guard let i = top(layer.id) else { continue }
            if (layer.adjustment != nil && layer.maskSourceID == nil) || (layer.blendMode ?? .normal) != .normal {
                spans[i].low = 0
            }
            if let source = layer.maskSourceID, let j = top(source) {
                spans[i] = (min(spans[i].low, j), max(spans[i].high, j))
            }
        }
        // Spans that overlap flatten together.
        var merged: [(low: Int, high: Int)] = []
        for span in spans.sorted(by: { $0.low < $1.low }) {
            if let last = merged.last, span.low <= last.high { merged[merged.count - 1].high = max(last.high, span.high) }
            else { merged.append(span) }
        }
        return merged.map { tops[$0.low...$0.high].filter(\.isVisible).map(\.id) }.filter { !$0.isEmpty }
    }

    /// The layers with every top-level layer but `kept` hidden, and so everything inside them.
    static func showing(_ kept: Set<UUID>, of layers: [ProjectLayerRecord]) -> [ProjectLayerRecord] {
        layers.map { layer in
            var layer = layer
            if layer.parentID == nil, !kept.contains(layer.id) { layer.isVisible = false }
            return layer
        }
    }

    /// A layer name as an Assets file name, distinct from `used` as APFS compares them, ignoring case.
    static func fileName(_ name: String, used: inout Set<String>) -> String {
        var base = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty { base = "Layer" }
        var candidate = base, number = 2
        while used.contains(candidate.lowercased()) {
            candidate = "\(base) \(number)"
            number += 1
        }
        used.insert(candidate.lowercased())
        return candidate
    }
}

extension ImageExporter {
    /// The document as an Icon Composer bundle: in Assets a PNG for each of `IconComposerLayers.pieces`, the canvas
    /// fitted and centered on Icon Composer's 1,024-point square; and `icon.json` listing them, top first, with
    /// glass off, so the icon starts out as the canvas looks.
    func iconComposerBundle(_ snapshot: ProjectSnapshot) throws -> FileWrapper {
        var assets: [String: FileWrapper] = [:], entries: [[String: Any]] = [], used: Set<String> = []
        let records = Dictionary(snapshot.manifest.layers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for piece in IconComposerLayers.pieces(snapshot.manifest.layers) {
            try Task.checkCancellation()
            var manifest = snapshot.manifest
            manifest.layers = IconComposerLayers.showing(Set(piece), of: manifest.layers)
            let raster = try render(ProjectSnapshot(manifest: manifest, images: snapshot.images,
                                                    masks: snapshot.masks, animations: snapshot.animations))
            guard let image = try iconImage(raster.image) else { continue }
            let name = IconComposerLayers.fileName(records[piece[0]]?.name ?? "Layer", used: &used)
            assets[name + ".png"] = FileWrapper(regularFileWithContents: try pngData(ExportRaster(image: image)))
            entries.insert(["image-name": name + ".png", "name": name, "glass": false], at: 0)
        }
        guard !entries.isEmpty else { throw IconComposerError.empty }
        // As Icon Composer writes a new icon: one group, for every platform.
        let json: [String: Any] = [
            "groups": [["layers": entries]],
            "supported-platforms": ["circles": ["watchOS"], "squares": "shared"],
        ]
        let data = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        return FileWrapper(directoryWithFileWrappers: [
            "icon.json": FileWrapper(regularFileWithContents: data),
            "Assets": FileWrapper(directoryWithFileWrappers: assets),
        ])
    }

    func exportIconComposer(_ snapshot: ProjectSnapshot, to url: URL) throws {
        let bundle = try iconComposerBundle(snapshot)
        var coordinationError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do { try bundle.write(to: target, options: .atomic, originalContentsURL: nil) }
            catch { writeError = error }
        }
        if let error = coordinationError ?? writeError { throw error }
    }

    /// The flattened canvas on Icon Composer's square, scaled to fit at high quality. Nil when no pixel shows.
    private func iconImage(_ image: CGImage) throws -> CGImage? {
        let side = IconComposerLayers.side
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw ExportError.render }
        let scale = CGFloat(side) / CGFloat(max(image.width, image.height))
        let width = CGFloat(image.width) * scale, height = CGFloat(image.height) * scale
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (CGFloat(side) - width) / 2, y: (CGFloat(side) - height) / 2,
                                       width: width, height: height))
        guard let data = context.data else { throw ExportError.render }
        let bytes = UnsafeRawBufferPointer(start: data, count: context.bytesPerRow * side)
        guard stride(from: 3, to: bytes.count, by: 4).contains(where: { bytes[$0] != 0 }) else { return nil }
        guard let result = context.makeImage() else { throw ExportError.render }
        return result
    }
}
