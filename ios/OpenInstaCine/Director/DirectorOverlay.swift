import Director
import SwiftUI

/// The director's box, suggested direction and mode control, over the live picture.
struct DirectorOverlay: View {
    @Environment(AppModel.self) private var model
    /// Modes offered in the control. Steer is added once bounded moves exist.
    var modes: [DirectorMode] = [.off, .suggest]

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
                .padding(.top, 8)
            }
        }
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
