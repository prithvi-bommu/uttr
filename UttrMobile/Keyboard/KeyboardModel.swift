import Foundation
import Observation

/// State behind the keyboard's view, plus what its keys do.
@MainActor
@Observable
final class KeyboardModel {
    private(set) var readiness = DictationReadiness.needsFullAccess
    var showsGlobe = false
    var showsNumbers = false
    /// The user tapped the microphone but something is missing; explain it.
    var showsHelp = false

    let dictation: DictationController

    @ObservationIgnored private let target: DictationTarget
    @ObservationIgnored private let settings: DictationSettings
    @ObservationIgnored private let loadReadiness: () -> DictationReadiness
    @ObservationIgnored let nextKeyboard: () -> Void

    static let punctuation = [".", ",", "?", "!", "'", "-", "@"]
    static let numbers = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    init(
        dictation: DictationController, target: DictationTarget, settings: DictationSettings,
        loadReadiness: @escaping () -> DictationReadiness, nextKeyboard: @escaping () -> Void
    ) {
        self.dictation = dictation
        self.target = target
        self.settings = settings
        self.loadReadiness = loadReadiness
        self.nextKeyboard = nextKeyboard
    }

    var characters: [String] { showsNumbers ? Self.numbers : Self.punctuation }

    func refresh() {
        readiness = loadReadiness()
        showsHelp = false
    }

    func type(_ text: String) {
        dictation.keyPressed()
        target.insert(text)
    }

    func delete() {
        dictation.keyPressed()
        target.deleteBackward()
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
