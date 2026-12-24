import UIKit

/// Shared vector geometry keeps editable objects and flattened exports aligned.
@MainActor
enum ShapeRenderer {
    static func path(for shape: NoteShape) -> UIBezierPath {
        let frame = shape.frame.standardized
        let path: UIBezierPath
        switch shape.kind {
        case .rectangle, .text, .image:
            path = UIBezierPath(rect: frame)
        case .path:
            path = UIBezierPath()
            for (index, point) in shape.points.enumerated() {
                let vertex = CGPoint(x: frame.minX + point.x * frame.width,
                                     y: frame.minY + point.y * frame.height)
                if index == 0 { path.move(to: vertex) }
                else { path.addLine(to: vertex) }
            }
            if shape.closed { path.close() }
        case .ellipse:
            path = UIBezierPath(ovalIn: frame)
        case .triangle:
            path = UIBezierPath()
            path.move(to: CGPoint(x: frame.midX, y: frame.minY))
            path.addLine(to: CGPoint(x: frame.maxX, y: frame.maxY))
            path.addLine(to: CGPoint(x: frame.minX, y: frame.maxY))
            path.close()
        case .line, .arrow:
            path = UIBezierPath()
            let start = CGPoint(x: frame.minX, y: frame.maxY)
            let end = CGPoint(x: frame.maxX, y: frame.minY)
            path.move(to: start)
            path.addLine(to: end)
            if shape.kind == .arrow {
                let angle = atan2(end.y - start.y, end.x - start.x)
                let head = min(CGFloat(28), max(CGFloat(12), hypot(frame.width, frame.height) * 0.18))
                let spread = CGFloat.pi / 6
                for side in [-spread, spread] {
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x - head * cos(angle + side), y: end.y - head * sin(angle + side)))
                }
            }
        }
        if shape.rotation != 0 {
            path.apply(rotation(for: shape))
        }
        path.lineWidth = shape.lineWidth
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        return path
    }

    private static func rotation(for shape: NoteShape) -> CGAffineTransform {
        let frame = shape.frame.standardized
        return CGAffineTransform(translationX: frame.midX, y: frame.midY)
            .rotated(by: shape.rotation * .pi / 180)
            .translatedBy(x: -frame.midX, y: -frame.midY)
    }

    private static let textDrawingOptions: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    /// Width of a text box made with Add Text.
    static let newTextWidth: CGFloat = 320

    /// Whether the text box's full text fits within the page height at its width and font size.
    static func textFitsPage(_ shape: NoteShape) -> Bool {
        textFitsPage(shape.text ?? "", width: shape.frame.width, fontSize: shape.fontSize)
    }

    static func textFitsPage(_ text: String, width: CGFloat, fontSize: Double) -> Bool {
        textHeight(text, width: width, fontSize: fontSize) <= PageRenderer.pageSize.height
    }

    static func textHeight(_ text: String, width: CGFloat, fontSize: Double) -> CGFloat {
        guard width.isFinite, width > 0, NoteShape.fontSizes.contains(fontSize) else { return 0 }
        let font = UIFont.systemFont(ofSize: fontSize)
        let bounds = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: textDrawingOptions,
            attributes: [.font: font],
            context: nil
        )
        return ceil(max(font.lineHeight, bounds.height))
    }

    /// The largest font size, in half points, whose text fits a box of `size`. Text that does not
    /// fit even at the smallest size gets the smallest. A narrow box also shrinks the font until
    /// its words fit without being broken.
    static func fontSize(fitting text: String, in size: CGSize) -> Double {
        // Measuring every word at every size is slow in long notes. The widest at one size
        // are the only candidates at another, where letter spacing differs only slightly.
        let widest = wordWidths(text, fontSize: 24).sorted { $0.value > $1.value }.prefix(3).map(\.key).joined(separator: " ")
        var low = Int(NoteShape.fontSizes.lowerBound * 2), high = Int(NoteShape.fontSizes.upperBound * 2)
        while low < high {
            let middle = (low + high + 1) / 2, candidate = Double(middle) / 2
            if textHeight(text, width: size.width, fontSize: candidate) <= size.height,
               wordsFit(widest, width: size.width, fontSize: candidate) { low = middle }
            else { high = middle - 1 }
        }
        return Double(low) / 2
    }

    /// Whether every word fits on a line of its own, so none is broken in the middle. Runs
    /// of over 30 characters, as in long links, may break: they must not shrink the rest of the text.
    static func wordsFit(_ text: String, width: CGFloat, fontSize: Double) -> Bool {
        wordWidths(text, fontSize: fontSize).values.allSatisfy { $0 <= width }
    }

    private static func wordWidths(_ text: String, fontSize: Double) -> [String: CGFloat] {
        let font = UIFont.systemFont(ofSize: fontSize)
        // Split where a line may break, which in Chinese or Japanese is not only at spaces.
        let string = text as NSString
        let tokenizer = CFStringTokenizerCreate(nil, string, CFRange(location: 0, length: string.length), kCFStringTokenizerUnitLineBreak, nil)
        var words = Set<String>()
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let word = string.substring(with: NSRange(location: range.location, length: range.length)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty, word.count <= 30 { words.insert(word) }
        }
        return Dictionary(uniqueKeysWithValues: words.map { ($0, ($0 as NSString).size(withAttributes: [.font: font]).width) })
    }

    /// Where the top left corner of a shape's frame appears on the page after its rotation.
    static func rotatedOrigin(of shape: NoteShape) -> CGPoint {
        shape.frame.standardized.origin.applying(rotation(for: shape))
    }

    private static func drawText(_ shape: NoteShape, dark: Bool, in context: CGContext) {
        guard let text = shape.text else { return }
        let frame = shape.frame.standardized
        context.saveGState()
        defer { context.restoreGState() }
        context.concatenate(rotation(for: shape))
        context.clip(to: frame)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        (text as NSString).draw(with: frame, options: textDrawingOptions, attributes: [
            .font: UIFont.systemFont(ofSize: shape.fontSize),
            .foregroundColor: PageAppearance.shown(shape.color.uiColor, dark: dark)
        ], context: nil)
    }

    /// Decoded pictures by file URL. Redrawing during drags must not reread the disk.
    private static let imageCache: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 192 * 1_024 * 1_024
        return cache
    }()

    static func cachedImage(named filename: String?, in directory: URL?) -> UIImage? {
        guard let filename, NoteShape.isValidImageFilename(filename), let directory else { return nil }
        let url = directory.appendingPathComponent(filename) as NSURL
        if let cached = imageCache.object(forKey: url) { return cached }
        guard let path = url.path, let loaded = UIImage(contentsOfFile: path) else { return nil }
        let image = loaded.preparingForDisplay() ?? loaded
        let pixels = image.size.width * image.size.height * image.scale * image.scale
        imageCache.setObject(image, forKey: url, cost: Int(pixels * 4))
        return image
    }

    /// Images form their own layer beneath ink and other objects, so handwriting
    /// stays visible on top of an imported picture. A missing file shows a placeholder.
    static func drawImages(_ shapes: [NoteShape], in context: CGContext, directory: URL?, dark: Bool = false) {
        let images = shapes.filter { $0.kind == .image }
        guard !images.isEmpty else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: PageRenderer.pageBounds)
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        for shape in images {
            let frame = shape.frame.standardized
            context.saveGState()
            context.concatenate(rotation(for: shape))
            if let image = cachedImage(named: shape.imageFile, in: directory) {
                // A see-through picture, such as black line art, is made for white paper.
                if dark, shape.imageFile?.hasSuffix(".png") == true {
                    context.setFillColor(UIColor.white.cgColor)
                    context.fill(frame)
                }
                image.draw(in: frame)
            } else {
                context.setFillColor(UIColor(white: 0.93, alpha: 1).cgColor)
                context.fill(frame)
                context.setStrokeColor(UIColor(white: 0.75, alpha: 1).cgColor)
                context.setLineWidth(1)
                context.stroke(frame.insetBy(dx: 0.5, dy: 0.5))
                let side = min(48, frame.width * 0.5, frame.height * 0.5)
                if side > 4, let symbol = UIImage(systemName: "photo")?.withTintColor(UIColor(white: 0.6, alpha: 1), renderingMode: .alwaysOriginal) {
                    symbol.draw(in: CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side))
                }
            }
            context.restoreGState()
        }
    }

    /// Converts normalized mask coordinates into the current, rotated page space.
    private static func maskTransform(for shape: NoteShape) -> CGAffineTransform {
        let frame = shape.frame.standardized
        return CGAffineTransform(translationX: frame.midX, y: frame.midY)
            .rotated(by: shape.rotation * .pi / 180)
            .translatedBy(x: -frame.width / 2, y: -frame.height / 2)
            // A horizontal/vertical line still needs an invertible local space.
            .scaledBy(x: max(1, frame.width), y: max(1, frame.height))
    }

    private static func maskPath(_ mask: ShapeErasureMask, shape: NoteShape) -> CGPath {
        let path = CGMutablePath()
        guard let first = mask.points.first else { return path }
        let transform = maskTransform(for: shape)
        path.move(to: first.applying(transform))
        for point in mask.points.dropFirst() { path.addLine(to: point.applying(transform)) }
        path.closeSubpath()
        return path
    }

    private static func paintedPath(for shape: NoteShape) -> CGPath {
        let path = path(for: shape).cgPath
        var painted = path
        if shape.kind != .text && shape.kind != .image {
            let stroke = path.copy(strokingWithWidth: shape.lineWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
            painted = shape.fillsPath ? stroke.union(path) : stroke
        }
        guard shape.kind != .image else { return painted }
        for mask in shape.erasureMasks { painted = painted.subtracting(maskPath(mask, shape: shape)) }
        return painted
    }

    static func hitTest(_ point: CGPoint, shape: NoteShape, tolerance: CGFloat) -> Bool {
        // Selecting through a hole should reach the object underneath it.
        guard shape.kind == .image || !shape.erasureMasks.contains(where: { maskPath($0, shape: shape).contains(point) }) else { return false }
        let painted = paintedPath(for: shape)
        if painted.contains(point) { return true }
        guard tolerance > 0 else { return false }
        return painted.copy(strokingWithWidth: tolerance * 2, lineCap: .round, lineJoin: .round, miterLimit: 10).contains(point)
    }

    /// Retains the remaining paint for one rubber gesture. Replaying every old
    /// persisted cut for every stylus sample made long swipes progressively slower.
    @MainActor
    struct ErasureSession {
        private struct Entry {
            var shape: NoteShape
            var remaining: CGPath
            var inverse: CGAffineTransform
            var bounds: CGRect
        }
        private var entries: [UUID: Entry] = [:]

        /// A batch may contain several swept capsules as separate subpaths.
        /// Keep those subpaths separate when persisting them: joining their
        /// vertices would erase shortcuts across bends in a fast swipe.
        mutating func erasing(_ shape: NoteShape, footprint: CGPath) -> NoteShape {
            // Rubbing out notes written over a picture must leave the picture intact.
            guard shape.kind != .image else { return shape }
            let footprintBounds = footprint.boundingBoxOfPath
            guard !footprintBounds.isNull, !footprintBounds.isInfinite else { return shape }
            var entry: Entry
            if let cached = entries[shape.id], cached.shape == shape {
                entry = cached
            } else {
                let bounds = ShapeRenderer.path(for: shape).bounds.insetBy(dx: -shape.lineWidth / 2, dy: -shape.lineWidth / 2)
                // Most objects on a page are far away from the current rubber.
                guard bounds.intersects(footprintBounds) else { return shape }
                entry = Entry(shape: shape, remaining: ShapeRenderer.paintedPath(for: shape),
                              inverse: ShapeRenderer.maskTransform(for: shape).inverted(), bounds: bounds)
            }
            guard entry.bounds.intersects(footprintBounds) else { return shape }
            let outlines = footprint.flattened(threshold: 0.15)
            guard entry.remaining.intersects(outlines) else {
                entries[shape.id] = entry
                return shape
            }
            let polygons = Self.polygons(in: outlines)
            // Rubber batches use convex swept capsules. A compound path with a
            // larger contour must be split into capsules by its caller rather
            // than silently dropping vertices or cutting a diagonal shortcut.
            guard !polygons.isEmpty, polygons.allSatisfy({ (3...256).contains($0.count) }) else { return shape }
            var changed = shape
            for points in polygons {
                let mask = ShapeErasureMask(points: points.map { $0.applying(entry.inverse) })
                if !changed.erasureMasks.contains(mask) { changed.erasureMasks.append(mask) }
            }
            guard changed.erasureMasks.count != shape.erasureMasks.count else {
                entries[shape.id] = entry
                return shape
            }
            entry.remaining = entry.remaining.subtracting(outlines)
            entry.shape = changed
            entries[shape.id] = entry
            return changed
        }

        fileprivate func remainingPath(for shape: NoteShape) -> CGPath? {
            guard let entry = entries[shape.id], entry.shape == shape else { return nil }
            return entry.remaining
        }

        private static func polygons(in path: CGPath) -> [[CGPoint]] {
            var polygons: [[CGPoint]] = []
            var current: [CGPoint] = []
            path.applyWithBlock { element in
                switch element.pointee.type {
                case .moveToPoint:
                    if !current.isEmpty { polygons.append(current) }
                    current = [element.pointee.points[0]]
                case .addLineToPoint:
                    current.append(element.pointee.points[0])
                case .closeSubpath:
                    if !current.isEmpty { polygons.append(current); current = [] }
                default: break // The caller supplies a flattened path.
                }
            }
            if !current.isEmpty { polygons.append(current) }
            return polygons
        }
    }

    /// Convenience for an individual swept capsule; interactive erasing reuses
    /// ErasureSession across display frames instead of rebuilding it per point.
    static func erasing(_ shape: NoteShape, from start: CGPoint, to end: CGPoint, width: CGFloat) -> NoteShape {
        guard width.isFinite, width > 0,
              [start.x, start.y, end.x, end.y].allSatisfy({ $0.isFinite }) else { return shape }
        let footprint: CGPath
        if hypot(end.x - start.x, end.y - start.y) < 0.001 {
            footprint = CGPath(ellipseIn: CGRect(x: start.x - width / 2, y: start.y - width / 2, width: width, height: width), transform: nil)
        } else {
            let line = CGMutablePath()
            line.move(to: start); line.addLine(to: end)
            footprint = line.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
        }
        var session = ErasureSession()
        return session.erasing(shape, footprint: footprint)
    }

    static func draw(_ shapes: [NoteShape], in context: CGContext, erasureSession: ErasureSession? = nil, dark: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: PageRenderer.pageBounds)
        // Images are drawn by drawImages, below the ink layer.
        for shape in shapes where shape.kind != .image {
            let color = PageAppearance.shown(shape.color.uiColor, dark: dark).cgColor
            context.saveGState()
            if shape.kind != .text, let remaining = erasureSession?.remainingPath(for: shape) {
                // During a rubber gesture, reuse the already-cut geometry rather
                // than recreating an offscreen layer and replaying every mask.
                context.setFillColor(color)
                context.addPath(remaining)
                context.fillPath()
                context.restoreGState()
                continue
            }
            // Each shape gets its own isolated layer: holes reveal lower ink,
            // shapes, ruled paper, and PDF backgrounds without clearing them.
            if !shape.erasureMasks.isEmpty { context.beginTransparencyLayer(auxiliaryInfo: nil) }
            if shape.kind == .text {
                drawText(shape, dark: dark, in: context)
            } else {
                let path = path(for: shape)
                context.setStrokeColor(color)
                context.setFillColor(color)
                context.setLineWidth(shape.lineWidth)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.addPath(path.cgPath)
                if shape.fillsPath { context.drawPath(using: .fillStroke) }
                else { context.strokePath() }
            }
            if !shape.erasureMasks.isEmpty {
                context.setBlendMode(.destinationOut)
                context.setFillColor(UIColor.black.cgColor)
                for mask in shape.erasureMasks {
                    context.addPath(maskPath(mask, shape: shape))
                    context.fillPath()
                }
                context.setBlendMode(.normal)
                context.endTransparencyLayer()
            }
            context.restoreGState()
        }
    }
}
