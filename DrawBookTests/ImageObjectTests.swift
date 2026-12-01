import XCTest
import UIKit
import PencilKit
import UniformTypeIdentifiers
@testable import DrawBook

@MainActor
final class ImageObjectTests: XCTestCase {
    func testShapesSavedBeforeImageSupportDecodeUnchanged() throws {
        let shape = NoteShape(kind: .rectangle, frame: CGRect(x: 10, y: 10, width: 50, height: 40))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(shape)) as? [String: Any])
        XCTAssertNil(json["imageFile"], "Non-image objects keep the earlier file format")
        XCTAssertEqual(try JSONDecoder().decode(NoteShape.self, from: JSONEncoder().encode(shape)), shape)
    }

    func testImageFilenamesMustBeAppNamed() {
        XCTAssertTrue(NoteShape.isValidImageFilename("image-\(UUID().uuidString).jpg"))
        XCTAssertTrue(NoteShape.isValidImageFilename("image-\(UUID().uuidString).png"))
        XCTAssertFalse(NoteShape.isValidImageFilename("image-../../notebook.jpg"))
        XCTAssertFalse(NoteShape.isValidImageFilename("\(UUID().uuidString).pdf"))
        XCTAssertFalse(NoteShape(kind: .image, frame: CGRect(x: 0, y: 0, width: 20, height: 20)).hasValidContent)
    }

    func testImportedImageSurvivesRelaunchDuplicateBackupAndExport() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotebookStore(rootURL: root)
        let id = try XCTUnwrap(store.createNotebook(title: "Photos", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let imported = try store.importImage(redJPEG(width: 4_000, height: 1_000), notebookID: id)
        XCTAssertEqual(imported.size, CGSize(width: 2_048, height: 512), "Large pictures are downscaled")
        let image = NoteShape(kind: .image, frame: CGRect(x: 100, y: 100, width: 400, height: 100), imageFile: imported.filename)
        try store.saveShapes([image], notebookID: id, pageID: pageID)

        let reopened = NotebookStore(rootURL: root)
        XCTAssertEqual(try reopened.shapes(notebookID: id, pageID: pageID), [image])
        let png = try PageRenderer.png(drawing: PKDrawing(), paper: .blank, backgroundURL: nil, shapes: [image],
                                       imageDirectory: reopened.imageDirectory(notebookID: id))
        let rendered = try XCTUnwrap(UIImage(contentsOfFile: png.path))
        let center = try pixel(rendered, atPagePoint: CGPoint(x: 300, y: 150))
        XCTAssertGreaterThan(center[0], 200); XCTAssertLessThan(center[1], 80)

        let duplicate = try XCTUnwrap(reopened.duplicateNotebook(id: id))
        let duplicateFile = try XCTUnwrap(reopened.imageDirectory(notebookID: duplicate)).appendingPathComponent(imported.filename)
        XCTAssertTrue(FileManager.default.fileExists(atPath: duplicateFile.path))

        let backup = try reopened.exportBackup(notebookID: id)
        defer { try? FileManager.default.removeItem(at: backup) }
        let restored = try XCTUnwrap(reopened.importBackup(from: backup))
        let restoredFile = try XCTUnwrap(reopened.imageDirectory(notebookID: restored)).appendingPathComponent(imported.filename)
        XCTAssertEqual(try reopened.shapes(notebookID: restored, pageID: pageID), [image])
        XCTAssertNotNil(UIImage(contentsOfFile: restoredFile.path))
    }

    func testPictureWithTransparencyIsStoredAsPNGAndRestored() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotebookStore(rootURL: root)
        let id = try XCTUnwrap(store.createNotebook(title: "Cut-outs", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let transparent = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: format).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
        }
        let imported = try store.importImage(transparent, notebookID: id)
        XCTAssertTrue(imported.filename.hasSuffix(".png"))
        let image = NoteShape(kind: .image, frame: CGRect(x: 10, y: 10, width: 40, height: 40), imageFile: imported.filename)
        try store.saveShapes([image], notebookID: id, pageID: pageID)

        let backup = try store.exportBackup(notebookID: id)
        defer { try? FileManager.default.removeItem(at: backup) }
        let restored = try XCTUnwrap(store.importBackup(from: backup), "Backups with PNG pictures must restore")
        let file = try XCTUnwrap(store.imageDirectory(notebookID: restored)).appendingPathComponent(imported.filename)
        XCTAssertNotNil(UIImage(contentsOfFile: file.path))
    }

    func testBackupWithOversizedImageIsRejected() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotebookStore(rootURL: root)
        let id = try XCTUnwrap(store.createNotebook(title: "Photos", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let imported = try store.importImage(redJPEG(width: 40, height: 40), notebookID: id)
        let image = NoteShape(kind: .image, frame: CGRect(x: 10, y: 10, width: 40, height: 40), imageFile: imported.filename)
        try store.saveShapes([image], notebookID: id, pageID: pageID)
        let backup = try store.exportBackup(notebookID: id)
        defer { try? FileManager.default.removeItem(at: backup) }
        XCTAssertNotNil(store.importBackup(from: backup), "An unchanged backup restores")

        // DrawBook never stores a picture larger than maximumImagePixels; a backup that does
        // would decode the full image into memory on display.
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: backup)) as? [String: Any])
        archive["images"] = [imported.filename: redJPEG(width: 4_000, height: 1_000).base64EncodedString()]
        try JSONSerialization.data(withJSONObject: archive).write(to: backup)
        let count = store.notebooks.count
        XCTAssertNil(store.importBackup(from: backup))
        XCTAssertEqual(store.notebooks.count, count)

        // DrawBook writes single JPEG or PNG images; other containers can hold more frames than the first.
        archive["images"] = [imported.filename: try twoFrameGIF().base64EncodedString()]
        try JSONSerialization.data(withJSONObject: archive).write(to: backup)
        XCTAssertNil(store.importBackup(from: backup))
        XCTAssertEqual(store.notebooks.count, count)
    }

    private func twoFrameGIF() throws -> Data {
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, 2, nil))
        let frame = try XCTUnwrap(UIImage(data: redJPEG(width: 40, height: 40))?.cgImage)
        CGImageDestinationAddImage(destination, frame, nil)
        CGImageDestinationAddImage(destination, frame, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testUnreferencedImagesAreRemovedAtLaunch() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotebookStore(rootURL: root)
        let id = try XCTUnwrap(store.createNotebook(title: "Photos", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let kept = try store.importImage(redJPEG(width: 40, height: 40), notebookID: id)
        let removed = try store.importImage(redJPEG(width: 40, height: 40), notebookID: id)
        let image = NoteShape(kind: .image, frame: CGRect(x: 10, y: 10, width: 40, height: 40), imageFile: kept.filename)
        try store.saveShapes([image], notebookID: id, pageID: pageID)
        let folder = try XCTUnwrap(store.imageDirectory(notebookID: id))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(removed.filename).path))

        _ = NotebookStore(rootURL: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(kept.filename).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(removed.filename).path))
    }

    func testUnreadableDataIsNotImported() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotebookStore(rootURL: root)
        let id = try XCTUnwrap(store.createNotebook(title: "Photos", cover: .sage, paper: .blank))
        XCTAssertThrowsError(try store.importImage(Data("not an image".utf8), notebookID: id))
    }

    func testImagesAreDrawnBelowInkAndNotErased() throws {
        let image = NoteShape(kind: .image, frame: CGRect(x: 100, y: 100, width: 200, height: 200),
                              imageFile: "image-\(UUID().uuidString).jpg")
        let erased = ShapeRenderer.erasing(image, from: CGPoint(x: 150, y: 150), to: CGPoint(x: 250, y: 250), width: 30)
        XCTAssertEqual(erased, image, "The rubber removes notes written on a picture, not the picture")
        XCTAssertTrue(ShapeRenderer.hitTest(CGPoint(x: 200, y: 200), shape: image, tolerance: 0))

        var ink = PKDrawing()
        let points = [CGPoint(x: 120, y: 200), CGPoint(x: 280, y: 200)].enumerated().map { index, location in
            PKStrokePoint(location: location, timeOffset: Double(index) * 0.1, size: CGSize(width: 12, height: 12),
                          opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        ink.strokes = [PKStroke(ink: PKInk(.pen, color: .blue), path: PKStrokePath(controlPoints: points, creationDate: Date()))]
        // With no file the placeholder is drawn; the blue stroke must stay visible above it.
        let png = try PageRenderer.png(drawing: ink, paper: .blank, backgroundURL: nil, shapes: [image])
        let rendered = try XCTUnwrap(UIImage(contentsOfFile: png.path))
        let onStroke = try pixel(rendered, atPagePoint: CGPoint(x: 200, y: 200))
        XCTAssertGreaterThan(onStroke[2], 150); XCTAssertLessThan(onStroke[0], 100)
    }

    func testCanvasAddsImageKeepsProportionsAndIgnoresStyling() throws {
        let pageID = UUID()
        let host = PaperCanvasHost(pageID: pageID, drawing: PKDrawing(), paper: .blank, backgroundURL: nil)
        host.frame = CGRect(x: 0, y: 0, width: 800, height: 1_000)
        host.layoutIfNeeded()
        let controller = CanvasController()
        controller.attach(host)
        let undo = try XCTUnwrap(host.canvas.undoManager)
        undo.groupsByEvent = false
        let filename = "image-\(UUID().uuidString).jpg"
        XCTAssertFalse(controller.addImage(filename: filename, size: CGSize(width: 2_000, height: 1_000), pageID: UUID()))
        undo.beginUndoGrouping()
        XCTAssertTrue(controller.addImage(filename: filename, size: CGSize(width: 2_000, height: 1_000), pageID: pageID))
        undo.endUndoGrouping()
        let added = try XCTUnwrap(host.shapes.first)
        XCTAssertEqual(added.kind, .image)
        XCTAssertEqual(added.frame.width / added.frame.height, 2, accuracy: 0.01)
        XCTAssertLessThanOrEqual(added.frame.maxX, PageRenderer.pageSize.width)
        XCTAssertEqual(host.selectedShape?.id, added.id)

        host.updateSelectedShape(color: .red, lineWidth: 12, filled: true)
        XCTAssertEqual(host.shapes, [added])

        host.configure(mode: .shapes, fingerDrawing: false)
        let corner = CGPoint(x: added.frame.maxX, y: added.frame.maxY)
        host.editTouchStart = corner
        undo.beginUndoGrouping()
        host.trackShapeDrag(.began, at: corner)
        host.trackShapeDrag(.changed, at: CGPoint(x: corner.x + 10, y: corner.y + 200))
        host.trackShapeDrag(.ended, at: CGPoint(x: corner.x + 10, y: corner.y + 200))
        undo.endUndoGrouping()
        let resized = try XCTUnwrap(host.shapes.first)
        XCTAssertGreaterThan(resized.frame.height, added.frame.height)
        XCTAssertEqual(resized.frame.width / resized.frame.height, 2, accuracy: 0.01)
        XCTAssertLessThanOrEqual(resized.frame.maxX, PageRenderer.pageSize.width + 0.001)

        controller.undo()
        XCTAssertEqual(host.shapes, [added])
        controller.undo()
        XCTAssertTrue(host.shapes.isEmpty)
    }

    func testAICanMoveButNotCreateOrRestyleImages() throws {
        let image = NoteShape(kind: .image, frame: CGRect(x: 100, y: 100, width: 200, height: 100),
                              imageFile: "image-\(UUID().uuidString).jpg")
        let state = AIPageState(content: AIPageContent(drawing: PKDrawing(), shapes: [image]), handwriting: [],
                                info: .init(), keys: AIPageKeys(), selectedShapeID: nil)
        let object = state.document()["objects"]?["image1"]
        XCTAssertEqual(object?["kind"], "image")
        XCTAssertNil(object?["color"])

        let create = state.execute(call("apply_patch", #"{"base_revision":0,"operations":[{"op":"add","path":"/objects/pic","value":{"kind":"image","x":0,"y":0,"width":50,"height":50}}]}"#))
        XCTAssertEqual(try JSONValue(parsing: create.result)["ok"], false)
        let tint = state.execute(call("apply_patch", ##"{"base_revision":0,"operations":[{"op":"add","path":"/objects/image1/color","value":"#FF0000"}]}"##))
        XCTAssertEqual(try JSONValue(parsing: tint.result)["ok"], false)
        XCTAssertEqual(state.content.shapes, [image])

        let move = state.execute(call("apply_patch", #"{"base_revision":0,"operations":[{"op":"replace","path":"/objects/image1/x","value":300}]}"#))
        XCTAssertEqual(try JSONValue(parsing: move.result)["ok"], true, move.result)
        XCTAssertEqual(state.content.shapes.first?.frame.minX, 300)
        XCTAssertEqual(state.content.shapes.first?.imageFile, image.imageFile)
    }

    // MARK: Helpers

    private func call(_ name: String, _ arguments: String) -> AIToolCall {
        AIToolCall(id: "1", name: name, arguments: (try? JSONValue(parsing: arguments)) ?? .string(arguments))
    }

    private func redJPEG(width: Int, height: Int) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        return image.jpegData(compressionQuality: 0.9)!
    }

    private func pixel(_ image: UIImage, atPagePoint point: CGPoint) throws -> [UInt8] {
        let source = try XCTUnwrap(image.cgImage)
        let x = point.x / 768 * CGFloat(source.width)
        let y = point.y / 1024 * CGFloat(source.height)
        let crop = try XCTUnwrap(source.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
        var bytes = [UInt8](repeating: 0, count: 4)
        try bytes.withUnsafeMutableBytes { memory in
            let context = try XCTUnwrap(CGContext(data: memory.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                                                  bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return bytes
    }

    private func testRoot() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("DrawBookImageTests-\(UUID())", isDirectory: true)
    }
}
