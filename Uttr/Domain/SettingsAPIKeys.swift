import Foundation

extension UttrSettings {
    /// Every feature provider config that uses a shared key. A custom
    /// OpenAI-compatible AI Content endpoint is not listed: it keeps its own
    /// key (often none, for local servers).
    static var sharedKeyUses: [(APIKeyProvider, WritableKeyPath<UttrSettings, String>)] { [
        (.openAI, \.cloudTranscription.openAI.apiKey),
        (.openAI, \.aiContent.openAI.apiKey),
        (.anthropic, \.aiContent.anthropic.apiKey),
        (.gemini, \.cloudTranscription.gemini.apiKey),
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
    /// A key entered only for AI Cleanup, which the app no longer has, counts
    /// too: the other features can use it.
    static func migratedAPIKeys(from settings: UttrSettings, removedCleanup: RemovedCleanupKeys) -> APIKeys {
        var keys = APIKeys()
        for provider in APIKeyProvider.allCases {
            let candidates = sharedKeyUses.filter { $0.0 == provider }.map { settings[keyPath: $0.1] }
                + [removedCleanup.keys[provider] ?? ""]
            keys[provider] = candidates.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? ""
        }
        return keys
    }
}

/// The API keys in an old config's `cloudPolish`, the settings of the removed
/// AI Cleanup. Anything unreadable there is ignored.
struct RemovedCleanupKeys {
    private(set) var keys: [APIKeyProvider: String] = [:]

    private enum RootKey: String, CodingKey { case cloudPolish }
    private enum ProviderKey: String, CodingKey { case openAI, anthropic, gemini }

    init(from decoder: Decoder) {
        guard let cleanup = try? decoder.container(keyedBy: RootKey.self)
            .nestedContainer(keyedBy: ProviderKey.self, forKey: .cloudPolish) else { return }
        let providers: [(APIKeyProvider, ProviderKey)] = [
            (.openAI, .openAI), (.anthropic, .anthropic), (.gemini, .gemini),
        ]
        for (provider, key) in providers {
            keys[provider] = (try? cleanup.decode(ProviderConfig.self, forKey: key))?.apiKey
        }
    }
}
