import CoreVideo
import Director
import Foundation
import UIKit

/// The newest decoded live frame, stamped when its buffer first appears.
@MainActor final class LiveBusFrameSource: FrameSource {
    private weak var model: AppModel?
    private var last: CVPixelBuffer?
    private var receivedAt = Date.distantPast
    init(model: AppModel) { self.model = model }

    func latestFrame() -> (buffer: CVPixelBuffer, receivedAt: Date)? {
        guard let buffer = model?.frameSamples.sourcePixelBuffer else { return nil }
        if buffer !== last { last = buffer; receivedAt = Date() }
        return (buffer, receivedAt)
    }
}

extension AppModel {
    @MainActor func makeDirector(mover: GimbalMoving) -> DirectorController {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Director", isDirectory: true)
        try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
        let director = DirectorController(
            frames: LiveBusFrameSource(model: self), finder: PersonDetector(), mover: mover, logDirectory: docs,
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

/// Suggest-only builds: the director never touches the gimbal. Replaced by `GimbalMover` for Steer.
final class NoGimbalMoves: GimbalMoving {
    func perform(_ v: Verdict) async {}
    func stopNow() {}
}
