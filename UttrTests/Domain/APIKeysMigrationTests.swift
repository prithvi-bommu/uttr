import Foundation
import Testing
@testable import Uttr

@Suite("Shared API keys")
struct APIKeysMigrationTests {
    private func decode(_ json: String) throws -> UttrSettings {
        try JSONDecoder().decode(UttrSettings.self, from: Data(json.utf8))
    }

    @Test("a config from before API Keys moves each provider's key into the shared store")
    func migratesExistingKeys() throws {
        let settings = try decode("""
        {
          "cloudTranscription": {"provider": "openAI",
            "openAI": {"apiKey": "sk-transcribe", "model": "gpt-transcribe"},
            "meta": {"apiKey": "meta-1", "model": "muse-voice-transcribe-1.0"}},
          "cloudPolish": {"enabled": true, "provider": "anthropic",
            "openAI": {"apiKey": "", "model": "gpt-5.6-luna"},
            "anthropic": {"apiKey": "ak-1", "model": "claude-haiku-4-5"}}
        }
        """)

        #expect(settings.apiKeys == APIKeys(openAI: "sk-transcribe", anthropic: "ak-1", gemini: "", meta: "meta-1"))
        // …and every feature that uses a provider now has its key.
        #expect(settings.aiContent.anthropic.apiKey == "ak-1")
        #expect(settings.cloudTranscription.meta.apiKey == "meta-1")
    }

    @Test("an AI Content endpoint pointed at OpenAI becomes the OpenAI option with its key and model")
    func migratesAIContentOpenAIEndpoint() throws {
        let settings = try decode("""
        {"aiContent": {"enabled": true, "provider": "httpEndpoint",
          "http": {"baseURL": "https://api.openai.com/v1/", "apiKey": "sk-content", "model": "gpt-5.6-luna"}}}
        """)

        #expect(settings.aiContent.provider == .openAI)
        #expect(settings.aiContent.openAI.model == "gpt-5.6-luna")
        #expect(settings.apiKeys.openAI == "sk-content")
        #expect(settings.cloudTranscription.openAI.apiKey == "sk-content")
    }

    @Test("a custom endpoint stays custom and keeps its own key")
    func keepsCustomEndpoint() throws {
        let settings = try decode("""
        {"apiKeys": {"openAI": "sk-shared", "anthropic": "", "gemini": "", "meta": ""},
         "aiContent": {"provider": "httpEndpoint",
          "http": {"baseURL": "http://localhost:11434/v1", "apiKey": "local-key", "model": "llama"}}}
        """)

        #expect(settings.aiContent.provider == .httpEndpoint)
        #expect(settings.aiContent.http.apiKey == "local-key")
        #expect(settings.aiContent.openAI.apiKey == "sk-shared")
    }

    @Test("editing a shared key updates every feature that uses it")
    func syncPropagates() {
        var settings = UttrSettings()
        settings.apiKeys.gemini = "gk-new"
        settings.syncAPIKeys()

        #expect(settings.cloudTranscription.gemini.apiKey == "gk-new")
    }

    @Test("a saved shared store wins over stale per-feature copies")
    func storedKeysWin() throws {
        let settings = try decode("""
        {"apiKeys": {"openAI": "sk-new", "anthropic": "", "gemini": "", "meta": ""},
         "cloudPolish": {"openAI": {"apiKey": "sk-old", "model": "gpt-5.6-luna"}}}
        """)
        #expect(settings.apiKeys.openAI == "sk-new")
        #expect(settings.aiContent.openAI.apiKey == "sk-new")
    }

    @Test("keys entered only for the removed AI Cleanup are kept and shared")
    func keepsKeysFromRemovedCleanup() throws {
        let settings = try decode("""
        {"whisperModel": "base.en",
         "cloudPolish": {"enabled": true, "provider": "gemini", "polishBudgetMs": 250,
          "openAI": {"apiKey": "sk-cleanup", "model": "gpt-5.6-luna"},
          "gemini": {"apiKey": "gk-cleanup", "model": "gemini-3.5-flash-lite"}}}
        """)
        #expect(settings.whisperModel == "base.en")
        #expect(settings.apiKeys == APIKeys(openAI: "sk-cleanup", anthropic: "", gemini: "gk-cleanup", meta: ""))
        #expect(settings.cloudTranscription.gemini.apiKey == "gk-cleanup")
        #expect(settings.aiContent.openAI.apiKey == "sk-cleanup")
    }

    @Test("unreadable AI Cleanup settings are ignored, and saving drops them")
    func ignoresAndDropsRemovedCleanup() throws {
        let settings = try decode(#"{"whisperModel": "base.en", "cloudPolish": {"provider": 7, "openAI": "x"}}"#)
        #expect(settings.whisperModel == "base.en")
        #expect(settings.apiKeys == APIKeys())
        #expect(try decode(#"{"cloudPolish": null}"#) == UttrSettings())
        let saved = String(bytes: try JSONEncoder().encode(settings), encoding: .utf8)
        #expect(saved?.contains("cloudPolish") == false)
    }

    @Test("an older AI Content config without the openAI field still loads")
    func aiContentToleratesMissingFields() throws {
        let settings = try decode(#"{"aiContent": {"enabled": true, "provider": "anthropic"}}"#)
        #expect(settings.aiContent.enabled)
        #expect(settings.aiContent.provider == .anthropic)
        #expect(settings.aiContent.openAI.model == "gpt-5.6-luna")
    }

    @Test("the shared store round-trips")
    func roundTrip() throws {
        var settings = UttrSettings()
        settings.apiKeys = APIKeys(openAI: "a", anthropic: "b", gemini: "c", meta: "d")
        settings.syncAPIKeys()
        let decoded = try JSONDecoder().decode(UttrSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded == settings)
    }
}
