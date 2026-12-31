import SwiftUI

/// Status line, wave with the microphone button, and the typing keys.
struct KeyboardView: View {
    static let height: CGFloat = 222

    let model: KeyboardModel
    @State private var isPressed = false

    private var dictation: DictationController { model.dictation }

    var body: some View {
        VStack(spacing: 9) {
            top.frame(height: 93, alignment: .top)
            Group {
                HStack(spacing: 6) {
                    ForEach(model.characters, id: \.self) { character in
                        KeyButton(label: Self.spokenName[character] ?? character) {
                            model.type(character)
                        } content: {
                            Text(character).font(.title3)
                        }
                    }
                }
                bottomRow
            }
            .disabled(dictation.isBusy)
            .opacity(dictation.isBusy ? 0.45 : 1)
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var top: some View {
        if model.showsHelp {
            MessagePanel(title: model.readiness.title, message: model.readiness.message ?? "") {
                if case .needsConsent(let provider) = model.readiness {
                    PanelButton("Not now") { model.showsHelp = false }
                    PanelButton("Allow", isMain: true) { model.allow(provider) }
                } else {
                    PanelButton("Close") { model.showsHelp = false }
                }
            }
        } else if case .problem(let problem) = dictation.phase {
            MessagePanel(title: problem.title, message: problem.message) {
                PanelButton(problem.hasRecording ? "Discard" : "Close") { dictation.dismiss() }
                if problem.hasRecording {
                    PanelButton("Try again", isMain: true) { model.retry() }
                }
            }
        } else if case .readyToInsert(let text) = dictation.phase {
            MessagePanel(title: "Your text is ready", message: text) {
                PanelButton("Discard") { dictation.dismiss() }
                PanelButton("Insert", isMain: true) { dictation.insertReadyText() }
            }
        } else {
            VStack(spacing: 9) {
                statusLine
                dictationRow
            }
        }
    }

    private var statusLine: some View {
        HStack {
            if showsHeard {
                // Cut at the front, so the newest words stay in view.
                Text(dictation.heard.trimmingCharacters(in: .whitespaces))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.head)
            } else {
                Text(status)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            if dictation.undoText != nil {
                PanelButton("Undo") { dictation.undo() }
            }
        }
        .frame(height: 36)
        .padding(.horizontal, 6)
    }

    private var showsHeard: Bool {
        dictation.phase == .listening && dictation.pauseProgress == 0
            && !dictation.heard.allSatisfy(\.isWhitespace)
    }

    private var status: String {
        switch dictation.phase {
        case .starting: "Starting\u{2026}"
        case .listening:
            dictation.pauseProgress > 0 ? "Finishing. Keep talking to continue." : "Listening"
        case .transcribing: dictation.isCleaningUp ? "Cleaning up\u{2026}" : "Transcribing\u{2026}"
        default: dictation.notice ?? model.readiness.title
        }
    }

    /// X, wave, and one round button, each always in the same place.
    private var dictationRow: some View {
        HStack(spacing: 12) {
            Button("Cancel dictation", systemImage: "xmark") { dictation.cancel() }
                .labelStyle(.iconOnly)
                .font(.title3.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(KeyboardColors.key, in: .circle)
                .opacity(dictation.isBusy ? 1 : 0)
                .disabled(!dictation.isBusy)
                .accessibilityHidden(!dictation.isBusy)
            KeyboardWaveView(
                phase: dictation.phase, level: dictation.level, transcribingSince: dictation.transcribingSince
            )
            .frame(width: 204, height: 48)
            .contentShape(.rect)
            .gesture(holdOrTap)
            .accessibilityHidden(true)
            mainButton
        }
    }

    private var mainButton: some View {
        let isListening = dictation.phase == .listening
        return Image(systemName: isListening ? "checkmark" : "mic.fill")
            .font(.title3.weight(.semibold))
            .foregroundStyle(isListening ? .white : Color(.systemBackground))
            .frame(width: 44, height: 44)
            .background(isListening ? KeyboardColors.finish : .primary, in: .circle)
            .overlay {
                Circle()
                    .trim(from: 0, to: dictation.pauseProgress)
                    .stroke(KeyboardColors.finish, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(-4)
                    .animation(.linear(duration: 0.05), value: dictation.pauseProgress)
            }
            .opacity(dictation.phase == .transcribing ? 0 : dictation.phase == .starting ? 0.4 : 1)
            .contentShape(.circle)
            .gesture(holdOrTap)
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(isListening ? "Finish dictation" : "Start dictation")
            .accessibilityAction { model.toggle() }
            .accessibilityHidden(dictation.phase == .transcribing)
    }

    /// Finger down starts at once; letting go after a hold finishes.
    private var holdOrTap: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { _ in if !isPressed { isPressed = true; model.press() } }
            .onEnded { _ in isPressed = false; dictation.release() }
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
                model.type(" ")
            } content: {
                Text("space")
            }
            KeyButton(label: "delete", isFunction: true, repeats: true) {
                model.delete()
            } content: {
                Image(systemName: "delete.left")
            }
            .frame(width: 53)
            KeyButton(label: "return", isFunction: true) {
                model.type("\n")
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

/// A title, a few lines and its buttons, in place of the wave.
private struct MessagePanel<Buttons: View>: View {
    let title: String
    let message: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                buttons
            }
        }
        .padding(.horizontal, 6)
    }
}

private struct PanelButton: View {
    let title: String
    let isMain: Bool
    let action: () -> Void

    init(_ title: String, isMain: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isMain = isMain
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(isMain ? .white : .primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 34)
                .background(isMain ? KeyboardColors.finish : KeyboardColors.key, in: .capsule)
        }
        .buttonStyle(.plain)
    }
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
