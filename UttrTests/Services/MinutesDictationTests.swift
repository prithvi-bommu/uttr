import Foundation
import Testing
@testable import Uttr

// MARK: - Dictating

@Suite("Dictating with minutes", .timeLimit(.minutes(1)))
@MainActor
struct MinutesDictationTests {
    private func harness(paid: Int) async throws -> MinutesHarness {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: paid)
        try await harness.signIn()
        await harness.minutes.refresh()
        harness.minutes.useMinutes()
        return harness
    }

    @Test("minutes need no Uttr Pro, are never used for AI Content, and never stream")
    func routing() async throws {
        let harness = try await harness(paid: 600)
        var config = harness.store.settings.cloudTranscription
        config.openAI.apiKey = "sk-test-not-a-key"
        let dictation = CloudRoute.transcriber(
            config: config, mode: .dictation, hasPremiumAccess: false, minutes: harness.minutes)
        #expect(dictation?.providerName == "Uttr minutes")
        #expect(CloudRoute.transcriber(
            config: config, mode: .aiContent, hasPremiumAccess: true, minutes: harness.minutes) == nil)
        config.streaming = true
        #expect(CloudRoute.stream(config: config, hasPremiumAccess: true) == nil)

        config.source = .ownKey
        #expect(CloudRoute.transcriber(
            config: config, mode: .dictation, hasPremiumAccess: false, minutes: harness.minutes) == nil)
        #expect(CloudRoute.transcriber(
            config: config, mode: .dictation, hasPremiumAccess: true, minutes: harness.minutes)
            is OpenAICloudTranscriber)
        #expect(CloudRoute.stream(config: config, hasPremiumAccess: false) == nil)
    }

    @Test("the cleanup setting decides what the server does, and the text is not cleaned twice",
          arguments: [true, false])
    func cleanup(enabled: Bool) async throws {
        let harness = try await harness(paid: 600)
        try harness.store.update { $0.cloudTranscription.minutesCleanup = enabled }
        let transcriber = harness.minutes.makeTranscriber()
        let coordinator = TranscriptionCoordinator(factory: MockEngineFactory())
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        coordinator.cloudTranscriberProvider = { transcriber }

        #expect(try await coordinator.transcribe(minutesAudio(seconds: 2)) == "piece 1")

        #expect(coordinator.lastTranscriptWasCleaned == enabled)
        #expect(coordinator.lastTranscriptionEngineID == .cloud)
        #expect(harness.server.uploads.first?.value(forHTTPHeaderField: "x-uttr-cleanup")
            == (enabled ? "on" : "off"))
        #expect(harness.minutes.status?.paidSeconds == 598)
    }

    @Test("the balance comes from the answer, without asking again")
    func balance() async throws {
        let harness = try await harness(paid: 600)
        let before = harness.server.requests.count
        _ = try await harness.dictate(seconds: 2)
        for _ in 0..<50 { await Task.yield() }
        #expect(harness.minutes.status?.paidSeconds == 598)
        #expect(harness.server.requests.count == before + 1)
    }

    @Test("an unknown balance is still asked for after a dictation")
    func unknownAfterwards() async throws {
        let harness = MinutesHarness()
        harness.server["account-1"] = .init(paid: 600)
        try await harness.signIn()
        _ = try await harness.dictate(seconds: 2)
        for _ in 0..<1000 where harness.minutes.status == nil { await Task.yield() }
        #expect(harness.minutes.status?.paidSeconds == 598)
    }

    @Test("a long recording goes in pieces, one after another")
    func pieces() async throws {
        let harness = try await harness(paid: 700)
        #expect(try await harness.dictate(seconds: 620) == "piece 1 piece 2 piece 3")
        #expect(harness.server.uploads.count == 3)
    }

    @Test("a long recording the balance cannot cover is not sent at all")
    func notEnough() async throws {
        let harness = try await harness(paid: 600)
        await #expect(throws: MinutesError.notEnoughForRecording) { try await harness.dictate(seconds: 620) }
        #expect(harness.server.uploads.isEmpty)
        harness.minutes.announceIfNeeded()
        #expect(harness.announced == [.notEnoughForRecording])
    }

    @Test("a long recording with an unknown balance is not sent")
    func unknownBalance() async throws {
        let harness = MinutesHarness()
        try await harness.signIn()
        harness.server.statusFailure = ("unavailable", 503)
        await #expect(throws: MinutesError.unavailable) { try await harness.dictate(seconds: 620) }
        #expect(harness.server.uploads.isEmpty)
    }

    @Test("a failed dictation is transcribed on device", arguments: [
        ("account_limit", 429), ("service_limit", 503), ("transcription_failed", 502), ("no_minutes", 402),
    ])
    func fallsBack(code: String, status: Int) async throws {
        let harness = try await harness(paid: 600)
        harness.server.transcribeFailures = [(code, status)]
        let transcriber = harness.minutes.makeTranscriber()
        let engines = MockEngineFactory()
        let coordinator = TranscriptionCoordinator(factory: engines)
        coordinator.configure(selection: .cloud, whisperModel: "small.en")
        while coordinator.preparationState != .ready { await Task.yield() }
        coordinator.cloudTranscriberProvider = { transcriber }

        _ = try await coordinator.transcribe(minutesAudio(seconds: 2))

        #expect(coordinator.lastTranscriptionEngineID == .whisperKit)
        #expect(!coordinator.lastTranscriptWasCleaned)
    }

    @Test("a failure after the first piece says that piece was counted")
    func charged() async throws {
        let harness = try await harness(paid: 700)
        harness.server.transcribeFailures = [nil, ("transcription_failed", 502)]
        _ = try? await harness.dictate(seconds: 620)
        #expect(harness.minutes.currentProblem?.charged == true)
        #expect(MinutesNotice.message(for: .transcriptionFailed, charged: true).body.contains("was counted"))
    }

    @Test("only running out offers to buy more")
    func notices() {
        #expect(MinutesNotice.message(for: .noMinutes).offersPacks)
        #expect(MinutesNotice.message(for: .notEnoughForRecording).offersPacks)
        for error in [MinutesError.accountLimit, .serviceLimit, .signedOut, .offline, .unavailable] {
            let message = MinutesNotice.message(for: error)
            #expect(!message.offersPacks)
            #expect(message.body.contains("on this Mac"))
        }
    }
}
