import AVFoundation
import Foundation
import Observation

enum SetupStep: String, CaseIterable {
    case welcome, key, microphone, keyboard, tryIt

    /// 1 to 4; the welcome screen is not counted.
    var number: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    static let count = allCases.count - 1
}

enum MicrophoneAccess {
    case notAsked, allowed, denied

    static var current: MicrophoneAccess {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }
}

/// How far the key on screen has got.
enum KeyCheck: Equatable {
    case empty, checking, saved, rejected
    /// The provider could not be asked, so the key may still be fine.
    case unchecked(String)
}

/// Something that stops dictation, shown on the home screen with a way to fix it.
enum SetupIssue: Hashable {
    case key
    case consent(CloudTranscriptionProvider)
    case keychain(String)
    case microphone
    case keyboardNotSeen
    case notTried
}

/// Which screen to show, and what is still missing.
@MainActor
@Observable
final class SetupModel {
    enum Screen: Equatable {
        case setup(SetupStep)
        case home
    }

    private(set) var screen = Screen.home
    private(set) var readiness = DictationReadiness.needsKey(hasAnthropicKey: false)
    private(set) var microphone = MicrophoneAccess.notAsked
    private(set) var keyCheck = KeyCheck.empty
    private(set) var provider = CloudTranscriptionProvider.openAI
    /// Opened from home to fix or practice one thing, so it returns there.
    private(set) var isVisiting = false
    /// During "Try it": the Uttr keyboard is up, and a dictation has arrived.
    private(set) var keyboardIsUp = false
    private(set) var didDictate = false
    private var keyboardSeen = false
    private var hasDictated = false

    @ObservationIgnored let store: KeychainStore
    @ObservationIgnored let settings: DictationSettings
    @ObservationIgnored private let checkKey: (APIKeyProvider, String) async throws -> Void
    @ObservationIgnored private let microphoneAccess: () -> MicrophoneAccess
    @ObservationIgnored private let askForMicrophone: () async -> Void
    @ObservationIgnored private var trialBegan = Date.distantFuture
    @ObservationIgnored private var unsavedKey = ""
    @ObservationIgnored private var checking: Task<Void, Never>?

    init(
        store: KeychainStore = KeychainStore(), settings: DictationSettings = DictationSettings(),
        checkKey: @escaping (APIKeyProvider, String) async throws -> Void = {
            _ = try await ModelCatalog().fetch($0.catalogSource, apiKey: $1)
        },
        microphoneAccess: @escaping () -> MicrophoneAccess = { .current },
        askForMicrophone: @escaping () async -> Void = { _ = await AVAudioApplication.requestRecordPermission() }
    ) {
        self.store = store
        self.settings = settings
        self.checkKey = checkKey
        self.microphoneAccess = microphoneAccess
        self.askForMicrophone = askForMicrophone
        refresh()
        provider = settings.preferredProvider
        if case .ready(let current) = readiness { provider = current }
        loadKey()
        if let step = firstStep() { show(step) }
    }

    /// Everything dictation needs, in the order to fix it. Empty means ready.
    var issues: [SetupIssue] {
        var issues: [SetupIssue] = []
        switch readiness {
        case .needsKey: issues.append(.key)
        case .needsConsent(let provider): issues.append(.consent(provider))
        case .keychainFailed(let detail): issues.append(.keychain(detail))
        case .ready, .needsFullAccess: break
        }
        if microphone != .allowed { issues.append(.microphone) }
        if !hasDictated { issues.append(keyboardSeen ? .notTried : .keyboardNotSeen) }
        return issues
    }

    /// Reads again what can change outside the app, or in its settings.
    func refresh() {
        readiness = DictationSetup.load(
            hasFullAccess: true, settings: settings, loadKeys: store.allKeys
        ).readiness
        microphone = microphoneAccess()
        keyboardSeen = settings.keyboardSeenAt != nil
        hasDictated = settings.dictatedAt != nil
    }

    // MARK: - Moving between screens

    /// nil goes home.
    private func firstStep() -> SetupStep? {
        if settings.setupDone { return nil }
        let saved = settings.setupStep.flatMap(SetupStep.init)
        // Set up before there was a walkthrough.
        if saved == nil, case .ready = readiness {
            settings.setupDone = true
            return nil
        }
        return resume(at: saved ?? .welcome)
    }

    /// Where setup was left, or earlier if something before it is now missing.
    private func resume(at step: SetupStep) -> SetupStep {
        if step.number > SetupStep.key.number {
            guard case .ready = readiness else { return .key }
        }
        if step.number > SetupStep.microphone.number, microphone != .allowed { return .microphone }
        return step
    }

    private func show(_ step: SetupStep) {
        if !isVisiting { settings.setupStep = step.rawValue }
        if step == .key { loadKey() }
        if step == .tryIt {
            trialBegan = Date()
            keyboardIsUp = false
            didDictate = false
        }
        screen = .setup(step)
    }

    func next() {
        guard case .setup(let step) = screen else { return }
        refresh()
        // Turning the keyboard on is only proven by trying it.
        if isVisiting, step != .keyboard { return goHome() }
        guard let following = SetupStep.allCases.dropFirst(step.number + 1).first else { return goHome() }
        show(following)
    }

    func back() {
        guard case .setup(let step) = screen else { return }
        checking?.cancel()
        if isVisiting || step == .welcome { return goHome() }
        show(SetupStep.allCases[step.number - 1])
    }

    /// Also "Finish later": home lists what is left.
    func goHome() {
        settings.setupDone = true
        isVisiting = false
        refresh()
        screen = .home
    }

    func visit(_ step: SetupStep) {
        isVisiting = true
        show(step)
    }

    func startOver() {
        isVisiting = false
        settings.setupDone = false
        show(.welcome)
    }

    // MARK: - Key

    func choose(_ provider: CloudTranscriptionProvider) {
        checking?.cancel()
        self.provider = provider
        loadKey()
    }

    private func loadKey() {
        unsavedKey = ""
        do {
            keyCheck = try store.key(for: provider.keyProvider).isEmpty ? .empty : .saved
        } catch {
            keyCheck = .unchecked(error.localizedDescription)
        }
    }

    /// Asks the provider about the key first, and saves it only if it works.
    func submit(_ key: String) {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        checking?.cancel()
        unsavedKey = key
        keyCheck = .checking
        checking = Task { [provider, checkKey] in
            do {
                try await checkKey(provider.keyProvider, key)
                guard !Task.isCancelled else { return }
                saveKey()
            } catch {
                guard !Task.isCancelled else { return }
                // Only 401 means a bad key. A restricted key can be refused
                // the model list (403) and still transcribe.
                let isRejected = error as? ModelCatalog.FetchError == .requestFailed(status: 401)
                keyCheck = isRejected ? .rejected : .unchecked(Self.explain(error))
            }
        }
    }

    private static func explain(_ error: Error) -> String {
        guard error is ModelCatalog.FetchError else {
            return "Uttr couldn\u{2019}t check this key. \(error.localizedDescription)"
        }
        // These start with a cross, for the one-line status in Settings.
        return String(error.localizedDescription.trimmingPrefix("\u{2717} "))
    }

    var canSaveUnchecked: Bool { !unsavedKey.isEmpty }

    /// Also "Save without checking".
    func saveKey() {
        guard !unsavedKey.isEmpty else { return }
        do {
            try store.setKey(unsavedKey, for: provider.keyProvider)
            unsavedKey = ""
            keyCheck = .saved
        } catch {
            keyCheck = .unchecked(error.localizedDescription)
        }
    }

    func replaceKey() {
        unsavedKey = ""
        keyCheck = .empty
    }

    /// The user agreed to send recordings to the provider on screen.
    func agree() {
        settings.preferredProvider = provider
        settings.consentedProvider = provider
        next()
    }

    // MARK: - Microphone and keyboard

    func requestMicrophone() async {
        await askForMicrophone()
        refresh()
        if microphone == .allowed, screen == .setup(.microphone) { next() }
    }

    /// Looks for the keyboard's notes. It runs in another process, so the app
    /// has to look.
    func checkTrial() {
        keyboardIsUp = (settings.keyboardSeenAt ?? .distantPast) >= trialBegan
        didDictate = (settings.dictatedAt ?? .distantPast) >= trialBegan
    }
}

extension CloudTranscriptionProvider {
    var keyProvider: APIKeyProvider {
        switch self {
        case .openAI: .openAI
        case .gemini: .gemini
        case .meta: .meta
        }
    }
}
