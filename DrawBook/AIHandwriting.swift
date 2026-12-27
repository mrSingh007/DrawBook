import PencilKit
import UIKit
import Vision

struct HandwritingWord: Equatable, Sendable {
    let text: String
    let bounds: CGRect
    let strokeIndices: [Int]
}

struct HandwritingLine: Equatable, Sendable {
    let text: String
    /// Page coordinates, top-left origin.
    let bounds: CGRect
    let confidence: Float
    /// Sorted indices into `drawing.strokes`.
    let strokeIndices: [Int]
    let words: [HandwritingWord]
    /// Less likely readings, best first. A search also looks here.
    var alternatives: [String] = []
}

/// On-device handwriting recognition, so the AI receives text instead of images.
enum HandwritingRecognizer {
    private struct Observation: Sendable {
        let text: String
        let box: CGRect
        let confidence: Float
        let words: [(text: String, box: CGRect)]
        let alternatives: [String]
    }

    private static let renderScale: CGFloat = 2
    private static let inkWidth: ClosedRange<CGFloat> = 2.5...7

    @MainActor
    static func recognize(_ drawing: PKDrawing, pageSize: CGSize? = nil) async -> [HandwritingLine] {
        await recognizeIfPossible(drawing, pageSize: pageSize) ?? []
    }

    /// Nil when reading failed or was cancelled, unlike a page without any text.
    @MainActor
    static func recognizeIfPossible(_ drawing: PKDrawing, pageSize: CGSize? = nil) async -> [HandwritingLine]? {
        // Optional so the main-actor default isn't evaluated in a nonisolated default-argument context.
        let pageSize = pageSize ?? PageRenderer.pageSize
        let strokes = drawing.strokes
        guard !strokes.isEmpty, pageSize.width > 0, pageSize.height > 0 else { return [] }
        var observations: [Observation] = []
        // Vision can miss large, widely spaced letters in the detailed image and still read them in a smaller one.
        for scale in [renderScale, renderScale / 2] where observations.isEmpty && !Task.isCancelled {
            guard let image = normalizedImage(drawing, pageSize: pageSize, scale: scale),
                  let read = await Task.detached(priority: .userInitiated, operation: { recognizeText(in: image) }).value else { return nil }
            observations = read
        }
        guard !Task.isCancelled else { return nil }

        func page(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX * pageSize.width, y: (1 - box.maxY) * pageSize.height,
                   width: box.width * pageSize.width, height: box.height * pageSize.height)
        }
        let strokeBounds = strokes.map(\.renderBounds)
        let lineBoxes = observations.map { page($0.box) }
        let lineStrokes = assign(strokeBounds: strokeBounds, to: lineBoxes)
        return observations.indices.map { index in
            let observation = observations[index]
            let members = lineStrokes[index]
            let wordBoxes = observation.words.map { page($0.box) }
            let wordStrokes = assign(strokeBounds: members.map { strokeBounds[$0] }, to: wordBoxes)
            let words = observation.words.indices.map { word in
                HandwritingWord(text: observation.words[word].text, bounds: wordBoxes[word],
                                strokeIndices: wordStrokes[word].map { members[$0] })
            }
            return HandwritingLine(text: observation.text, bounds: lineBoxes[index],
                                   confidence: observation.confidence, strokeIndices: members, words: words,
                                   alternatives: observation.alternatives)
        }
    }

    struct InkImage: @unchecked Sendable {
        let buffer: CVPixelBuffer
    }

    /// Black, crisp, opaque ink on white so translucent or textured brushes read like pen.
    /// Vision keeps the memory of every `CGImage` it reads mapped, which ends the app after some
    /// 300 pages in a row; a pixel buffer is released.
    @MainActor
    static func normalizedImage(_ drawing: PKDrawing, pageSize: CGSize, scale: CGFloat) -> InkImage? {
        guard pageSize.width > 0, pageSize.height > 0, scale > 0 else { return nil }
        let strokes = drawing.strokes.map { stroke -> PKStroke in
            let points = stroke.path.map { point -> PKStrokePoint in
                let side = min(max(min(point.size.width, point.size.height), inkWidth.lowerBound), inkWidth.upperBound)
                return PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                                     size: CGSize(width: side, height: side), opacity: 1, force: 1,
                                     azimuth: point.azimuth, altitude: point.altitude)
            }
            return PKStroke(ink: PKInk(.monoline, color: .black),
                            path: PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate),
                            transform: stroke.transform, mask: stroke.mask)
        }
        let bounds = CGRect(origin: .zero, size: pageSize)
        let width = Int((pageSize.width * scale).rounded()), height = Int((pageSize.height * scale).rounded())
        var created: CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey: [CFString: Any]()] as CFDictionary
        guard width > 0, height > 0,
              CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent8, options, &created) == kCVReturnSuccess,
              let buffer = created else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        let area = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(area)
        var drawn = false
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            autoreleasepool {
                guard let ink = PKDrawing(strokes: strokes).image(from: bounds, scale: scale).cgImage else { return }
                context.draw(ink, in: area)
                drawn = true
            }
        }
        return drawn ? InkImage(buffer: buffer) : nil
    }

    /// Indices of strokes belonging to each box, sorted. A stroke joins the box covering
    /// most of it; small marks (dots, punctuation) join a box that contains their center.
    static func assign(strokeBounds: [CGRect], to boxes: [CGRect]) -> [[Int]] {
        var result = Array(repeating: [Int](), count: boxes.count)
        guard !boxes.isEmpty else { return result }
        for (index, stroke) in strokeBounds.enumerated() {
            guard !stroke.isNull, !stroke.isInfinite else { continue }
            let area = stroke.width * stroke.height
            var best: (box: Int, score: CGFloat)?
            if area > 0 {
                for (box, rect) in boxes.enumerated() {
                    let overlap = stroke.intersection(rect)
                    guard !overlap.isNull else { continue }
                    let score = overlap.width * overlap.height / area
                    if score > (best?.score ?? 0) { best = (box, score) }
                }
            }
            if let best, best.score >= 0.5 {
                result[best.box].append(index)
                continue
            }
            let center = CGPoint(x: stroke.midX, y: stroke.midY)
            var nearest: (box: Int, distance: CGFloat)?
            for (box, rect) in boxes.enumerated() {
                let small = max(stroke.width, stroke.height) <= max(16, rect.height * 0.5)
                let pad = rect.height * 0.25
                guard small, rect.insetBy(dx: -pad, dy: -pad).contains(center) else { continue }
                let distance = hypot(center.x - rect.midX, center.y - rect.midY)
                if distance < (nearest?.distance ?? .infinity) { nearest = (box, distance) }
            }
            if let nearest { result[nearest.box].append(index) }
        }
        return result
    }

    private static func recognizeText(in image: InkImage) -> [Observation]? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        request.minimumTextHeight = 0.01
        do {
            try VNImageRequestHandler(cvPixelBuffer: image.buffer, options: [:]).perform([request])
        } catch {
            return nil
        }
        return (request.results ?? []).compactMap { observation in
            let candidates = observation.topCandidates(10)
            guard let candidate = candidates.first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            var words: [(text: String, box: CGRect)] = []
            for word in candidate.string.split(whereSeparator: \.isWhitespace) {
                let range = word.startIndex..<word.endIndex
                let box = (try? candidate.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                words.append((String(word), box))
            }
            return Observation(text: text, box: observation.boundingBox,
                               confidence: candidate.confidence, words: words,
                               alternatives: candidates.dropFirst().map(\.string))
        }
    }
}
