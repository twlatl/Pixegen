import AppKit

extension EditorSession {
    var canConvertSelectionToPath: Bool { canEditSelection && selection?.isEmpty == false && lassoDraft == nil }

    /// Select › Convert Selection to Path: the selection's outline becomes a new shape layer, painted as the Pen's
    /// shapes are, with the Path Selection tool in hand to move it and its points. The selection goes, in the same
    /// undo step. A feathered selection gives its outline.
    func convertSelectionToPath() {
        guard canConvertSelectionToPath, let selection else { return }
        var style = penShapeStyle
        // A path needs something to draw it by.
        if !style.isFilled && style.stroke == nil { style.filled = nil }
        let path = SelectionPath.path(from: selection.path)
        guard let outline = ShapeOutline(path: path) else { NSSound.beep(); return }
        style.outline = outline
        let box = path.boundingBoxOfPath.insetBy(dx: -style.reach, dy: -style.reach)
        let size = CGSize(width: max(1, box.width.rounded()), height: max(1, box.height.rounded()))
        guard Int(size.width) * Int(size.height) <= Self.maxShapePixels else {
            brushError = "That shape is too large. A shape can cover up to \(DocumentLimits.maxSurfaceMegapixels) megapixels."
            return
        }
        do {
            let image = try Self.shapeImage(style, size: size)
            addPixelLayer(image, at: box.origin, name: nextShapeName("Shape"), editName: "Convert Selection to Path",
                          shape: LayerShape(style: style, image: image))
            selectTool(.pathSelection)
        } catch { brushError = error.localizedDescription }
    }
}

nonisolated enum SelectionPath {
    /// How far, in document pixels, the path may stray from a pixel outline to use fewer points.
    static let tolerance: CGFloat = 1

    /// A selection's outline as a tidy path: overlaps merged, and the pixel-by-pixel stair steps of a wand or
    /// pixel-traced selection smoothed into straight runs. Curves, as an ellipse has, are kept as they are.
    static func path(from selection: CGPath) -> CGPath {
        let subpaths = ShapeOutline.subpaths(of: selection.normalized(using: .winding)).map { subpath in
            let straight = subpath.knots.allSatisfy { $0.incoming == $0.anchor && $0.outgoing == $0.anchor }
            guard straight, subpath.closed, subpath.knots.count > 4 else { return subpath }
            let points = simplified(subpath.knots.map(\.anchor))
            guard points.count >= 3 else { return subpath }
            return ShapeOutline.Subpath(closed: true, knots: points.map { ShapeOutline.Knot(anchor: $0) })
        }
        return ShapeOutline.path(of: subpaths)
    }

    /// Ramer–Douglas–Peucker round a closed loop, cut at its first point and the point furthest from that.
    static func simplified(_ loop: [CGPoint]) -> [CGPoint] {
        guard let first = loop.first,
              let far = loop.indices.max(by: { distance(loop[$0], first) < distance(loop[$1], first) }), far > 0 else { return loop }
        let ring = loop + [first]
        var keep = [Bool](repeating: false, count: ring.count)
        keep[0] = true
        keep[far] = true
        keep[ring.count - 1] = true
        // A stack rather than recursion: a traced outline can run to many thousands of points.
        var spans = [(0, far), (far, ring.count - 1)]
        while let (start, end) = spans.popLast() {
            guard end - start > 1 else { continue }
            var worst = start, most: CGFloat = 0
            for index in (start + 1)..<end {
                let off = distance(ring[index], fromSegment: ring[start], ring[end])
                if off > most { most = off; worst = index }
            }
            guard most > tolerance else { continue }
            keep[worst] = true
            spans += [(start, worst), (worst, end)]
        }
        return zip(ring, keep).dropLast().compactMap { $1 ? $0 : nil }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private static func distance(_ point: CGPoint, fromSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let length = dx * dx + dy * dy
        guard length > 0 else { return distance(point, a) }
        let t = min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / length))
        return distance(point, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}
