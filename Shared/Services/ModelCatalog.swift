import Foundation

/// Which provider API (and which kind of model) a model picker lists.
enum ModelCatalogSource: Equatable, Sendable {
    case openAIChat
    case anthropic
    case geminiText
    case openAITranscription
    case geminiTranscription
    case metaTranscription

    static func forPolish(_ provider: PolishProvider) -> ModelCatalogSource? {
        switch provider {
        case .none: nil
        case .openAI: .openAIChat
        case .anthropic: .anthropic
        case .gemini: .geminiText
        }
    }

    static func forTranscription(_ provider: CloudTranscriptionProvider) -> ModelCatalogSource {
        switch provider {
        case .openAI: .openAITranscription
        case .gemini: .geminiTranscription
        case .meta: .metaTranscription
        }
    }
}

/// Model choices for the Settings pickers: a few known-good suggestions that
/// work without a key, plus the provider's live list fetched with the user's
/// key (sends only the key; never transcript text or audio).
struct ModelCatalog: Sendable {
    var http: HTTPRequesting = URLSessionHTTPRequester()

    enum FetchError: LocalizedError, Equatable {
        case requestFailed(status: Int)
        case invalidResponse

        var errorDescription: String? {
            switch self {
            case .requestFailed(let status):
                PolishKeyTester.result(forStatus: status).displayText
            case .invalidResponse:
                "✗ The provider returned an unexpected model list."
            }
        }
    }

    /// Shown before (or without) a successful fetch. The first entry is the default.
    static func suggestions(for source: ModelCatalogSource) -> [String] {
        switch source {
        case .openAIChat: ["gpt-5.6-luna"]
        case .anthropic: ["claude-haiku-4-5", "claude-haiku-5-5", "claude-sonnet-5-5"]
        case .geminiText: [CloudPolishConfig.defaultGeminiModel, "gemini-3.8-flash", "gemini-4-hydrogen"]
        case .openAITranscription: [CloudTranscriptionConfig.defaultOpenAIModel]
        case .geminiTranscription: [CloudTranscriptionConfig.defaultGeminiModel, "gemini-3.8-flash"]
        case .metaTranscription: [CloudTranscriptionConfig.defaultMetaModel]
        }
    }

    func fetch(_ source: ModelCatalogSource, apiKey: String, timeout: TimeInterval = 10) async throws -> [String] {
        let request = try Self.request(for: source, apiKey: apiKey, timeout: timeout)
        let (data, status) = try await http.send(request)
        guard (200...299).contains(status) else { throw FetchError.requestFailed(status: status) }
        guard let ids = Self.modelIDs(from: data, source: source) else { throw FetchError.invalidResponse }
        return Self.filter(ids, for: source).sorted()
    }

    static func request(for source: ModelCatalogSource, apiKey: String, timeout: TimeInterval) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let urlString: String
        var headers: [String: String]
        switch source {
        case .openAIChat, .openAITranscription:
            urlString = "https://api.openai.com/v1/models"
            headers = ["Authorization": "Bearer \(key)"]
        case .anthropic:
            urlString = "https://api.anthropic.com/v1/models?limit=100"
            headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        case .geminiText, .geminiTranscription:
            urlString = "\(GeminiAPI.baseURL)?pageSize=1000"
            headers = ["x-goog-api-key": key]
        case .metaTranscription:
            urlString = "https://api.meta.ai/v1/models"
            headers = ["Authorization": "Bearer \(key)"]
        }
        guard let url = URL(string: urlString) else { throw FetchError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }
        return request
    }

    /// OpenAI, Anthropic and Meta: `{"data": [{"id": …}]}`.
    /// Gemini: `{"models": [{"name": "models/…", "supportedGenerationMethods": […]}]}`,
    /// keeping only models that support `generateContent`.
    static func modelIDs(from data: Data, source: ModelCatalogSource) -> [String]? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        if let models = json["models"] as? [[String: Any]] {
            return models.compactMap { model in
                if let methods = model["supportedGenerationMethods"] as? [String],
                   !methods.contains("generateContent") {
                    return nil
                }
                let name = (model["name"] as? String) ?? (model["id"] as? String)
                return name.map { $0.hasPrefix("models/") ? String($0.dropFirst("models/".count)) : $0 }
            }
        }
        if let entries = json["data"] as? [[String: Any]] {
            return entries.compactMap { $0["id"] as? String }
        }
        return nil
    }

    /// Keeps only models that can do the job, so e.g. the AI Cleanup picker
    /// does not offer image or embedding models.
    static func filter(_ ids: [String], for source: ModelCatalogSource) -> [String] {
        switch source {
        case .openAIChat:
            let excluded = ["transcribe", "tts", "audio", "realtime", "image", "embedding",
                            "whisper", "dall-e", "moderation", "search", "sora", "instruct"]
            return ids.filter { id in
                (id.hasPrefix("gpt-") || id.hasPrefix("o")) && !excluded.contains { id.contains($0) }
            }
        case .openAITranscription:
            return ids.filter { $0.contains("transcribe") || $0.hasPrefix("whisper") }
        case .anthropic:
            return ids.filter { $0.hasPrefix("claude-") }
        case .geminiText, .geminiTranscription:
            let excluded = ["embedding", "image", "tts", "live", "aqa"]
            return ids.filter { id in id.hasPrefix("gemini-") && !excluded.contains { id.contains($0) } }
        case .metaTranscription:
            return ids.filter { $0.contains("transcribe") }
        }
    }

    /// Picker entries: suggestions first, then fetched models, then the
    /// current value if it is neither (so a custom model stays selectable).
    static func options(suggestions: [String], fetched: [String], current: String) -> [String] {
        var seen = Set<String>()
        let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return (suggestions + fetched + (trimmed.isEmpty ? [] : [trimmed])).filter { seen.insert($0).inserted }
    }
}
