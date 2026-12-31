import Director
import SwiftUI
import UIKit

/// The director's box, suggested direction and mode control, over the live picture.
struct DirectorOverlay: View {
    @Environment(AppModel.self) private var model
    var modes: [DirectorMode] = [.off, .suggest, .steer]
    @State private var showsLog = false

    var body: some View {
        let director = model.director
        GeometryReader { geo in
            let video = Self.videoRect(in: geo.size)
            ZStack(alignment: .topLeading) {
                if director.mode != .off, let union = Self.union(director.lastPeople) {
                    Rectangle()
                        .stroke(director.suggestion == nil ? Color.green : Color.yellow, lineWidth: 2)
                        .frame(width: (union.right - union.left) * video.width, height: (union.bottom - union.top) * video.height)
                        .offset(x: video.minX + union.left * video.width, y: video.minY + union.top * video.height)
                        .allowsHitTesting(false)
                }
                VStack(spacing: 6) {
                    Picker("Director", selection: Binding(get: { director.mode }, set: { director.mode = $0 })) {
                        ForEach(modes, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 60 * CGFloat(modes.count))
                    HStack {
                        if director.mode != .off {
                            Button { director.mode = .off } label: {
                                Text("STOP").font(.title2.bold()).padding(.horizontal, 28).padding(.vertical, 10)
                                    .background(.red, in: Capsule()).foregroundStyle(.white)
                            }
                            .accessibilityLabel("Stop the director")
                        }
                        Button("Log") { showsLog = true }.font(.caption.bold()).padding(6)
                            .background(.black.opacity(0.6), in: Capsule())
                    }
                    if director.mode != .off, let text = Self.caption(director.suggestion) {
                        Label(text, systemImage: Self.arrow(director.suggestion))
                            .font(.callout.bold()).padding(6).background(.black.opacity(0.6), in: Capsule())
                    }
                    if director.mode != .off, director.needsWider {
                        Text("Needs wider setup").font(.caption.bold()).padding(4)
                            .background(.orange.opacity(0.8), in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8 + Self.windowTopInset(size: geo.size))
            }
        }
        .sheet(isPresented: $showsLog) { DirectorLogView(entries: model.director.latestLogEntries()) }
    }

    /// The live screen ignores the safe area, so SwiftUI reports 0 here: read the window's
    /// inset to clear the Dynamic Island. `size` only makes rotation re-read it.
    static func windowTopInset(size: CGSize) -> CGFloat {
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        return window?.safeAreaInsets.top ?? 0
    }

    /// The 16:9 preview, aspect-fit in the container.
    static func videoRect(in size: CGSize) -> CGRect {
        let w = min(size.width, size.height * 16 / 9), h = w * 9 / 16
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    static func union(_ people: [Person]) -> NormRect? {
        guard let first = people.first?.box else { return nil }
        return people.dropFirst().reduce(first) {
            NormRect(left: min($0.left, $1.box.left), top: min($0.top, $1.box.top),
                     right: max($0.right, $1.box.right), bottom: max($0.bottom, $1.box.bottom))
        }
    }

    static func caption(_ v: Verdict?) -> String? {
        guard let v, let move = DirectorController.describeMove(v) else { return nil }
        return "Turn \(move)"
    }

    static func arrow(_ v: Verdict?) -> String {
        guard case let .move(pan, tilt, _, _)? = v else { return "circle" }
        switch (pan, tilt) {
        case (.left, _): return "arrow.left"
        case (.right, _): return "arrow.right"
        case (_, .up): return "arrow.up"
        default: return "arrow.down"
        }
    }
}

/// The last session's decisions, oldest first. Text only.
struct DirectorLogView: View {
    let entries: [LogEntry]
    var body: some View {
        NavigationStack {
            List(Array(entries.enumerated()), id: \.offset) { _, e in
                VStack(alignment: .leading) {
                    Text("\(e.time.formatted(date: .omitted, time: .standard))  \(e.mode)  \(e.admission)").font(.caption.monospaced())
                    Text("\(e.reason)  ·  \(e.people) people\(e.move.map { "  ·  " + $0 } ?? "")").font(.caption)
                }
            }
            .overlay { if entries.isEmpty { Text("No director session yet").foregroundStyle(.secondary) } }
            .navigationTitle("Director log")
        }
    }
}
