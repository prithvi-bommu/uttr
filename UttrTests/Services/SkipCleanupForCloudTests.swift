import Foundation
import Testing
@testable import Uttr

@Suite("Skip AI Cleanup for cloud transcripts")
struct SkipCleanupForCloudTests {
    @Test("on by default, so cloud transcripts paste without the extra AI pass")
    func defaultOn() {
        let config = CloudPolishConfig()
        #expect(config.skipForCloudTranscripts)
        #expect(!config.applies(toTranscriptFrom: .cloud))
    }

    @Test("on-device transcripts, including cloud fallbacks, are still cleaned up")
    func onDeviceStillCleaned() {
        let config = CloudPolishConfig()
        #expect(config.applies(toTranscriptFrom: .whisperKit))
        #expect(config.applies(toTranscriptFrom: .systemSpeech))
        #expect(config.applies(toTranscriptFrom: nil))
    }

    @Test("turning the setting off cleans up cloud transcripts too")
    func settingOff() {
        var config = CloudPolishConfig()
        config.skipForCloudTranscripts = false
        #expect(config.applies(toTranscriptFrom: .cloud))
    }

    @Test("older configs without the key get the default; the choice round-trips")
    func decoding() throws {
        let legacy = try JSONDecoder().decode(
            UttrSettings.self, from: Data(#"{"cloudPolish": {"enabled": true}}"#.utf8))
        #expect(legacy.cloudPolish.skipForCloudTranscripts)

        var settings = UttrSettings()
        settings.cloudPolish.skipForCloudTranscripts = false
        let decoded = try JSONDecoder().decode(UttrSettings.self, from: JSONEncoder().encode(settings))
        #expect(!decoded.cloudPolish.skipForCloudTranscripts)
    }

    @Test("a cloud fallback is recorded as on-device, so its transcript gets cleaned up")
    @MainActor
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

        #expect(CloudPolishConfig().applies(toTranscriptFrom: coordinator.lastTranscriptionEngineID))
    }
}
