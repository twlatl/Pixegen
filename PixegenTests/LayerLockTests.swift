import AppKit
import Testing
@testable import Pixegen

@MainActor struct LayerLockTests {
    private func session() throws -> (EditorSession, UUID) {
        let session = EditorSession()
        session.createDocument(width: 100, height: 80)
        let context = try BrushRaster.context(width: 10, height: 10, mask: false)
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        let image = try #require(context.makeImage())
        session.insert(ImportedImage(image: image, thumbnail: image, name: "One"))
        return (session, try #require(session.activeLayerID))
    }

    @Test func lockedLayerRefusesMovingPaintingAndDeleting() throws {
        let (session, id) = try session()
        session.toggleLayerLock(id)
        let before = try #require(session.activeLayer)
        #expect(before.isLocked)
        #expect(!session.canTransform && !session.canPaint && !session.canInvert && !session.canAdjustColors)
        session.nudgeLayer(dx: 5, dy: 5)
        session.deleteLayer(id)
        #expect(session.activeLayer == before)
    }

    /// The backstop for a tool with no check of its own.
    @Test func anyEditThatChangesALockedLayerIsTakenBack() throws {
        let (session, id) = try session()
        session.toggleLayerLock(id)
        let before = try #require(session.activeLayer)
        session.beginEdit("Stray")
        let index = try #require(session.document?.layers.firstIndex { $0.id == id })
        session.document?.layers[index].opacity = 0.5
        session.endEdit()
        #expect(session.activeLayer == before)
        #expect(session.brushError != nil)
    }

    @Test func visibilityAndUnlockingStillWork() throws {
        let (session, id) = try session()
        session.toggleLayerLock(id)
        session.toggleLayerVisibility(id)
        #expect(session.activeLayer?.isVisible == false)
        session.toggleLayerLock(id)
        #expect(session.activeLayer?.isLocked == false)
        #expect(session.brushError == nil)
    }

    @Test func aLockedFolderLocksWhatItHolds() throws {
        let (session, id) = try session()
        session.groupSelectedLayers()
        let folder = try #require(session.activeLayerID)
        session.toggleLayerLock(folder)
        #expect(session.isLocked(id))
        session.selectLayer(id)
        #expect(!session.canTransform)
    }

    @Test func turningTheCanvasCarriesLockedLayers() throws {
        let (session, id) = try session()
        session.toggleLayerLock(id)
        session.rotateCanvas(clockwise: true)
        #expect(session.document?.width == 80)
        #expect(session.brushError == nil)
    }

    @Test func theLockIsSaved() throws {
        let (session, id) = try session()
        session.toggleLayerLock(id)
        let snapshot = try #require(session.projectSnapshot())
        #expect(snapshot.manifest.layers.first { $0.id == id }?.locked == true)
        #expect(snapshot.documentLayers.first { $0.id == id }?.isLocked == true)
    }
}
