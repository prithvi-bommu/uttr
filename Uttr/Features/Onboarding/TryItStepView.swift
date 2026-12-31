import SwiftUI

/// What the "Try it now" screen tells the user. Pure, so each case is testable.
enum TryItStatus: Equatable {
    case ready
    case preparingModel
    case modelFailed(String)
    case busy(String)
    case failed(DictationFailure)
    case succeeded

    static func current(
        text: String, transcript: String?, state: DictationState,
        failure: DictationFailure?, model: ModelPreparationState
    ) -> TryItStatus {
        if !state.isIdle { return .busy(state.statusText) }
        if let failure { return .failed(failure) }
        // Only text the pipeline produced counts, not anything typed by hand.
        if let transcript = transcript?.trimmingCharacters(in: .whitespacesAndNewlines),
           !transcript.isEmpty, text.contains(transcript) {
            return .succeeded
        }
        switch model {
        case .preparing: return .preparingModel
        case .failed(let reason): return .modelFailed(reason)
        case .notPrepared, .ready: return .ready
        }
    }

    var message: String {
        switch self {
        case .ready: "Waiting for your words…"
        case .preparingModel:
            "The speech model is still getting ready. The first time can take a few minutes."
        case .modelFailed(let reason): "The speech model could not be loaded: \(reason)"
        case .busy(let status): status
        case .failed(let failure): failure.message
        case .succeeded: "It works! Your words arrived."
        }
    }
}

/// Lets the user dictate into a focused text box. The words arrive through the
/// normal dictation pipeline, which pastes into whatever has focus.
struct TryItStepView: View {
    let settings: UttrSettings
    let appState: AppState
    let coordinator: TranscriptionCoordinator
    let missing: [SetupPermission]
    let onFix: (SetupPermission) -> Void

    @State private var text = ""
    @FocusState private var textFocused: Bool

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "waveform")
                .font(.system(size: 48))
                .foregroundStyle(.blue)

            Text("Try It Now")
                .font(.title2)
                .fontWeight(.bold)

            if missing.isEmpty {
                tryBox
            } else {
                Text("Dictation can't work yet. Allow these first:")
                    .foregroundStyle(.secondary)
                MissingPermissionList(missing: missing, onFix: onFix)
            }
        }
        .onAppear { clearStaleBlock() }
        .onChange(of: missing) { clearStaleBlock() }
        .onChange(of: appState.dictationState.isRecording) { textFocused = true }
    }

    @ViewBuilder
    private var tryBox: some View {
        Text(instruction)
            .multilineTextAlignment(.center)

        TextEditor(text: $text)
            .font(.body)
            .frame(height: 120)
            .padding(6)
            .background(.background)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.quaternary))
            .focused($textFocused)
            .accessibilityLabel("Dictation test box")
            .onAppear {
                // Focus only sticks once the editor is in the window.
                DispatchQueue.main.async { textFocused = true }
            }

        Text(status.message)
            .multilineTextAlignment(.center)
            .foregroundStyle(status == .succeeded ? .green : .secondary)

        Text("Nothing happens when you press the shortcut? Quit and reopen Uttr; setup returns here. "
             + "You can also skip this with Continue.")
            .font(.caption)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
    }

    private var instruction: String {
        switch settings.dictationTrigger {
        case .holdToTalk:
            "Hold \(settings.hotkeyDisplay), say a sentence, then let go."
        case .toggle:
            "Press \(settings.hotkeyDisplay), say a sentence, then press it again."
        }
    }

    private var status: TryItStatus {
        .current(
            text: text, transcript: appState.lastTranscript, state: appState.dictationState,
            failure: appState.lastFailure, model: coordinator.preparationState)
    }

    /// A shortcut press while a permission was missing leaves the app
    /// "blocked"; clear that once everything is granted.
    private func clearStaleBlock() {
        if missing.isEmpty, case .blocked = appState.dictationState {
            appState.handle(.permissionResolved)
        }
    }
}
