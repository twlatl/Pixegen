import CoreGraphics
import Testing
@testable import Pixegen

/// The shapes and pen paths the MCP connector asks the editor to make. The helper's schema is what a client is
/// allowed to send; these cover the session work that schema now reaches.
@MainActor struct MCPShapeTests {
    private func session() -> EditorSession {
        let session = EditorSession()
        session.createNewProject(width: 400, height: 300)
        return session
    }

    /// The same draft `add_shape` builds: a line keeps its far corner, or finishShape drops it as a point.
    @Test func shapesTheConnectorCanAdd() {
        let session = session()
        let before = session.document?.layers.count ?? 0
        func add(_ kind: ShapeKind, sides: Int? = nil, cornerRadius: CGFloat = 0, lineWidth: CGFloat? = nil) {
            var style = LayerShapeStyle(kind: kind, red: 0.8, green: 0.1, blue: 0.1, cornerRadius: cornerRadius)
            style.sides = sides
            style.lineWidth = lineWidth
            var draft = ShapeDraft(style: style, mode: .shape, anchor: CGPoint(x: 20, y: 30),
                                   rect: CGRect(x: 20, y: 30, width: 120, height: kind == .line ? 1 : 80))
            if kind == .line { draft.end = CGPoint(x: draft.rect.maxX, y: draft.rect.maxY) }
            session.shapeDraft = draft
            session.finishShape()
        }
        add(.triangle)
        add(.polygon, sides: 6)
        add(.star, sides: 7)
        add(.rectangle, cornerRadius: 12)
        add(.line, lineWidth: 4)
        let made = session.document?.layers.suffix(5).compactMap(\.liveShape) ?? []
        #expect(made.map(\.style.kind) == [.triangle, .polygon, .star, .rectangle, .line])
        guard made.count == 5 else { return }
        #expect(made[1].style.sides == 6)
        #expect(made[2].style.sides == 7)
        #expect(made[3].style.cornerRadius == 12)
        #expect(made[4].style.lineWidth == 4)
        #expect(made[4].style.start != made[4].style.end)
        #expect(session.document?.layers.count == before + 5)
        #expect(session.brushError == nil)
    }

    @Test func aPenPathBecomesACustomShape() {
        let session = session()
        let knots = [
            ShapeOutline.Knot(anchor: CGPoint(x: 40, y: 40)),
            ShapeOutline.Knot(anchor: CGPoint(x: 160, y: 50), incoming: CGPoint(x: 100, y: 10), outgoing: CGPoint(x: 180, y: 80)),
            ShapeOutline.Knot(anchor: CGPoint(x: 70, y: 180)),
        ]
        #expect(session.addShapePath(knots, closed: true, color: PaletteColor(red: 0, green: 0.4, blue: 0.8)))
        #expect(session.activeLayer?.liveShape?.style.kind == .custom)
        #expect(session.activeLayer?.liveShape?.style.outline?.subpaths.first?.knots.count == 3)
        #expect(session.brushError == nil)
    }

    /// A horizontal stroke has no area, which is why the Pen's own finish refuses it.
    @Test func aStraightPathIsRefused() {
        let session = session()
        let before = session.document?.layers.count
        let knots = [ShapeOutline.Knot(anchor: CGPoint(x: 10, y: 20)), ShapeOutline.Knot(anchor: CGPoint(x: 200, y: 20))]
        #expect(!session.addShapePath(knots, closed: false, color: .black))
        #expect(session.document?.layers.count == before)
        #expect(session.brushError != nil)
    }
}
