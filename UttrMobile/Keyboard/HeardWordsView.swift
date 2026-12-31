import SwiftUI
import UIKit

/// The words heard so far on one line. When the line is full, the oldest word
/// comes loose, falls and turns to dust while the rest slide over.
struct HeardWordsView: View {
    let heard: HeardText

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        GeometryReader { geometry in
            let font = UIFont.preferredFont(forTextStyle: .subheadline)
            let space = (" " as NSString).size(withAttributes: [.font: font]).width
            let all = HeardWord.split(heard.text, start: heard.start)
            let words = HeardWord.fitting(all, width: geometry.size.width) {
                ($0 as NSString).size(withAttributes: [.font: font]).width
            }
            let isFull = words.count < all.count
            HStack(spacing: 0) {
                ForEach(words) { word in
                    Text(word.text)
                        .font(Font(font))
                        .lineLimit(1)
                        .truncationMode(.head)
                        .fixedSize(horizontal: words.count > 1, vertical: true)
                        .padding(.trailing, word.endsInSpace ? space : 0)
                        .transition(.asymmetric(insertion: arrival(isFull: isFull), removal: departure(of: word)))
                }
            }
            // Wait for the old word to clear, so two words never overlap.
            .animation(.easeInOut(duration: 0.2).delay(reduceMotion ? 0 : 0.2), value: words.first?.id)
            .frame(maxHeight: .infinity, alignment: .leading)
        }
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(heard.text)
    }

    /// On a full line a new word waits for the others to make room.
    private func arrival(isFull: Bool) -> AnyTransition {
        guard isFull else { return .identity }
        return .opacity.animation(.easeIn(duration: 0.1).delay(reduceMotion ? 0.1 : 0.32))
    }

    private func departure(of word: HeardWord) -> AnyTransition {
        guard !reduceMotion else { return .opacity.animation(.easeOut(duration: 0.1)) }
        return AnyTransition(DustTransition(seed: word.id)).animation(.linear(duration: 0.9))
    }
}

private struct DustTransition: Transition {
    let seed: Int

    func body(content: Content, phase: TransitionPhase) -> some View {
        // New words simply appear; only leaving ones turn to dust.
        content.textRenderer(DustRenderer(progress: phase == .didDisappear ? 1 : 0, seed: seed))
    }
}

/// Draws each letter falling, turning a little and fading, with specks that
/// scatter from where it was. 0 is untouched, 1 is gone.
struct DustRenderer: TextRenderer {
    static let fall: CGFloat = 34
    private static let specksPerLetter = 7
    /// Letters let go at slightly different times.
    private static let longestWait = 0.12

    /// The part of the fall in which the letter itself is still visible.
    private static let letterLife = 0.4

    var progress: Double
    let seed: Int

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var displayPadding: EdgeInsets { EdgeInsets(top: 6, leading: 14, bottom: Self.fall + 14, trailing: 14) }

    private static func distance(at time: Double) -> CGFloat {
        fall * (0.6 * time + 0.4 * time * time)
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for (index, letter) in layout.flatMap({ $0 }).flatMap({ $0 }).enumerated() {
            guard progress > 0 else {
                context.draw(letter)
                continue
            }
            var random = SeededRandom(seed: UInt64(bitPattern: Int64(seed &* 31 &+ index)))
            let wait = Double.random(in: 0...Self.longestWait, using: &random)
            let time = min(1, max(0, (progress - wait) / (1 - Self.longestWait)))
            draw(letter, at: time, into: context, random: &random)
            drawSpecks(of: letter.typographicBounds.rect, at: time, into: context, random: &random)
        }
    }

    private func draw(
        _ letter: Text.Layout.RunSlice, at time: Double, into context: GraphicsContext, random: inout SeededRandom
    ) {
        let turn = Double.random(in: -1.6...1.6, using: &random)
        guard time < Self.letterLife else { return }
        let center = letter.typographicBounds.rect
        var letterContext = context
        letterContext.opacity = 1 - time / Self.letterLife
        letterContext.translateBy(x: center.midX, y: center.midY + Self.distance(at: time))
        letterContext.rotate(by: .radians(turn * time))
        letterContext.translateBy(x: -center.midX, y: -center.midY)
        letterContext.draw(letter)
    }

    private func drawSpecks(
        of bounds: CGRect, at time: Double, into context: GraphicsContext, random: inout SeededRandom
    ) {
        guard time > 0.08, time < 1, bounds.width > 0, bounds.height > 0 else { return }
        var specks = Path()
        for _ in 0..<Self.specksPerLetter {
            let x = CGFloat.random(in: bounds.minX...bounds.maxX, using: &random)
            let y = bounds.minY + bounds.height * CGFloat.random(in: 0.25...0.85, using: &random)
            let drift = CGFloat.random(in: -11...11, using: &random)
            let weight = CGFloat.random(in: 0.5...1.1, using: &random)
            let size = CGFloat.random(in: 0.9...1.9, using: &random)
            specks.addEllipse(in: CGRect(
                x: x + drift * time, y: y + weight * Self.distance(at: time), width: size, height: size))
        }
        var dust = context
        dust.opacity = min(1, (time - 0.08) / 0.15) * (1 - time)
        dust.fill(specks, with: .foreground)
    }
}

/// The same numbers for every frame, so letters and specks do not jump about.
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
