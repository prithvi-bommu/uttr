import Foundation

/// Choices shared by the app and keyboard through the App Group. No keys.
struct DictationSettings {
    private static let providerKey = "transcriptionProvider"
    private static let streamingKey = "liveStreaming"
    private static let consentKey = "consentedProvider"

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
}
