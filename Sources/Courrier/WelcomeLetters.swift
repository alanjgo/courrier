import SwiftUI

/// Play the Toolcraft takeoff once, pause, then fade in the stationary logo.
struct WelcomeLetters: View {
    static let screenSpace = "courrierWelcomeScreen"
    private static let framesPerSecond = 60.0
    private static let flightDuration = (tracks.compactMap { $0.keys.last?.frame }.max() ?? 0) / framesPerSecond
    private static let pauseDuration = 1.0
    private static let fadeStart = flightDuration + pauseDuration
    private static let fadeDuration = 1.0
    let accent: Color
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private typealias MotionState<Value> = SwiftUI.State<Value>
    @MotionState private var start: Date?

    private static let tracks: [LetterTrack] = {
        guard let url = Bundle.courrierResources.url(forResource: "welcome-motion", withExtension: "json",
                                                      subdirectory: "Icons"),
              let data = try? Data(contentsOf: url),
              let tracks = try? JSONDecoder().decode([LetterTrack].self, from: data)
        else { return [] }
        return tracks
    }()

    var body: some View {
        if Self.tracks.isEmpty {
            CourrierIcon.envelope.image(size: 84).foregroundStyle(accent)
        } else {
            GeometryReader { slot in
                // Extend the drawing surface upward without moving the title or button.
                let headroom = max(0, slot.frame(in: .named(Self.screenSpace)).minY)
                let scale = min(slot.size.width / 960, slot.size.height / 540)
                TimelineView(.animation(minimumInterval: 1 / Self.framesPerSecond, paused: start == nil || reduceMotion)) { tick in
                    let time = reduceMotion ? 0 : start.map { max(0, tick.date.timeIntervalSince($0)) } ?? 0
                    let flying = time < Self.flightDuration
                    let frame = flying ? time * Self.framesPerSecond : 0
                    let fade = flying ? 1 : min(1, max(0, (time - Self.fadeStart) / Self.fadeDuration))
                    Canvas { context, size in
                        guard scale > 0 else { return }
                        context.translateBy(x: size.width / 2, y: headroom + slot.size.height / 2)
                        context.scaleBy(x: scale, y: scale)
                        for track in Self.tracks {
                            track.draw(in: context, frame: frame, headroom: headroom / scale)
                        }
                    }
                    .opacity(fade * fade * (3 - 2 * fade))
                }
                .frame(width: slot.size.width, height: slot.size.height + headroom)
                .offset(y: -headroom)
            }
            .allowsHitTesting(false)
            .task(id: appearsActive && !reduceMotion) {
                guard appearsActive && !reduceMotion else { start = nil; return }
                start = Date()
                do { try await Task.sleep(for: .seconds(Self.fadeStart + Self.fadeDuration)) } catch { return }
                start = nil
            }
        }
    }
}

private struct LetterTrack: Decodable {
    let id: String
    let keys: [Pose]
    let shapes: [Fold]

    struct Pose: Decodable {
        let frame, x, y, angle, sx, sy, opacity: Double
        let ease: String
    }

    struct Fold: Decodable {
        let path: Path
        let fill: GraphicsContext.Shading?
        let stroke: Color
        let width: Double

        private enum CodingKeys: CodingKey { case path, fill, end, radius, stroke, width }
        init(from decoder: Decoder) throws {
            let item = try decoder.container(keyedBy: CodingKeys.self)
            func color(_ key: CodingKeys) throws -> Color? {
                let hex = try item.decode(String.self, forKey: key)
                guard let rgb = UInt32(hex.dropFirst(), radix: 16) else { return nil }
                return Color(.sRGB, red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                             blue: Double(rgb & 255) / 255)
            }
            guard let outline = Path(try item.decode(String.self, forKey: .path)) else {
                throw DecodingError.dataCorruptedError(forKey: .path, in: item, debugDescription: "Invalid fold")
            }
            path = outline
            if let from = try color(.fill), let to = try color(.end) {
                let r = try item.decode(Double.self, forKey: .radius)
                fill = .linearGradient(Gradient(colors: [from, to]),
                                       startPoint: CGPoint(x: -r, y: -r * 0.55),
                                       endPoint: CGPoint(x: r, y: r * 0.55))
            } else {
                fill = nil
            }
            stroke = try color(.stroke) ?? .primary
            width = try item.decode(Double.self, forKey: .width)
        }
    }

    func draw(in canvas: GraphicsContext, frame: Double, headroom: Double = 0) {
        guard let last = keys.indices.last else { return }
        let index = keys.firstIndex { $0.frame >= frame } ?? last
        let a = keys[max(0, index - 1)], b = keys[index]
        let u = a.frame == b.frame ? 0 : min(1, (frame - a.frame) / (b.frame - a.frame))
        let t: Double
        switch b.ease {
        case "in": t = u * u
        case "out": t = u * (2 - u)
        case "smooth": t = u * u * (3 - 2 * u)
        default: t = u
        }
        func mix(_ field: KeyPath<Pose, Double>) -> Double {
            a[keyPath: field] + t * (b[keyPath: field] - a[keyPath: field])
        }
        guard mix(\.opacity) > 0 else { return }
        var context = canvas
        // The trailing corner clears the 270-unit top edge at about 400 units of travel.
        // Extend just this flight so it clears the actual window at the same instant.
        let y = mix(\.y)
        let flight = id == "front" ? max(0, -y / 400) : 0
        context.translateBy(x: mix(\.x), y: y - flight * headroom)
        context.rotate(by: .degrees(mix(\.angle)))
        context.scaleBy(x: mix(\.sx), y: mix(\.sy))
        context.opacity = mix(\.opacity)
        context.drawLayer { layer in
            for shape in shapes {
                if let fill = shape.fill { layer.fill(shape.path, with: fill) }
                if shape.width > 0 {
                    layer.stroke(shape.path, with: .color(shape.stroke),
                                 style: StrokeStyle(lineWidth: shape.width, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
}
