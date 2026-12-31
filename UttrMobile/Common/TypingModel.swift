import Foundation
import Observation
import UIKit

/// What the text field asks of a keyboard.
struct FieldTraits: Equatable {
    var capitalization = UITextAutocapitalizationType.sentences
    var keyboardType = UIKeyboardType.default
    var returnKey = UIReturnKeyType.default

    /// Extra keys beside the space bar.
    var extras: [String] {
        switch keyboardType {
        case .emailAddress: ["@", "."]
        case .URL: ["/", "."]
        default: []
        }
    }

    var firstPage: KeyPage {
        switch keyboardType {
        case .numberPad, .decimalPad, .phonePad, .asciiCapableNumberPad, .numbersAndPunctuation: .numbers
        default: .letters
        }
    }

    var returnLabel: String {
        switch returnKey {
        case .go: "go"
        case .google, .search, .yahoo: "search"
        case .join: "join"
        case .next: "next"
        case .route: "route"
        case .send: "send"
        case .done: "done"
        case .continue: "continue"
        default: "return"
        }
    }
}

/// Turns key presses into text: shift, capitals at the start of a sentence,
/// double space for a period, and delete that speeds up.
@MainActor
@Observable
final class TypingModel {
    enum Shift { case off, on, locked }

    private(set) var page = KeyPage.letters
    private(set) var shift = Shift.off
    private(set) var traits = FieldTraits()
    var showsGlobe = false
    /// Keys under a finger, to highlight.
    private(set) var pressed: Set<KeyKind> = []

    @ObservationIgnored private let target: DictationTarget
    @ObservationIgnored private let onType: () -> Void
    @ObservationIgnored private let nextKeyboard: () -> Void
    @ObservationIgnored private var lastSpace: Date?
    @ObservationIgnored private var lastShift: Date?
    @ObservationIgnored private var lastText: String?
    @ObservationIgnored private var deleting: Task<Void, Never>?

    init(target: DictationTarget, onType: @escaping () -> Void, nextKeyboard: @escaping () -> Void) {
        self.target = target
        self.onType = onType
        self.nextKeyboard = nextKeyboard
    }

    func layout(in size: CGSize) -> KeyLayout {
        KeyLayout(page: page, extras: page == .letters ? traits.extras : [], showsGlobe: showsGlobe, size: size)
    }

    /// The text a letter key shows and types right now.
    func label(_ character: String) -> String {
        shift == .off ? character : character.uppercased()
    }

    // MARK: - Fingers

    /// Shift, page and delete act at once; the rest when the finger lifts.
    func down(_ kind: KeyKind, at now: Date = Date()) {
        pressed.insert(kind)
        switch kind {
        case .shift: pressShift(at: now)
        case .page(let next): page = next
        case .delete: startDeleting()
        default: break
        }
    }

    func up(_ kind: KeyKind, at now: Date = Date()) {
        lifted(kind)
        switch kind {
        case .character(let character): type(label(character))
        case .space: space(at: now)
        case .enter: type("\n")
        case .nextKeyboard: nextKeyboard()
        case .shift, .page, .delete: break
        }
    }

    /// The finger slid off or iOS took the touch away.
    func lifted(_ kind: KeyKind) {
        pressed.remove(kind)
        if kind == .delete { stopDeleting() }
    }

    func highlight(_ kind: KeyKind) { pressed.insert(kind) }

    func tap(_ kind: KeyKind, at now: Date = Date()) {
        down(kind, at: now)
        up(kind, at: now)
    }

    /// Call when dictation starts or the keyboard goes away.
    func releaseAll() {
        pressed = []
        stopDeleting()
    }

    // MARK: - The field

    func appeared(_ traits: FieldTraits) {
        releaseAll()
        self.traits = traits
        page = traits.firstPage
        shift = .off
        updateShift()
    }

    /// The text or cursor changed, here or in the app.
    func fieldChanged(_ traits: FieldTraits) {
        if traits.keyboardType != self.traits.keyboardType { page = traits.firstPage }
        let sameRules = traits == self.traits
        self.traits = traits
        // Leaves a shift the user just pressed alone.
        if !sameRules || target.textBeforeCursor() != lastText { updateShift() }
    }

    // MARK: - Typing

    private func type(_ text: String) {
        onType()
        target.insert(text)
        lastSpace = nil
        if shift == .on { shift = .off }
        // Like Apple's: back to letters after a space, new line or apostrophe.
        if page != .letters, traits.firstPage == .letters, [" ", "\n", "'"].contains(text) { page = .letters }
        updateShift()
    }

    private func space(at now: Date) {
        let before = target.textBeforeCursor() ?? ""
        let isDouble = lastSpace.map { now.timeIntervalSince($0) < 0.7 } ?? false
        if isDouble, before.last == " ", let previous = before.dropLast().last, previous.isLetter || previous.isNumber {
            target.deleteBackward()
            type(". ")
        } else {
            type(" ")
            lastSpace = now
        }
    }

    private func pressShift(at now: Date) {
        let isDouble = lastShift.map { now.timeIntervalSince($0) < 0.35 } ?? false
        lastShift = isDouble ? nil : now
        shift = isDouble ? .locked : shift == .off ? .on : .off
    }

    private func updateShift() {
        lastText = target.textBeforeCursor()
        guard shift != .locked else { return }
        shift = Self.startsCapital(after: lastText, rule: traits.capitalization) ? .on : .off
    }

    static func startsCapital(after text: String?, rule: UITextAutocapitalizationType) -> Bool {
        let text = text ?? ""
        switch rule {
        case .none: return false
        case .allCharacters: return true
        case .words: return text.last?.isWhitespace ?? true
        default:
            guard let last = text.last else { return true }
            if last.isNewline { return true }
            guard last.isWhitespace else { return false }
            let words = text.drop { $0.isWhitespace }
            guard let end = words.last(where: { !$0.isWhitespace && !"\"')\u{201D}\u{2019}".contains($0) }) else {
                return true
            }
            return ".!?".contains(end)
        }
    }

    // MARK: - Delete

    private func startDeleting() {
        stopDeleting()
        deleteOnce()
        deleting = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            var count = 0
            while !Task.isCancelled, let self {
                // After about two seconds, whole words.
                if count < 20 { deleteOnce() } else { deleteWord() }
                count += 1
                try? await Task.sleep(for: .milliseconds(count < 20 ? 90 : 220))
            }
        }
    }

    private func stopDeleting() {
        deleting?.cancel()
        deleting = nil
    }

    private func deleteOnce() {
        onType()
        lastSpace = nil
        target.deleteBackward()
        updateShift()
    }

    private func deleteWord() {
        for _ in 0..<Self.wordLength(atEndOf: target.textBeforeCursor()) { target.deleteBackward() }
        updateShift()
    }

    /// Characters in the last word and the spaces after it, at least one.
    static func wordLength(atEndOf text: String?) -> Int {
        let backwards = (text ?? "").reversed()
        let spaces = backwards.prefix { $0.isWhitespace }.count
        let word = backwards.dropFirst(spaces).prefix { !$0.isWhitespace }.count
        return max(1, spaces + word)
    }
}
