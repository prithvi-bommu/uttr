import Foundation
import Testing
@testable import Uttr

/// Records requests and returns a scripted response.
final class ScriptedHTTP: HTTPRequesting, @unchecked Sendable {
    private let lock = NSLock()
    var status = 200
    var body = Data()
    var error: Error?
    private(set) var requests: [URLRequest] = []

    init(status: Int = 200, json: String = "{}") {
        self.status = status
        self.body = Data(json.utf8)
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        lock.withLock { requests.append(request) }
        if let error { throw error }
        return (body, status)
    }

    var lastRequest: URLRequest? { lock.withLock { requests.last } }
}

/// Scriptable cloud transcriber for coordinator tests.
final class MockCloudTranscriber: CloudSpeechTranscribing, @unchecked Sendable {
    private let lock = NSLock()
    var textToReturn = "cloud words"
    var error: Error?
    private(set) var callCount = 0

    var providerName: String { "Mock" }

    func transcribe(_ audio: CapturedAudio) async throws -> String {
        let (error, text): (Error?, String) = lock.withLock {
            callCount += 1
            return (self.error, textToReturn)
        }
        if let error { throw error }
        return text
    }
}

private let oneSecond = CapturedAudio(samples: [Float](repeating: 0.25, count: 16_000), sampleRate: 16_000)

private func bodyString(_ request: URLRequest?) -> String {
    // Latin-1 maps every byte, so binary WAV parts cannot make this nil.
    String(bytes: request?.httpBody ?? Data(), encoding: .isoLatin1) ?? ""
}

private func ascii(_ data: Data, _ range: Range<Int>) -> String {
    String(bytes: data[range], encoding: .ascii) ?? ""
}

@Suite("WAVEncoder")
struct WAVEncoderTests {
    @Test("writes a 44-byte PCM header and 2 bytes per sample")
    func header() {
        let data = WAVEncoder.encode(CapturedAudio(samples: [0, 1, -1, 2], sampleRate: 16_000))
        #expect(data.count == 44 + 8)
        #expect(ascii(data, 0..<4) == "RIFF")
        #expect(ascii(data, 8..<12) == "WAVE")
        #expect(ascii(data, 36..<40) == "data")

        func u32(_ offset: Int) -> UInt32 {
            data[offset..<offset + 4].enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
        }
        func i16(_ offset: Int) -> Int16 {
            Int16(bitPattern: UInt16(data[offset]) | UInt16(data[offset + 1]) << 8)
        }
        #expect(u32(24) == 16_000)       // sample rate
        #expect(u32(40) == 8)            // data size
        #expect(i16(44) == 0)
        #expect(i16(46) == Int16.max)
        #expect(i16(48) == -Int16.max)
        #expect(i16(50) == Int16.max)    // clamped
    }
}

@Suite("Cloud transcribers")
struct CloudTranscriberTests {
    @Test("OpenAI posts multipart WAV with model and returns text")
    func openAI() async throws {
        let http = ScriptedHTTP(json: #"{"text": "  hello there \n"}"#)
        let transcriber = OpenAICloudTranscriber(
            config: ProviderConfig(apiKey: " sk-test ", model: "gpt-transcribe"),
            timeout: 9, http: http, boundary: "B")

        let text = try await transcriber.transcribe(oneSecond)

        #expect(text == "hello there")
        let request = try #require(http.lastRequest)
        #expect(request.url?.absoluteString == "https://api.openai.com/v1/audio/transcriptions")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-test")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "multipart/form-data; boundary=B")
        #expect(request.timeoutInterval == 9)
        let body = bodyString(request)
        #expect(body.contains("name=\"model\"\r\n\r\ngpt-transcribe\r\n"))
        #expect(body.contains("name=\"file\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav"))
        #expect(body.hasSuffix("--B--\r\n"))
    }

    @Test("Meta Muse posts a JSON request part plus WAV audio and returns transcript")
    func metaMuse() async throws {
        let http = ScriptedHTTP(json: #"{"sessionId": "s", "transcript": "How is the weather?", "turns": []}"#)
        let transcriber = MetaMuseTranscriber(
            config: ProviderConfig(apiKey: "mk", model: "muse-voice-transcribe-1.0"),
            timeout: 15, http: http, boundary: "M")

        let text = try await transcriber.transcribe(oneSecond)

        #expect(text == "How is the weather?")
        let request = try #require(http.lastRequest)
        #expect(request.url?.absoluteString == "https://api.meta.ai/v1/asr/transcribe")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer mk")
        let body = bodyString(request)
        #expect(body.contains("name=\"request\"\r\nContent-Type: application/json"))
        #expect(body.contains("\"audioEncoding\":\"WAV\""))
        #expect(body.contains("\"model\":\"muse-voice-transcribe-1.0\""))
        #expect(body.contains("name=\"audio\"; filename=\"dictation.wav\"\r\nContent-Type: audio/wav"))
    }

    @Test("Gemini sends inline base64 WAV with the key in a header")
    func gemini() async throws {
        let http = ScriptedHTTP(json: #"{"candidates": [{"content": {"parts": [{"text": "Hi "}, {"text": "you."}]}}]}"#)
        let transcriber = GeminiCloudTranscriber(
            config: ProviderConfig(apiKey: "gk", model: "gemini-3.5-flash-lite"), timeout: 15, http: http)

        let text = try await transcriber.transcribe(oneSecond)

        #expect(text == "Hi you.")
        let request = try #require(http.lastRequest)
        #expect(request.url?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite:generateContent")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "gk")
        #expect(request.url?.query == nil)   // key never in the URL
        let json = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        let contents = try #require(json["contents"] as? [[String: Any]])
        let parts = try #require(contents.first?["parts"] as? [[String: Any]])
        let inline = try #require(parts.last?["inline_data"] as? [String: String])
        #expect(inline["mime_type"] == "audio/wav")
        #expect(Data(base64Encoded: inline["data"] ?? "") == WAVEncoder.encode(oneSecond))
    }

    @Test("Gemini rejects a model name that would change the URL path")
    func geminiBadModel() {
        let transcriber = GeminiCloudTranscriber(
            config: ProviderConfig(apiKey: "gk", model: "../files"), timeout: 15)
        #expect(throws: CloudTranscriptionError.invalidModel) {
            _ = try transcriber.makeRequest(oneSecond)
        }
    }

    @Test("non-2xx responses throw requestFailed")
    func httpError() async {
        let http = ScriptedHTTP(status: 401)
        let transcriber = OpenAICloudTranscriber(
            config: ProviderConfig(apiKey: "bad", model: "gpt-transcribe"), timeout: 5, http: http)
        await #expect(throws: CloudTranscriptionError.requestFailed(status: 401)) {
            _ = try await transcriber.transcribe(oneSecond)
        }
    }

    @Test("factory needs a key and picks the provider's transcriber")
    func factory() {
        var config = CloudTranscriptionConfig()
        #expect(CloudTranscriberFactory.make(config: config) == nil)

        config.openAI.apiKey = "sk"
        #expect(CloudTranscriberFactory.make(config: config) is OpenAICloudTranscriber)

        config.provider = .gemini
        #expect(CloudTranscriberFactory.make(config: config) == nil)
        config.gemini.apiKey = "gk"
        #expect(CloudTranscriberFactory.make(config: config) is GeminiCloudTranscriber)

        config.provider = .meta
        config.meta.apiKey = "mk"
        #expect(CloudTranscriberFactory.make(config: config) is MetaMuseTranscriber)
    }
}

@Suite("Cloud key tests")
struct CloudKeyTestRequestTests {
    @Test("Meta key test looks up the model with a bearer token")
    func metaRequest() throws {
        let request = try #require(PolishKeyTester.request(
            transcriptionProvider: .meta,
            config: ProviderConfig(apiKey: "mk", model: "muse-voice-transcribe-1.0"), timeout: 5))
        #expect(request.url?.absoluteString == "https://api.meta.ai/v1/models/muse-voice-transcribe-1.0")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer mk")
        #expect(request.httpMethod == "GET")
    }

    @Test("Gemini key test uses the model endpoint and header key")
    func geminiRequest() throws {
        let request = try #require(PolishKeyTester.request(
            provider: .gemini, config: ProviderConfig(apiKey: "gk", model: "gemini-3.5-flash-lite"), timeout: 5))
        #expect(request.url?.absoluteString
            == "https://generativelanguage.googleapis.com/v1beta/models/gemini-3.5-flash-lite")
        #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "gk")
    }
}

@Suite("GeminiTextPolisher")
struct GeminiTextPolisherTests {
    @Test("sends the transcript with a system instruction and returns the text")
    func polish() async throws {
        let http = ScriptedHTTP(json: #"{"candidates": [{"content": {"parts": [{"text": "Hello, world."}]}}]}"#)
        let polisher = GeminiTextPolisher(
            config: ProviderConfig(apiKey: "gk", model: "gemini-3.5-flash-lite"), timeout: 4, http: http)

        let text = try await polisher.polish("hello world")

        #expect(text == "Hello, world.")
        let body = bodyString(http.lastRequest)
        #expect(body.contains("system_instruction"))
        #expect(body.contains("hello world"))
    }

    @Test("an empty candidate is an error so the local text is pasted")
    func emptyResponse() {
        #expect(throws: CloudPolishError.emptyResponse) {
            _ = try GeminiTextPolisher.extractText(
                from: Data(#"{"candidates": [{"content": {"parts": [{"text": " "}]}}]}"#.utf8))
        }
    }

    @Test("factory builds a Gemini polisher")
    func factory() {
        var config = CloudPolishConfig()
        config.enabled = true
        config.provider = .gemini
        config.gemini.apiKey = "gk"
        #expect(TextPolisherFactory.make(config: config) is GeminiTextPolisher)
    }
}

@Suite("TranscriptionCoordinator cloud")
@MainActor
struct CloudCoordinatorTests {
    private func makeCoordinator(
        cloud: MockCloudTranscriber?
    ) -> (TranscriptionCoordinator, MockEngineFactory) {
        let factory = MockEngineFactory()
        factory.whisperEngine.transcriptToReturn = "local words"
        let coordinator = TranscriptionCoordinator(
            factory: factory,
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false))
        coordinator.cloudTranscriberProvider = { cloud }
        return (coordinator, factory)
    }

    @Test("cloud selection transcribes in the cloud and records the engine")
    func cloudSuccess() async throws {
        let cloud = MockCloudTranscriber()
        let (coordinator, factory) = makeCoordinator(cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        let text = try await coordinator.transcribe(oneSecond)

        #expect(text == "cloud words")
        #expect(coordinator.usesCloud)
        #expect(coordinator.lastTranscriptionEngineID == .cloud)
        #expect(coordinator.activeEngineID == .whisperKit)   // local fallback prepared
        #expect(factory.whisperEngine.transcribeCount == 0)
    }

    @Test("a failed cloud request falls back to WhisperKit")
    func cloudFailureFallsBack() async throws {
        let cloud = MockCloudTranscriber()
        cloud.error = CloudTranscriptionError.requestFailed(status: 500)
        let (coordinator, factory) = makeCoordinator(cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        let text = try await coordinator.transcribe(oneSecond)

        #expect(text == "local words")
        #expect(cloud.callCount == 1)
        #expect(factory.whisperEngine.transcribeCount == 1)
        #expect(coordinator.lastTranscriptionEngineID == .whisperKit)
    }

    @Test("no cloud transcriber (no Pro or no key) uses WhisperKit")
    func noCloudTranscriber() async throws {
        let (coordinator, _) = makeCoordinator(cloud: nil)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        #expect(try await coordinator.transcribe(oneSecond) == "local words")
    }

    @Test("other selections never call the cloud")
    func localSelectionIgnoresCloud() async throws {
        let cloud = MockCloudTranscriber()
        let (coordinator, _) = makeCoordinator(cloud: cloud)
        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")

        #expect(try await coordinator.transcribe(oneSecond) == "local words")
        #expect(cloud.callCount == 0)
        #expect(!coordinator.usesCloud)
    }
}

@Suite("Cloud settings decoding")
struct CloudSettingsDecodingTests {
    @Test("a config from before Gemini keeps the user's polish keys")
    func legacyPolishConfig() throws {
        let legacy = Data("""
        {
          "schemaVersion": 1,
          "transcriptionEngine": "whisperKit",
          "cloudPolish": {
            "enabled": true,
            "provider": "anthropic",
            "openAI": {"apiKey": "sk-1", "model": "gpt-5.6-luna"},
            "anthropic": {"apiKey": "ak-1", "model": "claude-haiku-4-5"},
            "timeoutSeconds": 4,
            "polishBudgetMs": 250
          }
        }
        """.utf8)

        let decoded = try JSONDecoder().decode(UttrSettings.self, from: legacy)

        #expect(decoded.cloudPolish.enabled)
        #expect(decoded.cloudPolish.provider == .anthropic)
        #expect(decoded.cloudPolish.anthropic.apiKey == "ak-1")
        #expect(decoded.cloudPolish.gemini == ProviderConfig(apiKey: "", model: CloudPolishConfig.defaultGeminiModel))
        // The OpenAI key moves to the shared store, so cloud transcription
        // (otherwise default) now has it too.
        var expectedTranscription = CloudTranscriptionConfig()
        expectedTranscription.openAI.apiKey = "sk-1"
        #expect(decoded.cloudTranscription == expectedTranscription)
        #expect(decoded.apiKeys.openAI == "sk-1")
    }

    @Test("cloud transcription settings round-trip")
    func roundTrip() throws {
        var settings = UttrSettings()
        settings.transcriptionEngine = .cloud
        settings.cloudTranscription.provider = .meta
        settings.apiKeys.meta = "mk"
        settings.syncAPIKeys()

        let decoded = try JSONDecoder().decode(UttrSettings.self, from: JSONEncoder().encode(settings))

        #expect(decoded == settings)
    }

    @Test("sanitize clamps the cloud transcription timeout")
    func clampTimeout() {
        var settings = UttrSettings()
        settings.cloudTranscription.timeoutSeconds = 500
        settings.sanitize()
        #expect(settings.cloudTranscription.timeoutSeconds == 60)
    }
}
