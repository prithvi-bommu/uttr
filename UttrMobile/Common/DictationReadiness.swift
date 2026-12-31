import Foundation

/// Whether the keyboard can dictate, and what to tell the user when it cannot.
enum DictationReadiness: Equatable {
    case needsFullAccess
    case needsKey(hasAnthropicKey: Bool)
    case keychainFailed(String)
    case ready(CloudTranscriptionProvider)

    static func evaluate(hasFullAccess: Bool, loadKeys: () throws -> APIKeys) -> DictationReadiness {
        // Without Full Access the keyboard cannot read the shared Keychain.
        guard hasFullAccess else { return .needsFullAccess }
        do {
            return evaluate(keys: try loadKeys())
        } catch {
            return .keychainFailed(error.localizedDescription)
        }
    }

    static func evaluate(keys: APIKeys) -> DictationReadiness {
        if keys.hasKey(for: .openAI) { return .ready(.openAI) }
        if keys.hasKey(for: .meta) { return .ready(.meta) }
        return .needsKey(hasAnthropicKey: keys.hasKey(for: .anthropic))
    }

    var title: String {
        switch self {
        case .needsFullAccess: "Turn on Full Access to dictate"
        case .needsKey(hasAnthropicKey: true): "One more key to start dictating"
        case .needsKey(hasAnthropicKey: false): "Add an API key to dictate"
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
        case .keychainFailed(let detail):
            detail
        case .ready:
            nil
        }
    }
}
