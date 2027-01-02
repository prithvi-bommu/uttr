import Testing
@testable import Uttr

@Suite("API key notice")
struct APIKeyNoticeTests {
    private func settings(
        keys: APIKeys = APIKeys(openAI: "k"), engine: TranscriptionEngineSelection = .cloud,
        source: CloudTranscriptionSource = .ownKey, provider: CloudTranscriptionProvider = .openAI
    ) -> UttrSettings {
        var settings = UttrSettings()
        settings.apiKeys = keys
        settings.transcriptionEngine = engine
        settings.cloudTranscription.source = source
        settings.cloudTranscription.provider = provider
        return settings
    }

    @Test("without a plan it says one is needed, with or without a key")
    func needsPlan() {
        #expect(APIKeyNotice(hasPlan: false, settings: settings()) == .needsPlan)
        #expect(APIKeyNotice(hasPlan: false, settings: settings(keys: APIKeys())) == .needsPlan)
    }

    @Test("with a plan, a key dictation uses needs no notice")
    func inUse() {
        #expect(APIKeyNotice(hasPlan: true, settings: settings()) == nil)
    }

    @Test("with a plan, a key dictation does not use is pointed out")
    func notUsed() {
        #expect(APIKeyNotice(hasPlan: true, settings: settings(engine: .whisperKit)) == .notUsedForDictation)
        #expect(APIKeyNotice(hasPlan: true, settings: settings(source: .minutes)) == .notUsedForDictation)
        #expect(APIKeyNotice(hasPlan: true, settings: settings(provider: .gemini)) == .notUsedForDictation)
    }

    @Test("no key, or only one that cannot transcribe, gives no dictation notice")
    func nothingToUse() {
        #expect(APIKeyNotice(hasPlan: true, settings: settings(keys: APIKeys(), engine: .whisperKit)) == nil)
        #expect(APIKeyNotice(
            hasPlan: true, settings: settings(keys: APIKeys(anthropic: "k"), engine: .whisperKit)) == nil)
    }

    @Test("testing a key without a plan says what is still needed")
    func testResult() {
        #expect(APIKeyNotice.keyWorks(hasPlan: true) == "✓ Key works.")
        #expect(APIKeyNotice.keyWorks(hasPlan: false).contains("Uttr Pro"))
    }
}
