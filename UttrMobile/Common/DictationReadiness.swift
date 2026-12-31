import Foundation

/// Whether the keyboard can dictate, and what to tell the user when it cannot.
enum DictationReadiness: Equatable {
    case needsFullAccess
    case needsKey(hasAnthropicKey: Bool)
    case needsConsent(CloudTranscriptionProvider)
    case keychainFailed(String)
    case ready(CloudTranscriptionProvider)

    var title: String {
        switch self {
        case .needsFullAccess: "Turn on Full Access to dictate"
        case .needsKey(hasAnthropicKey: true): "One more key to start dictating"
        case .needsKey(hasAnthropicKey: false): "Add an API key to dictate"
        case .needsConsent(let provider): "Send recordings to \(provider.displayName)?"
        case .keychainFailed: "Uttr can\u{2019}t read your API keys"
        case .ready(let provider): "Ready to dictate with \(provider.displayName)"
        }
    }

    var message: String? {
        switch self {
        case .needsFullAccess:
            "In Settings, tap General > Keyboard > Keyboards > Uttr, then turn on Allow Full Access. "
                + "The keys below work without it."
        case .needsKey(hasAnthropicKey: true):
            "Your Anthropic key can clean up text, but Anthropic can\u{2019}t turn speech into text. "
                + "Add an OpenAI or Meta key in the Uttr app."
        case .needsKey(hasAnthropicKey: false):
            "Add your OpenAI or Meta key in the Uttr app."
        case .needsConsent(let provider):
            "When you dictate, Uttr sends your recording to \(provider.displayName) with your API key. "
                + "Their terms and privacy policy apply."
        case .keychainFailed(let detail):
            detail
        case .ready:
            nil
        }
    }
}

/// Everything one dictation needs, read fresh each time so a key or setting
/// changed in the app applies at once and keys are not held in memory.
struct DictationSetup {
    let readiness: DictationReadiness
    /// Set only when ready.
    var config: CloudTranscriptionConfig?
    /// Set only when AI Cleanup is on.
    var cleanup: TextCleanup?
    var finishOnPause = false

    static func load(
        hasFullAccess: Bool, settings: DictationSettings, loadKeys: () throws -> APIKeys
    ) -> DictationSetup {
        // Without Full Access the keyboard cannot read the shared Keychain.
        guard hasFullAccess else { return DictationSetup(readiness: .needsFullAccess) }
        let keys: APIKeys
        do {
            keys = try loadKeys()
        } catch {
            return DictationSetup(readiness: .keychainFailed(error.localizedDescription))
        }
        let available = [CloudTranscriptionProvider.openAI, .meta].filter { provider in
            keys.hasKey(for: provider == .meta ? .meta : .openAI)
        }
        guard let first = available.first else {
            return DictationSetup(readiness: .needsKey(hasAnthropicKey: keys.hasKey(for: .anthropic)))
        }
        let provider = available.contains(settings.preferredProvider) ? settings.preferredProvider : first
        guard settings.consentedProvider == provider else {
            return DictationSetup(readiness: .needsConsent(provider))
        }
        var config = CloudTranscriptionConfig()
        config.provider = provider
        config.openAI.apiKey = keys.openAI
        config.meta.apiKey = keys.meta
        config.streaming = settings.liveStreaming
        // Time without any data moving, so a long upload is not cut off.
        config.timeoutSeconds = 60
        return DictationSetup(
            readiness: .ready(provider), config: config,
            cleanup: TextCleanup(provider: settings.cleanupProvider, keys: keys),
            finishOnPause: settings.finishOnPause)
    }
}
