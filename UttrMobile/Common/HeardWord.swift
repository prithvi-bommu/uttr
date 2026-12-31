import CoreGraphics

/// The end of what was heard: enough to fill the keyboard's one line.
struct HeardText: Equatable {
    /// The front is dropped in blocks of this size, a multiple of
    /// `HeardWord.longest`, so words keep their identity.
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

/// A word, or part of a very long one, known by where it starts.
struct HeardWord: Identifiable, Equatable {
    /// Text without spaces, such as Japanese, is cut into pieces this long.
    static let longest = 12

    let id: Int
    var text: String
    var endsInSpace = false

    static func split(_ text: String, start: Int) -> [HeardWord] {
        var words: [HeardWord] = []
        var isInWord = false
        for (offset, character) in text.enumerated() {
            if character.isWhitespace {
                if isInWord { words[words.count - 1].endsInSpace = true }
                isInWord = false
            } else if isInWord, words[words.count - 1].text.count < longest {
                words[words.count - 1].text.append(character)
            } else {
                words.append(HeardWord(id: start + offset, text: String(character)))
                isInWord = true
            }
        }
        return words
    }

    /// The newest words that fit, and always at least the last one.
    static func fitting(_ words: [HeardWord], width: CGFloat, measure: (String) -> CGFloat) -> [HeardWord] {
        var used: CGFloat = 0
        var first = words.count
        for index in words.indices.reversed() {
            let word = words[index]
            used += measure(word.text)
            guard used <= width || first == words.count else { break }
            first = index
            // The space before this word, if there is one, is the previous word's.
            if index > 0, words[index - 1].endsInSpace { used += measure(" ") }
        }
        return Array(words[first...])
    }
}
