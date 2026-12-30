import CoreVideo
import Director
import Foundation
import UIKit

/// The newest decoded live frame. Its age is the older of when the director first saw this buffer and when
/// the decoder last produced a new source picture, so a picture that froze between checks reads as old.
@MainActor final class LiveBusFrameSource: FrameSource {
    private let buffer: () -> CVPixelBuffer?
    private let decodedAt: () -> Date?
    private let clock: () -> Date
    private var last: CVPixelBuffer?
    private var firstSeen = Date.distantPast

    init(buffer: @escaping () -> CVPixelBuffer?, decodedAt: @escaping () -> Date?, clock: @escaping () -> Date = Date.init) {
        self.buffer = buffer; self.decodedAt = decodedAt; self.clock = clock
    }

    func latestFrame() -> (buffer: CVPixelBuffer, receivedAt: Date)? {
        guard let b = buffer() else { return nil }
        if b !== last { last = b; firstSeen = clock() }
        return (b, min(firstSeen, decodedAt() ?? .distantPast))
    }
}

extension AppModel {
    @MainActor func makeDirector(mover: GimbalMoving) -> DirectorController {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Director", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let director = DirectorController(
            frames: LiveBusFrameSource(
                buffer: { [weak self] in self?.frameSamples.sourcePixelBuffer },
                decodedAt: { [weak self] in self?.session.decoder.lastSourceFrameAt }), finder: PersonDetector(), mover: mover, logDirectory: docs,
            context: { [weak self] in
                guard let self else { return (false, false, false) }
                return (UIApplication.shared.applicationState == .active,
                        self.session.phase == .live && !self.session.isLiveVideoStale,
                        self.livePictureViewFlip)
            })
        director.onModeChange = { [weak self] mode in
            if mode != .off { self?.session.cancelSubjectTracking() }
            UIApplication.shared.isIdleTimerDisabled = mode != .off
        }
        return director
    }
}

