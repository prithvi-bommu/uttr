import Foundation
import Observation

/// State behind the keyboard's view: typing, dictation, and what is missing.
@MainActor
@Observable
final class KeyboardModel {
    private(set) var readiness = DictationReadiness.needsFullAccess
    /// The user tapped the microphone but something is missing; explain it.
    var showsHelp = false

    let dictation: DictationController
    let typing: TypingModel

    @ObservationIgnored private let settings: DictationSettings
    @ObservationIgnored private let loadReadiness: () -> DictationReadiness

    init(
        dictation: DictationController, target: DictationTarget, settings: DictationSettings,
        loadReadiness: @escaping () -> DictationReadiness, nextKeyboard: @escaping () -> Void
    ) {
        self.dictation = dictation
        self.settings = settings
        self.loadReadiness = loadReadiness
        typing = TypingModel(target: target, onType: { dictation.keyPressed() }, nextKeyboard: nextKeyboard)
    }

    func refresh() {
        readiness = loadReadiness()
        showsHelp = false
    }

    func press() { if checkReady() { dictation.press() } }

    func toggle() { if checkReady() { dictation.toggle() } }

    func retry() { if checkReady() { dictation.retry() } }

    func allow(_ provider: CloudTranscriptionProvider) {
        settings.consentedProvider = provider
        refresh()
    }

    /// Opens the explanation instead when a key, consent or access is missing.
    private func checkReady() -> Bool {
        guard !dictation.isBusy else { return true }
        readiness = loadReadiness()
        if case .ready = readiness { return true }
        showsHelp = true
        return false
    }
}
