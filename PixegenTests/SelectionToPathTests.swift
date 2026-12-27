import CoreGraphics
import Testing
@testable import Pixegen

@MainActor struct SelectionToPathTests {
    @Test func selectionBecomesAnEditableShapeLayer() throws {
        let session = EditorSession()
        session.createDocument(width: 100, height: 80)
        session.applySelection(CGPath(rect: CGRect(x: 10, y: 10, width: 40, height: 30), transform: nil), mode: .replace, name: "Select")
        session.convertSelectionToPath()
        let layer = try #require(session.pathLayer)
        #expect(layer.transform.origin == CGPoint(x: 10, y: 10) && layer.size == CGSize(width: 40, height: 30))
        #expect(session.tool == .pathSelection)
        #expect(session.pathKnotsInDocument?.first?.knots.count == 4)
        #expect(session.selection == nil)
        // One step back: no layer, and the selection again.
        session.undo()
        #expect(session.pathLayer == nil && session.selection != nil)
    }

    @Test func pixelStairsBecomeStraightRuns() {
        // A diagonal edge as a wand traces it: one step per pixel.
        let stairs = CGMutablePath()
        stairs.move(to: .zero)
        for step in 0..<20 {
            stairs.addLine(to: CGPoint(x: step + 1, y: step))
            stairs.addLine(to: CGPoint(x: step + 1, y: step + 1))
        }
        stairs.addLine(to: CGPoint(x: 0, y: 20))
        stairs.closeSubpath()
        let knots = ShapeOutline.subpaths(of: SelectionPath.path(from: stairs))[0].knots
        #expect(knots.count <= 4)
    }
}
