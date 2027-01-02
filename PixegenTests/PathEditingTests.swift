import AppKit
import Testing
@testable import Pixegen

@MainActor
struct PathEditingTests {
    /// `sides` points round a circle, each smooth or not, as a traced outline has them.
    private func ring(_ count: Int, radius: CGFloat) -> ShapeOutline.Subpath {
        ShapeOutline.Subpath(closed: true, knots: (0..<count).map {
            let angle = CGFloat($0) / CGFloat(count) * 2 * .pi
            return ShapeOutline.Knot(anchor: CGPoint(x: 200 + cos(angle) * radius, y: 200 + sin(angle) * radius))
        })
    }

    @Test func simplifyingACircleOfManyPointsKeepsItRound() {
        let result = PathSimplifier.simplified(ring(90, radius: 150))
        #expect(result.knots.count < 12)
        let path = ShapeOutline.path(of: [result])
        #expect(abs(path.boundingBoxOfPath.width - 300) < 8 && abs(path.boundingBoxOfPath.height - 300) < 8)
    }

    @Test func simplifyingKeepsCornersAndStraightSides() {
        // A square with ten points along each side.
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: 200, y: 0), CGPoint(x: 200, y: 200), CGPoint(x: 0, y: 200)]
        let points = (0..<4).flatMap { side in
            (0..<10).map { step -> CGPoint in
                let a = corners[side], b = corners[(side + 1) % 4], t = CGFloat(step) / 10
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
        }
        let result = PathSimplifier.simplified(ShapeOutline.Subpath(closed: true, knots: points.map { ShapeOutline.Knot(anchor: $0) }))
        #expect(result.knots.count == 4)
        #expect(Set(result.knots.map { [$0.anchor.x.rounded(), $0.anchor.y.rounded()] })
            == Set(corners.map { [$0.x, $0.y] }))
        #expect(result.knots.allSatisfy { $0.incoming == $0.anchor && $0.outgoing == $0.anchor })
    }

    @Test func aPathWithNothingToSpareIsLeftAlone() {
        let square = ring(4, radius: 100)
        #expect(PathSimplifier.simplified(square) == square)
    }

    @Test func controlOptionDraggingTextOnAPathMovesItOffThePath() throws {
        let session = EditorSession()
        session.createDocument(width: 400, height: 300, emptyLayer: true)
        let path = ShapeOutline.Subpath(closed: false, knots: [ShapeOutline.Knot(anchor: CGPoint(x: 50, y: 150)),
                                                               ShapeOutline.Knot(anchor: CGPoint(x: 350, y: 150))])
        session.beginTextOnPath(path, at: 20)
        var draft = try #require(session.textDraft)
        draft.style.content = "Pixegen"
        #expect(session.applyText(draft))
        session.selectTool(.pathSelection)
        let count = session.history.undoCount
        func drag(to y: CGFloat) {
            session.beginPathDrag(at: CGPoint(x: 80, y: 150), tolerance: 5, extend: false, spacing: true)
            session.dragPath(to: CGPoint(x: 80, y: y), breaksHandle: false)
            session.endPathDrag()
        }
        drag(to: 120)
        #expect(session.activeLayer?.liveText?.style.path?.offset == 30)
        #expect(session.history.undoCount == count + 1)
        drag(to: 190)
        #expect(session.activeLayer?.liveText?.style.path?.offset == -10)
    }
}
