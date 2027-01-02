/// Which cloud transcription, if any, the next dictation uses.
@MainActor
enum CloudRoute {
    /// `nil` transcribes on device.
    static func transcriber(
        config: CloudTranscriptionConfig, mode: DictationMode,
        hasPremiumAccess: Bool, minutes: MinutesModel
    ) -> CloudSpeechTranscribing? {
        switch config.source {
        case .minutes:
            // Minutes need no Uttr Pro, and do not cover AI Content.
            mode == .dictation ? minutes.makeTranscriber() : nil
        case .ownKey:
            hasPremiumAccess ? CloudTranscriberFactory.make(config: config) : nil
        }
    }

    /// Live transcription is only ever with the user's own key. Minutes send the
    /// audio while the user speaks, but it is transcribed afterwards.
    static func stream(
        config: CloudTranscriptionConfig, hasPremiumAccess: Bool
    ) -> StreamingTranscriptionSession? {
        guard config.source == .ownKey, hasPremiumAccess else { return nil }
        return StreamingTranscriberFactory.make(config: config)
    }
}
