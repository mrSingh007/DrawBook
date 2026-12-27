import PencilKit
import XCTest
@testable import DrawBook

final class HandwritingTextTests: XCTestCase {
    func testRecognizedLinesReadFromTopToBottomAndLeftToRight() {
        func line(_ text: String, x: CGFloat, y: CGFloat) -> HandwritingLine {
            HandwritingLine(text: text, bounds: CGRect(x: x, y: y, width: 100, height: 30), confidence: 1, strokeIndices: [], words: [])
        }
        let lines = [line("milk", x: 220, y: 104), line("eggs", x: 40, y: 160), line("Buy", x: 40, y: 100)]
        XCTAssertEqual(HandwritingRecognizer.text(from: lines), "Buy milk\neggs")
        XCTAssertEqual(HandwritingRecognizer.text(from: []), "")
    }

    @MainActor
    func testRecognizedTextIsKeptUntilTheInkChanges() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotebookStore(rootURL: folder)
        let id = try XCTUnwrap(store.createNotebook(title: "Search", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let saved = folder.appendingPathComponent(id.uuidString).appendingPathComponent("\(pageID.uuidString).handwriting")
        try store.saveDrawing(PKDrawing(strokes: [stroke(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 90, y: 90))]), notebookID: id, pageID: pageID)
        let recognized = await store.handwriting(notebookID: id, pageID: pageID)

        // A marker in the file shows whether the saved text or a new reading is returned.
        var record = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: saved)) as? [String: Any])
        XCTAssertEqual((record["rows"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, recognized.map(\.text))
        record["rows"] = [["text": "Garden plan", "alternatives": ["Harden plan"]]]
        try JSONSerialization.data(withJSONObject: record).write(to: saved)
        let cached = await store.handwriting(notebookID: id, pageID: pageID)
        XCTAssertEqual(cached, [HandwrittenRow(text: "Garden plan", alternatives: ["Harden plan"])])

        let search = PageSearch()
        await search.search("garden", in: store.notebooks, store: store)
        XCTAssertEqual(search.matches.map(\.pageID), [pageID])
        XCTAssertEqual(search.matches.first?.line, "Garden plan")
        XCTAssertFalse(search.isSearching)
        // A less likely reading is found too, but the row is shown as it was read.
        await search.search("harden", in: store.notebooks, store: store)
        XCTAssertEqual(search.matches.map(\.line), ["Garden plan"])

        try store.saveDrawing(PKDrawing(strokes: [stroke(from: CGPoint(x: 10, y: 10), to: CGPoint(x: 300, y: 500)),
                                                  stroke(from: CGPoint(x: 10, y: 90), to: CGPoint(x: 90, y: 10))]), notebookID: id, pageID: pageID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        let changed = await store.handwriting(notebookID: id, pageID: pageID)
        XCTAssertNotEqual(changed.map(\.text), ["Garden plan"])

        store.addPage(notebookID: id, paper: .blank)
        store.deletePage(notebookID: id, pageID: pageID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
    }

    @MainActor
    func testSearchFindsTypedText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotebookStore(rootURL: folder)
        let id = try XCTUnwrap(store.createNotebook(title: "Lists", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        let shape = NoteShape(kind: .text, frame: CGRect(x: 0, y: 0, width: 100, height: 60), text: "Groceries\nCrème fraîche")
        try store.saveShapes([shape], notebookID: id, pageID: pageID)
        let search = PageSearch()
        await search.search("creme", in: store.notebooks, store: store)
        XCTAssertEqual(search.matches.map(\.line), ["Crème fraîche"])
        XCTAssertEqual(search.matches.first?.pageNumber, 1)
        await search.search("c", in: store.notebooks, store: store)
        XCTAssertEqual(search.matches, [])
        await search.search("absent", in: store.notebooks, store: store)
        XCTAssertEqual(search.matches, [])
    }

    @MainActor
    func testSearchTellsACopiedNotebookFromTheOriginal() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = NotebookStore(rootURL: folder)
        let id = try XCTUnwrap(store.createNotebook(title: "Original", cover: .sage, paper: .blank))
        let pageID = try XCTUnwrap(store.notebook(id: id)?.pages.first?.id)
        try store.saveShapes([NoteShape(kind: .text, frame: CGRect(x: 0, y: 0, width: 100, height: 60), text: "Milk alpha")],
                             notebookID: id, pageID: pageID)
        let copy = try XCTUnwrap(store.duplicateNotebook(id: id))
        let search = PageSearch()
        await search.search("milk", in: store.notebooks, store: store)
        XCTAssertEqual(Set(search.matches.map(\.notebookID)), [id, copy])
        XCTAssertEqual(Set(search.matches.map(\.id)).count, 2)
    }

    private func stroke(from start: CGPoint, to end: CGPoint) -> PKStroke {
        let points = (0...12).map { index -> PKStrokePoint in
            let t = CGFloat(index) / 12
            return PKStrokePoint(location: CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t),
                                 timeOffset: Double(index) * 0.01, size: CGSize(width: 4, height: 4),
                                 opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        }
        return PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: Date()))
    }
}
