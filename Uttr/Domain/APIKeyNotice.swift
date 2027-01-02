/// Why a saved API key would not change dictation, shown where keys are
/// entered: a working key is otherwise easy to take for cloud dictation
/// being on.
enum APIKeyNotice: Equatable {
    /// Uttr uses keys only with a plan.
    case needsPlan
    /// There is a plan and a key, but Transcription is set to something else.
    case notUsedForDictation

    init?(hasPlan: Bool, settings: UttrSettings) {
        guard hasPlan else {
            self = .needsPlan
            return
        }
        let cloud = settings.cloudTranscription
        let keys = settings.apiKeys
        let hasDictationKey = CloudTranscriptionProvider.allCases.contains {
            keys.hasKey(for: TranscriptionSettingsView.keyProvider(for: $0))
        }
        let dictatesWithKey = settings.transcriptionEngine == .cloud && cloud.source == .ownKey
            && keys.hasKey(for: TranscriptionSettingsView.keyProvider(for: cloud.provider))
        guard hasDictationKey, !dictatesWithKey else { return nil }
        self = .notUsedForDictation
    }

    /// What "Test Key" says about a key the provider accepts.
    static func keyWorks(hasPlan: Bool) -> String {
        hasPlan ? "✓ Key works." : "✓ Key works. Uttr uses it once you have Uttr Pro."
    }
}
