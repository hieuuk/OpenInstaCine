import Director
import Foundation
import OpenCineCameraControls

@MainActor protocol StickDriving: AnyObject {
    func update(x: Double, y: Double)
    func end()
}

/// Starting values; set from the Gate B calibration (docs/04).
struct MoveCalibration {
    var speed = 0.25
    var smallSeconds = 0.4
    var mediumSeconds = 0.8
    /// +1 if stick right turns the camera right; -1 otherwise.
    var panSign = 1.0
    /// +1 if stick +y turns the camera up; -1 otherwise.
    var tiltSign = 1.0
    static let maxSeconds = 1.0
}

/// One time-limited stick burst per move. The app's stick keeps re-sending while held, so a burst is
/// one `update`, a wait, then `end`. `stopNow` ends it at once.
@MainActor final class GimbalMover: GimbalMoving {
    private let stick: StickDriving
    private let calibration: MoveCalibration
    private var burst: Task<Void, Never>?
    private var moving = false

    init(stick: StickDriving, calibration: MoveCalibration) {
        self.stick = stick
        self.calibration = calibration
    }

    func perform(_ v: Verdict) async {
        guard case let .move(pan, tilt, size, _) = v else { return }
        stopNow()
        let c = calibration
        let x = pan == .right ? c.speed * c.panSign : pan == .left ? -c.speed * c.panSign : 0
        let y = tilt == .up ? c.speed * c.tiltSign : tilt == .down ? -c.speed * c.tiltSign : 0
        let seconds = min(size == .small ? c.smallSeconds : c.mediumSeconds, MoveCalibration.maxSeconds)
        moving = true
        stick.update(x: x, y: y)
        let wait = Task<Void, Never> { try? await Task.sleep(for: .seconds(seconds)) }
        burst = wait
        await wait.value
        if burst == wait { stopNow() }
    }

    func stopNow() {
        burst?.cancel()
        burst = nil
        guard moving else { return }
        moving = false
        stick.end()
    }
}

/// The app's own on-screen stick path, so mirroring and dead-zone handling match a finger on the stick.
extension AppModel: StickDriving {
    func update(x: Double, y: Double) { updateGimbalStick(x: x, y: y, mapping: .defaults) }
    func end() { endGimbalStick() }
}
