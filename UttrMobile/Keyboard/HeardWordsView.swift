import SwiftUI
import UIKit

/// The words heard so far on one line. The oldest letters burst into specks
/// that drift up and away, one letter at a time.
struct HeardWordsView: View {
    let heard: HeardText

    /// Room around the line for specks.
    private static let margin = EdgeInsets(top: 26, leading: 16, bottom: 4, trailing: 4)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var motion = Motion()

    /// Changed while drawing, so SwiftUI must not watch it.
    private final class Motion {
        var line = HeardLine()
    }

    var body: some View {
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        TimelineView(.animation) { timeline in
            Canvas { context, size in
                let time = timeline.date.timeIntervalSinceReferenceDate
                let width = size.width - Self.margin.leading - Self.margin.trailing
                motion.line.show(heard) { Self.edges($0, font: font) }
                motion.line.advance(to: time, width: width, glides: !reduceMotion)
                context.translateBy(x: Self.margin.leading, y: Self.margin.top)
                let height = size.height - Self.margin.top - Self.margin.bottom
                Self.draw(motion.line, at: time, size: CGSize(width: width, height: height), font: font, in: context)
            }
        }
        .padding(EdgeInsets(
            top: -Self.margin.top, leading: -Self.margin.leading,
            bottom: -Self.margin.bottom, trailing: -Self.margin.trailing))
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(heard.text)
    }

    /// Where each character starts, with the font's own spacing, plus the end.
    static func edges(_ text: String, font: UIFont) -> [CGFloat] {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
        return (text.indices + [text.endIndex]).map {
            CTLineGetOffsetForStringIndex(line, $0.utf16Offset(in: text), nil)
        }
    }

    static func draw(
        _ line: HeardLine, at time: TimeInterval, size: CGSize, font: UIFont, in context: GraphicsContext
    ) {
        func resolve(_ letter: HeardLine.Letter) -> GraphicsContext.ResolvedText {
            context.resolve(Text(letter.text).font(Font(font)).foregroundStyle(.primary))
        }
        for letter in line.letters {
            let x = letter.x - line.offset
            guard x < size.width else { break }
            // New letters fade in as they come round the right edge.
            var letterContext = context
            letterContext.opacity = min(1, max(0, (size.width - x) / max(1, letter.width)))
            letterContext.draw(resolve(letter), at: CGPoint(x: x, y: size.height / 2), anchor: .leading)
        }
        for burst in line.bursts {
            let progress = min(1, max(0, (time - burst.began) / HeardLine.burstLength))
            draw(
                burst, resolve(burst.letter), at: CGPoint(x: burst.letter.x - line.offset, y: size.height / 2),
                progress: progress, in: context)
        }
    }

    /// The letter fades as it slides on with the line, while specks fly out of
    /// it, slow down and float up and to the side, clear of the next letters.
    private static func draw(
        _ burst: HeardLine.Burst, _ text: GraphicsContext.ResolvedText, at place: CGPoint, progress: Double,
        in context: GraphicsContext
    ) {
        let letterLife = 0.2
        if progress < letterLife {
            var letter = context
            letter.opacity = pow(1 - progress / letterLife, 2)
            letter.draw(text, at: place, anchor: .leading)
        }

        var random = SeededRandom(seed: UInt64(burst.letter.id))
        let spread = 1 - pow(1 - progress, 2)
        var specks = Path()
        for _ in 0..<6 {
            // Mostly up and to the left, a few the other way.
            let angle = Double.random(in: -0.95 * .pi ... -0.3 * .pi, using: &random)
            let reach = Double.random(in: 8...26, using: &random)
            let lift = Double.random(in: 2...10, using: &random)
            let diameter = Double.random(in: 0.9...2, using: &random) * (1 - 0.4 * progress)
            let from = CGPoint(
                x: burst.x + burst.letter.width * Double.random(in: 0...0.7, using: &random),
                y: place.y + Double.random(in: -5...4, using: &random))
            specks.addEllipse(in: CGRect(
                x: from.x + cos(angle) * reach * spread,
                y: from.y + sin(angle) * reach * spread - lift * progress,
                width: diameter, height: diameter))
        }
        var dust = context
        dust.opacity = 0.8 * min(1, progress / 0.15) * (1 - progress)
        dust.fill(specks, with: .color(.primary))
    }
}

/// The same numbers for every frame, so specks do not jump about.
private struct SeededRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
