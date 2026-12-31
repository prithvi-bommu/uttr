import Foundation

/// A cloud provider whose API key is entered once, in Settings → API Keys,
/// and shared by every feature that uses that provider.
enum APIKeyProvider: String, CaseIterable, Sendable {
    case openAI
    case anthropic
    case gemini
    case meta

    var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Gemini"
        case .meta: "Meta"
        }
    }

    /// Which Uttr features can use this provider, shown next to its key.
    var usedBy: String {
        switch self {
        case .openAI: "Cloud transcription, AI Cleanup, AI Content"
        case .anthropic: "AI Cleanup, AI Content"
        case .gemini: "Cloud transcription, AI Cleanup"
        case .meta: "Cloud transcription (Muse)"
        }
    }

    /// Where to create a key.
    var keysPageURL: URL? {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/api-keys")
        case .anthropic: URL(string: "https://console.anthropic.com/settings/keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .meta: URL(string: "https://dev.meta.ai")
        }
    }

    /// Model list used to check a key (sends only the key).
    var catalogSource: ModelCatalogSource {
        switch self {
        case .openAI: .openAIChat
        case .anthropic: .anthropic
        case .gemini: .geminiText
        case .meta: .metaTranscription
        }
    }

    var keyPath: WritableKeyPath<APIKeys, String> {
        switch self {
        case .openAI: \.openAI
        case .anthropic: \.anthropic
        case .gemini: \.gemini
        case .meta: \.meta
        }
    }
}

/// One key per provider. The single place keys are edited; `syncAPIKeys()`
/// copies them into each feature's provider config, which is what the
/// request code reads.
struct APIKeys: Codable, Equatable, Sendable {
    var openAI: String = ""
    var anthropic: String = ""
    var gemini: String = ""
    var meta: String = ""

    subscript(provider: APIKeyProvider) -> String {
        get { self[keyPath: provider.keyPath] }
        set { self[keyPath: provider.keyPath] = newValue }
    }

    func hasKey(for provider: APIKeyProvider) -> Bool {
        !self[provider].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
