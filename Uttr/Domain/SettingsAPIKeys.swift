import Foundation

extension UttrSettings {
    /// Every feature provider config that uses a shared key. A custom
    /// OpenAI-compatible AI Content endpoint is not listed: it keeps its own
    /// key (often none, for local servers).
    static var sharedKeyUses: [(APIKeyProvider, WritableKeyPath<UttrSettings, String>)] { [
        (.openAI, \.cloudTranscription.openAI.apiKey),
        (.openAI, \.cloudPolish.openAI.apiKey),
        (.openAI, \.aiContent.openAI.apiKey),
        (.anthropic, \.cloudPolish.anthropic.apiKey),
        (.anthropic, \.aiContent.anthropic.apiKey),
        (.gemini, \.cloudTranscription.gemini.apiKey),
        (.gemini, \.cloudPolish.gemini.apiKey),
        (.meta, \.cloudTranscription.meta.apiKey),
    ] }

    /// Copies the shared keys into every feature that uses them.
    mutating func syncAPIKeys() {
        for (provider, path) in Self.sharedKeyUses {
            self[keyPath: path] = apiKeys[provider]
        }
    }

    /// Builds the shared store from a config written before it existed:
    /// for each provider, the first key the user had entered in any feature.
    static func migratedAPIKeys(from settings: UttrSettings) -> APIKeys {
        var keys = APIKeys()
        for provider in APIKeyProvider.allCases {
            let candidates = sharedKeyUses.filter { $0.0 == provider }.map { settings[keyPath: $0.1] }
            keys[provider] = candidates.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        }
        return keys
    }
}
