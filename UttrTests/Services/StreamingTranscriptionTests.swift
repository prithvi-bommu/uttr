import Foundation
import Testing
@testable import Uttr

/// Scriptable live session.
final class MockStreamingSession: StreamingTranscriptionSession, @unchecked Sendable {
    private let lock = NSLock()
    var providerName: String { "Mock live" }
    var textToReturn = "live words"
    var error: Error?
    private(set) var appended: [[Float]] = []
    private(set) var finishCount = 0
    private(set) var cancelCount = 0

    func append(_ samples: [Float]) { lock.withLock { appended.append(samples) } }
    func finish(timeout: TimeInterval) async throws -> String {
        let (error, text): (Error?, String) = lock.withLock {
            finishCount += 1
            return (self.error, textToReturn)
        }
        if let error { throw error }
        return text
    }
    func cancel() { lock.withLock { cancelCount += 1 } }
}

@Suite("Realtime transcription wire format")
struct RealtimeProtocolTests {
    @Test("session.update asks for transcription at 24 kHz with server VAD off")
    func sessionUpdate() throws {
        let json = try #require(try JSONSerialization.jsonObject(
            with: Data(RealtimeTranscriptionProtocol.sessionUpdate().utf8)) as? [String: Any])
        #expect(json["type"] as? String == "session.update")
        let session = try #require(json["session"] as? [String: Any])
        #expect(session["type"] as? String == "transcription")
        let input = try #require((session["audio"] as? [String: Any])?["input"] as? [String: Any])
        #expect((input["format"] as? [String: Any])?["rate"] as? Int == 24_000)
        #expect((input["format"] as? [String: Any])?["type"] as? String == "audio/pcm")
        #expect((input["transcription"] as? [String: Any])?["model"] as? String == "gpt-live-transcribe")
        #expect(input["turn_detection"] is NSNull)
    }

    @Test("audio is sent as base64 little-endian 16-bit PCM")
    func appendEncoding() throws {
        let json = try #require(try JSONSerialization.jsonObject(
            with: Data(RealtimeTranscriptionProtocol.append([0, 1, -1, 2]).utf8)) as? [String: Any])
        #expect(json["type"] as? String == "input_audio_buffer.append")
        let bytes = try #require(Data(base64Encoded: json["audio"] as? String ?? ""))
        #expect(bytes.count == 8)
        #expect(Array(bytes) == [0x00, 0x00, 0xFF, 0x7F, 0x01, 0x80, 0xFF, 0x7F])   // 0, max, -max, clamped max
    }

    @Test("server events are recognised")
    func parsing() {
        func parse(_ text: String) -> RealtimeTranscriptionProtocol.ServerEvent {
            RealtimeTranscriptionProtocol.parse(text)
        }
        let item = "conversation.item.input_audio_transcription"
        #expect(parse(#"{"type":"session.updated","session":{}}"#) == .sessionUpdated)
        #expect(parse(#"{"type":"\#(item).delta","delta":"Hel"}"#) == .delta("Hel"))
        #expect(parse(#"{"type":"\#(item).completed","transcript":" Hi there. "}"#) == .completed("Hi there."))
        #expect(parse(#"{"type":"error","error":{"message":"bad key"}}"#) == .failed("bad key"))
        #expect(parse(#"{"type":"input_audio_buffer.committed","item_id":"i"}"#)
            == .other("input_audio_buffer.committed"))
        #expect(parse("not json") == .failed("unreadable server event"))
    }

    @Test("streaming is only offered for OpenAI with a key and the setting on")
    func factoryGates() {
        var config = CloudTranscriptionConfig()
        config.openAI.apiKey = ""
        #expect(StreamingTranscriberFactory.make(config: config) == nil)          // no key

        config.openAI.apiKey = "sk"
        config.streaming = false
        #expect(StreamingTranscriberFactory.make(config: config) == nil)          // turned off

        config.streaming = true
        config.provider = .gemini
        config.gemini.apiKey = "gk"
        #expect(StreamingTranscriberFactory.make(config: config) == nil)          // not OpenAI
    }

    @Test("the setting defaults to on, and older configs load it as on")
    func settingDefault() throws {
        #expect(CloudTranscriptionConfig().streaming)
        let settings = try JSONDecoder().decode(
            UttrSettings.self, from: Data(#"{"cloudTranscription": {"provider": "openAI"}}"#.utf8))
        #expect(settings.cloudTranscription.streaming)
    }
}

@Suite("Streaming in the transcription pipeline")
@MainActor
struct StreamingPipelineTests {
    private let audio = CapturedAudio(samples: [Float](repeating: 0.2, count: 16_000), sampleRate: 16_000)

    private func makeCoordinator(
        stream: MockStreamingSession?, cloud: MockCloudTranscriber? = MockCloudTranscriber()
    ) -> (TranscriptionCoordinator, MockEngineFactory) {
        let factory = MockEngineFactory()
        factory.whisperEngine.transcriptToReturn = "local words"
        let coordinator = TranscriptionCoordinator(
            factory: factory,
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false),
            connectionWarmer: RecordingWarmer())
        coordinator.cloudTranscriberProvider = { cloud }
        coordinator.streamingSessionProvider = { stream }
        return (coordinator, factory)
    }

    @Test("a live transcript is used directly: no upload, no on-device run")
    func streamSuccess() async throws {
        let stream = MockStreamingSession()
        let cloud = MockCloudTranscriber()
        let (coordinator, factory) = makeCoordinator(stream: stream, cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        let sink = try #require(coordinator.beginDictation())
        sink([0.1, 0.2])
        let text = try await coordinator.transcribe(audio)

        #expect(text == "live words")
        #expect(stream.appended == [[0.1, 0.2]])
        #expect(cloud.callCount == 0)
        #expect(factory.whisperEngine.transcribeCount == 0)
        #expect(coordinator.lastTranscriptionEngineID == .cloud)
    }

    @Test("if the stream fails, the full recording is uploaded instead")
    func streamFailureUploads() async throws {
        let stream = MockStreamingSession()
        stream.error = StreamingTranscriptionError.timedOut
        let cloud = MockCloudTranscriber()
        let (coordinator, _) = makeCoordinator(stream: stream, cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        _ = coordinator.beginDictation()
        #expect(try await coordinator.transcribe(audio) == "cloud words")
        #expect(cloud.callCount == 1)
    }

    @Test("if both the stream and the upload fail, WhisperKit transcribes")
    func everythingFailsGoesLocal() async throws {
        let stream = MockStreamingSession()
        stream.error = StreamingTranscriptionError.connection("blocked")
        let cloud = MockCloudTranscriber()
        cloud.error = CloudTranscriptionError.requestFailed(status: 500)
        let (coordinator, _) = makeCoordinator(stream: stream, cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        _ = coordinator.beginDictation()
        #expect(try await coordinator.transcribe(audio) == "local words")
    }

    @Test("no streaming with an on-device engine, or when streaming is unavailable")
    func noStreamWhenNotCloud() {
        let stream = MockStreamingSession()
        let (coordinator, _) = makeCoordinator(stream: stream)
        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")
        #expect(coordinator.beginDictation() == nil)

        let (unavailable, _) = makeCoordinator(stream: nil)
        unavailable.configure(selection: .cloud, whisperModel: "small.en")
        #expect(unavailable.beginDictation() == nil)
    }

    @Test("cancelling closes the stream, and a cancelled stream is never used")
    func cancelCloses() async throws {
        let stream = MockStreamingSession()
        let cloud = MockCloudTranscriber()
        let (coordinator, _) = makeCoordinator(stream: stream, cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        _ = coordinator.beginDictation()
        coordinator.cancelStreaming()
        #expect(stream.cancelCount == 1)

        _ = try await coordinator.transcribe(audio)
        #expect(stream.finishCount == 0)
    }
}
