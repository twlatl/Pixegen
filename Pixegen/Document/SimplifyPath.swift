import AppKit

/// Simplify Path: the same shape drawn with as few points as will keep it, as Illustrator's command does. Corners stay
/// corners, straight runs become one segment, and the curves between are fitted again.
nonisolated enum PathSimplifier {
    /// How far the new path may stray from the old: this share of the path's diagonal, and at least a pixel.
    static let looseness: CGFloat = 0.006
    /// A turn sharper than this, over a few pixels either side, is a corner.
    static let cornerTurn: CGFloat = .pi / 4.5

    /// `subpath` (document pixels) with fewer points, or as it was when there's no saving to be had.
    static func simplified(_ subpath: ShapeOutline.Subpath) -> ShapeOutline.Subpath {
        guard subpath.knots.count > 2 else { return subpath }
        let box = ShapeOutline.path(of: [subpath]).boundingBoxOfPath
        let tolerance = max(1, hypot(box.width, box.height) * looseness)
        var points = samples(subpath)
        guard points.count > 2 else { return subpath }
        let window = max(3, Int((tolerance * 1.5).rounded()))
        let corners = cornerIndices(points, closed: subpath.closed, window: window)
        let knots: [ShapeOutline.Knot]
        if subpath.closed, corners.isEmpty {
            knots = PenGeometry.fitted(points, tolerance: tolerance, closed: true)
        } else {
            var stops = corners
            if subpath.closed {
                // Start the walk at a corner, and come back round to it.
                let first = stops[0]
                points = Array(points[first...] + points[..<first]) + [points[first]]
                stops = stops.map { $0 - first } + [points.count - 1]
            } else {
                stops = [0] + stops.filter { $0 > 0 && $0 < points.count - 1 } + [points.count - 1]
            }
            var result = [ShapeOutline.Knot(anchor: points[stops[0]])]
            for (from, to) in zip(stops, stops.dropFirst()) {
                let piece = Array(points[from...to])
                if isStraight(piece, tolerance: tolerance) {
                    result.append(ShapeOutline.Knot(anchor: points[to]))
                    continue
                }
                let fitted = PenGeometry.fitted(piece, tolerance: tolerance, closed: false)
                guard let start = fitted.first, fitted.count > 1 else { return subpath }
                result[result.count - 1].outgoing = start.outgoing
                result += fitted.dropFirst()
            }
            if subpath.closed, result.count > 1 {
                // The last point is the first again.
                let last = result.removeLast()
                result[0].incoming = last.incoming
            }
            knots = result
        }
        guard knots.count >= 2, knots.count < subpath.knots.count else { return subpath }
        return ShapeOutline.Subpath(closed: subpath.closed, knots: knots)
    }

    /// The path walked in steps of about a pixel; a closed one's start isn't repeated at its end.
    private static func samples(_ subpath: ShapeOutline.Subpath) -> [CGPoint] {
        let knots = subpath.knots
        var result = [knots[0].anchor]
        let segments = subpath.closed ? knots.count : knots.count - 1
        for index in 0..<segments {
            let from = knots[index], to = knots[(index + 1) % knots.count]
            let a = from.anchor, b = from.outgoing, c = to.incoming, d = to.anchor
            let hull = hypot(b.x - a.x, b.y - a.y) + hypot(c.x - b.x, c.y - b.y) + hypot(d.x - c.x, d.y - c.y)
            let steps = min(2000, max(1, Int(hull.rounded(.up))))
            for step in 1...steps {
                let t = CGFloat(step) / CGFloat(steps), u = 1 - t
                let w0 = u * u * u, w1 = 3 * u * u * t, w2 = 3 * u * t * t, w3 = t * t * t
                result.append(CGPoint(x: w0 * a.x + w1 * b.x + w2 * c.x + w3 * d.x,
                                      y: w0 * a.y + w1 * b.y + w2 * c.y + w3 * d.y))
            }
        }
        if subpath.closed, result.count > 1 { result.removeLast() }
        return result
    }

    /// The samples where the path turns sharply, one to each corner.
    private static func cornerIndices(_ points: [CGPoint], closed: Bool, window: Int) -> [Int] {
        let count = points.count
        guard count > window * 2 else { return [] }
        let turns = points.indices.map { index -> CGFloat in
            guard closed || (index >= window && index < count - window) else { return 0 }
            let before = points[(index - window + count) % count], here = points[index], after = points[(index + window) % count]
            let first = atan2(here.y - before.y, here.x - before.x), second = atan2(after.y - here.y, after.x - here.x)
            return abs(remainder(second - first, 2 * .pi))
        }
        var result: [Int] = []
        // Sharpest first, each claiming the samples around it.
        for index in points.indices.filter({ turns[$0] > cornerTurn }).sorted(by: { turns[$0] > turns[$1] }) {
            if result.allSatisfy({ other in
                let gap = abs(other - index)
                return (closed ? min(gap, count - gap) : gap) > window * 2
            }) { result.append(index) }
        }
        return result.sorted()
    }

    private static func isStraight(_ points: [CGPoint], tolerance: CGFloat) -> Bool {
        guard let a = points.first, let b = points.last else { return true }
        let length = hypot(b.x - a.x, b.y - a.y)
        guard length > 0 else { return false }
        return points.allSatisfy { abs(($0.x - a.x) * (b.y - a.y) - ($0.y - a.y) * (b.x - a.x)) / length <= tolerance }
    }
}

extension EditorSession {
    /// The selected shapes Simplify Path can work on: not lines, whose two points are all there is, and not locked ones.
    private var simplifiableLayerIDs: [UUID] {
        guard let document else { return [] }
        return document.layers.filter {
            (selectedLayerIDs.contains($0.id) || $0.id == activeLayerID) && !isLocked($0.id)
                && $0.liveShape.map { $0.style.kind != .line } == true
        }.map(\.id)
    }

    var canSimplifyPath: Bool { canEditLayers && !simplifiableLayerIDs.isEmpty }

    /// Redraws each selected shape's path with fewer points, as one undo step. Beeps when none has any to spare.
    func simplifySelectedPaths() {
        guard canEditLayers, pathDrag == nil, let document else { return }
        var changes: [(index: Int, drag: PathDrag, knots: [ShapeOutline.Subpath])] = []
        for id in simplifiableLayerIDs {
            guard let index = document.layers.firstIndex(where: { $0.id == id }) else { continue }
            let layer = document.layers[index]
            guard let shape = layer.liveShape,
                  let knots = Self.pathKnots(style: shape.style, transform: layer.transform, image: shape.image) else { continue }
            let toDocument = layer.transform.unitToDocument
            let simpler = knots.map { PathSimplifier.simplified($0.applying(toDocument)) }
            guard zip(simpler, knots).contains(where: { $0.knots.count < $1.knots.count }) else { continue }
            let drag = PathDrag(layerID: id, hit: .shape(id), start: .zero, style: shape.style, transform: layer.transform,
                                knots: knots, moving: [])
            changes.append((index, drag, simpler.map { $0.applying(toDocument.inverted()) }))
        }
        guard !changes.isEmpty else { NSSound.beep(); return }
        selectedPathKnots = []
        beginEdit("Simplify Path")
        for change in changes { applyPath(change.knots, from: change.drag, at: change.index) }
        endEdit()
    }
}
