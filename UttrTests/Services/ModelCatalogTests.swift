import Foundation
import Testing
@testable import Uttr

@Suite("ModelCatalog")
struct ModelCatalogTests {
    @Test("each source lists models from the right endpoint with the right auth")
    func requests() throws {
        let openAI = try ModelCatalog.request(for: .openAIChat, apiKey: " sk ", timeout: 5)
        #expect(openAI.url?.absoluteString == "https://api.openai.com/v1/models")
        #expect(openAI.value(forHTTPHeaderField: "Authorization") == "Bearer sk")

        let anthropic = try ModelCatalog.request(for: .anthropic, apiKey: "ak", timeout: 5)
        #expect(anthropic.url?.absoluteString == "https://api.anthropic.com/v1/models?limit=100")
        #expect(anthropic.value(forHTTPHeaderField: "x-api-key") == "ak")
        #expect(anthropic.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")

        let gemini = try ModelCatalog.request(for: .geminiTranscription, apiKey: "gk", timeout: 5)
        #expect(gemini.url?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1000")
        #expect(gemini.value(forHTTPHeaderField: "x-goog-api-key") == "gk")

        let meta = try ModelCatalog.request(for: .metaTranscription, apiKey: "mk", timeout: 5)
        #expect(meta.url?.absoluteString == "https://api.meta.ai/v1/models")
        #expect(meta.value(forHTTPHeaderField: "Authorization") == "Bearer mk")
    }

    @Test("parses data[].id lists")
    func parsesDataList() {
        let data = Data(#"{"data": [{"id": "gpt-5.6-luna"}, {"id": "whisper-1"}]}"#.utf8)
        #expect(ModelCatalog.modelIDs(from: data, source: .openAIChat) == ["gpt-5.6-luna", "whisper-1"])
    }

    @Test("parses Gemini models, keeping only generateContent ones and dropping the prefix")
    func parsesGemini() {
        let data = Data("""
        {"models": [
          {"name": "models/gemini-3.8-flash", "supportedGenerationMethods": ["generateContent", "countTokens"]},
          {"name": "models/text-embedding-9", "supportedGenerationMethods": ["embedContent"]}
        ]}
        """.utf8)
        #expect(ModelCatalog.modelIDs(from: data, source: .geminiText) == ["gemini-3.8-flash"])
    }

    @Test("unexpected JSON is reported as nil")
    func badJSON() {
        #expect(ModelCatalog.modelIDs(from: Data("[]".utf8), source: .anthropic) == nil)
    }

    @Test("filters keep only models that fit the job")
    func filters() {
        let openAI = ["gpt-5.6-luna", "gpt-transcribe", "gpt-image-2", "text-embedding-3-large",
                      "o4-mini", "omni-moderation-latest", "tts-2", "whisper-1"]
        #expect(ModelCatalog.filter(openAI, for: .openAIChat) == ["gpt-5.6-luna", "o4-mini"])
        #expect(ModelCatalog.filter(openAI, for: .openAITranscription) == ["gpt-transcribe", "whisper-1"])

        let gemini = ["gemini-3.8-flash", "gemini-embedding-2", "gemini-3.1-flash-live-preview", "imagen-5"]
        #expect(ModelCatalog.filter(gemini, for: .geminiText) == ["gemini-3.8-flash"])

        #expect(ModelCatalog.filter(["muse-voice-transcribe-1.0", "muse-spark"], for: .metaTranscription)
            == ["muse-voice-transcribe-1.0"])
    }

    @Test("options: suggestions first, then fetched, then a custom current value, no duplicates")
    func options() {
        let options = ModelCatalog.options(
            suggestions: ["a", "b"], fetched: ["b", "c"], current: " my-custom ")
        #expect(options == ["a", "b", "c", "my-custom"])
        #expect(ModelCatalog.options(suggestions: ["a"], fetched: [], current: "a") == ["a"])
    }

    @Test("fetch returns the filtered, sorted list and surfaces HTTP errors")
    func fetch() async throws {
        let http = ScriptedHTTP(json: #"{"data": [{"id": "claude-sonnet-5-5"}, {"id": "claude-haiku-5-5"}]}"#)
        let models = try await ModelCatalog(http: http).fetch(.anthropic, apiKey: "ak")
        #expect(models == ["claude-haiku-5-5", "claude-sonnet-5-5"])

        await #expect(throws: ModelCatalog.FetchError.requestFailed(status: 401)) {
            _ = try await ModelCatalog(http: ScriptedHTTP(status: 401)).fetch(.anthropic, apiKey: "bad")
        }
    }

    @Test("every suggestion list starts with the configured default")
    func suggestionDefaults() {
        #expect(ModelCatalog.suggestions(for: .openAIChat).first == CloudPolishConfig().openAI.model)
        #expect(ModelCatalog.suggestions(for: .anthropic).first == CloudPolishConfig().anthropic.model)
        #expect(ModelCatalog.suggestions(for: .geminiText).first == CloudPolishConfig().gemini.model)
        for provider in CloudTranscriptionProvider.allCases {
            #expect(ModelCatalog.suggestions(for: .forTranscription(provider)).first
                == CloudTranscriptionConfig.defaultModel(for: provider))
        }
    }
}
