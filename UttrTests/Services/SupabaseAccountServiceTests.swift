import Auth
import Foundation
import Testing
@testable import Uttr

/// The real Supabase client, with the server, browser and Keychain faked.
private final class MemoryStorage: AuthLocalStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func store(key: String, value: Data) throws { lock.withLock { values[key] = value } }
    func retrieve(key: String) throws -> Data? { lock.withLock { values[key] } }
    func remove(key: String) throws { lock.withLock { values[key] = nil } }
    func clear() { lock.withLock { values = [:] } }
}

private final class FakeServer: @unchecked Sendable {
    enum Mode { case online, offline, rejecting }
    private let lock = NSLock()
    private var currentMode = Mode.online
    private var paths: [String] = []

    var mode: Mode {
        get { lock.withLock { currentMode } }
        set { lock.withLock { currentMode = newValue } }
    }
    var requests: [String] { lock.withLock { paths } }

    /// What the user has linked, as the server reports it.
    var providers: [String] {
        get { lock.withLock { linked } }
        set { lock.withLock { linked = newValue } }
    }
    /// The delete function's answer; `nil` loses the response.
    var deletion: (status: Int, body: String)? {
        get { lock.withLock { deletionAnswer } }
        set { lock.withLock { deletionAnswer = newValue } }
    }
    /// Refuses to start linking, as with manual linking off.
    var linkingDisabled: Bool {
        get { lock.withLock { disabled } }
        set { lock.withLock { disabled = newValue } }
    }
    var deleteRequests: [URLRequest] { lock.withLock { deletes } }
    private var linked = ["apple"]
    private var deletionAnswer: (status: Int, body: String)? = (200, #"{"status":"deleted"}"#)
    private var disabled = false
    private var deletes: [URLRequest] = []

    /// Seconds the access token it issues is valid for.
    let lifetime: Int

    init(lifetime: Int = 3600) {
        self.lifetime = lifetime
    }

    func respond(to request: URLRequest) throws -> (Data, URLResponse) {
        guard let url = request.url else { throw URLError(.badURL) }
        lock.withLock { paths.append(url.path + "?" + (url.query ?? "")) }
        let mode = mode
        if mode == .offline { throw URLError(.notConnectedToInternet) }
        if mode == .rejecting {
            return try answer(url, 400, #"{"error_code":"refresh_token_not_found","msg":"gone"}"#)
        }
        if url.path.hasSuffix("/functions/v1/delete-account") {
            lock.withLock { deletes.append(request) }
            guard let deletion else { throw URLError(.networkConnectionLost) }
            return try answer(url, deletion.status, deletion.body)
        }
        if url.path.hasSuffix("/user/identities/authorize") {
            if linkingDisabled {
                return try answer(url, 404, #"{"error_code":"manual_linking_disabled","msg":"off"}"#)
            }
            return try answer(url, 200, #"{"url":"https://provider.example/authorize"}"#)
        }
        if url.path.hasSuffix("/logout") { return try answer(url, 204, "") }
        return try answer(url, 200, session)
    }

    private func answer(_ url: URL, _ status: Int, _ body: String) throws -> (Data, URLResponse) {
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badServerResponse) }
        return (Data(body.utf8), response)
    }

    private var session: String {
        let user = "6F1C2A8E-4B7D-4E0A-9C3B-2D5E8F901234"
        let identities = providers.map {
            """
            {"id":"\($0)-subject","identity_id":"\(UUID().uuidString)","user_id":"\(user)","provider":"\($0)"}
            """
        }.joined(separator: ",")
        return """
            {"access_token":"access","token_type":"bearer","expires_in":\(lifetime),
             "expires_at":\(Int(Date().timeIntervalSince1970) + lifetime),"refresh_token":"refresh",
             "user":{"id":"\(user)","aud":"authenticated","identities":[\(identities)],
               "email":"person@example.com","app_metadata":{"provider":"apple"},"user_metadata":{},
               "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}}
            """
    }
}

@MainActor
private final class FakeBrowser: WebAuthenticating {
    var result: Result<String, AccountError> = .success("uttr://auth-callback?code=abc")
    private(set) var opened: [URL] = []
    /// Runs while the browser is open.
    var whileOpen: (@MainActor () async -> Void)?

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        opened.append(url)
        await whileOpen?()
        guard let callback = URL(string: try result.get()) else { throw AccountError.failed }
        return callback
    }
}

@MainActor
private struct Harness {
    let storage = MemoryStorage()
    let browser = FakeBrowser()
    let server: FakeServer
    let defaults: UserDefaults = MemoryDefaults()

    init(lifetime: Int = 3600) {
        server = FakeServer(lifetime: lifetime)
    }

    func service() -> SupabaseAccountService {
        SupabaseAccountService(
            browser: browser,
            storage: storage,
            fetch: { [server] in try server.respond(to: $0) },
            defaults: defaults)
    }

    func until(_ condition: () -> Bool) async {
        while !condition() { await Task.yield() }
    }
}

private let account = UttrAccount(
    id: "6f1c2a8e-4b7d-4e0a-9c3b-2d5e8f901234", email: "person@example.com", method: .google,
    connected: [.apple, .google])

@Suite("SupabaseAccountService", .timeLimit(.minutes(1)))
@MainActor
struct SupabaseAccountServiceTests {
    @Test("signs in through the browser with PKCE and the app's redirect", arguments: SignInMethod.allCases)
    func signIn(method: SignInMethod) async throws {
        let harness = Harness()
        let service = harness.service()
        await service.restore()
        #expect(service.state == .signedOut)

        try await service.signIn(with: method)

        #expect(service.state == .signedIn(UttrAccount(
            id: account.id, email: account.email, method: method, connected: [.apple, method])))
        let url = try #require(harness.browser.opened.first)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }) { first, _ in first }
        #expect(query["provider"] == method.rawValue)
        #expect(query["redirect_to"] == "uttr://auth-callback")
        #expect(query["code_challenge"]?.isEmpty == false)
        #expect(harness.server.requests.contains { $0.contains("grant_type=pkce") })
    }

    @Test("closing the browser, or declining there, is a cancel", arguments: [
        Result<String, AccountError>.failure(.cancelled),
        .success("uttr://auth-callback?error=access_denied"),
    ])
    func cancelled(result: Result<String, AccountError>) async {
        let harness = Harness()
        harness.browser.result = result
        let service = harness.service()
        await service.restore()

        await #expect(throws: AccountError.cancelled) { try await service.signIn(with: .apple) }
        #expect(service.state == .signedOut)
    }

    @Test("a provider error or a foreign callback fails", arguments: [
        "uttr://auth-callback?error=server_error&error_description=no",
        "uttr://purchase-complete?code=abc",
    ])
    func failed(callback: String) async {
        let harness = Harness()
        harness.browser.result = .success(callback)
        let service = harness.service()
        await service.restore()

        await #expect(throws: AccountError.failed) { try await service.signIn(with: .google) }
        #expect(service.state == .signedOut)
    }

    @Test("the session and its method survive a relaunch")
    func relaunch() async throws {
        let harness = Harness()
        try await harness.service().signIn(with: .google)
        let relaunched = harness.service()

        await relaunched.restore()

        #expect(relaunched.state == .signedIn(account))
    }

    @Test("signing out works offline")
    func signOut() async throws {
        let harness = Harness()
        let service = harness.service()
        await service.restore()
        try await service.signIn(with: .apple)
        harness.server.mode = .offline

        await service.signOut()

        #expect(service.state == .signedOut)
        let relaunched = harness.service()
        await relaunched.restore()
        #expect(relaunched.state == .signedOut)
    }

    @Test("an expired session that cannot be renewed offline stays signed in")
    func offline() async throws {
        let harness = Harness(lifetime: -60)
        try await harness.service().signIn(with: .google)
        harness.server.mode = .offline
        let relaunched = harness.service()

        await relaunched.restore()
        await harness.until { harness.server.requests.contains { $0.contains("grant_type=refresh_token") } }

        #expect(relaunched.state == .signedIn(account))
    }

    @Test("an expired session the server rejects signs out")
    func rejected() async throws {
        let harness = Harness(lifetime: -60)
        try await harness.service().signIn(with: .google)
        harness.server.mode = .rejecting
        let relaunched = harness.service()

        await relaunched.restore()
        await harness.until { relaunched.state == .signedOut }
    }
}

@Suite("Access tokens", .timeLimit(.minutes(1)))
@MainActor
struct SupabaseAccessTokenTests {
    private func signedIn(_ harness: Harness) async throws -> SupabaseAccountService {
        let service = harness.service()
        await service.restore()
        try await service.signIn(with: .google)
        return service
    }

    @Test("the signed-in account gets its token, and no other")
    func token() async throws {
        let service = try await signedIn(Harness())
        #expect(try await service.accessToken(for: account.id) == "access")
        await #expect(throws: AccessTokenError.accountNotSignedIn) {
            try await service.accessToken(for: "someone-else")
        }
    }

    @Test("a session that is gone reads as signed out")
    func missing() async throws {
        let harness = Harness()
        let service = try await signedIn(harness)
        harness.storage.clear()
        await #expect(throws: AccessTokenError.accountNotSignedIn) {
            try await service.accessToken(for: account.id)
        }
    }

    @Test("a renewal the server refuses reads as signed out")
    func ended() async throws {
        let harness = Harness(lifetime: -60)
        let service = try await signedIn(harness)
        harness.server.mode = .rejecting
        await #expect(throws: AccessTokenError.accountNotSignedIn) {
            try await service.accessToken(for: account.id)
        }
    }

    @Test("a renewal that cannot be made now does not")
    func offline() async throws {
        let harness = Harness(lifetime: -60)
        let service = try await signedIn(harness)
        harness.server.mode = .offline
        do {
            _ = try await service.accessToken(for: account.id)
            Issue.record("expected the renewal to fail")
        } catch {
            #expect(!(error is AccessTokenError))
        }
    }
}

@Suite("Connecting another sign-in", .timeLimit(.minutes(1)))
@MainActor
struct SupabaseLinkingTests {
    private func signedIn(
        _ harness: Harness, with method: SignInMethod
    ) async throws -> SupabaseAccountService {
        harness.server.providers = [method.rawValue]
        let service = harness.service()
        await service.restore()
        try await service.signIn(with: method)
        return service
    }

    @Test("adds the other method and keeps the account and how it signed in", arguments: SignInMethod.allCases)
    func connect(method: SignInMethod) async throws {
        let harness = Harness()
        let first: SignInMethod = method == .apple ? .google : .apple
        let service = try await signedIn(harness, with: first)
        harness.server.providers = ["apple", "google"]

        try await service.connect(method)

        #expect(service.state == .signedIn(UttrAccount(
            id: account.id, email: account.email, method: first, connected: [.apple, .google])))
        #expect(harness.server.requests.contains {
            $0.contains("user/identities/authorize") && $0.contains("code_challenge=")
                && $0.contains("provider=\(method.rawValue)")
        })
    }

    @Test("each way it can fail changes nothing", arguments: [
        (Result<String, AccountError>.failure(.cancelled), AccountLinkError.cancelled),
        (.success("uttr://auth-callback?error=access_denied"), .cancelled),
        (.success("uttr://auth-callback?error=server_error&error_code=identity_already_exists"),
         .alreadyUsed(.google)),
        (.success("uttr://auth-callback?error=server_error"), .failed),
        (.success("uttr://purchase-complete?code=abc"), .failed),
    ])
    func failures(result: Result<String, AccountError>, expected: AccountLinkError) async throws {
        let harness = Harness()
        let service = try await signedIn(harness, with: .apple)
        let before = service.state
        harness.browser.result = result

        await #expect(throws: expected) { try await service.connect(.google) }

        #expect(service.state == before)
    }

    @Test("says so when manual linking is off")
    func disabled() async throws {
        let harness = Harness()
        let service = try await signedIn(harness, with: .apple)
        harness.server.linkingDisabled = true

        await #expect(throws: AccountLinkError.disabled) { try await service.connect(.google) }
    }

    @Test("offline is reported and keeps the customer signed in")
    func offline() async throws {
        let harness = Harness()
        let service = try await signedIn(harness, with: .apple)
        harness.server.mode = .offline

        await #expect(throws: AccountLinkError.offline) { try await service.connect(.google) }

        #expect(service.state.account?.id == account.id)
    }

    @Test("a method already connected from another Mac counts as connected")
    func alreadyMine() async throws {
        let harness = Harness()
        let service = try await signedIn(harness, with: .apple)
        harness.server.providers = ["apple", "google"]
        harness.browser.result = .success("uttr://auth-callback?error_code=identity_already_exists")

        try await service.connect(.google)

        #expect(service.state.account?.connected == [.apple, .google])
    }

    @Test("signing out while the browser is open stays signed out")
    func signedOutWhileWaiting() async throws {
        let harness = Harness()
        let service = try await signedIn(harness, with: .apple)
        harness.browser.whileOpen = { await service.signOut() }

        await #expect(throws: AccountLinkError.accountChanged) { try await service.connect(.google) }

        #expect(service.state == .signedOut)
    }
}

@Suite("Deleting the account on the server", .timeLimit(.minutes(1)))
@MainActor
struct SupabaseDeletionTests {
    private func signedIn(_ harness: Harness) async throws -> SupabaseAccountService {
        let service = harness.service()
        await service.restore()
        try await service.signIn(with: .apple)
        return service
    }

    @Test("sends only the token, then signs out")
    func deletes() async throws {
        let harness = Harness()
        let service = try await signedIn(harness)

        try await service.deleteAccount()

        #expect(service.state == .signedOut)
        let request = try #require(harness.server.deleteRequests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer access")
        #expect(request.httpBody == nil)
        #expect(request.url?.query == nil)
    }

    @Test("a refusal or a lost answer stays signed in", arguments: [
        (409, #"{"error":"active_subscription"}"#, AccountDeletionError.activeSubscription),
        (503, #"{"error":"check_failed"}"#, .checkFailed),
        (401, #"{"error":"unauthorized"}"#, .sessionEnded),
        (500, #"{"error":"delete_failed"}"#, .failed),
        (404, "not found", .failed),
        (200, "{}", .failed),
        (0, "", .offline),
    ])
    func refused(status: Int, body: String, expected: AccountDeletionError) async throws {
        let harness = Harness()
        let service = try await signedIn(harness)
        harness.server.deletion = status == 0 ? nil : (status, body)

        await #expect(throws: expected) { try await service.deleteAccount() }

        #expect(service.state.account?.id == account.id)
    }

    @Test("retrying after a lost answer finishes")
    func retry() async throws {
        let harness = Harness()
        let service = try await signedIn(harness)
        harness.server.deletion = nil
        await #expect(throws: AccountDeletionError.offline) { try await service.deleteAccount() }
        harness.server.deletion = (200, #"{"status":"deleted"}"#)

        try await service.deleteAccount()

        #expect(service.state == .signedOut)
    }

    @Test("a session that ended with the account is signed out")
    func expiredAfterDeletion() async throws {
        let harness = Harness(lifetime: -60)
        try await harness.service().signIn(with: .apple)
        harness.server.mode = .rejecting
        let service = harness.service()
        await service.restore()

        await #expect(throws: AccountDeletionError.sessionEnded) { try await service.deleteAccount() }

        await harness.until { service.state == .signedOut }
    }
}
