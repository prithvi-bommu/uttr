import Foundation

struct UttrSettings: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var hasCompletedOnboarding: Bool = false
    /// Screen an unfinished first-run setup was on, so it can resume after a
    /// relaunch. Cleared when setup completes.
    var onboardingStep: OnboardingStep?
    /// Setup was left with permissions never allowed (skipped). Cleared once
    /// they are all granted.
    var setupIncomplete: Bool = false
    var hotkey: HotkeyConfig = HotkeyConfig()
    var dictationTrigger: DictationTrigger = .holdToTalk
    var transcriptionEngine: TranscriptionEngineSelection = .automatic
    var whisperModel: String = "small.en"
    var cloudPolish: CloudPolishConfig = CloudPolishConfig()
    var cloudTranscription: CloudTranscriptionConfig = CloudTranscriptionConfig()
    var localPolish: LocalPolishConfig = LocalPolishConfig()
    var aiContent: AIContentConfig = AIContentConfig()
    /// Provider API keys, entered once and shared by all features.
    var apiKeys: APIKeys = APIKeys()
    var startAtLogin: Bool = false
    /// Off: Uttr is only in the menu bar.
    var showInDock: Bool = true

    static let `default` = UttrSettings()

    static let validWhisperModels = ["tiny.en", "base.en", "small.en", "medium.en"]

    enum ValidationError: LocalizedError, Equatable {
        case unsupportedSchemaVersion(Int)
        case hotkeyMissingModifier
        case hotkeyMissingKey
        case polishEnabledWithoutKey
        case polishEnabledWithoutModel
        case timeoutOutOfRange
        case budgetOutOfRange

        var errorDescription: String? {
            switch self {
            case .unsupportedSchemaVersion(let v):
                "Unsupported schema version \(v)."
            case .hotkeyMissingModifier:
                "Shortcut must include at least one modifier key."
            case .hotkeyMissingKey:
                "Shortcut must include a non-modifier key."
            case .polishEnabledWithoutKey:
                "An API key is required when text polish is enabled."
            case .polishEnabledWithoutModel:
                "A model is required when text polish is enabled."
            case .timeoutOutOfRange:
                "Timeout must be between 1 and 20 seconds."
            case .budgetOutOfRange:
                "AI Cleanup wait must be between 50 and 5000 milliseconds."
            }
        }
    }

    func validate() throws {
        if schemaVersion != 1 {
            throw ValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        // Bare Fn/Globe is a valid hold-to-talk hotkey with no modifiers
        // (ADR-008). Every other key still requires at least one modifier.
        let isBareFnHotkey = hotkey.keyCode == Hotkey.fnGlobeKeyCode && hotkey.modifiers.isEmpty
        if !isBareFnHotkey {
            if hotkey.modifiers.isEmpty {
                throw ValidationError.hotkeyMissingModifier
            }
            if hotkey.keyCode == 0 {
                throw ValidationError.hotkeyMissingKey
            }
        }
        if cloudPolish.enabled && cloudPolish.provider != .none {
            let config = activeProviderConfig
            if let config {
                if config.apiKey.trimmingCharacters(in: .whitespaces).isEmpty {
                    throw ValidationError.polishEnabledWithoutKey
                }
                if config.model.trimmingCharacters(in: .whitespaces).isEmpty {
                    throw ValidationError.polishEnabledWithoutModel
                }
            }
        }
        if cloudPolish.timeoutSeconds < 1 || cloudPolish.timeoutSeconds > 20 {
            throw ValidationError.timeoutOutOfRange
        }
        if !CloudPolishConfig.budgetRange.contains(cloudPolish.polishBudgetMs) {
            throw ValidationError.budgetOutOfRange
        }
    }

    var activeProviderConfig: ProviderConfig? {
        switch cloudPolish.provider {
        case .none: nil
        case .openAI: cloudPolish.openAI
        case .anthropic: cloudPolish.anthropic
        case .gemini: cloudPolish.gemini
        }
    }

    mutating func sanitize() {
        if !Self.validWhisperModels.contains(whisperModel) {
            whisperModel = "small.en"
        }
        cloudPolish.timeoutSeconds = max(1, min(20, cloudPolish.timeoutSeconds))
        cloudPolish.polishBudgetMs = max(
            CloudPolishConfig.budgetRange.lowerBound,
            min(CloudPolishConfig.budgetRange.upperBound, cloudPolish.polishBudgetMs))
        cloudTranscription.timeoutSeconds = max(
            CloudTranscriptionConfig.timeoutRange.lowerBound,
            min(CloudTranscriptionConfig.timeoutRange.upperBound, cloudTranscription.timeoutSeconds))
    }
}

/// How the dictation hotkeys start and stop recording.
enum DictationTrigger: String, Codable, Equatable, Sendable, CaseIterable {
    /// Record while the key is held; release to transcribe.
    case holdToTalk
    /// Press once to start recording, press again to stop and transcribe.
    case toggle
}

struct HotkeyConfig: Codable, Equatable, Sendable {
    var keyCode: UInt16 = 49
    var modifiers: [ModifierKey] = [.control, .option]
}

enum ModifierKey: String, Codable, Equatable, Sendable {
    case control
    case option
    case command
    case shift
}

enum TranscriptionEngineSelection: String, Codable, Equatable, Sendable {
    case automatic
    case systemSpeech
    case whisperKit
    /// Audio is sent to a cloud speech-to-text provider (Uttr Pro). WhisperKit
    /// stays prepared as the offline fallback.
    case cloud
}

/// "AI Content" mode: a second hold-to-talk hotkey whose transcript is sent
/// to a configurable AI backend as a prompt; the response is pasted instead
/// of the raw dictation. Off by default.
///
/// Providers are deliberately generic so that backend choice is pure runtime
/// configuration (this file lives in Application Support, never in the repo):
/// - `httpEndpoint`: any OpenAI-compatible chat-completions server — real
///   OpenAI, a local Ollama, LiteLLM, or any compatible gateway (base URL
///   is configurable).
/// - `anthropic`: the Anthropic messages API.
/// - `commandLine`: run a local executable with the prompt and paste its
///   stdout — lets any locally-installed CLI act as the backend.
struct AIContentConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    /// Default ⌥A (keyCode 0 = "a").
    var hotkey: HotkeyConfig = HotkeyConfig(keyCode: 0, modifiers: [.option])
    var provider: AIProviderKind = .openAI
    /// OpenAI, using the shared key from Settings → API Keys.
    var openAI: ProviderConfig = ProviderConfig(apiKey: "", model: "gpt-5.6-luna")
    /// Custom OpenAI-compatible server (local model, gateway) with its own key.
    var http: HTTPProviderConfig = HTTPProviderConfig()
    var anthropic: ProviderConfig = ProviderConfig(apiKey: "", model: "claude-haiku-4-5")
    var cli: CLIProviderConfig = CLIProviderConfig()
    var timeoutSeconds: Int = 30
    /// Prepended to every request so responses paste cleanly.
    var systemPrompt: String = AIContentConfig.defaultSystemPrompt

    static let defaultSystemPrompt = """
    You produce content requested by voice. Respond with ONLY the requested \
    content itself - no preamble, no explanations, no markdown fences, no \
    closing remarks. If the request is ambiguous, make reasonable assumptions.
    """
}

enum AIProviderKind: String, Codable, Equatable, Sendable, CaseIterable {
    case openAI
    case httpEndpoint
    case anthropic
    case commandLine
}

/// OpenAI-compatible chat-completions endpoint. Base URL is configurable so
/// the same code serves api.openai.com, a local server, or any gateway.
struct HTTPProviderConfig: Codable, Equatable, Sendable {
    static let openAIBaseURL = "https://api.openai.com/v1"

    var baseURL: String = "https://api.openai.com/v1"
    var apiKey: String = ""
    var model: String = "gpt-5.6-luna"
}

/// Local executable backend. The prompt is passed on stdin; stdout is the
/// response. `arguments` supports an optional "{prompt}" placeholder for
/// tools that take the prompt as an argument instead.
struct CLIProviderConfig: Codable, Equatable, Sendable {
    var executablePath: String = ""
    var arguments: [String] = []
}


// MARK: - Backward-compatible decoding

extension UttrSettings {
    /// Tolerant decoder: every field falls back to its default when the key is
    /// absent. Without this, adding any new field (e.g. `localPolish`) would
    /// make the synthesized decoder throw `keyNotFound` on configs written by
    /// older builds, and `ConfigurationStore.load()` would silently reset the
    /// user's whole configuration to defaults. Encoding stays synthesized.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.hasCompletedOnboarding = try container.decodeIfPresent(Bool.self, forKey: .hasCompletedOnboarding) ?? false
        self.setupIncomplete = try container.decodeIfPresent(Bool.self, forKey: .setupIncomplete) ?? false
        // An unknown step name (from a newer build) just restarts setup.
        self.onboardingStep = (try? container.decodeIfPresent(OnboardingStep.self, forKey: .onboardingStep)) ?? nil
        self.hotkey = try container.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? HotkeyConfig()
        self.dictationTrigger = try container.decodeIfPresent(
            DictationTrigger.self, forKey: .dictationTrigger) ?? .holdToTalk
        self.transcriptionEngine = try container.decodeIfPresent(TranscriptionEngineSelection.self, forKey: .transcriptionEngine) ?? .automatic
        self.whisperModel = try container.decodeIfPresent(String.self, forKey: .whisperModel) ?? "small.en"
        self.cloudPolish = try container.decodeIfPresent(CloudPolishConfig.self, forKey: .cloudPolish) ?? CloudPolishConfig()
        self.cloudTranscription = try container.decodeIfPresent(
            CloudTranscriptionConfig.self, forKey: .cloudTranscription) ?? CloudTranscriptionConfig()
        self.localPolish = try container.decodeIfPresent(LocalPolishConfig.self, forKey: .localPolish) ?? LocalPolishConfig()
        self.aiContent = try container.decodeIfPresent(AIContentConfig.self, forKey: .aiContent) ?? AIContentConfig()
        self.startAtLogin = try container.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? false
        self.showInDock = try container.decodeIfPresent(Bool.self, forKey: .showInDock) ?? true
        self.apiKeys = APIKeys()
        // Configs from before the shared key store take each provider's key
        // from wherever the user had entered it, so nothing is retyped.
        self.apiKeys = try container.decodeIfPresent(APIKeys.self, forKey: .apiKeys)
            ?? Self.migratedAPIKeys(from: self)
        syncAPIKeys()
    }
}

extension AIContentConfig {
    /// Tolerant decoder (new fields like `openAI` must not reset the config).
    /// Migrates the old "HTTP endpoint" pointed at api.openai.com to the
    /// dedicated OpenAI option, which uses the shared key.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AIContentConfig()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        hotkey = try container.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? defaults.hotkey
        http = try container.decodeIfPresent(HTTPProviderConfig.self, forKey: .http) ?? defaults.http
        anthropic = try container.decodeIfPresent(ProviderConfig.self, forKey: .anthropic) ?? defaults.anthropic
        cli = try container.decodeIfPresent(CLIProviderConfig.self, forKey: .cli) ?? defaults.cli
        timeoutSeconds = try container.decodeIfPresent(Int.self, forKey: .timeoutSeconds) ?? defaults.timeoutSeconds
        systemPrompt = try container.decodeIfPresent(String.self, forKey: .systemPrompt) ?? defaults.systemPrompt

        let storedOpenAI = try container.decodeIfPresent(ProviderConfig.self, forKey: .openAI)
        var provider = try container.decodeIfPresent(AIProviderKind.self, forKey: .provider) ?? defaults.provider
        var openAI = storedOpenAI ?? defaults.openAI
        let pointsAtOpenAI = http.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            == HTTPProviderConfig.openAIBaseURL
        if storedOpenAI == nil, provider == .httpEndpoint, pointsAtOpenAI {
            provider = .openAI
            openAI.model = http.model
            openAI.apiKey = http.apiKey
        }
        self.provider = provider
        self.openAI = openAI
    }
}
