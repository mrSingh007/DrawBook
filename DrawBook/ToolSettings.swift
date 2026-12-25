import Foundation
import PencilKit

/// Everything the toolbar can switch to besides shapes.
enum Brush: String, CaseIterable, Identifiable {
    case pen, monoline, marker, fountainPen, reed, pencil, watercolor, crayon, eraser, lasso, laser
    var id: String { rawValue }
    static var available: [Brush] {
        allCases.filter { item in
            if item == .reed { if #available(iOS 26.0, *) { return true }; return false }
            return true
        }
    }
    var title: String {
        switch self {
        case .pen: return "Ballpoint pen"
        case .monoline: return "Monoline pen"
        case .marker: return "Highlighter"
        case .fountainPen: return "Fountain pen"
        case .reed: return "Reed pen"
        case .watercolor: return "Watercolor brush"
        case .lasso: return "Select ink"
        case .eraser: return "Rubber eraser"
        default: return rawValue.capitalized
        }
    }
    var inkType: PKInkingTool.InkType? {
        switch self {
        case .pen: return .pen
        case .monoline: return .monoline
        case .marker: return .marker
        case .fountainPen: return .fountainPen
        case .reed: if #available(iOS 26.0, *) { return .reed }; return nil
        case .pencil: return .pencil
        case .watercolor: return .watercolor
        case .crayon: return .crayon
        default: return nil
        }
    }
    var isInk: Bool { inkType != nil }
    var defaultStyle: ToolSettings.InkStyle {
        switch self {
        case .monoline: return .init(color: .black, width: 2)
        case .fountainPen, .reed: return .init(color: .black, width: 5)
        case .marker: return .init(color: RGBAColor(red: 1, green: 0.8, blue: 0), width: 16)
        case .pencil: return .init(color: RGBAColor(red: 0.90, green: 0.52, blue: 0.36), width: 3)
        case .crayon: return .init(color: RGBAColor(red: 0.90, green: 0.52, blue: 0.36), width: 16)
        case .watercolor: return .init(color: .black, width: 18)
        default: return .init(color: .black, width: 3)
        }
    }
    var symbol: String {
        switch self {
        case .eraser: return "eraser"
        case .lasso: return "lasso"
        case .laser: return "laser.burst"
        default: return "pencil.tip"
        }
    }
}

/// The toolbar choices that apply to every notebook. Colors are stored for white paper.
struct ToolSettings: Codable, Equatable {
    struct InkStyle: Codable, Equatable {
        var color: RGBAColor
        var width: Double
    }

    static let inkWidths: ClosedRange<Double> = 1...32
    static let eraserWidths: ClosedRange<Double> = 4...80
    static let opacities: ClosedRange<Double> = 0.05...1

    /// The last pen used. The eraser, lasso, and laser are never remembered, so a notebook opens ready to write.
    private(set) var pen: Brush = .pen
    private var inks: [String: InkStyle] = [:]
    var eraserWidth = 24.0
    var shapeKind: ShapeKind = .rectangle
    var shapeColor = RGBAColor(red: 0.22, green: 0.37, blue: 0.30)
    var shapeWidth = 3.0
    var shapeFilled = false

    init() {}

    /// Each value falls back to its default on its own, so one unreadable value doesn't reset the rest.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, _ fallback: Value) -> Value {
            (try? values.decode(Value.self, forKey: key)) ?? fallback
        }
        if let saved = Brush(rawValue: read(.pen, "")), saved.isInk { pen = saved }
        inks = read(.inks, [String: Readable<InkStyle>]()).compactMapValues(\.value)
        eraserWidth = Self.clamp(read(.eraserWidth, eraserWidth), to: Self.eraserWidths)
        let kind = read(.shapeKind, shapeKind)
        if kind.isPrimitive { shapeKind = kind }
        shapeColor = read(.shapeColor, shapeColor)
        shapeWidth = Self.clamp(read(.shapeWidth, shapeWidth), to: Self.inkWidths)
        shapeFilled = read(.shapeFilled, shapeFilled)
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(pen.rawValue, forKey: .pen)
        try values.encode(inks, forKey: .inks)
        try values.encode(eraserWidth, forKey: .eraserWidth)
        try values.encode(shapeKind, forKey: .shapeKind)
        try values.encode(shapeColor, forKey: .shapeColor)
        try values.encode(shapeWidth, forKey: .shapeWidth)
        try values.encode(shapeFilled, forKey: .shapeFilled)
    }

    private struct Readable<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private enum CodingKeys: String, CodingKey {
        case pen, inks, eraserWidth, shapeKind, shapeColor, shapeWidth, shapeFilled
    }

    mutating func use(_ brush: Brush) {
        if brush.isInk { pen = brush }
    }

    subscript(brush: Brush) -> InkStyle {
        get {
            guard var style = inks[brush.rawValue] else { return brush.defaultStyle }
            style.width = Self.clamp(style.width, to: Self.inkWidths)
            return style
        }
        set { inks[brush.rawValue] = newValue }
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// Keeps the toolbar choices on this device, across pages, notebooks, and launches.
@MainActor
final class ToolPreferences: ObservableObject {
    static let key = "toolSettings"
    private let defaults: UserDefaults

    @Published var settings: ToolSettings {
        didSet {
            guard settings != oldValue, let data = try? JSONEncoder().encode(settings) else { return }
            defaults.set(data, forKey: Self.key)
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        settings = defaults.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(ToolSettings.self, from: $0) } ?? ToolSettings()
    }
}
