import XCTest
@testable import DrawBook

@MainActor
final class ToolSettingsTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "ToolSettingsTests"

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testChoicesSurviveReopening() {
        let first = ToolPreferences(defaults: defaults)
        XCTAssertEqual(first.settings, ToolSettings())
        let blue = ToolSettings.InkStyle(color: RGBAColor(red: 0, green: 0.2, blue: 1, alpha: 0.4), width: 7.5)
        first.settings.use(.fountainPen)
        first.settings[.fountainPen] = blue
        first.settings.eraserWidth = 48
        first.settings.shapeKind = .ellipse
        first.settings.shapeColor = .red
        first.settings.shapeWidth = 12
        first.settings.shapeFilled = true

        let reopened = ToolPreferences(defaults: defaults).settings
        XCTAssertEqual(reopened, first.settings)
        XCTAssertEqual(reopened.pen, .fountainPen)
        XCTAssertEqual(reopened[.fountainPen], blue)
        XCTAssertEqual(reopened[.pen], Brush.pen.defaultStyle, "Each pen keeps its own style")
    }

    func testANotebookNeverOpensWithTheEraser() {
        var settings = ToolSettings()
        settings.use(.pencil)
        for tool in [Brush.eraser, .lasso, .laser] { settings.use(tool) }
        XCTAssertEqual(settings.pen, .pencil)
    }

    func testUnreadableValuesFallBackOneByOne() throws {
        let saved = """
        {"pen": "quill", "eraserWidth": 900, "shapeKind": "image", "shapeWidth": "wide", "shapeFilled": true,
         "inks": {"crayon": {"width": "wide"}, "pen": {"color": {"red": 1, "green": 0, "blue": 0, "alpha": 1}, "width": -4}}}
        """
        defaults.set(Data(saved.utf8), forKey: ToolPreferences.key)
        let settings = ToolPreferences(defaults: defaults).settings
        XCTAssertEqual(settings.pen, .pen)
        XCTAssertEqual(settings.eraserWidth, 80)
        XCTAssertEqual(settings.shapeKind, .rectangle)
        XCTAssertEqual(settings.shapeWidth, 3)
        XCTAssertTrue(settings.shapeFilled)
        XCTAssertEqual(settings[.pen], .init(color: .red, width: 1))
        XCTAssertEqual(settings[.crayon], Brush.crayon.defaultStyle)

        defaults.set(Data("not JSON".utf8), forKey: ToolPreferences.key)
        XCTAssertEqual(ToolPreferences(defaults: defaults).settings, ToolSettings())
    }
}
