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
            #expect(session.beginTextPathSpacing(at: CGPoint(x: 80, y: 150), tolerance: 5))
            session.dragPath(to: CGPoint(x: 80, y: y), breaksHandle: false)
            session.endPathDrag()
        }
        drag(to: 120)
        #expect(session.activeLayer?.liveText?.style.path?.offset == 30)
        #expect(session.history.undoCount == count + 1)
        drag(to: 190)
        #expect(session.activeLayer?.liveText?.style.path?.offset == -10)
    }

    /// The drag on whichever view is pressed, in each tool that works on text, and while typing.
    @Test(arguments: [(NavigationTool.move, false), (.type, false), (.pathSelection, false), (.type, true)])
    func controlOptionDraggingOnTheCanvasSpacesTheText(tool: NavigationTool, editing: Bool) throws {
        let session = EditorSession()
        session.createDocument(width: 400, height: 300, emptyLayer: true)
        let path = ShapeOutline.Subpath(closed: false, knots: [ShapeOutline.Knot(anchor: CGPoint(x: 50, y: 150)),
                                                               ShapeOutline.Knot(anchor: CGPoint(x: 350, y: 150))])
        session.beginTextOnPath(path, at: 20)
        var draft = try #require(session.textDraft)
        draft.style.content = "Pixegen"
        #expect(session.applyText(draft))
        session.selectTool(tool)
        let canvas = CanvasView(session: session)
        canvas.frame = CGRect(x: 0, y: 0, width: 600, height: 500)
        let window = NSWindow(contentRect: canvas.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = canvas
        session.viewport.viewSize = canvas.bounds.size
        canvas.synchronizeDisplay()
        if editing {
            session.editActiveText()
            canvas.synchronizeDisplay()
            #expect(session.textDraft != nil)
        }
        let document = try #require(session.document)
        let onText = session.viewport.viewPoint(from: CGPoint(x: 80, y: 145), documentSize: document.size)
        let start = canvas.convert(onText, to: nil)
        // The view the press lands on: the canvas, or the text box while typing. It gets the drag and release too.
        let target = try #require(canvas.hitTest(start))
        // A Control-click asks for a menu first; only with none does AppKit go on to send the press.
        func event(_ type: NSEvent.EventType, up: CGFloat) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x, y: start.y + up),
                modifierFlags: [.control, .option], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1))
        }
        #expect(target.menu(for: try event(.leftMouseDown, up: 0)) == nil)
        target.mouseDown(with: try event(.leftMouseDown, up: 0))
        target.mouseDragged(with: try event(.leftMouseDragged, up: 20))
        target.mouseUp(with: try event(.leftMouseUp, up: 20))
        let style = editing ? session.textDraft?.style : session.activeLayer?.liveText?.style
        #expect((style?.path?.offset ?? 0) > 5, "offset \(style?.path?.offset ?? 0)")
    }
}
