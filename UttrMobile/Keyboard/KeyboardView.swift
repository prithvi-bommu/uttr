import SwiftUI

/// Status line, wave with the microphone button, and the typing keys.
struct KeyboardView: View {
    static let height: CGFloat = 222

    let model: KeyboardModel

    var body: some View {
        VStack(spacing: 9) {
            if model.showsHelp {
                help
            } else {
                Text(model.readiness.title)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                    .padding(.horizontal, 6)
                dictationRow
            }
            HStack(spacing: 6) {
                ForEach(model.characters, id: \.self) { character in
                    KeyButton(label: Self.spokenName[character] ?? character) {
                        model.insert(character)
                    } content: {
                        Text(character).font(.title3)
                    }
                }
            }
            bottomRow
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    /// Empty slot, wave, button: the X and check mark use the same places.
    private var dictationRow: some View {
        HStack(spacing: 12) {
            Color.clear.frame(width: 44, height: 44)
            IdleWaveView()
                .frame(width: 204, height: 48)
                .contentShape(.rect)
                .onTapGesture { model.showsHelp = true }
                .accessibilityHidden(true)
            Button("Start dictation", systemImage: "mic.fill") { model.showsHelp = true }
                .labelStyle(.iconOnly)
                .font(.title3)
                .foregroundStyle(Color(.systemBackground))
                .frame(width: 44, height: 44)
                .background(Color.primary, in: .circle)
        }
    }

    private var help: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.readiness.title).font(.subheadline.weight(.semibold))
                Text(model.readiness.message ?? "Dictation arrives in the next build.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            Button("Close", systemImage: "xmark") { model.showsHelp = false }
                .labelStyle(.iconOnly)
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
        }
        .padding(.leading, 6)
        .frame(height: 93, alignment: .top)
    }

    private var bottomRow: some View {
        HStack(spacing: 6) {
            if model.showsGlobe {
                KeyButton(label: "Next keyboard", isFunction: true) {
                    model.nextKeyboard()
                } content: {
                    Image(systemName: "globe")
                }
                .frame(width: 44)
            }
            KeyButton(label: model.showsNumbers ? "Punctuation" : "Numbers", isFunction: true) {
                model.showsNumbers.toggle()
            } content: {
                Text(model.showsNumbers ? ".?!" : "123")
            }
            .frame(width: 53)
            KeyButton(label: "space") {
                model.insert(" ")
            } content: {
                Text("space")
            }
            KeyButton(label: "delete", isFunction: true, repeats: true) {
                model.deleteBackward()
            } content: {
                Image(systemName: "delete.left")
            }
            .frame(width: 53)
            KeyButton(label: "return", isFunction: true) {
                model.insert("\n")
            } content: {
                Text("return")
            }
            .frame(width: 82)
        }
    }

    private static let spokenName = [
        ".": "period", ",": "comma", "?": "question mark", "!": "exclamation mark",
        "'": "apostrophe", "-": "hyphen", "@": "at sign",
    ]
}

/// One key. `repeats` keeps firing while held, for delete.
private struct KeyButton<Content: View>: View {
    let label: String
    var isFunction = false
    var repeats = false
    let action: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: action) {
            content
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44)
                .background(isFunction ? KeyboardColors.function : KeyboardColors.key, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .accessibilityLabel(label)
    }
}
