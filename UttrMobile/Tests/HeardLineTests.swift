import CoreGraphics
import Testing
@testable import UttrMobile

@Suite("HeardLine")
struct HeardLineTests {
    /// Every character is 10 wide.
    private func edges(_ text: String) -> [CGFloat] { (0...text.count).map { CGFloat($0) * 10 } }

    /// Runs the line at 60 frames a second and returns the letters that burst, with when.
    private func run(
        _ line: inout HeardLine, from start: Double = 0, seconds: Double, width: CGFloat = 100, glides: Bool = true
    ) -> [(text: String, began: Double)] {
        var gone: [(text: String, began: Double)] = []
        for frame in 0...Int(seconds * 60) {
            let time = start + Double(frame) / 60
            line.advance(to: time, width: width, glides: glides)
            gone += line.bursts.filter { $0.began == time }.map { ($0.letter.text, $0.began) }
        }
        return gone
    }

    private func heard(_ text: String) -> HeardText {
        var heard = HeardText()
        heard.add(text)
        return heard
    }

    @Test("Nothing moves until the line is full")
    func short() {
        var line = HeardLine()
        line.show(heard("ten chars "), measure: edges)
        #expect(run(&line, seconds: 2).isEmpty)
        #expect(line.offset == 0)
    }

    @Test("Letters leave one at a time and in order, whatever the word length")
    func oneByOne() {
        var line = HeardLine()
        line.show(heard("a extraordinary b cd efghij"), measure: edges)
        let gone = run(&line, seconds: 8)
        // 27 characters, 10 fit: the first 17 leave, two of them spaces.
        #expect(gone.map(\.text).joined() == "aextraordinaryb")
        #expect(zip(gone, gone.dropFirst()).allSatisfy { $0.began < $1.began })
        #expect(line.letters.map(\.text).joined() == " cd efghij")
        #expect(line.bursts.isEmpty)
    }

    @Test("Nothing jumps when the front of the text is dropped")
    func droppedFront() throws {
        var line = HeardLine()
        var text = heard(String(repeating: "abcdefghij", count: 23))
        line.show(text, measure: edges)
        _ = run(&line, seconds: 10)
        let before = line.letters
        #expect(text.start == 0)
        text.add("0123456789")
        #expect(text.start == 120)
        line.show(text, measure: edges)
        #expect(Array(line.letters.prefix(before.count)) == before)
        #expect(try #require(line.letters.last).text == "9")
    }

    @Test("With Reduce Motion the line moves at once, without bursts")
    func reducedMotion() {
        var line = HeardLine()
        line.show(heard("0123456789abc"), measure: edges)
        #expect(run(&line, seconds: 0.1, glides: false).isEmpty)
        #expect(line.letters.map(\.text).joined() == "3456789abc")
    }

    @Test("Joined scripts keep whole words")
    func scripts() {
        #expect(HeardLine.pieces("ab c").map(\.text) == ["a", "b", " ", "c"])
        #expect(HeardLine.pieces("\u{645}\u{631}\u{62D}\u{628}\u{627} ok").map(\.text)
            == ["\u{645}\u{631}\u{62D}\u{628}\u{627}", " ", "o", "k"])
        #expect(HeardLine.pieces("\u{4F60}\u{597D}").count == 2)
    }
}
