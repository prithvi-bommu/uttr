import Foundation

struct CloudPolishConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var provider: PolishProvider = .none
    var openAI: ProviderConfig = ProviderConfig(apiKey: "", model: "gpt-5.6-luna")
    var anthropic: ProviderConfig = ProviderConfig(apiKey: "", model: "claude-haiku-4-5")
    var gemini: ProviderConfig = ProviderConfig(apiKey: "", model: CloudPolishConfig.defaultGeminiModel)
    /// Cloud speech-to-text already returns punctuated text, so a second AI
    /// pass mostly adds latency (~1–1.5 s observed). When on, AI Cleanup runs
    /// only on on-device transcripts, including cloud requests that fell back.
    var skipForCloudTranscripts: Bool = true
    var timeoutSeconds: Int = 4
    /// How long dictation waits for AI Cleanup before pasting the local text.
    var polishBudgetMs: Int = CloudPolishConfig.defaultBudgetMs

    static let defaultGeminiModel = "gemini-3.5-flash-lite"

    /// A cloud model round trip is typically 0.5–2 s. The original 250 ms
    /// default was shorter than any real response, so cleanup never applied.
    static let defaultBudgetMs = 1500
    /// The original default; configs still holding it are moved to the new one.
    static let legacyDefaultBudgetMs = 250
    static let budgetRange = 50...5000

    /// Whether AI Cleanup should run on a transcript produced by `engine`.
    func applies(toTranscriptFrom engine: TranscriptionEngineID?) -> Bool {
        !(skipForCloudTranscripts && engine == .cloud)
    }
}

enum PolishProvider: String, Codable, Equatable, Sendable {
    case none
    case openAI
    case anthropic
    case gemini
}

/// Cloud speech-to-text (Uttr Pro). Unlike text polish, this sends the
/// recorded audio itself to the provider, so it is strictly opt-in.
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
    /// Whether the server tidies text transcribed with Uttr minutes. Off: it is
    /// a second AI call to wait for, and the transcript is already punctuated.
    var minutesCleanup: Bool = false

    enum CodingKeys: String, CodingKey {
        case provider, openAI, gemini, meta, streaming, timeoutSeconds, source
        // "minutesCleanup" was saved as on for everyone, never as a choice.
        case minutesCleanup = "tidyMinutesText"
    }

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

// Nested configs gain fields over time (e.g. `gemini`). A synthesized decoder
// would throw `keyNotFound` on an older config.json and reset the user's
// whole configuration, so these decode every field tolerantly.
extension CloudPolishConfig {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = CloudPolishConfig()
        provider = try container.decodeIfPresent(PolishProvider.self, forKey: .provider) ?? defaults.provider
        // "On" with no provider never ran. The Cleanup tab no longer has a
        // "None" choice, so load that as off rather than silently picking one.
        let storedEnabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        enabled = storedEnabled && provider != .none
        openAI = try container.decodeIfPresent(ProviderConfig.self, forKey: .openAI) ?? defaults.openAI
        anthropic = try container.decodeIfPresent(ProviderConfig.self, forKey: .anthropic) ?? defaults.anthropic
        gemini = try container.decodeIfPresent(ProviderConfig.self, forKey: .gemini) ?? defaults.gemini
        skipForCloudTranscripts = try container.decodeIfPresent(Bool.self, forKey: .skipForCloudTranscripts)
            ?? defaults.skipForCloudTranscripts
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        let budget = try container.decodeIfPresent(Int.self, forKey: .polishBudgetMs) ?? defaults.polishBudgetMs
        // 250 ms was the shipped default, not a choice: no cloud response
        // fits in it, so carry those configs over to the working default.
        polishBudgetMs = budget == Self.legacyDefaultBudgetMs ? Self.defaultBudgetMs : budget
    }
}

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
        minutesCleanup = try container.decodeIfPresent(Bool.self, forKey: .minutesCleanup)
            ?? defaults.minutesCleanup
    }
}
