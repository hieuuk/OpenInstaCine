import CoreVideo
import Director
import XCTest

@testable import OpenInstaCine

private func makeBuffer() -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 2, 2, kCVPixelFormatType_32BGRA, nil, &buffer)
    return buffer!
}

/// A new buffer on every call (or always the same one), received `age` seconds before `now`.
private final class FakeFrames: FrameSource {
    var age: TimeInterval = 0
    var fixed: CVPixelBuffer?
    var now: () -> Date
    init(now: @escaping () -> Date) { self.now = now }
    func latestFrame() -> (buffer: CVPixelBuffer, receivedAt: Date)? { (fixed ?? makeBuffer(), now().addingTimeInterval(-age)) }
}

private struct FakeFinder: PeopleFinder {
    var people: [Person]
    func people(in: CVPixelBuffer, mirrored: Bool) async -> [Person] { people }
}

private final class FakeMover: GimbalMoving {
    var performed: [Verdict] = []
    var stops = 0
    func perform(_ v: Verdict) async { performed.append(v) }
    func stopNow() { stops += 1 }
}

private let rightEdge = [Person(box: NormRect(left: 0.42, top: 0.3, right: 0.98, bottom: 0.7), confidence: 0.9)]

@MainActor
final class DirectorControllerTests: XCTestCase {
    private var dir: URL!
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    override func setUp() {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("director-\(UUID())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func make(_ mover: FakeMover, frames: FakeFrames? = nil) -> DirectorController {
        let t0 = self.t0
        let frames = frames ?? FakeFrames(now: { t0 })
        return DirectorController(
            frames: frames, finder: FakeFinder(people: rightEdge), mover: mover, logDirectory: dir,
            context: { (appActive: true, linkLive: true, mirrored: false) }, clock: { t0 })
    }

    func testSuggestModeNeverMoves() async {
        let mover = FakeMover()
        let c = make(mover)
        c.mode = .suggest
        for _ in 0..<3 { await c.runCheck() }
        guard case .move(.right, _, _, _)? = c.suggestion else { return XCTFail("expected pan right, got \(String(describing: c.suggestion))") }
        XCTAssertEqual(mover.performed.count, 0)
    }

    func testSteerExecutesAfterConfirm() async {
        let mover = FakeMover()
        let c = make(mover)
        c.mode = .steer
        for _ in 0..<3 { await c.runCheck() }
        XCTAssertEqual(mover.performed.count, 1)
        guard case .move(.right, _, _, _)? = mover.performed.first else { return XCTFail("expected pan right") }
    }

    func testStaleFrameHolds() async throws {
        let mover = FakeMover()
        let frames = FakeFrames(now: { [t0] in t0 })
        frames.age = 5
        let c = make(mover, frames: frames)
        c.mode = .steer
        for _ in 0..<4 { await c.runCheck() }
        XCTAssertEqual(mover.performed.count, 0)
        let entries = try XCTUnwrap(c.log).entries()
        XCTAssertEqual(entries.last?.reason, "stale")
    }

    func testOffStopsMover() {
        let mover = FakeMover()
        let c = make(mover)
        c.mode = .steer
        c.mode = .off
        XCTAssertEqual(mover.stops, 1)
    }

    func testInterruptStopsMoverAndKeepsMode() {
        let mover = FakeMover()
        let c = make(mover)
        c.mode = .steer
        c.interrupt()
        XCTAssertEqual(mover.stops, 1)
        XCTAssertEqual(c.mode, .steer)
    }

    func testLatestLogEntriesReadsNewestSession() async {
        let mover = FakeMover()
        let c = make(mover)
        c.mode = .suggest
        await c.runCheck()
        c.mode = .off
        XCTAssertFalse(c.latestLogEntries().isEmpty)
    }

    func testNoNewerFrameNeverExecutes() async {
        let mover = FakeMover()
        let frames = FakeFrames(now: { [t0] in t0 })
        frames.fixed = makeBuffer()
        let c = make(mover, frames: frames)
        c.mode = .steer
        for _ in 0..<5 { await c.runCheck() }
        XCTAssertEqual(mover.performed.count, 0, "a move needs a second, different frame")
    }

    func testBusFrameAgeUsesDecoderTime() {
        let buffer = makeBuffer()
        let now = t0
        let source = LiveBusFrameSource(buffer: { buffer }, decodedAt: { now.addingTimeInterval(-18) }, clock: { now })
        let frame = source.latestFrame()
        XCTAssertEqual(now.timeIntervalSince(frame!.receivedAt), 18, accuracy: 0.01,
                       "a buffer first seen now but decoded 18 s ago is 18 s old")
    }

    func testBusFrameAgeUsesFirstSightingWhenOlder() {
        let buffer = makeBuffer()
        var now = t0
        let source = LiveBusFrameSource(buffer: { buffer }, decodedAt: { now }, clock: { now })
        _ = source.latestFrame()
        now = t0.addingTimeInterval(10)
        XCTAssertEqual(now.timeIntervalSince(source.latestFrame()!.receivedAt), 10, accuracy: 0.01,
                       "the same buffer seen again is as old as its first sighting")
    }
}
