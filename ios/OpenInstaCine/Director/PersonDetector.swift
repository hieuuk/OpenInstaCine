import CoreVideo
import Director
import Vision

/// Apple Vision full-body human rectangles, in the preview's top-left space.
struct PersonDetector: PeopleFinder {
    func people(in buffer: CVPixelBuffer, mirrored: Bool) async -> [Person] {
        await Task.detached(priority: .utility) {
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = false
            let handler = VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
            guard (try? handler.perform([request])) != nil else { return [] }
            return (request.results ?? []).map { o in
                let b = o.boundingBox
                return Person(
                    box: visionToTopLeft(x: b.minX, y: b.minY, width: b.width, height: b.height, mirrored: mirrored),
                    confidence: Double(o.confidence))
            }
        }.value
    }
}
