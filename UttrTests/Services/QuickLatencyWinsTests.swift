import Foundation
import Testing
@testable import Uttr

/// Records warm-up requests instead of opening connections.
final class RecordingWarmer: ConnectionWarming, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls: [URL] = []
    func warm(_ url: URL) { lock.withLock { urls.append(url) } }
}

private struct WarmableTranscriber: CloudSpeechTranscribing {
    var providerName: String { "Warm" }
    var warmUpURL: URL? { URL(string: "https://api.example.com/") }
    func transcribe(_ audio: CapturedAudio) async throws -> String { "x" }
}

@Suite("Connection warm-up")
struct ConnectionWarmerTests {
    @Test("each host is warmed at most once per interval")
    func throttle() throws {
        final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 0) }
        let clock = Clock()
        let warmer = ConnectionWarmer(now: { clock.now })
        let openAI = try #require(URL(string: "https://api.openai.com/"))
        let meta = try #require(URL(string: "https://api.meta.ai/"))

        #expect(warmer.shouldWarm(openAI))
        #expect(!warmer.shouldWarm(openAI))          // connection still open
        #expect(warmer.shouldWarm(meta))             // a different host

        clock.now = clock.now.addingTimeInterval(ConnectionWarmer.minimumInterval + 1)
        #expect(warmer.shouldWarm(openAI))
    }

    @Test("built-in providers warm their own host, without any key in the URL")
    func providerHosts() {
        let config = ProviderConfig(apiKey: "secret", model: "m")
        let urls = [
            OpenAICloudTranscriber(config: config, timeout: 5).warmUpURL,
            GeminiCloudTranscriber(config: config, timeout: 5).warmUpURL,
            MetaMuseTranscriber(config: config, timeout: 5).warmUpURL,
        ]
        #expect(urls.map { $0?.host } == ["api.openai.com", "generativelanguage.googleapis.com", "api.meta.ai"])
        #expect(urls.allSatisfy { !($0?.absoluteString.contains("secret") ?? true) })
    }

    @Test("recording start warms the cloud provider only when Cloud is in use")
    @MainActor
    func warmsOnlyForCloud() {
        let warmer = RecordingWarmer()
        let coordinator = TranscriptionCoordinator(
            factory: MockEngineFactory(),
            availability: MockSystemSpeechAvailability(isSystemSpeechAvailable: false),
            connectionWarmer: warmer)
        coordinator.cloudTranscriberProvider = { WarmableTranscriber() }

        coordinator.configure(selection: .whisperKit, whisperModel: "small.en")
        coordinator.prepareForDictation()
        #expect(warmer.urls.isEmpty)

        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        coordinator.prepareForDictation()
        #expect(warmer.urls.map(\.host) == ["api.example.com"])

        coordinator.cloudTranscriberProvider = { nil }   // no Pro or no key
        coordinator.prepareForDictation()
        #expect(warmer.urls.count == 1)
    }
}
