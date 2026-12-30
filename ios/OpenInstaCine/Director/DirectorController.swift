import CoreVideo
import Director
import Foundation
import Observation

@MainActor protocol FrameSource: AnyObject {
    func latestFrame() -> (buffer: CVPixelBuffer, receivedAt: Date)?
}

protocol PeopleFinder {
    func people(in buffer: CVPixelBuffer, mirrored: Bool) async -> [Person]
}

@MainActor protocol GimbalMoving: AnyObject {
    func perform(_ v: Verdict) async
    func stopNow()
}

/// Every `interval` seconds: newest preview frame → people → framing rules → safety limits → act → log.
@Observable @MainActor
final class DirectorController {
    var mode: DirectorMode = .off {
        didSet { if mode != oldValue { modeChanged() } }
    }
    var interval: TimeInterval = 20 {
        didSet { interval = min(60, max(10, interval)) }
    }
    private(set) var lastPeople: [Person] = []
    private(set) var suggestion: Verdict?
    private(set) var needsWider = false
    /// The current session's log (a new file each time the director leaves Off).
    private(set) var log: SessionLog?

    /// Called on every mode change, for the app's side effects (cancel Deep Track, idle timer).
    @ObservationIgnored var onModeChange: (DirectorMode) -> Void = { _ in }

    @ObservationIgnored private let frames: FrameSource
    @ObservationIgnored private let finder: PeopleFinder
    @ObservationIgnored private let mover: GimbalMoving
    @ObservationIgnored private let logDirectory: URL
    @ObservationIgnored private let context: () -> (appActive: Bool, linkLive: Bool, mirrored: Bool)
    @ObservationIgnored private let clock: () -> Date
    @ObservationIgnored private var governor = MoveGovernor()
    @ObservationIgnored private var memory = FrameMemory.empty
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var checking = false

    init(frames: FrameSource, finder: PeopleFinder, mover: GimbalMoving, logDirectory: URL,
         context: @escaping () -> (appActive: Bool, linkLive: Bool, mirrored: Bool),
         clock: @escaping () -> Date = Date.init) {
        self.frames = frames; self.finder = finder; self.mover = mover
        self.logDirectory = logDirectory; self.context = context; self.clock = clock
    }

    private func modeChanged() {
        governor.setMode(mode)
        memory = .empty
        suggestion = nil
        loop?.cancel()
        loop = nil
        if mode == .off {
            mover.stopNow()
            lastPeople = []
            log = nil
        } else {
            if log == nil { log = SessionLog(fileURL: logDirectory.appendingPathComponent(SessionLog.fileName(start: clock()))) }
            loop = Task { [weak self] in
                while !Task.isCancelled, let self {
                    await self.runCheck()
                    try? await Task.sleep(for: .seconds(self.interval))
                }
            }
        }
        onModeChange(mode)
    }

    /// Stop any move at once (app leaving the foreground). The mode stays; checks hold while inactive.
    func interrupt() { mover.stopNow() }

    /// The newest session log in the log folder, oldest entry first.
    func latestLogEntries() -> [LogEntry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: logDirectory, includingPropertiesForKeys: nil)) ?? []
        guard let newest = files.filter({ $0.pathExtension == "jsonl" }).max(by: { $0.lastPathComponent < $1.lastPathComponent })
        else { return [] }
        return (try? SessionLog(fileURL: newest).entries()) ?? []
    }

    /// One check. On `.confirm` it re-checks a newer frame at once, a single time.
    func runCheck() async {
        // Checks never overlap: a second one waiting on Vision or a fresh frame could confirm the first.
        guard mode != .off, !checking else { return }
        checking = true
        defer { checking = false }
        guard let frame = frames.latestFrame() else {
            record(.hold("no_frame"), people: 0)
            return
        }
        let admission = await check(frame)
        guard case .confirm = admission else { return }
        guard let fresh = await newerFrame(than: frame.buffer) else {
            governor.clearPending()
            record(.hold("no_fresh_frame"), people: lastPeople.count)
            return
        }
        _ = await check(fresh)
    }

    private func check(_ frame: (buffer: CVPixelBuffer, receivedAt: Date)) async -> Admission {
        let ctx = context()
        let people = await finder.people(in: frame.buffer, mirrored: ctx.mirrored)
        guard mode != .off else { return .hold("off") }
        let judged = judgeFraming(people, memory: memory)
        memory = judged.memory
        lastPeople = people
        needsWider = judged.needsWider
        let now = clock()
        let admission = governor.admit(judged.verdict, CheckContext(
            now: now, frameAge: now.timeIntervalSince(frame.receivedAt),
            appActive: ctx.appActive, linkLive: ctx.linkLive))
        var moved: String?
        switch admission {
        case .hold: suggestion = nil
        case .confirm: break
        case let .suggest(v): suggestion = v
        case let .execute(v):
            suggestion = v
            governor.recordMove(at: now)
            moved = Self.describeMove(v)
            await mover.perform(v)
        }
        record(admission, people: people.count, move: moved)
        return admission
    }

    /// Waits up to 0.5 s for the preview to deliver a different buffer.
    private func newerFrame(than old: CVPixelBuffer) async -> (buffer: CVPixelBuffer, receivedAt: Date)? {
        for _ in 0..<10 {
            if let f = frames.latestFrame(), f.buffer !== old { return f }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    private func record(_ a: Admission, people: Int, move: String? = nil) {
        let d = describe(a)
        try? log?.append(LogEntry(time: clock(), mode: mode.rawValue, source: "rules", people: people,
                                  admission: d.admission, reason: d.reason, move: move))
    }

    static func describeMove(_ v: Verdict) -> String? {
        guard case let .move(pan, tilt, size, _) = v else { return nil }
        let parts = [pan == .none ? nil : "pan \(pan.rawValue)", tilt == .none ? nil : "tilt \(tilt.rawValue)"].compactMap { $0 }
        return (parts + [size.rawValue]).joined(separator: " ")
    }
}
