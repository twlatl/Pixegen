import AppKit
import Testing
@testable import Pixegen

@MainActor
struct TransformPerspectiveTests {
    private func session() throws -> EditorSession {
        let session = EditorSession()
        session.createDocument(width: 100, height: 100)
        let context = try BrushRaster.context(width: 40, height: 40, mask: false)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        let image = try #require(context.makeImage())
        session.insert(ImportedImage(image: image, thumbnail: image, name: "Red"))
        let index = try #require(session.document?.layers.firstIndex { $0.id == session.activeLayerID })
        session.document?.layers[index].transform = LayerTransform(origin: CGPoint(x: 20, y: 20), size: CGSize(width: 40, height: 40))
        session.selectTool(.move)
        return session
    }

    @Test func fullStrengthHalvesAnEdgeAndTheShapeStaysConvex() {
        let box = LayerTransform(origin: .zero, size: CGSize(width: 40, height: 40))
        #expect(TransformPerspective(vertical: 1).corners(of: box)
                == [CGPoint(x: 10, y: 0), CGPoint(x: 30, y: 0), CGPoint(x: 40, y: 40), CGPoint(x: 0, y: 40)])
        #expect(TransformPerspective(horizontal: -1).corners(of: box)
                == [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 10), CGPoint(x: 40, y: 30), CGPoint(x: 0, y: 40)])
        for vertical in [-1.0, 1.0] {
            for horizontal in [-1.0, 1.0] {
                #expect(DistortWarp.isConvex(TransformPerspective(vertical: vertical, horizontal: horizontal).corners(of: box)))
            }
        }
    }

    @Test func slidersWaitForApplyAndReturningToZeroClearsTheShape() throws {
        let session = try session()
        session.setPerspective(TransformPerspective(vertical: 0.5))
        #expect(session.transformEdit?.persistent == true && session.transformEdit?.corners?[0] == CGPoint(x: 25, y: 20))
        session.setPerspective(TransformPerspective())
        #expect(session.transformEdit?.corners == nil && session.transformEdit?.perspective == nil)
    }

    @Test func movingAndResizingKeepTheSlidersAndDraggingACornerDropsThem() throws {
        let session = try session()
        session.setPerspective(TransformPerspective(vertical: 1))
        session.nudgeLayer(dx: 3, dy: 0)
        #expect(session.transformEdit?.corners?[0] == CGPoint(x: 33, y: 20) && session.transformEdit?.draft.origin.x == 23)
        // A drag of the whole shape.
        session.previewCorners(try #require(session.transformEdit?.corners).map { CGPoint(x: $0.x, y: $0.y + 5) })
        #expect(session.transformEdit?.perspective != nil && session.transformEdit?.draft.origin.y == 25)
        var draft = try #require(session.transformEdit?.draft)
        draft.size.width = 80
        session.previewTransform(draft)
        #expect(session.transformEdit?.corners?[0] == CGPoint(x: 43, y: 25))
        var corners = try #require(session.transformEdit?.corners)
        corners[0].x -= 7
        session.previewCorners(corners)
        #expect(session.transformEdit?.perspective == nil && session.transformEdit?.corners == corners)
        session.setPerspective(TransformPerspective(horizontal: 1))
        #expect(session.transformEdit?.corners == corners)
    }

    @Test func applyResamplesTheLayerAsOneUndoStep() throws {
        let session = try session()
        session.setPerspective(TransformPerspective(horizontal: 1))
        let count = session.history.undoCount
        session.commitTransform()
        #expect(session.transformEdit == nil && session.history.undoCount == count + 1)
        #expect(session.activeLayer?.asset?.image.height == 40)
        session.undo()
        #expect(session.activeLayer?.transform.origin == CGPoint(x: 20, y: 20))
    }
}
