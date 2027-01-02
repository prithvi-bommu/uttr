import Foundation
import Testing
@testable import Uttr

@Suite("Engine switching keeps the loaded model")
@MainActor
struct EngineSwitchTests {
    private func makeCoordinator() -> (TranscriptionCoordinator, MockEngineFactory) {
        let factory = MockEngineFactory()
        let coordinator = TranscriptionCoordinator(
            factory: factory,
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false))
        return (coordinator, factory)
    }

    private func waitUntilReady(_ coordinator: TranscriptionCoordinator) async {
        for _ in 0..<200 where coordinator.preparationState != .ready {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test("switching WhisperKit ↔ Cloud with the same model does not reload it")
    func switchKeepsModel() async {
        let (coordinator, factory) = makeCoordinator()
        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")
        await waitUntilReady(coordinator)

        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        coordinator.configure(selection: .automatic, whisperModel: "small.en")
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        #expect(factory.whisperModelsRequested == ["small.en"])
        #expect(factory.whisperEngine.prepareCount == 1)
        #expect(coordinator.usesCloud)
        #expect(coordinator.preparationState == .ready)
    }

    @Test("choosing a different model still reloads")
    func modelChangeReloads() async {
        let (coordinator, factory) = makeCoordinator()
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        await waitUntilReady(coordinator)

        coordinator.configure(selection: .cloud, whisperModel: "base.en")

        #expect(factory.whisperModelsRequested == ["small.en", "base.en"])
    }

    @Test("a failed model is rebuilt on the next configure (retry)")
    func failedModelRetries() async {
        let (coordinator, factory) = makeCoordinator()
        factory.whisperEngine.prepareError = NSError(domain: "test", code: 1)
        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")
        for _ in 0..<200 {
            if case .failed = coordinator.preparationState { break }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }

        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")

        #expect(factory.whisperModelsRequested.count == 2)
    }
}

@Suite("Transcription source reporting")
@MainActor
struct TranscriptionSourceTests {
    private let audio = CapturedAudio(samples: [Float](repeating: 0.2, count: 16_000), sampleRate: 16_000)

    private func makeCoordinator(
        cloud: MockCloudTranscriber?
    ) -> (TranscriptionCoordinator, () -> [TranscriptionSource?]) {
        let coordinator = TranscriptionCoordinator(
            factory: MockEngineFactory(),
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false))
        coordinator.cloudTranscriberProvider = { cloud }
        var events: [TranscriptionSource?] = []
        coordinator.onSourceChange = { events.append($0) }
        return (coordinator, { events })
    }

    @Test("cloud transcription reports the provider, then done")
    func cloud() async throws {
        let (coordinator, events) = makeCoordinator(cloud: MockCloudTranscriber())
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        _ = try await coordinator.transcribe(audio)
        #expect(events() == [.cloud(provider: "Mock"), nil])
    }

    @Test("a failed cloud request switches the report to on-device")
    func fallback() async throws {
        let cloud = MockCloudTranscriber()
        cloud.error = CloudTranscriptionError.requestFailed(status: 402)
        let (coordinator, events) = makeCoordinator(cloud: cloud)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        _ = try await coordinator.transcribe(audio)
        #expect(events() == [.cloud(provider: "Mock"), .onDevice, nil])
    }

    @Test("on-device engines report on-device")
    func onDevice() async throws {
        let (coordinator, events) = makeCoordinator(cloud: MockCloudTranscriber())
        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")
        _ = try await coordinator.transcribe(audio)
        #expect(events() == [.onDevice, nil])
    }

    @Test("indicator labels name the engine")
    func labels() {
        #expect(TranscribingContent.label(for: .cloud(provider: "OpenAI")) == "Transcribing · OpenAI")
        #expect(TranscribingContent.label(for: .onDevice) == "Transcribing on device")
        #expect(TranscribingContent.label(for: nil) == "Transcribing…")
    }
}

@Suite("Engine recorded for a dictation")
@MainActor
struct RecordedEngineTests {
    @Test("a cloud fallback is recorded as on-device")
    func fallbackRecordedAsOnDevice() async throws {
        let cloud = MockCloudTranscriber()
        cloud.error = CloudTranscriptionError.requestFailed(status: 402)
        let coordinator = TranscriptionCoordinator(
            factory: MockEngineFactory(),
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false))
        coordinator.cloudTranscriberProvider = { cloud }
        coordinator.configure(selection: .cloud, whisperModel: "small.en")

        _ = try await coordinator.transcribe(
            CapturedAudio(samples: [Float](repeating: 0.2, count: 16_000), sampleRate: 16_000))

        #expect(coordinator.lastTranscriptionEngineID == .whisperKit)
    }
}
