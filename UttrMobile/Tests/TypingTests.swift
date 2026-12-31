import Foundation
import Testing
import UIKit
@testable import UttrMobile

@MainActor
@Suite("Typing")
struct TypingTests {
    @MainActor
    private final class Field {
        var text: String
        lazy var typing = TypingModel(
            target: DictationTarget(
                insert: { [unowned self] in text += $0 },
                deleteBackward: { [unowned self] in if !text.isEmpty { text.removeLast() } },
                textBeforeCursor: { [unowned self] in text }, documentID: { nil }),
            onType: {}, nextKeyboard: {})

        init(_ text: String = "", traits: FieldTraits = FieldTraits()) {
            self.text = text
            typing.appeared(traits)
        }

        /// Types letters and spaces the way fingers do.
        func type(_ keys: String, from start: Date = Date()) {
            for (index, key) in keys.enumerated() {
                // A second apart, so spaces are not double taps.
                typing.tap(key == " " ? .space : .character(String(key)), at: start + Double(index))
            }
        }
    }

    @Test("Capital at the start of a sentence, then small letters")
    func capitals() {
        let field = Field()
        field.type("hi. there")
        #expect(field.text == "Hi. There")
        #expect(field.typing.shift == .off)
    }

    @Test("Two quick spaces make a period")
    func doubleSpace() {
        let field = Field("Done")
        let now = Date()
        field.typing.tap(.space, at: now)
        field.typing.tap(.space, at: now + 0.2)
        #expect(field.text == "Done. ")
        #expect(field.typing.shift == .on)
        field.typing.tap(.space, at: now + 0.4)
        #expect(field.text == "Done.  ")
    }

    @Test("Shift is for one letter, twice quickly is caps lock")
    func shift() {
        let field = Field("a ")
        let now = Date()
        field.typing.tap(.shift, at: now)
        field.type("bc")
        #expect(field.text == "a Bc")
        field.typing.tap(.shift, at: now + 5)
        field.typing.tap(.shift, at: now + 5.2)
        field.type("de f")
        #expect(field.text == "a BcDE F")
        field.typing.tap(.shift, at: now + 9)
        field.type("g")
        #expect(field.text == "a BcDE Fg")
    }

    @Test("A shift just pressed survives a late notice from the app")
    func lateNotice() {
        let field = Field("a ")
        field.typing.tap(.shift)
        field.typing.fieldChanged(FieldTraits())
        #expect(field.typing.shift == .on)
        field.text = ""
        field.typing.fieldChanged(FieldTraits(capitalization: .none))
        #expect(field.typing.shift == .off)
    }

    @Test("Numbers go back to letters after a space")
    func pages() {
        let field = Field("a")
        field.typing.tap(.page(.numbers))
        field.type("1")
        #expect(field.typing.page == .numbers)
        field.type(" ")
        #expect(field.typing.page == .letters)
        #expect(field.text == "a1 ")
        #expect(Field(traits: FieldTraits(keyboardType: .numberPad)).typing.page == .numbers)
    }

    @Test("Holding delete keeps deleting until the finger lifts")
    func holdDelete() async throws {
        let field = Field("one two three")
        field.typing.down(.delete)
        #expect(field.text == "one two thre")
        // Waits for the letters, not a set time: a busy test machine is slow.
        for _ in 0..<1000 where field.text.count > 9 { try await Task.sleep(for: .milliseconds(10)) }
        field.typing.up(.delete)
        let left = field.text
        #expect(left.count <= 9)
        try await Task.sleep(for: .milliseconds(250))
        #expect(field.text == left)
        #expect(TypingModel.wordLength(atEndOf: "one two  ") == 5)
        #expect(TypingModel.wordLength(atEndOf: nil) == 1)
    }

    @Test("Capitals follow what the field asks for")
    func capitalRules() {
        #expect(TypingModel.startsCapital(after: "Hi! ", rule: .sentences))
        #expect(TypingModel.startsCapital(after: "He said \"go.\" ", rule: .sentences))
        #expect(!TypingModel.startsCapital(after: "Hi.", rule: .sentences))
        #expect(!TypingModel.startsCapital(after: "Hi ", rule: .sentences))
        #expect(TypingModel.startsCapital(after: "Hi ", rule: .words))
        #expect(TypingModel.startsCapital(after: nil, rule: .sentences))
        #expect(!TypingModel.startsCapital(after: nil, rule: .none))
    }

    @Test("Keys fill the width without overlapping, and gaps still type", arguments: [
        KeyPage.letters, .numbers, .symbols,
    ])
    func layout(page: KeyPage) throws {
        for width in [320.0, 393, 440, 852] {
            for globe in [true, false] {
                let layout = KeyLayout(
                    page: page, extras: ["@", "."], showsGlobe: globe, size: CGSize(width: width, height: 216))
                #expect(layout.rows.count == 4)
                #expect(Set(layout.keys.map(\.kind)).count == layout.keys.count || page != .letters)
                for row in layout.rows {
                    for (left, right) in zip(row, row.dropFirst()) {
                        #expect(right.frame.minX - left.frame.maxX > 2, "\(left.kind) \(right.kind) at \(width)")
                    }
                    #expect(try #require(row.first).frame.minX >= 2.9)
                    #expect(try #require(row.last).frame.maxX <= width - 2.9)
                }
                for key in layout.keys {
                    #expect(layout.key(at: CGPoint(x: key.frame.midX, y: key.frame.midY)) == key)
                }
            }
        }
        // Left of A is still A; outside the keyboard is the nearest row.
        let letters = KeyLayout(page: .letters, size: CGSize(width: 393, height: 216))
        #expect(letters.key(at: CGPoint(x: 1, y: 80))?.kind == .character("a"))
        #expect(letters.key(at: CGPoint(x: 1, y: -10))?.kind == .character("q"))
    }
}
