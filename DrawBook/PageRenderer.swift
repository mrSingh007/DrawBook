import UIKit
import PencilKit
import PDFKit

/// Every page uses these document coordinates, independent of screen size or zoom.
@MainActor
enum PageRenderer {
    static let pageSize = CGSize(width: 768, height: 1024)
    static let pageBounds = CGRect(origin: .zero, size: pageSize)

    enum ExportError: LocalizedError {
        case imageEncoding
        case unreadablePDF
        var errorDescription: String? {
            switch self {
            case .imageEncoding: return "The page could not be converted to an image. Please try again."
            case .unreadablePDF: return "An imported PDF page could not be read. The export was stopped to avoid leaving it out."
            }
        }
    }

    /// `dark` matches a page shown with dark pages on. Exports and AI page images are always white paper.
    static func thumbnail(drawing: PKDrawing, paper: PaperStyle, backgroundURL: URL?, shapes: [NoteShape] = [],
                          imageDirectory: URL? = nil, dark: Bool = false) -> UIImage {
        image(drawing: drawing, paper: paper, backgroundURL: backgroundURL, shapes: shapes, imageDirectory: imageDirectory,
              scale: 0.4, dark: dark)
    }

    static func png(drawing: PKDrawing, paper: PaperStyle, backgroundURL: URL?, shapes: [NoteShape] = [],
                    imageDirectory: URL? = nil) throws -> URL {
        try validateBackground(backgroundURL)
        let rendered = image(drawing: drawing, paper: paper, backgroundURL: backgroundURL, shapes: shapes,
                             imageDirectory: imageDirectory, scale: 2)
        guard let data = rendered.pngData() else { throw ExportError.imageEncoding }
        let url = try exportURL(name: "Page", extension: "png")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func pdf(notebook: Notebook, store: NotebookStore) throws -> URL {
        // Load before opening the renderer so a damaged ink file aborts the
        // export instead of quietly producing an empty page.
        var drawings: [UUID: PKDrawing] = [:]
        var shapes: [UUID: [NoteShape]] = [:]
        for page in notebook.pages {
            try validateBackground(store.backgroundURL(notebookID: notebook.id, pageID: page.id))
            drawings[page.id] = try store.drawingForExport(notebookID: notebook.id, pageID: page.id)
            shapes[page.id] = try store.shapes(notebookID: notebook.id, pageID: page.id)
        }
        let url = try exportURL(name: notebook.title, extension: "pdf")
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: notebook.title,
                               kCGPDFContextCreator as String: "DrawBook"]
        let imageDirectory = store.imageDirectory(notebookID: notebook.id)
        let renderer = UIGraphicsPDFRenderer(bounds: pageBounds, format: format)
        try renderer.writePDF(to: url) { output in
            for page in notebook.pages {
                output.beginPage()
                drawBackground(paper: page.paper,
                               backgroundURL: store.backgroundURL(notebookID: notebook.id, pageID: page.id),
                               in: output.cgContext)
                ShapeRenderer.drawImages(shapes[page.id] ?? [], in: output.cgContext, directory: imageDirectory)
                let ink = drawings[page.id] ?? PKDrawing()
                inkImage(ink, scale: 2).draw(in: pageBounds)
                ShapeRenderer.draw(shapes[page.id] ?? [], in: output.cgContext)
            }
        }
        return url
    }

    /// Drawn by the on-screen paper view and every export, so guides and ink align.
    static func drawBackground(paper: PaperStyle, backgroundURL: URL?, dark: Bool = false, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor((dark ? PageAppearance.darkPaper : .white).cgColor)
        context.fill(pageBounds)
        if let url = backgroundURL,
           let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) {
            context.translateBy(x: 0, y: pageSize.height)
            context.scaleBy(x: 1, y: -1)
            context.concatenate(page.getDrawingTransform(.cropBox, rect: pageBounds, rotate: 0, preserveAspectRatio: true))
            context.drawPDFPage(page)
            return
        }

        let guide = dark ? UIColor(red: 0.42, green: 0.47, blue: 0.45, alpha: 0.65)
            : UIColor(red: 0.79, green: 0.83, blue: 0.82, alpha: 0.65)
        context.setStrokeColor(guide.cgColor)
        context.setFillColor(guide.cgColor)
        context.setLineWidth(0.65)
        switch paper {
        case .blank:
            break
        case .ruled:
            for y in stride(from: CGFloat(76), through: pageSize.height - 28, by: 32) {
                context.move(to: CGPoint(x: 32, y: y))
                context.addLine(to: CGPoint(x: pageSize.width - 32, y: y))
            }
            context.strokePath()
            let margin = dark ? UIColor(red: 0.66, green: 0.40, blue: 0.37, alpha: 0.6)
                : UIColor(red: 0.86, green: 0.63, blue: 0.60, alpha: 0.5)
            context.setStrokeColor(margin.cgColor)
            context.move(to: CGPoint(x: 76, y: 32))
            context.addLine(to: CGPoint(x: 76, y: pageSize.height - 32))
            context.strokePath()
        case .grid:
            for x in stride(from: CGFloat(24), through: pageSize.width - 24, by: 24) {
                context.move(to: CGPoint(x: x, y: 24))
                context.addLine(to: CGPoint(x: x, y: pageSize.height - 24))
            }
            for y in stride(from: CGFloat(24), through: pageSize.height - 24, by: 24) {
                context.move(to: CGPoint(x: 24, y: y))
                context.addLine(to: CGPoint(x: pageSize.width - 24, y: y))
            }
            context.strokePath()
        case .dotted:
            for x in stride(from: CGFloat(32), through: pageSize.width - 32, by: 24) {
                for y in stride(from: CGFloat(32), through: pageSize.height - 32, by: 24) {
                    context.fillEllipse(in: CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                }
            }
        }
    }

    /// PencilKit renders ink for the current traits, which follow the iPad's dark mode outside
    /// view drawing and would turn black ink white on white paper. Only a dark page wants that.
    private static func inkImage(_ drawing: PKDrawing, scale: CGFloat, dark: Bool = false) -> UIImage {
        var image = UIImage()
        UITraitCollection.current.modifyingTraits { $0.userInterfaceStyle = dark ? .dark : .light }.performAsCurrent {
            image = drawing.image(from: pageBounds, scale: scale)
        }
        return image
    }

    private static func image(drawing: PKDrawing, paper: PaperStyle, backgroundURL: URL?, shapes: [NoteShape],
                              imageDirectory: URL?, scale: CGFloat, dark: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        return UIGraphicsImageRenderer(size: pageSize, format: format).image { output in
            drawBackground(paper: paper, backgroundURL: backgroundURL, dark: dark, in: output.cgContext)
            ShapeRenderer.drawImages(shapes, in: output.cgContext, directory: imageDirectory, dark: dark)
            inkImage(drawing, scale: max(scale, 1), dark: dark).draw(in: pageBounds)
            ShapeRenderer.draw(shapes, in: output.cgContext, dark: dark)
        }
    }

    /// A JPEG of the page for Drawing AI, in page points (1 pixel = 1 point at scale 1).
    /// The optional grid labels page coordinates every 100 points so the model can place edits.
    static func aiSnapshot(drawing: PKDrawing, paper: PaperStyle, backgroundURL: URL?, shapes: [NoteShape],
                           imageDirectory: URL? = nil, grid: Bool, scale: CGFloat = 1, quality: CGFloat = 0.7) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let rendered = UIGraphicsImageRenderer(size: pageSize, format: format).image { output in
            drawBackground(paper: paper, backgroundURL: backgroundURL, in: output.cgContext)
            ShapeRenderer.drawImages(shapes, in: output.cgContext, directory: imageDirectory)
            inkImage(drawing, scale: max(scale, 1)).draw(in: pageBounds)
            ShapeRenderer.draw(shapes, in: output.cgContext)
            if grid { drawCoordinateGrid(in: output.cgContext) }
        }
        return rendered.jpegData(compressionQuality: quality)
    }

    private static func drawCoordinateGrid(in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let color = UIColor(red: 0.1, green: 0.45, blue: 0.95, alpha: 1)
        context.setStrokeColor(color.withAlphaComponent(0.28).cgColor)
        context.setLineWidth(0.75)
        context.setLineDash(phase: 0, lengths: [4, 4])
        for x in stride(from: CGFloat(100), to: pageSize.width, by: 100) {
            context.move(to: CGPoint(x: x, y: 0))
            context.addLine(to: CGPoint(x: x, y: pageSize.height))
        }
        for y in stride(from: CGFloat(100), to: pageSize.height, by: 100) {
            context.move(to: CGPoint(x: 0, y: y))
            context.addLine(to: CGPoint(x: pageSize.width, y: y))
        }
        context.strokePath()
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: color.withAlphaComponent(0.8),
            .backgroundColor: UIColor.white.withAlphaComponent(0.75)
        ]
        for x in stride(from: CGFloat(100), to: pageSize.width, by: 100) {
            NSString(string: "\(Int(x))").draw(at: CGPoint(x: x + 2, y: 2), withAttributes: attributes)
        }
        for y in stride(from: CGFloat(100), to: pageSize.height, by: 100) {
            NSString(string: "\(Int(y))").draw(at: CGPoint(x: 2, y: y + 2), withAttributes: attributes)
        }
    }

    static func validateBackground(_ url: URL?) throws {
        guard let url else { return }
        guard let document = CGPDFDocument(url as CFURL), document.numberOfPages > 0 else {
            throw ExportError.unreadablePDF
        }
    }

    private static func exportURL(name: String, extension fileExtension: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("DrawBook-Exports", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " -_"))
        let safeName = String(name.unicodeScalars.map { allowed.contains($0) ? Character(String($0)) : "-" }.prefix(80))
        return directory.appendingPathComponent(safeName.isEmpty ? "Notebook" : safeName)
            .appendingPathExtension(fileExtension)
    }
}
