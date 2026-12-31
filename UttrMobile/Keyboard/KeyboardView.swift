import SwiftUI

/// A bar with the microphone above QWERTY keys. While dictating, the keys make
/// way for the words heard so far and the wave.
struct KeyboardView: View {
    let model: KeyboardModel
    let onHeight: (CGFloat) -> Void

    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// Goes back to false by itself when iOS takes the touch away.
    @GestureState private var isTouching = false
    @State private var isPressed = false

    private var dictation: DictationController { model.dictation }

    // Close to the iPhone's own keyboard, upright and sideways.
    private var isShort: Bool { verticalSizeClass == .compact }
    private var barHeight: CGFloat {
        if message == nil { isShort ? 44 : 50 } else { isShort ? 58 : 98 }
    }
    /// iOS takes a new height only when the keyboard opens or turns, so messages
    /// must not change it: the keys get shorter instead.
    private var height: CGFloat { isShort ? 202 : 272 }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if let message { message } else { bar }
            }
            .frame(height: barHeight)
            .padding(.horizontal, 8)
            Group {
                if dictation.isBusy { listening } else { KeysView(typing: model.typing) }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(.vertical, 3)
        .onChange(of: height, initial: true) { onHeight($1) }
        // Watched here because a message can take the button's place mid-press.
        .onChange(of: isTouching) { if !isTouching { endPress() } }
    }

    // MARK: - Bar

    private var bar: some View {
        HStack(spacing: 10) {
            if dictation.isBusy {
                Button("Cancel dictation", systemImage: "xmark") { dictation.cancel() }
                    .labelStyle(.iconOnly)
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .background(KeyboardColors.key, in: .circle)
            } else {
                if dictation.undoText != nil {
                    PanelButton("Undo") { dictation.undo() }
                }
                if let remark {
                    Text(remark)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            Spacer(minLength: 0)
            mainButton
        }
    }

    /// Only what needs saying: the last dictation's remark, or what is missing.
    private var remark: String? {
        if let notice = dictation.notice { return notice }
        if case .ready = model.readiness { return nil }
        return model.readiness.title
    }

    /// Stays the same view when the keys give way to the wave, so holding it
    /// keeps working.
    private var mainButton: some View {
        let isListening = dictation.phase == .listening
        return ZStack {
            if isListening {
                Image(systemName: "checkmark").font(.title3.weight(.semibold)).foregroundStyle(.white)
            } else {
                UttrLogo(color: Color(.systemBackground), grille: .primary).frame(width: 35)
            }
        }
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

    /// Finger down starts at once; letting go after a hold finishes. A quick
    /// tap can arrive as down and up together, so each acts on its own instead
    /// of waiting for a change in state, which would never be seen.
    private var holdOrTap: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { _ in
                guard !isPressed else { return }
                isPressed = true
                model.press()
            }
            .onEnded { _ in endPress() }
    }

    private func endPress() {
        guard isPressed else { return }
        isPressed = false
        dictation.release()
    }

    // MARK: - Listening

    private var listening: some View {
        VStack(spacing: 0) {
            // Room above for old letters, which burst up and to the side.
            HeardWordsView(heard: dictation.heard)
                .frame(height: 30)
                .padding(.top, 12)
                .accessibilityHidden(dictation.heard.isBlank)
                .zIndex(1)
            Spacer(minLength: 0)
            KeyboardWaveView(
                phase: dictation.phase, level: dictation.level, transcribingSince: dictation.transcribingSince
            )
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .onTapGesture { if dictation.phase == .listening { model.toggle() } }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(status)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 16)
    }

    private var status: String {
        switch dictation.phase {
        case .starting: "Starting\u{2026}"
        case .transcribing: dictation.isCleaningUp ? "Cleaning up\u{2026}" : "Transcribing\u{2026}"
        default: dictation.pauseProgress > 0 ? "Finishing. Keep talking to continue." : "Listening"
        }
    }

    // MARK: - Messages

    /// Takes the bar's place, and the keys below still work.
    private var message: MessagePanel? {
        if model.showsHelp {
            if case .needsConsent(let provider) = model.readiness {
                return MessagePanel(
                    title: model.readiness.title, message: model.readiness.message ?? "",
                    dismiss: ("Not now", { model.showsHelp = false }), action: ("Allow", { model.allow(provider) }))
            }
            return MessagePanel(
                title: model.readiness.title, message: model.readiness.message ?? "",
                dismiss: ("Close", { model.showsHelp = false }))
        }
        switch dictation.phase {
        case .problem(let problem):
            return MessagePanel(
                title: problem.title, message: problem.message,
                dismiss: (problem.hasRecording ? "Discard" : "Close", { dictation.dismiss() }),
                action: problem.hasRecording ? ("Try again", { model.retry() }) : nil)
        case .readyToInsert(let text):
            return MessagePanel(
                title: "Your text is ready", message: text,
                dismiss: ("Discard", { dictation.dismiss() }), action: ("Insert", { dictation.insertReadyText() }))
        default:
            return nil
        }
    }
}

/// A title, a few lines and its buttons.
private struct MessagePanel: View {
    let title: String
    let message: String
    let dismiss: (String, () -> Void)
    var action: (String, () -> Void)?

    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        // Sideways there is little height but plenty of width.
        let isWide = verticalSizeClass == .compact
        let layout = isWide
            ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
        layout {
            VStack(alignment: .leading, spacing: isWide ? 1 : 3) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
            }
            Spacer(minLength: 0)
            HStack {
                if !isWide { Spacer() }
                PanelButton(dismiss.0, action: dismiss.1)
                if let action { PanelButton(action.0, isMain: true, action: action.1) }
            }
            .fixedSize(horizontal: isWide, vertical: false)
        }
        .padding(.vertical, isWide ? 1 : 4)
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
