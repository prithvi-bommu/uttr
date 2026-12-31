import Foundation

/// Choices shared by the app and keyboard through the App Group. No keys.
struct DictationSettings {
    private static let providerKey = "transcriptionProvider"
    private static let streamingKey = "liveStreaming"
    private static let consentKey = "consentedProvider"
    private static let finishOnPauseKey = "finishOnPause"
    private static let cleanupKey = "cleanupProvider"
    private static let setupStepKey = "setupStep"
    private static let setupDoneKey = "setupDone"
    private static let keyboardSeenKey = "keyboardSeenAt"
    private static let dictatedKey = "dictatedAt"

    let defaults: UserDefaults

    init(defaults: UserDefaults? = UserDefaults(suiteName: KeychainStore.appGroup)) {
        self.defaults = defaults ?? .standard
    }

    /// The user's pick when both OpenAI and Meta have keys.
    var preferredProvider: CloudTranscriptionProvider {
        get { defaults.string(forKey: Self.providerKey).flatMap(CloudTranscriptionProvider.init) ?? .openAI }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.providerKey) }
    }

    /// Send audio to OpenAI while the user speaks. On by default.
    var liveStreaming: Bool {
        get { defaults.object(forKey: Self.streamingKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.streamingKey) }
    }

    /// The provider the user agreed to send recordings to. Another one asks again.
    var consentedProvider: CloudTranscriptionProvider? {
        get { defaults.string(forKey: Self.consentKey).flatMap(CloudTranscriptionProvider.init) }
        nonmutating set { defaults.set(newValue?.rawValue, forKey: Self.consentKey) }
    }

    /// Finish by itself shortly after the user stops talking. Off by default.
    var finishOnPause: Bool {
        get { defaults.bool(forKey: Self.finishOnPauseKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.finishOnPauseKey) }
    }

    /// Who tidies the text. Picking one is also the consent to send text there,
    /// so another provider is never used in its place. `.none` is off.
    var cleanupProvider: PolishProvider {
        get { defaults.string(forKey: Self.cleanupKey).flatMap(PolishProvider.init) ?? .none }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.cleanupKey) }
    }

    /// Where setup was left, so a trip to Settings does not start it over.
    var setupStep: String? {
        get { defaults.string(forKey: Self.setupStepKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.setupStepKey) }
    }

    var setupDone: Bool {
        get { defaults.bool(forKey: Self.setupDoneKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.setupDoneKey) }
    }

    /// When the keyboard last opened with Full Access. The app cannot see the
    /// switches in Settings, so the keyboard leaves this note. Only the time.
    var keyboardSeenAt: Date? {
        get { defaults.object(forKey: Self.keyboardSeenKey) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Self.keyboardSeenKey) }
    }

    /// When the keyboard last inserted a dictation. Only the time, not the text.
    var dictatedAt: Date? {
        get { defaults.object(forKey: Self.dictatedKey) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Self.dictatedKey) }
    }
}
