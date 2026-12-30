import Director
import XCTest

@testable import OpenInstaCine

@MainActor
private final class FakeStick: StickDriving {
    var calls: [(kind: String, x: Double, y: Double, at: Date)] = []
    func update(x: Double, y: Double) { calls.append(("update", x, y, Date())) }
    func end() { calls.append(("end", 0, 0, Date())) }
}

private let panRightSmall = Verdict.move(pan: .right, tilt: .none, size: .small, reason: "pan_right")
private let panRightMedium = Verdict.move(pan: .right, tilt: .none, size: .medium, reason: "pan_right")

@MainActor
final class GimbalMoverTests: XCTestCase {
    func testSmallMoveDurationAndStop() async {
        let stick = FakeStick()
        let start = Date()
        await GimbalMover(stick: stick, calibration: MoveCalibration()).perform(panRightSmall)
        XCTAssertEqual(stick.calls.first?.kind, "update")
        XCTAssertEqual(stick.calls.first?.x ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(stick.calls.first?.y ?? 1, 0, accuracy: 1e-9)
        XCTAssertEqual(stick.calls.last?.kind, "end")
        XCTAssertEqual(stick.calls.last!.at.timeIntervalSince(start), 0.4, accuracy: 0.1)
    }

    func testMoverUsesStickMappingSign() async {
        let stick = FakeStick()
        var cal = MoveCalibration()
        cal.panSign = -1
        await GimbalMover(stick: stick, calibration: cal).perform(panRightSmall)
        XCTAssertEqual(stick.calls.first?.x ?? 0, -0.25, accuracy: 1e-9)
    }

    func testCapsAtOneSecond() async {
        let stick = FakeStick()
        var cal = MoveCalibration()
        cal.mediumSeconds = 5
        let start = Date()
        await GimbalMover(stick: stick, calibration: cal).perform(panRightMedium)
        XCTAssertLessThan(stick.calls.last!.at.timeIntervalSince(start), 1.1)
        XCTAssertEqual(stick.calls.last?.kind, "end")
    }

    func testCancelMidMoveSendsStop() async throws {
        let stick = FakeStick()
        let mover = GimbalMover(stick: stick, calibration: MoveCalibration())
        let move = Task { await mover.perform(panRightMedium) }
        try await Task.sleep(for: .milliseconds(100))
        let stopAt = Date()
        mover.stopNow()
        await move.value
        let ends = stick.calls.filter { $0.kind == "end" }
        XCTAssertEqual(ends.count, 1)
        XCTAssertLessThan(ends[0].at.timeIntervalSince(stopAt), 0.05)
        XCTAssertEqual(stick.calls.last?.kind, "end", "no update after stop")
    }
}
