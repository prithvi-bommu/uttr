import CoreGraphics
import Foundation

/// The end of what was heard: more than fits on the keyboard's one line.
struct HeardText: Equatable {
    /// The front is dropped in blocks of this size.
    static let block = 120

    private(set) var text = ""
    /// How many characters were dropped before `text`.
    private(set) var start = 0

    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }

    mutating func add(_ words: String) {
        text += words.replacing("\n", with: " ")
        let extra = (text.count / Self.block - 1) * Self.block
        guard extra > 0 else { return }
        text.removeFirst(extra)
        start += extra
    }
}

/// The live words as letters on one line. The line glides left as words
/// arrive, and each letter bursts when it reaches the edge, so long and short
/// words leave at the same steady pace.
struct HeardLine {
    struct Letter: Equatable {
        /// Its place in everything heard, which never changes.
        let id: Int
        let text: String
        /// From the start of everything heard, not of the line.
        let x: CGFloat
        let width: CGFloat
    }

    struct Burst: Equatable {
        let letter: Letter
        /// Where on the line it let go.
        let x: CGFloat
        let began: TimeInterval
    }

    /// Seconds from letting go to nothing left.
    static let burstLength: TimeInterval = 1.1
    /// The line closes this share of the gap each second, so it hurries only
    /// when it is far behind.
    static let catchUp: CGFloat = 2.5
    static let slowest: CGFloat = 24

    private(set) var letters: [Letter] = []
    private(set) var bursts: [Burst] = []
    /// How far the line has moved.
    private(set) var offset: CGFloat = 0
    /// Letters before this one have left.
    private var firstID = 0
    private var shown = HeardText()
    private var lastTime: TimeInterval?

    /// `measure` gives where each character of a text starts, plus its end.
    mutating func show(_ heard: HeardText, measure: (String) -> [CGFloat]) {
        guard heard != shown else { return }
        shown = heard
        let edges = measure(heard.text)
        // What was dropped from the front keeps its room, so nothing jumps.
        let origin = letters.first { $0.id >= heard.start }
            .map { $0.x - edges[min($0.id - heard.start, edges.count - 1)] } ?? offset
        firstID = max(firstID, heard.start)
        letters = Self.pieces(heard.text).compactMap { place, text in
            guard heard.start + place >= firstID else { return nil }
            let end = edges[min(place + text.count, edges.count - 1)]
            return Letter(id: heard.start + place, text: text, x: origin + edges[place], width: end - edges[place])
        }
    }

    /// Moves the line and lets go of letters that reached the edge.
    mutating func advance(to time: TimeInterval, width: CGFloat, glides: Bool = true) {
        let elapsed = min(0.1, max(0, time - (lastTime ?? time)))
        lastTime = time
        bursts.removeAll { time - $0.began >= Self.burstLength }
        guard let last = letters.last(where: { !$0.text.allSatisfy(\.isWhitespace) }) else { return }
        let gap = last.x + last.width - width - offset
        guard gap > 0 else { return }
        offset += glides ? min(gap, max(Self.slowest, gap * Self.catchUp) * elapsed) : gap
        while let first = letters.first, first.x < offset, letters.count > 1 {
            letters.removeFirst()
            firstID = first.id + 1
            if glides, !first.text.allSatisfy(\.isWhitespace) {
                bursts.append(Burst(letter: first, x: first.x - offset, began: time))
            }
        }
    }

    /// Single characters, except in scripts whose letters change shape beside
    /// each other, such as Arabic and Hindi: those stay whole words.
    static func pieces(_ text: String) -> [(place: Int, text: String)] {
        var pieces: [(place: Int, text: String)] = []
        var isJoining = false
        for (place, character) in text.enumerated() {
            let joins = character.unicodeScalars.contains { (0x0590...0x109F).contains($0.value) }
            if joins, isJoining {
                pieces[pieces.count - 1].text.append(character)
            } else {
                pieces.append((place, String(character)))
            }
            isJoining = joins
        }
        return pieces
    }
}
