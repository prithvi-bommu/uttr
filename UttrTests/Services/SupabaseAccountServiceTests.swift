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
        let status = mode == .rejecting ? 400 : 200
        let body = mode == .rejecting
            ? #"{"error_code":"refresh_token_not_found","msg":"gone"}"#
            : """
            {"access_token":"access","token_type":"bearer","expires_in":\(lifetime),
             "expires_at":\(Int(Date().timeIntervalSince1970) + lifetime),"refresh_token":"refresh",
             "user":{"id":"6F1C2A8E-4B7D-4E0A-9C3B-2D5E8F901234","aud":"authenticated",
               "email":"person@example.com","app_metadata":{"provider":"apple"},"user_metadata":{},
               "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}}
            """
        guard let response = HTTPURLResponse(
            url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { throw URLError(.badServerResponse) }
        return (Data(body.utf8), response)
    }
}

@MainActor
private final class FakeBrowser: WebAuthenticating {
    var result: Result<String, AccountError> = .success("uttr://auth-callback?code=abc")
    private(set) var opened: [URL] = []

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        opened.append(url)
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
    id: "6f1c2a8e-4b7d-4e0a-9c3b-2d5e8f901234", email: "person@example.com", method: .google)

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

        #expect(service.state == .signedIn(
            UttrAccount(id: account.id, email: account.email, method: method)))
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
