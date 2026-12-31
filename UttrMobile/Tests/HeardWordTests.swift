import CoreGraphics
import Testing
@testable import UttrMobile

@Suite("HeardWord")
struct HeardWordTests {
    private func fitting(_ text: String, width: CGFloat) -> [String] {
        HeardWord.fitting(HeardWord.split(text, start: 0), width: width) { CGFloat($0.count) }.map(\.text)
    }

    @Test("Words keep their identity as text grows and its front is cut")
    func identity() {
        let before = HeardWord.split("one two thr", start: 0)
        #expect(before.map(\.id) == [0, 4, 8])
        #expect(before.map(\.endsInSpace) == [true, true, false])
        let after = HeardWord.split("two three", start: 4)
        #expect(after.map(\.id) == [4, 8])
        #expect(after.map(\.text) == ["two", "three"])
    }

    @Test("Text without spaces is cut into steady pieces")
    func noSpaces() {
        let text = String(repeating: "a", count: 240)
        let all = HeardWord.split(text, start: 0)
        #expect(all.count == 20)
        #expect(all.allSatisfy { !$0.endsInSpace })
        let cut = HeardWord.split(String(text.dropFirst(120)), start: 120)
        #expect(cut.map(\.id) == all.suffix(10).map(\.id))
        #expect(HeardText.block.isMultiple(of: HeardWord.longest))
    }

    @Test("Keeps the newest words that fit, and never shows nothing")
    func fits() {
        #expect(fitting("one two three", width: 13) == ["one", "two", "three"])
        #expect(fitting("one two three", width: 12) == ["two", "three"])
        #expect(fitting("one two three", width: 2) == ["three"])
        #expect(fitting(" ", width: 10).isEmpty)
    }
}
