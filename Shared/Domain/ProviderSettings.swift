import Foundation

/// Who tidies the transcript in the iPhone app's AI Cleanup. The Mac app
/// has no AI Cleanup.
enum PolishProvider: String, Codable, Equatable, Sendable {
    case none
    case openAI
    case anthropic
    case gemini
}

/// Cloud speech-to-text (Uttr Pro). This sends the recorded
/// audio itself to the provider, so it is strictly opt-in.
struct CloudTranscriptionConfig: Codable, Equatable, Sendable {
    var provider: CloudTranscriptionProvider = .openAI
    var openAI: ProviderConfig = ProviderConfig(apiKey: "", model: CloudTranscriptionConfig.defaultOpenAIModel)
    var gemini: ProviderConfig = ProviderConfig(apiKey: "", model: CloudTranscriptionConfig.defaultGeminiModel)
    var meta: ProviderConfig = ProviderConfig(apiKey: "", model: CloudTranscriptionConfig.defaultMetaModel)
    /// Stream audio to the provider while the user speaks (OpenAI only for
    /// now). Off for networks or policies that do not allow live streaming;
    /// Uttr then uploads the recording after the key release.
    var streaming: Bool = true
    var timeoutSeconds: Int = 15
    /// Who pays for cloud transcription.
    var source: CloudTranscriptionSource = .ownKey

    static let defaultOpenAIModel = "gpt-transcribe"
    static let defaultGeminiModel = "gemini-3.5-flash-lite"
    static let defaultMetaModel = "muse-voice-transcribe-1.0"
    static let timeoutRange = 5...60

    var activeProviderConfig: ProviderConfig {
        self[keyPath: Self.keyPath(for: provider)]
    }

    static func keyPath(for provider: CloudTranscriptionProvider) -> WritableKeyPath<Self, ProviderConfig> {
        switch provider {
        case .openAI: \.openAI
        case .gemini: \.gemini
        case .meta: \.meta
        }
    }

    static func defaultModel(for provider: CloudTranscriptionProvider) -> String {
        switch provider {
        case .openAI: defaultOpenAIModel
        case .gemini: defaultGeminiModel
        case .meta: defaultMetaModel
        }
    }
}

enum CloudTranscriptionSource: String, Codable, Equatable, Sendable, CaseIterable {
    /// The user's provider key (Uttr Pro).
    case ownKey
    /// Prepaid Uttr minutes. Needs no key and no Uttr Pro.
    case minutes
}

enum CloudTranscriptionProvider: String, Codable, Equatable, Sendable, CaseIterable {
    case openAI
    case gemini
    /// Meta Model API, Muse Voice Transcribe.
    case meta

    var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .gemini: "Gemini"
        case .meta: "Meta Muse"
        }
    }
}

struct ProviderConfig: Codable, Equatable, Sendable {
    var apiKey: String
    var model: String
}

/// Offline, rule-based transcript cleanup (no network, no API key).
/// Applied after transcription when `enabled` is true.
struct LocalPolishConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var removeFillers: Bool = true
    var collapseDuplicates: Bool = true
    var capitalizeSentences: Bool = true
}

// Nested configs gain fields over time (e.g. `meta`). A synthesized decoder
// would throw `keyNotFound` on an older config.json and reset the user's
// whole configuration, so this decodes every field tolerantly.
extension CloudTranscriptionConfig {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CloudTranscriptionConfig()
        provider = try container.decodeIfPresent(CloudTranscriptionProvider.self, forKey: .provider)
            ?? defaults.provider
        openAI = try container.decodeIfPresent(ProviderConfig.self, forKey: .openAI) ?? defaults.openAI
        gemini = try container.decodeIfPresent(ProviderConfig.self, forKey: .gemini) ?? defaults.gemini
        meta = try container.decodeIfPresent(ProviderConfig.self, forKey: .meta) ?? defaults.meta
        streaming = try container.decodeIfPresent(Bool.self, forKey: .streaming) ?? defaults.streaming
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        // A value from a newer build must not reset the whole configuration.
        source = (try? container.decodeIfPresent(CloudTranscriptionSource.self, forKey: .source))
            ?? defaults.source
    }
}
