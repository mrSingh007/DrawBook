import XCTest
import PencilKit
import Combine
@testable import DrawBook

final class ShapeCanvasTests: XCTestCase {
    @MainActor
    func testCanvasNeverAsksForTheOnScreenKeyboard() {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        XCTAssertEqual(host.canvas.inputView?.bounds.height, 0, "An empty input view replaces the keyboard")
    }

    @MainActor
    func testAICanvasBatchChecksPageSnapshotAndUndoesAsOneEdit() throws {
        let pageID = UUID()
        let ink = sampleInk()
        let original = NoteShape(kind: .rectangle, frame: CGRect(x: 24, y: 24, width: 100, height: 80))
        let host = PaperCanvasHost(pageID: pageID, drawing: ink, paper: .blank, backgroundURL: nil, shapes: [original])
        let controller = CanvasController()
        controller.attach(host)
        let undo = try XCTUnwrap(host.canvas.undoManager)
        undo.groupsByEvent = false
        var updates: [[NoteShape]] = []
        host.onShapesChange = { updates.append($0) }

        var moved = original
        moved.frame.origin.x = 400
        let added = NoteShape(kind: .ellipse, frame: CGRect(x: 560, y: 24, width: 80, height: 60))
        let before = AIPageContent(drawing: ink, shapes: [original])
        let after = AIPageContent(drawing: PKDrawing(), shapes: [moved, added])
        XCTAssertFalse(controller.applyAIPage(after, replacing: before, pageID: UUID()))
        XCTAssertFalse(controller.applyAIPage(after, replacing: after, pageID: UUID()))
        XCTAssertFalse(controller.applyAIPage(after, replacing: AIPageContent(drawing: PKDrawing(), shapes: [original]), pageID: pageID))
        XCTAssertFalse(controller.applyAIPage(after, replacing: AIPageContent(drawing: ink, shapes: []), pageID: pageID))
        XCTAssertTrue(updates.isEmpty)
        XCTAssertFalse(undo.canUndo)

        undo.beginUndoGrouping()
        XCTAssertTrue(controller.applyAIPage(after, replacing: before, pageID: pageID))
        undo.endUndoGrouping()
        XCTAssertEqual(updates, [[moved, added]])
        XCTAssertTrue(host.canvas.drawing.strokes.isEmpty)
        controller.undo()
        XCTAssertEqual(host.shapes, [original])
        XCTAssertEqual(updates.last, [original])
        XCTAssertEqual(host.canvas.drawing, ink)
        controller.redo()
        XCTAssertEqual(host.shapes, after.shapes)
        XCTAssertEqual(host.canvas.drawing, after.drawing)
    }

    @MainActor
    func testOldPageTeardownDoesNotPublishDeselectionAfterNewPageAttaches() async throws {
        let controller = CanvasController()
        let first = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        controller.attach(first)
        first.addShape(kind: .rectangle, color: .black, lineWidth: 3, filled: false)
        await drainPageTurnCallbacks()
        XCTAssertNotNil(controller.selectedShape)

        let second = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        second.addShape(kind: .ellipse, color: .red, lineWidth: 3, filled: true)
        let secondShape = try XCTUnwrap(second.selectedShape)
        var selections: [UUID?] = []
        let observation = controller.$selectedShape.dropFirst().sink { selections.append($0?.id) }

        // SwiftUI can replace the native view before its deferred cleanup runs.
        DrawingCanvas.dismantleUIView(first, coordinator: ())
        controller.attach(second)
        await drainPageTurnCallbacks()

        XCTAssertEqual(controller.selectedShape?.id, secondShape.id)
        XCTAssertFalse(selections.contains(where: { $0 == nil }),
                       "Old-page cleanup must not briefly hide the new page's shape controls")
        withExtendedLifetime(observation) {}
    }

    @MainActor
    func testShapeChangesAreEditableAndUndoableWithoutChangingInk() throws {
        let ink = sampleInk()
        let host = PaperCanvasHost(pageID: UUID(), drawing: ink, paper: .blank, backgroundURL: nil)
        let undo = try XCTUnwrap(host.canvas.undoManager)
        undo.removeAllActions()
        undo.groupsByEvent = false
        var changedShapes: [[NoteShape]] = []
        var inkCallbacks = 0
        host.onShapesChange = { changedShapes.append($0) }
        host.onChange = { _ in inkCallbacks += 1 }
        undo.beginUndoGrouping()
        host.addShape(kind: .rectangle, color: .red, lineWidth: 5, filled: false)
        undo.endUndoGrouping()
        let original = try XCTUnwrap(host.selectedShape)
        undo.beginUndoGrouping()
        host.updateSelectedShape(kind: .ellipse, color: .black, lineWidth: 12, filled: true, rotation: 45)
        undo.endUndoGrouping()
        let edited = try XCTUnwrap(host.selectedShape)
        XCTAssertEqual(edited.id, original.id)
        XCTAssertEqual(edited.kind, .ellipse)
        XCTAssertEqual(edited.lineWidth, 12)
        XCTAssertEqual(edited.rotation, 45)
        XCTAssertTrue(edited.filled)
        XCTAssertEqual(edited.frame, original.frame)
        undo.undo()
        XCTAssertEqual(host.shapes, [original])
        undo.redo()
        XCTAssertEqual(host.shapes, [edited])
        XCTAssertEqual(changedShapes.last, [edited])
        XCTAssertEqual(inkCallbacks, 0)
        XCTAssertEqual(host.canvas.drawing.strokes.count, ink.strokes.count)
        XCTAssertEqual(host.canvas.drawing.bounds, ink.bounds)
    }

    @MainActor
    func testFlatLineConvertedToClosedShapeGetsPositiveSize() throws {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.addShape(kind: .line, color: .black, lineWidth: 3, filled: false)
        var line = try XCTUnwrap(host.selectedShape)
        line.frame.size.height = 0
        host.setShapes([line])
        host.updateSelectedShape(kind: .rectangle)
        let rectangle = try XCTUnwrap(host.shapes.first)
        XCTAssertEqual(rectangle.kind, .rectangle)
        XCTAssertGreaterThan(rectangle.frame.height, 0)
        XCTAssertGreaterThan(rectangle.frame.width, 0)
    }

    @MainActor
    func testTextTallerThanThePageIsNotAccepted() throws {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        let tall = (1...100).map { "line \($0)" }.joined(separator: "\n")
        XCTAssertLessThan(tall.utf8.count, 4_000)
        host.addText(tall, color: .black)
        XCTAssertTrue(host.shapes.isEmpty)
        host.addText("Short", color: .black)
        host.updateSelectedText(tall)
        XCTAssertEqual(host.shapes.first?.text, "Short")
        host.updateSelectedShape(fontSize: 144)
        host.updateSelectedText(String(repeating: "word ", count: 120))
        let text = try XCTUnwrap(host.shapes.first)
        XCTAssertTrue(ShapeRenderer.textFitsPage(text))
    }

    @MainActor
    func testDuplicateAndDeleteShapesKeepIndependentIdentityAndUndo() throws {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        let undo = try XCTUnwrap(host.canvas.undoManager)
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        host.addShape(kind: .triangle, color: .red, lineWidth: 4, filled: true)
        undo.endUndoGrouping()
        let first = try XCTUnwrap(host.selectedShape)
        undo.beginUndoGrouping()
        host.duplicateSelectedShape()
        undo.endUndoGrouping()
        let second = try XCTUnwrap(host.selectedShape)
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertEqual(host.shapes.count, 2)
        XCTAssertEqual(second.kind, first.kind)
        XCTAssertEqual(second.color, first.color)
        undo.beginUndoGrouping()
        host.deleteSelectedShape()
        undo.endUndoGrouping()
        XCTAssertEqual(host.shapes.map(\.id), [first.id])
        undo.undo()
        XCTAssertEqual(host.shapes.map(\.id), [first.id, second.id])
        undo.undo()
        XCTAssertEqual(host.shapes.map(\.id), [first.id])
    }

    @MainActor
    func testLaserExpiresWithoutPersistingInkShapesOrUndoActions() throws {
        let ink = sampleInk()
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 40, y: 50, width: 120, height: 80))
        let host = PaperCanvasHost(pageID: UUID(), drawing: ink, paper: .dotted, backgroundURL: nil, shapes: [shape])
        let undo = try XCTUnwrap(host.canvas.undoManager)
        undo.removeAllActions()
        var inkChanges = 0, shapeChanges = 0
        host.onChange = { _ in inkChanges += 1 }
        host.onShapesChange = { _ in shapeChanges += 1 }
        host.configure(mode: .laser, fingerDrawing: true)
        host.beginLaser(at: CGPoint(x: 100, y: 100), time: 100)
        host.appendLaser(at: CGPoint(x: 200, y: 200))
        host.endLaser(time: 100)
        XCTAssertEqual(host.visibleLaserTrailCount, 1)
        host.expireLaserTrails(at: 102.9)
        XCTAssertEqual(host.visibleLaserTrailCount, 1)
        host.expireLaserTrails(at: 103)
        XCTAssertEqual(host.visibleLaserTrailCount, 0)
        XCTAssertEqual(host.canvas.drawing.bounds, ink.bounds)
        XCTAssertEqual(host.canvas.drawing.strokes.count, 1)
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertEqual(inkChanges, 0)
        XCTAssertEqual(shapeChanges, 0)
        XCTAssertFalse(undo.canUndo)
    }

    @MainActor
    func testLeavingLaserModeDiscardsActiveTrailAndReenablesInk() {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.configure(mode: .laser, fingerDrawing: false)
        host.beginLaser(at: CGPoint(x: 50, y: 80))
        XCTAssertEqual(host.visibleLaserTrailCount, 1)
        XCTAssertFalse(host.canvas.drawingGestureRecognizer.isEnabled)
        host.configure(mode: .ink, fingerDrawing: false)
        XCTAssertEqual(host.visibleLaserTrailCount, 0)
        XCTAssertTrue(host.canvas.drawingGestureRecognizer.isEnabled)
        XCTAssertEqual(host.canvas.drawingPolicy, .pencilOnly)
    }

    @MainActor
    func testRubberKeepsNativeDrawingRecognizerEnabledAtConfiguredDiameter() throws {
        let host = rubberHost(width: 48)
        let tool = try XCTUnwrap(host.canvas.tool as? PKEraserTool)
        XCTAssertEqual(tool.eraserType, .fixedWidthBitmap)
        XCTAssertEqual(tool.width, 48, accuracy: 0.001)
        XCTAssertTrue(host.canvas.drawingGestureRecognizer.isEnabled,
                      "PencilKit must process eraser touches directly for native low-latency ink")
        XCTAssertFalse(host.canvas.undoManager === host.canvas.historyUndoManager,
                       "Native rubber registrations must not create duplicate app undo steps")
        host.applyTool(PKInkingTool(.pen, color: .black, width: 3))
        XCTAssertFalse(host.canvas.undoManager === host.canvas.historyUndoManager,
                       "Late eraser callbacks retain their scratch manager until the next tool begins")
        host.canvasViewDidBeginUsingTool(host.canvas)
        XCTAssertTrue(host.canvas.undoManager === host.canvas.historyUndoManager)
    }

    @MainActor
    func testCompanionRubberNeverRebuildsNativeInkForRapidSamples() throws {
        let host = rubberHost(width: 24)
        let original = host.canvas.drawing.dataRepresentation()
        var published = 0
        host.onChange = { _ in published += 1 }
        host.beginErasing(at: CGPoint(x: 80, y: 150))
        for index in 1...500 {
            host.continueErasing(at: CGPoint(x: 80 + Double(index) * 0.3, y: 150))
        }
        host.flushErasingFrame()
        XCTAssertEqual(host.canvas.drawing.dataRepresentation(), original)
        XCTAssertNil(host.canvas.drawing.strokes.first?.mask)
        XCTAssertEqual(published, 0)
        host.finishErasing()
        XCTAssertEqual(host.canvas.drawing.dataRepresentation(), original)
        XCTAssertFalse(host.canvas.historyUndoManager.canUndo,
                       "A companion gesture without native or shape changes is a no-op")
    }

    @MainActor
    func testRubberUndoRestoresNativeInkAndShapeTogether() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = rubberHost(width: 24, shapes: [shape])
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        host.beginErasing(at: CGPoint(x: 150, y: 130))
        host.continueErasing(at: CGPoint(x: 150, y: 170))
        // Simulate PencilKit publishing a native bitmap-erasure result. The
        // companion recognizer must preserve it and add only vector erasures.
        host.canvas.drawing = PKDrawing()
        host.canvasViewDrawingDidChange(host.canvas)
        host.finishErasing()
        undo.endUndoGrouping()
        let erasedShapes = host.shapes
        XCTAssertNotEqual(erasedShapes, [shape])
        XCTAssertTrue(host.canvas.drawing.strokes.isEmpty)
        host.canvas.undoManager?.undo()
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertEqual(host.canvas.drawing.strokes.count, 1)
        XCTAssertFalse(undo.canUndo)
        host.canvas.undoManager?.redo()
        XCTAssertEqual(host.shapes, erasedShapes)
        XCTAssertTrue(host.canvas.drawing.strokes.isEmpty)
        XCTAssertFalse(undo.canRedo)
    }

    @MainActor
    func testNativeEraserResultAfterTouchLiftIsIncludedInOneUndoAction() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = rubberHost(width: 24, shapes: [shape])
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        host.beginErasing(at: CGPoint(x: 150, y: 130))
        host.continueErasing(at: CGPoint(x: 150, y: 170))
        host.finishErasing()
        // PencilKit documents that drawingDidChange can follow tool-end.
        host.canvas.drawing = PKDrawing()
        host.canvasViewDrawingDidChange(host.canvas)
        undo.endUndoGrouping()
        let erasedShapes = host.shapes
        undo.undo()
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertEqual(host.canvas.drawing.strokes.count, 1)
        XCTAssertFalse(undo.canUndo)
        undo.redo()
        XCTAssertEqual(host.shapes, erasedShapes)
        XCTAssertTrue(host.canvas.drawing.strokes.isEmpty,
                      "Redo must capture the final native drawing, not an earlier lift snapshot")
        XCTAssertFalse(undo.canRedo)
    }

    @MainActor
    func testDelayedInkOnlyErasureIsUndoableWithoutShapeChanges() {
        let host = rubberHost(width: 24)
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        host.beginErasing(at: CGPoint(x: 150, y: 150))
        host.finishErasing()
        host.canvas.drawing = PKDrawing()
        host.canvasViewDrawingDidChange(host.canvas)
        undo.endUndoGrouping()
        XCTAssertTrue(undo.canUndo)
        undo.undo()
        XCTAssertEqual(host.canvas.drawing.strokes.count, 1)
        XCTAssertFalse(undo.canUndo)
        undo.redo()
        XCTAssertTrue(host.canvas.drawing.strokes.isEmpty)
    }

    @MainActor
    func testRubberDiameterChangesShapeFootprint() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let small = rubberHost(width: 8, shapes: [shape])
        small.beginErasing(at: CGPoint(x: 150, y: 150))
        small.finishErasing()
        let large = rubberHost(width: 60, shapes: [shape])
        large.beginErasing(at: CGPoint(x: 150, y: 150))
        large.finishErasing()
        XCTAssertTrue(ShapeRenderer.hitTest(CGPoint(x: 170, y: 150), shape: try XCTUnwrap(small.shapes.first), tolerance: 0))
        XCTAssertFalse(ShapeRenderer.hitTest(CGPoint(x: 170, y: 150), shape: try XCTUnwrap(large.shapes.first), tolerance: 0))
    }

    @MainActor
    func testBatchedRubberPreservesShapeCornersWithoutErasingShortcut() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 50, y: 50, width: 200, height: 200), filled: true)
        let host = rubberHost(width: 16, shapes: [shape])
        let originalInk = host.canvas.drawing.dataRepresentation()
        host.beginErasing(at: CGPoint(x: 80, y: 90))
        host.continueErasing(at: CGPoint(x: 80, y: 210))
        host.continueErasing(at: CGPoint(x: 220, y: 210))
        host.continueErasing(at: CGPoint(x: 220, y: 90))
        host.flushErasingFrame()
        let erased = try XCTUnwrap(host.shapes.first)
        XCTAssertFalse(ShapeRenderer.hitTest(CGPoint(x: 80, y: 150), shape: erased, tolerance: 0))
        XCTAssertFalse(ShapeRenderer.hitTest(CGPoint(x: 150, y: 210), shape: erased, tolerance: 0))
        XCTAssertFalse(ShapeRenderer.hitTest(CGPoint(x: 220, y: 150), shape: erased, tolerance: 0))
        XCTAssertTrue(ShapeRenderer.hitTest(CGPoint(x: 150, y: 90), shape: erased, tolerance: 0))
        XCTAssertTrue(ShapeRenderer.hitTest(CGPoint(x: 150, y: 150), shape: erased, tolerance: 0))
        host.finishErasing()
        XCTAssertEqual(host.canvas.drawing.dataRepresentation(), originalInk)
    }

    @MainActor
    func testRubberLiftFlushesFinalShapeSamplesBeforeUndoRegistration() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = rubberHost(width: 20, shapes: [shape])
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        host.beginErasing(at: CGPoint(x: 150, y: 100))
        host.continueErasing(at: CGPoint(x: 150, y: 200))
        XCTAssertEqual(host.shapes, [shape])
        host.finishErasing()
        undo.endUndoGrouping()
        let erased = try XCTUnwrap(host.shapes.first)
        XCTAssertFalse(ShapeRenderer.hitTest(CGPoint(x: 150, y: 150), shape: erased, tolerance: 0))
        undo.undo()
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertFalse(undo.canUndo)
        undo.redo()
        XCTAssertEqual(host.shapes, [erased])
    }

    @MainActor
    func testCancellingRubberRestoresNativeInkAndShapesAndDiscardsPendingSamples() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = rubberHost(width: 24, shapes: [shape])
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        host.beginErasing(at: CGPoint(x: 130, y: 100))
        host.continueErasing(at: CGPoint(x: 130, y: 200))
        host.canvas.drawing = PKDrawing()
        host.canvasViewDrawingDidChange(host.canvas)
        host.flushErasingFrame()
        XCTAssertNotEqual(host.shapes, [shape])
        host.continueErasing(at: CGPoint(x: 180, y: 200))
        host.finishErasing(cancelled: true)
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertEqual(host.canvas.drawing.strokes.count, 1)
        XCTAssertFalse(undo.canUndo)
        host.flushErasingFrame()
        XCTAssertEqual(host.shapes, [shape])
    }

    @MainActor
    func testDensePageCompanionSamplesLeaveNativeStrokeDataUnchanged() throws {
        let strokes = (0..<200).map { row -> PKStroke in
            let y = CGFloat(60 + row * 3)
            let points = [40.0, 220, 400, 580, 720].enumerated().map { index, x in
                PKStrokePoint(location: CGPoint(x: x, y: y), timeOffset: Double(index) * 0.1,
                              size: CGSize(width: 3, height: 3), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
            }
            return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        }
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(strokes: strokes), paper: .blank, backgroundURL: nil)
        host.configure(mode: .ink, fingerDrawing: true)
        host.applyTool(PKEraserTool(.fixedWidthBitmap, width: 24))
        let original = host.canvas.drawing.dataRepresentation()
        host.beginErasing(at: CGPoint(x: 100, y: 150))
        for index in 1...500 { host.continueErasing(at: CGPoint(x: 100 + Double(index), y: 150)) }
        host.flushErasingFrame()
        host.finishErasing()
        XCTAssertEqual(host.canvas.drawing.dataRepresentation(), original)
        XCTAssertEqual(host.canvas.drawing.strokes.count, strokes.count)
        XCTAssertTrue(host.canvas.drawing.strokes.allSatisfy { $0.mask == nil })
    }

    @MainActor
    func testRubberCanvasCoordinatesApplyScrollOffsetOnlyOnceAcrossZoomLevels() {
        let host = rubberHost(width: 24)
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 900)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        let document = CGPoint(x: 220, y: 300)
        for zoom: CGFloat in [1, 2, 3] {
            host.canvas.zoomScale = zoom
            for offset in [CGPoint(x: -16, y: -16), CGPoint(x: 70, y: 180), CGPoint(x: 210, y: 420)] {
                host.canvas.contentOffset = offset
                let hostPoint = CGPoint(x: document.x * zoom - offset.x,
                                        y: document.y * zoom - offset.y)
                // UIScrollView location(in:) includes its bounds origin. This
                // conversion reflects a stylus location reported in the canvas.
                let canvasPoint = host.canvas.convert(hostPoint, from: host)
                let actual = host.documentPoint(fromCanvasPoint: canvasPoint)
                XCTAssertEqual(actual.x, document.x, accuracy: 0.001)
                XCTAssertEqual(actual.y, document.y, accuracy: 0.001)
            }
        }
    }

    @MainActor
    func testCachedShapeErasurePreviewMatchesSavedRendering() throws {
        let lower = NoteShape(kind: .rectangle, frame: CGRect(x: 40, y: 40, width: 220, height: 220), color: .black, filled: true)
        let shape = NoteShape(kind: .ellipse, frame: CGRect(x: 60, y: 60, width: 180, height: 180),
                              color: RGBAColor(red: 1, green: 0, blue: 0, alpha: 0.4), filled: true)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 150, y: 40)); path.addLine(to: CGPoint(x: 150, y: 260))
        let cut = path.copy(strokingWithWidth: 24, lineCap: .round, lineJoin: .round, miterLimit: 10)
        var session = ShapeRenderer.ErasureSession()
        let erased = session.erasing(shape, footprint: cut)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: format)
        let live = renderer.image { ShapeRenderer.draw([lower, erased], in: $0.cgContext, erasureSession: session) }
        let saved = renderer.image { ShapeRenderer.draw([lower, erased], in: $0.cgContext) }
        let liveImage = try XCTUnwrap(live.cgImage), savedImage = try XCTUnwrap(saved.cgImage)
        let liveBytes = try XCTUnwrap(liveImage.dataProvider?.data) as Data
        let savedBytes = try XCTUnwrap(savedImage.dataProvider?.data) as Data
        for point in [CGPoint(x: 150, y: 150), CGPoint(x: 100, y: 150), CGPoint(x: 200, y: 150), CGPoint(x: 50, y: 50)] {
            let liveOffset = Int(point.y) * liveImage.bytesPerRow + Int(point.x) * 4
            let savedOffset = Int(point.y) * savedImage.bytesPerRow + Int(point.x) * 4
            for channel in 0..<4 {
                XCTAssertEqual(Int(liveBytes[liveOffset + channel]), Int(savedBytes[savedOffset + channel]), accuracy: 1)
            }
        }
    }

    @MainActor
    func testPageEdgeNavigationIgnoresNormalScrollAndProgrammaticBounce() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        let edges = pageScrollEdges(host)
        // Programmatic scrolls and bounce/deceleration cannot turn pages.
        setPageScrollOffset(host, y: edges.bottom + 80)
        setPageScrollOffset(host, y: edges.top - 80)
        setPageScrollOffset(host, y: edges.top)
        host.trackPagePan(.began)
        setPageScrollOffset(host, y: (edges.top + edges.bottom) / 2)
        host.trackPagePan(.changed, translation: CGPoint(x: 0, y: -(edges.bottom - edges.top) / 2))
        host.trackPagePan(.ended)
        setPageScrollOffset(host, y: edges.bottom + 80)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)
    }

    @MainActor
    func testPageEdgePullTurnsNextOrPreviousExactlyOnceAfterRelease() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        let edges = pageScrollEdges(host)
        setPageScrollOffset(host, y: edges.bottom)
        host.trackPagePan(.began)
        setPageScrollOffset(host, y: edges.bottom + 64)
        host.trackPagePan(.changed)
        XCTAssertTrue(turns.isEmpty, "Replacing the page must wait until the drag releases")
        host.trackPagePan(.ended)
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertEqual(turns, [.next])
        setPageScrollOffset(host, y: edges.top)
        host.trackPagePan(.began)
        setPageScrollOffset(host, y: edges.top - 64)
        host.trackPagePan(.changed)
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertEqual(turns, [.next, .previous])
    }

    @MainActor
    func testSlowDragTurnsAtBothEdgesWithoutRubberBanding() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        host.configure(mode: .ink, fingerDrawing: true)
        let edges = pageScrollEdges(host)
        for (edge, travel) in [(edges.bottom, CGFloat(-60)), (edges.top, CGFloat(60))] {
            setPageScrollOffset(host, y: edge)
            host.trackPagePan(.began)
            host.trackPagePan(.changed, translation: CGPoint(x: 2, y: travel / 2))
            host.trackPagePan(.changed, translation: CGPoint(x: 2, y: travel))
            let turnsBeforeRelease = turns
            await drainPageTurnCallbacks()
            XCTAssertEqual(turns, turnsBeforeRelease)
            host.trackPagePan(.ended)
            host.trackPagePan(.ended)
            await drainPageTurnCallbacks()
        }
        XCTAssertEqual(turns, [.next, .previous])
    }

    @MainActor
    func testReversingOrCancellingTouchDragKeepsTheCurrentPage() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        setPageScrollOffset(host, y: pageScrollEdges(host).bottom)
        host.trackPagePan(.began)
        host.trackPagePan(.changed, translation: CGPoint(x: 0, y: -60))
        host.trackPagePan(.changed, translation: CGPoint(x: 0, y: -30), velocity: CGPoint(x: 0, y: 600))
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)

        host.trackPagePan(.began)
        host.trackPagePan(.changed, translation: CGPoint(x: 0, y: -60))
        host.trackPagePan(.cancelled)
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)
    }

    @MainActor
    func testPageEdgePullDoesNotNavigateBeyondFirstOrLastPage() async {
        var turns: [PageTurnDirection] = []
        let first = pageNavigationHost(canPrevious: false, canNext: true) { turns.append($0) }
        let firstEdges = pageScrollEdges(first)
        setPageScrollOffset(first, y: firstEdges.top)
        first.trackPagePan(.began)
        setPageScrollOffset(first, y: firstEdges.top - 80)
        first.trackPagePan(.changed)
        first.trackPagePan(.ended)
        let last = pageNavigationHost(canPrevious: true, canNext: false) { turns.append($0) }
        let lastEdges = pageScrollEdges(last)
        setPageScrollOffset(last, y: lastEdges.bottom)
        last.trackPagePan(.began)
        setPageScrollOffset(last, y: lastEdges.bottom + 80)
        last.trackPagePan(.changed)
        last.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)
    }

    @MainActor
    func testReversingPageEdgePullCancelsTheTurn() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        let edge = pageScrollEdges(host).bottom
        setPageScrollOffset(host, y: edge)
        host.trackPagePan(.began)
        setPageScrollOffset(host, y: edge + 70)
        host.trackPagePan(.changed)
        setPageScrollOffset(host, y: edge + 8)
        host.trackPagePan(.changed)
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)
    }

    @MainActor
    func testZoomingOrUsingDrawingToolCannotTurnPages() async {
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        var edge = pageScrollEdges(host).bottom
        setPageScrollOffset(host, y: edge)
        host.trackPagePan(.began)
        host.canvas.zoomScale *= 1.5
        host.scrollViewDidZoom(host.canvas)
        edge = pageScrollEdges(host).bottom
        setPageScrollOffset(host, y: edge + 80)
        host.trackPagePan(.changed)
        host.trackPagePan(.ended)
        setPageScrollOffset(host, y: edge)
        host.canvasViewDidBeginUsingTool(host.canvas)
        host.trackPagePan(.began)
        setPageScrollOffset(host, y: edge + 80)
        host.trackPagePan(.changed)
        host.trackPagePan(.ended)
        host.canvasViewDidEndUsingTool(host.canvas)
        await drainPageTurnCallbacks()
        XCTAssertTrue(turns.isEmpty)
    }

    @MainActor
    func testFingerEditsOnlySelectedObjectsWithTouchToScroll() {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
        let finger = NSNumber(value: UITouch.TouchType.direct.rawValue)
        let pan = host.canvas.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer }
            .first { $0 !== host.canvas.panGestureRecognizer && $0.delegate === host }
        host.configure(mode: .shapes, fingerDrawing: false)
        XCTAssertEqual(pan?.allowedTouchTypes.contains(finger), true, "A finger must be able to move and resize shapes")
        XCTAssertFalse(host.holdsShape(at: CGPoint(x: 150, y: 150)), "Scrolling over an unselected shape must not move it")
        host.selectObject(at: CGPoint(x: 150, y: 150))
        XCTAssertTrue(host.holdsShape(at: CGPoint(x: 150, y: 150)), "A selected shape moves with a finger")
        let outline = NoteShape(kind: .ellipse, frame: CGRect(x: 300, y: 600, width: 180, height: 130))
        host.setShapes([shape, outline])
        XCTAssertFalse(host.holdsShape(at: CGPoint(x: 390, y: 665)))
        host.selectObject(at: CGPoint(x: 390, y: 665))
        XCTAssertTrue(host.holdsShape(at: CGPoint(x: 390, y: 665)), "A selected outline can be dragged by its empty middle")
        let note = NoteShape(kind: .text, frame: CGRect(x: 100, y: 800, width: 300, height: 60), text: "A note to scroll past")
        host.setShapes([note])
        XCTAssertFalse(host.holdsShape(at: CGPoint(x: 150, y: 820)), "Scrolling over a text box must not move it")
        host.selectObject(at: CGPoint(x: 150, y: 820))
        XCTAssertTrue(host.holdsShape(at: CGPoint(x: 150, y: 820)))
        XCTAssertFalse(host.holdsShape(at: CGPoint(x: 400, y: 400)), "A finger away from shapes still moves the page")

        // A finger on a picture scrolls the page until a tap has selected the picture.
        let onPicture = CGPoint(x: 400, y: 400)
        let photo = NoteShape(kind: .image, frame: CGRect(x: 300, y: 300, width: 300, height: 200), imageFile: "image-\(UUID().uuidString).jpg")
        host.setShapes([photo, shape])
        XCTAssertFalse(host.holdsShape(at: onPicture), "A finger on an unselected picture moves the page")
        let cover = NoteShape(kind: .rectangle, frame: CGRect(x: 350, y: 350, width: 100, height: 100), filled: true)
        host.setShapes([photo, cover])
        host.selectObject(at: onPicture)
        XCTAssertEqual(host.selectedShape?.id, cover.id, "A tap picks the shape above the picture")
        XCTAssertTrue(host.holdsShape(at: onPicture), "A selected shape above the picture moves with a finger")
        host.setShapes([photo, shape])
        host.selectObject(at: onPicture)
        XCTAssertEqual(host.selectedShape?.id, photo.id)
        XCTAssertTrue(host.holdsShape(at: onPicture), "A selected picture moves with a finger")
        let upper = NoteShape(kind: .image, frame: CGRect(x: 380, y: 380, width: 100, height: 80), imageFile: "image-\(UUID().uuidString).jpg")
        host.setShapes([photo, upper])
        host.selectObject(at: CGPoint(x: 320, y: 320))
        XCTAssertEqual(host.selectedShape?.id, photo.id)
        XCTAssertFalse(host.holdsShape(at: CGPoint(x: 420, y: 420)), "A finger on an unselected picture above the selected one moves the page")

        // A tap on a picture selects it even inside the box of a selected outline above it.
        let picture = NoteShape(kind: .image, frame: PageRenderer.pageBounds, imageFile: "image-\(UUID().uuidString).jpg")
        host.setShapes([picture, outline])
        host.selectObject(at: CGPoint(x: 300, y: 665))
        XCTAssertEqual(host.selectedShape?.id, outline.id)
        host.selectObject(at: CGPoint(x: 390, y: 665))
        XCTAssertEqual(host.selectedShape?.id, picture.id, "A tap picks the picture beneath the selected outline's box")

        // A drag that starts inside a selected outline's box moves the outline, not the picture beneath.
        host.selectObject(at: CGPoint(x: 300, y: 665))
        XCTAssertEqual(host.selectedShape?.id, outline.id)
        XCTAssertTrue(host.holdsShape(at: CGPoint(x: 390, y: 665)), "The selected outline wins over the picture beneath")
        let inBox = CGPoint(x: 390, y: 665)
        host.editTouchStart = inBox
        host.trackShapeDrag(.began, at: inBox)
        host.trackShapeDrag(.changed, at: CGPoint(x: 410, y: 645))
        host.trackShapeDrag(.ended, at: CGPoint(x: 410, y: 645))
        XCTAssertEqual(host.selectedShape?.id, outline.id, "Dragging inside the box keeps the outline selected")
        XCTAssertEqual(host.shapes.first { $0.id == outline.id }?.frame.origin, CGPoint(x: 320, y: 580), "The outline moved")
        XCTAssertEqual(host.shapes.first { $0.id == picture.id }?.frame, picture.frame, "The picture beneath stayed")

        // A picture that fills the page can't move, so even when selected a finger scrolls; its corner still resizes.
        host.setShapes([picture])
        XCTAssertFalse(host.holdsShape(at: onPicture), "A finger on an unselected page-filling picture moves the page")
        host.selectObject(at: onPicture)
        XCTAssertEqual(host.selectedShape?.id, picture.id)
        XCTAssertFalse(host.holdsShape(at: onPicture), "A selected page-filling picture lets the page scroll")
        XCTAssertTrue(host.holdsShape(at: CGPoint(x: picture.frame.maxX - 5, y: picture.frame.maxY - 5)))
        host.configure(mode: .laser, fingerDrawing: false)
        XCTAssertEqual(pan?.allowedTouchTypes.contains(finger), false, "The laser keeps following the pencil setting")
    }

    /// PencilKit keeps more drawing recognizers under the canvas than `drawingGestureRecognizer`.
    /// One that accepts a finger makes the shape and laser drags wait until it fails, which
    /// only happens after about 130 points of travel.
    @MainActor
    func testWithoutTouchToScrollOnlyDrawModeLetsPencilKitClaimFingers() {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        let finger = NSNumber(value: UITouch.TouchType.direct.rawValue)
        func drawingRecognizers(in view: UIView) -> [UIGestureRecognizer] {
            (view.gestureRecognizers ?? []).filter { NSStringFromClass(type(of: $0)).contains("PKDrawingGestureRecognizer") }
                + view.subviews.flatMap(drawingRecognizers)
        }
        func fingerClaimers() -> [UIGestureRecognizer] {
            drawingRecognizers(in: host.canvas).filter { $0.isEnabled && $0.allowedTouchTypes.contains(finger) }
        }
        host.configure(mode: .ink, fingerDrawing: true)
        XCTAssertGreaterThanOrEqual(drawingRecognizers(in: host.canvas).count, 2, "The probe must see PencilKit's recognizers")
        XCTAssertFalse(fingerClaimers().isEmpty, "With Touch to Scroll off, a finger draws in Draw mode")
        XCTAssertEqual(host.canvas.drawingPolicy, .anyInput)
        for mode in [CanvasMode.shapes, .laser] {
            host.configure(mode: mode, fingerDrawing: true)
            XCTAssertEqual(fingerClaimers().count, 0, "A finger in \(mode) mode must reach the shape or laser drag at once")
        }
        host.configure(mode: .ink, fingerDrawing: true)
        XCTAssertEqual(host.canvas.drawingPolicy, .anyInput, "Returning to Draw mode restores finger drawing")
    }

    @MainActor
    func testDraggedShapeStaysUnderTheFingerFromTouchDown() {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
        host.configure(mode: .shapes, fingerDrawing: false)
        // A pan begins only after the touch has travelled a little from where it went down.
        host.editTouchStart = CGPoint(x: 150, y: 150)
        host.trackShapeDrag(.began, at: CGPoint(x: 162, y: 159))
        host.trackShapeDrag(.changed, at: CGPoint(x: 200, y: 190))
        host.trackShapeDrag(.ended, at: CGPoint(x: 200, y: 190))
        XCTAssertEqual(host.shapes[0].frame, CGRect(x: 150, y: 140, width: 100, height: 100))

        host.editTouchStart = CGPoint(x: 250, y: 240)
        host.trackShapeDrag(.began, at: CGPoint(x: 262, y: 249))
        host.trackShapeDrag(.changed, at: CGPoint(x: 290, y: 280))
        host.trackShapeDrag(.ended, at: CGPoint(x: 290, y: 280))
        XCTAssertEqual(host.shapes[0].frame, CGRect(x: 150, y: 140, width: 140, height: 140), "The corner handle follows the finger too")
    }

    /// Selects the only object and drags its corner handle by the given distance.
    @MainActor
    private func resize(_ host: PaperCanvasHost, by delta: CGSize) throws {
        let frame = try XCTUnwrap(host.selectedShape?.frame)
        let corner = CGPoint(x: frame.maxX, y: frame.maxY)
        host.editTouchStart = corner
        host.trackShapeDrag(.began, at: corner)
        let end = CGPoint(x: corner.x + delta.width, y: corner.y + delta.height)
        host.trackShapeDrag(.changed, at: end)
        host.trackShapeDrag(.ended, at: end)
    }

    @MainActor
    func testResizingATextBoxAdjustsItsFontSize() throws {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.addText("Shopping list for the weekend", color: .black)
        host.configure(mode: .shapes, fingerDrawing: false)
        host.selectObject(at: try XCTUnwrap(host.shapes.first).frame.origin.applying(.init(translationX: 5, y: 5)))
        let original = try XCTUnwrap(host.selectedShape)

        try resize(host, by: CGSize(width: 200, height: 90))
        let larger = try XCTUnwrap(host.selectedShape)
        XCTAssertGreaterThan(larger.fontSize, original.fontSize + 6, "A larger box makes the text larger")
        XCTAssertEqual(larger.frame.width, original.frame.width + 200, accuracy: 0.01)
        XCTAssertEqual(larger.frame.height, ShapeRenderer.textHeight(larger.text ?? "", width: larger.frame.width, fontSize: larger.fontSize),
                       "The box closes around its text")

        try resize(host, by: CGSize(width: -380, height: -60))
        let smaller = try XCTUnwrap(host.selectedShape)
        XCTAssertLessThan(smaller.fontSize, larger.fontSize, "A smaller box makes the text smaller")
        XCTAssertTrue(ShapeRenderer.wordsFit(smaller.text ?? "", width: smaller.frame.width, fontSize: smaller.fontSize), "No word is broken")
        XCTAssertGreaterThanOrEqual(smaller.frame.height, ShapeRenderer.textHeight(smaller.text ?? "", width: smaller.frame.width, fontSize: smaller.fontSize),
                                    "No text is cut off")

        try resize(host, by: CGSize(width: 0, height: 0))
        XCTAssertEqual(host.selectedShape, smaller, "Touching the handle without dragging changes nothing")
    }

    @MainActor
    func testResizingATextBoxNeverCutsOffTextAndIsOneUndoStep() throws {
        let long = Array(repeating: "A sentence that fills the page.", count: 30).joined(separator: " ")
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.addText(long, color: .black)
        host.configure(mode: .shapes, fingerDrawing: false)
        let original = try XCTUnwrap(host.selectedShape)
        let undo = host.canvas.historyUndoManager
        undo.removeAllActions()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        try resize(host, by: CGSize(width: -290, height: -900))
        undo.endUndoGrouping()
        let squeezed = try XCTUnwrap(host.shapes.first)
        XCTAssertTrue(ShapeRenderer.textFitsPage(squeezed))
        XCTAssertGreaterThanOrEqual(squeezed.frame.height, ShapeRenderer.textHeight(long, width: squeezed.frame.width, fontSize: squeezed.fontSize))
        if undo.canUndo { undo.undo() }
        XCTAssertEqual(host.shapes, [original])
        undo.groupsByEvent = true

        // A link broken over lines stays readable instead of shrinking to fit one line.
        let link = "https://example.com/" + String(repeating: "abcdefghij", count: 12)
        let shape = NoteShape(kind: .text, frame: CGRect(x: 50, y: 50, width: 320, height: 200), text: link)
        host.setShapes([shape])
        host.selectObject(at: CGPoint(x: 60, y: 60))
        try resize(host, by: CGSize(width: 20, height: 0))
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(host.shapes.first).fontSize, 24)
    }

    @MainActor
    func testShrinkingATextBoxNeverEnlargesTheTextAndWordsRecover() throws {
        let text = "Shopping list for the weekend"
        func resized(_ frame: CGRect, fontSize: Double, rotation: Double = 0, by delta: CGSize) throws -> NoteShape {
            let shape = NoteShape(kind: .text, frame: frame, rotation: rotation, text: text, fontSize: fontSize)
            let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
            host.configure(mode: .shapes, fingerDrawing: false)
            host.selectObject(at: CGPoint(x: frame.midX, y: frame.midY))
            try resize(host, by: delta)
            return try XCTUnwrap(host.shapes.first)
        }
        // Small text sits in a box with the minimum height, taller than the text.
        XCTAssertLessThanOrEqual(try resized(CGRect(x: 50, y: 50, width: 320, height: 20), fontSize: 12, by: CGSize(width: -20, height: 0)).fontSize, 12)
        // Version 1.1 left empty space below the text of an enlarged box.
        XCTAssertLessThanOrEqual(try resized(CGRect(x: 50, y: 50, width: 340, height: 300), fontSize: 24, by: CGSize(width: -5, height: -5)).fontSize, 24)
        // Words broken in a tiny box are whole again in a large one.
        let recovered = try resized(CGRect(x: 50, y: 50, width: 20, height: 100), fontSize: 6, by: CGSize(width: 180, height: 200))
        XCTAssertGreaterThan(recovered.fontSize, 12)
        XCTAssertTrue(ShapeRenderer.wordsFit(text, width: recovered.frame.width, fontSize: recovered.fontSize))
    }

    @MainActor
    func testResizeWithoutEffectAddsNoUndoStepAndCancelRestoresTheText() throws {
        let text = "One\nTwo\nThree"
        let height = ShapeRenderer.textHeight(text, width: 320, fontSize: 24)
        let shape = NoteShape(kind: .text, frame: CGRect(x: 50, y: 50, width: 320, height: height), text: text)
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
        host.configure(mode: .shapes, fingerDrawing: false)
        host.selectObject(at: CGPoint(x: 60, y: 60))
        host.canvas.historyUndoManager.removeAllActions()
        try resize(host, by: CGSize(width: 0, height: 0.5))
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertFalse(host.canvas.historyUndoManager.canUndo, "Undo must not do nothing")

        let corner = CGPoint(x: shape.frame.maxX, y: shape.frame.maxY)
        host.editTouchStart = corner
        host.trackShapeDrag(.began, at: corner)
        host.trackShapeDrag(.changed, at: CGPoint(x: corner.x + 100, y: corner.y + 200))
        XCTAssertGreaterThan(try XCTUnwrap(host.shapes.first).fontSize, 24)
        host.trackShapeDrag(.cancelled, at: corner)
        XCTAssertEqual(host.shapes, [shape])
    }

    @MainActor
    func testResizingTextWithoutSpacesEnlargesIt() throws {
        let text = "今天去超市买牛奶面包鸡蛋和水果然后回家做饭"
        let height = ShapeRenderer.textHeight(text, width: 320, fontSize: 24)
        let shape = NoteShape(kind: .text, frame: CGRect(x: 50, y: 50, width: 320, height: height), text: text)
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
        host.configure(mode: .shapes, fingerDrawing: false)
        host.selectObject(at: CGPoint(x: 60, y: 60))
        try resize(host, by: CGSize(width: 40, height: 40))
        XCTAssertGreaterThan(try XCTUnwrap(host.shapes.first).fontSize, 24)
    }

    @MainActor
    func testResizedTextStaysInPlaceAtThePageEndAndWhenRotated() throws {
        // The width of the word limits the font, so dragging down has no effect.
        let height = ShapeRenderer.textHeight("Hi", width: 40, fontSize: 24)
        for rotation in [0.0, 90, 30] {
            let y = rotation == 0 ? PageRenderer.pageSize.height - height - 5 : 400
            var shape = NoteShape(kind: .text, frame: CGRect(x: 100, y: y, width: 40, height: height), rotation: rotation, text: "Hi")
            shape.fontSize = ShapeRenderer.fontSize(fitting: "Hi", in: CGSize(width: 40, height: 500))
            shape.frame.size.height = ShapeRenderer.textHeight("Hi", width: 40, fontSize: shape.fontSize)
            let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
            host.configure(mode: .shapes, fingerDrawing: false)
            host.selectObject(at: CGPoint(x: shape.frame.midX, y: shape.frame.midY))
            // The handle sits at the corner of the dashed box around the shape.
            let bounds = ShapeRenderer.path(for: shape).bounds
            let corner = CGPoint(x: bounds.maxX, y: bounds.maxY)
            let end = CGPoint(x: corner.x, y: corner.y + 60)
            host.editTouchStart = corner
            host.trackShapeDrag(.began, at: corner)
            host.trackShapeDrag(.changed, at: end)
            XCTAssertGreaterThan(try XCTUnwrap(host.shapes.first).frame.height, shape.frame.height, "The drag at \(rotation) degrees reached the box")
            host.trackShapeDrag(.ended, at: end)
            XCTAssertEqual(host.shapes, [shape], "\(rotation) degrees")
            XCTAssertFalse(host.canvas.historyUndoManager.canUndo, "\(rotation) degrees")
        }
    }

    @MainActor
    func testClosingARotatedTextBoxKeepsItsTextInPlace() throws {
        let shape = NoteShape(kind: .text, frame: CGRect(x: 200, y: 300, width: 300, height: 200), rotation: 90, text: "Turned", fontSize: 24)
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [shape])
        host.configure(mode: .shapes, fingerDrawing: false)
        host.selectObject(at: CGPoint(x: 350, y: 400))
        let bounds = ShapeRenderer.path(for: shape).bounds
        let corner = CGPoint(x: bounds.maxX, y: bounds.maxY)
        host.editTouchStart = corner
        host.trackShapeDrag(.began, at: corner)
        host.trackShapeDrag(.changed, at: CGPoint(x: corner.x + 10, y: corner.y + 10))
        // The text starts at the top right of a box turned by 90 degrees.
        let dragged = ShapeRenderer.path(for: try XCTUnwrap(host.shapes.first)).bounds
        XCTAssertEqual(dragged.maxX, corner.x + 10, accuracy: 0.5, "The handle follows the finger")
        XCTAssertEqual(dragged.maxY, corner.y + 10, accuracy: 0.5, "The handle follows the finger")
        host.trackShapeDrag(.ended, at: corner)
        let closed = ShapeRenderer.path(for: try XCTUnwrap(host.shapes.first)).bounds
        XCTAssertLessThan(closed.width, dragged.width - 50, "The box closed around its text")
        XCTAssertEqual(closed.maxX, dragged.maxX, accuracy: 0.5)
        XCTAssertEqual(closed.minY, dragged.minY, accuracy: 0.5)
    }

    @MainActor
    func testDarkPageChangesOnlyHowThePageIsShown() {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 100, y: 100, width: 100, height: 100), filled: true)
        let ink = sampleInk()
        let host = PaperCanvasHost(pageID: UUID(), drawing: ink, paper: .ruled, backgroundURL: nil, shapes: [shape])
        var changes = 0
        host.onChange = { _ in changes += 1 }
        host.onShapesChange = { _ in changes += 1 }
        XCTAssertEqual(host.canvas.overrideUserInterfaceStyle, .light)
        host.setDarkPage(true)
        XCTAssertEqual(host.canvas.overrideUserInterfaceStyle, .dark, "PencilKit lightens dark ink on a dark page")
        XCTAssertEqual(host.shapes, [shape])
        XCTAssertEqual(host.canvas.drawing.dataRepresentation(), ink.dataRepresentation())
        // Clearing swaps in a new canvas, which has to stay dark.
        host.clearPage()
        XCTAssertEqual(host.canvas.overrideUserInterfaceStyle, .dark)
        host.setDarkPage(false)
        XCTAssertEqual(host.canvas.overrideUserInterfaceStyle, .light)
        XCTAssertEqual(changes, 2, "Only clearing the page changed it")
    }

    @MainActor
    func testLaserTrailStartsWhereTheTouchWentDown() {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.configure(mode: .laser, fingerDrawing: false)
        host.editTouchStart = CGPoint(x: 100, y: 100)
        host.trackLaserDrag(.began, at: CGPoint(x: 112, y: 109))
        XCTAssertEqual(host.laserTrails.last?.points, [CGPoint(x: 100, y: 100), CGPoint(x: 112, y: 109)])
    }

    @MainActor
    func testOneFingerDragMovesPageOnlyWithTouchToScroll() {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.configure(mode: .ink, fingerDrawing: false)
        XCTAssertEqual(host.canvas.panGestureRecognizer.minimumNumberOfTouches, 1)
        XCTAssertFalse(host.canvas.panGestureRecognizer.allowedTouchTypes.contains(NSNumber(value: UITouch.TouchType.pencil.rawValue)),
                       "The pencil must draw, never scroll")
        host.configure(mode: .ink, fingerDrawing: true)
        XCTAssertEqual(host.canvas.panGestureRecognizer.minimumNumberOfTouches, 2, "One finger draws with Touch to Scroll off")
    }

    @MainActor
    func testTwoFingerPullWithSlightPinchDriftStillTurnsPages() async {
        // Real two-finger swipes change finger spacing a little, so UIKit zooms slightly.
        var turns: [PageTurnDirection] = []
        let host = pageNavigationHost { turns.append($0) }
        var edges = pageScrollEdges(host)
        setPageScrollOffset(host, y: edges.bottom)
        host.trackPagePan(.began)
        host.canvas.zoomScale *= 1.015
        host.scrollViewDidZoom(host.canvas)
        host.trackPagePan(.changed, translation: CGPoint(x: 2, y: -60))
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertEqual(turns, [.next])
        host.canvas.zoomScale /= 1.015
        host.scrollViewDidZoom(host.canvas)
        edges = pageScrollEdges(host)
        setPageScrollOffset(host, y: edges.top)
        host.trackPagePan(.began)
        host.canvas.zoomScale *= 0.99
        host.scrollViewDidZoom(host.canvas)
        host.trackPagePan(.changed, translation: CGPoint(x: 2, y: 60))
        host.trackPagePan(.ended)
        await drainPageTurnCallbacks()
        XCTAssertEqual(turns, [.next, .previous])
    }

    @MainActor
    func testPreviousPageEntryStartsAtBottomOnlyOnInitialLayout() {
        let host = pageNavigationHost(entryPosition: .bottom) { _ in }
        let edges = pageScrollEdges(host)
        XCTAssertGreaterThan(edges.bottom, edges.top)
        // UIScrollView rounds resting offsets to the display's pixel grid.
        XCTAssertEqual(host.canvas.contentOffset.y, edges.bottom, accuracy: 0.5)
        setPageScrollOffset(host, y: edges.top)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        XCTAssertEqual(host.canvas.contentOffset.y, edges.top, accuracy: 0.01,
                       "Ordinary layout updates must not jump back to the entry position")
    }

    @MainActor
    private func pageNavigationHost(canPrevious: Bool = true, canNext: Bool = true,
                                    entryPosition: PageEntryPosition = .top,
                                    onTurn: @escaping (PageTurnDirection) -> Void) -> PaperCanvasHost {
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.configurePageNavigation(canGoPrevious: canPrevious, canGoNext: canNext,
                                     entryPosition: entryPosition, onTurn: onTurn)
        host.frame = CGRect(x: 0, y: 0, width: 640, height: 700)
        host.setNeedsLayout()
        host.layoutIfNeeded()
        return host
    }

    @MainActor
    private func pageScrollEdges(_ host: PaperCanvasHost) -> (top: CGFloat, bottom: CGFloat) {
        let top = -host.canvas.adjustedContentInset.top
        let bottom = max(top, PageRenderer.pageSize.height * host.canvas.zoomScale - host.canvas.bounds.height + host.canvas.adjustedContentInset.bottom)
        return (top, bottom)
    }

    @MainActor
    private func setPageScrollOffset(_ host: PaperCanvasHost, y: CGFloat) {
        host.canvas.contentOffset = CGPoint(x: host.canvas.contentOffset.x, y: y)
        host.scrollViewDidScroll(host.canvas)
    }

    @MainActor
    private func drainPageTurnCallbacks() async {
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    @MainActor
    private func rubberHost(width: CGFloat, shapes: [NoteShape] = []) -> PaperCanvasHost {
        let points = [40.0, 100, 150, 200, 260].enumerated().map { index, x in
            PKStrokePoint(location: CGPoint(x: x, y: 150), timeOffset: Double(index) * 0.1,
                          size: CGSize(width: 8, height: 8), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        let stroke = PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let host = PaperCanvasHost(pageID: UUID(), drawing: PKDrawing(strokes: [stroke]), paper: .blank, backgroundURL: nil, shapes: shapes)
        host.configure(mode: .ink, fingerDrawing: true)
        host.applyTool(PKEraserTool(.fixedWidthBitmap, width: width))
        return host
    }

    @MainActor
    private func sampleInk() -> PKDrawing {
        let points = [CGPoint(x: 90, y: 110), CGPoint(x: 210, y: 230)].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) * 0.1, size: CGSize(width: 8, height: 8), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))])
    }
}
