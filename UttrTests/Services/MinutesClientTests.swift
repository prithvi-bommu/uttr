import Foundation
import Testing
@testable import Uttr

// MARK: - Client

@Suite("Minutes client", .timeLimit(.minutes(1)))
struct MinutesClientTests {
    private func client(_ server: FakeMinutesServer, token: String? = "token-a") -> MinutesClient {
        MinutesClient(
            baseURL: minutesBase, headers: ["apikey": "publishable"],
            accessToken: { token }, http: server)
    }

    @Test("signed out it sends no token and reads only availability")
    func signedOut() async throws {
        let server = FakeMinutesServer()
        let status = try await client(server, token: nil).status()
        #expect(status.available)
        #expect(status.trialOffer == nil)
        #expect(server.requests.first?.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(server.requests.first?.value(forHTTPHeaderField: "apikey") == "publishable")
    }

    @Test("a database timestamp with microseconds and an offset is read")
    func timestamp() async throws {
        let server = FakeMinutesServer()
        server["a"] = .init(paid: 60, trial: 30, trialState: "active")
        let status = try await client(server).status()
        let expires = try #require(status.trialExpiresAt)
        #expect(expires > Date())
        #expect(status.usableSeconds() == 90)
        #expect(status.usableSeconds(at: expires.addingTimeInterval(1)) == 60)
    }

    @Test("each upload carries the WAV, the cleanup choice and a fresh request ID")
    func upload() async throws {
        let server = FakeMinutesServer()
        server["a"] = .init(paid: 600)
        let recording = minutesAudio(seconds: 1)
        let wav = WAVEncoder.encode(recording)
        let client = client(server)
        _ = try await client.transcribe(wav: wav, cleanup: true, timeout: 5)
        _ = try await client.transcribe(wav: wav, cleanup: false, timeout: 5)
        let uploads = server.uploads
        #expect(uploads.map { $0.value(forHTTPHeaderField: "x-uttr-cleanup") } == ["on", "off"])
        #expect(uploads.allSatisfy { $0.httpBody == wav })
        #expect(uploads.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer token-a" })
        let ids = uploads.compactMap { $0.value(forHTTPHeaderField: "x-uttr-request-id") }
        #expect(ids.count == 2 && Set(ids).count == 2)
        #expect(ids.allSatisfy { UUID(uuidString: $0) != nil })
    }

    @Test("every error code in the contract has its own error", arguments: [
        ("bad_request", 400, MinutesError.badRequest), ("invalid_audio", 400, .invalidAudio),
        ("unauthorized", 401, .unauthorized), ("no_minutes", 402, .noMinutes),
        ("not_allowed", 403, .notAllowed), ("not_found", 404, .notFound),
        ("method_not_allowed", 405, .methodNotAllowed), ("upload_timeout", 408, .uploadTimeout),
        ("duplicate_request", 409, .duplicateRequest), ("trial_used", 409, .trialUsed),
        ("too_long", 413, .tooLong), ("account_limit", 429, .accountLimit),
        ("transcription_failed", 502, .transcriptionFailed), ("service_limit", 503, .serviceLimit),
        ("unavailable", 503, .unavailable), ("something_new", 418, .unexpected(status: 418)),
        ("something_new", 500, .unavailable),
    ])
    func errors(code: String, status: Int, expected: MinutesError) async {
        let server = FakeMinutesServer()
        server.statusFailure = (code, status)
        await #expect(throws: expected) { try await client(server).status() }
    }

    @Test("no connection and a silent server are told apart")
    func transport() async {
        let server = FakeMinutesServer()
        server.failure = URLError(.notConnectedToInternet)
        await #expect(throws: MinutesError.offline) { try await client(server).status() }
        server.failure = URLError(.timedOut)
        await #expect(throws: MinutesError.timedOut) { try await client(server).status() }
    }

    @Test("without a token nothing is sent")
    func noToken() async {
        let server = FakeMinutesServer()
        let client = MinutesClient(
            baseURL: minutesBase, accessToken: { throw MinutesError.signedOut }, http: server)
        await #expect(throws: MinutesError.signedOut) { try await client.status() }
        #expect(server.requests.isEmpty)
    }

    private func status(
        token: @escaping MinutesClient.AccessToken, server: FakeMinutesServer
    ) async throws -> MinutesStatus {
        try await MinutesClient(baseURL: minutesBase, accessToken: token, http: server).status()
    }

    @Test("a renewal that stalls is cut off by the deadline, and nothing is uploaded later")
    func stalledToken() async throws {
        let server = FakeMinutesServer()
        let (renewal, finishRenewal) = AsyncStream.makeStream(of: Void.self)
        // Ignores cancellation, as waiting on another task's renewal does. It
        // ends only when the test says, so the deadline must answer without it.
        let client = MinutesClient(
            baseURL: minutesBase,
            accessToken: {
                await Task.detached { for await _ in renewal {} }.value
                return "token-a"
            },
            http: server)

        await #expect(throws: MinutesError.timedOut) {
            try await client.transcribe(wav: Data(count: 100), cleanup: true, timeout: 0.1)
        }

        finishRenewal.finish()
        try await Task.sleep(for: .milliseconds(300))
        #expect(server.requests.isEmpty)
    }

    @Test("cancelling while the session renews is a cancellation, not a sign-in problem")
    func cancelled() async {
        let server = FakeMinutesServer()
        await #expect(throws: CancellationError.self) {
            try await status(token: { throw CancellationError() }, server: server)
        }
        await #expect(throws: CancellationError.self) {
            try await status(token: { throw URLError(.cancelled) }, server: server)
        }
        let task = Task {
            try await status(
                token: {
                    try await Task.sleep(for: .seconds(30))
                    return nil
                }, server: server)
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(server.requests.isEmpty)
    }

    @Test("a passing sign-in server error is not reported as signed out")
    func temporary() async {
        struct ServerTrouble: Error {}
        let server = FakeMinutesServer()
        await #expect(throws: MinutesError.unavailable) {
            try await status(token: { throw ServerTrouble() }, server: server)
        }
        await #expect(throws: MinutesError.offline) {
            try await status(token: { throw URLError(.notConnectedToInternet) }, server: server)
        }
    }

    @Test("the wait grows with the recording but stays under two minutes")
    func timeouts() {
        #expect(MinutesTranscriber.timeout(forSeconds: 4) == 31)
        #expect(MinutesTranscriber.timeout(forSeconds: 60) == 45)
        #expect(MinutesTranscriber.timeout(forSeconds: 300) == 105)
        #expect(MinutesTranscriber.timeout(forSeconds: 900) == 110)
    }
}

// MARK: - Settings and isolation

@Suite("Minutes settings and test isolation")
@MainActor
struct MinutesSettingsTests {
    @Test("settings saved by an older version load unchanged")
    func oldSettings() throws {
        var old = try #require(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(UttrSettings.default)) as? [String: Any])
        var cloud = try #require(old["cloudTranscription"] as? [String: Any])
        cloud["source"] = nil
        // Saved as on by every version that had it, without anyone choosing it.
        cloud["tidyMinutesText"] = nil
        cloud["minutesCleanup"] = true
        cloud["timeoutSeconds"] = 42
        old["cloudTranscription"] = cloud
        old["transcriptionEngine"] = "cloud"

        let loaded = try JSONDecoder().decode(
            UttrSettings.self, from: JSONSerialization.data(withJSONObject: old))

        #expect(loaded.transcriptionEngine == .cloud)
        #expect(loaded.cloudTranscription.source == .ownKey)
        #expect(!loaded.cloudTranscription.minutesCleanup)
        #expect(loaded.cloudTranscription.timeoutSeconds == 42)
    }

    @Test("a source from a newer version falls back to the user's own key")
    func newerSettings() throws {
        let config = try JSONDecoder().decode(
            CloudTranscriptionConfig.self, from: Data(#"{"source":"something","tidyMinutesText":true}"#.utf8))
        #expect(config.source == .ownKey)
        #expect(config.minutesCleanup)
        let saved = try JSONDecoder().decode(CloudTranscriptionConfig.self, from: JSONEncoder().encode(config))
        #expect(saved.minutesCleanup)
    }

    @Test("the app ships the two minutePacks, and a config without them sells none")
    func pricing() throws {
        #expect(PricingConfigLoader.load().minutePacks == minutePacks)
        let bare = try JSONDecoder().decode(PricingConfig.self, from: Data("{}".utf8))
        #expect(bare.minutePacks.isEmpty)
    }

    @Test("the privacy sentence names where minutes send audio")
    func privacy() {
        var settings = UttrSettings.default
        settings.transcriptionEngine = .cloud
        settings.cloudTranscription.provider = .gemini
        settings.cloudTranscription.source = .minutes
        #expect(AudioPrivacy(settings: settings).sentence.contains("Uttr\u{2019}s server and OpenAI"))
    }

    @Test("the test host cannot reach the minutes server or the owner's settings")
    func isolated() async {
        #expect(AppEnvironment.isUnitTesting)
        let minutes = AppEnvironment.shared.paymentGateway.minutes
        #expect(minutes.http is OfflineHTTP)
        #expect(await minutes.refresh() == nil)
        #expect(!minutes.isOffered)
        #expect(MockPaymentGateway().minutes.http is OfflineHTTP)
    }

    @Test("no token is given for an account that is not signed in")
    func token() async {
        let account = SupabaseAccountService.isolated()
        await #expect(throws: AccessTokenError.accountNotSignedIn) {
            try await account.accessToken(for: "account-1")
        }
    }
}
