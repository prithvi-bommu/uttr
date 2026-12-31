import Auth
import Foundation
import Observation
import Testing
@testable import UttrMobile

@MainActor @Observable
private final class FakeAccountService: AccountService {
    var state = AccountState.signedOut
    var onAccountChange: (@MainActor () -> Void)?
    var failure: (any Error)?
    var connected: Set<SignInMethod> = [.apple]

    func restore() async {}
    func signIn(with method: SignInMethod) async throws {
        if let failure { throw failure }
        state = .signedIn(UttrAccount(id: "id", email: "person@example.com", method: method, connected: connected))
    }
    func signOut() async { state = .signedOut }
    func connect(_ method: SignInMethod) async throws {
        if let failure { throw failure }
        connected.insert(method)
        try await signIn(with: .apple)
    }
    func deleteAccount() async throws {
        if let failure { throw failure }
        state = .signedOut
    }
}

private final class FakeBrowser: WebAuthenticating {
    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try #require(URL(string: "\(callbackScheme)://auth-callback?code=abc"))
    }
}

@MainActor
@Suite("Account")
struct AccountTests {
    private let service = FakeAccountService()
    private var model: AccountModel { AccountModel(service: service) }

    @Test("Signs in, connects the other sign-in, and signs out")
    func signsIn() async {
        let model = model
        #expect(model.summary == "Not signed in")
        #expect(model.unconnected.isEmpty)
        await model.signIn(with: .apple)
        #expect(model.summary == "person@example.com")
        #expect(model.unconnected == [.google])
        await model.connect(.google)
        #expect(model.unconnected.isEmpty)
        #expect(model.message?.contains("Google is connected") == true)
        await model.signOut()
        #expect(model.state == .signedOut)
        #expect(model.message == nil)
    }

    @Test("Closing the sign-in sheet says nothing; a failure says why")
    func failures() async {
        let model = model
        service.failure = AccountError.cancelled
        await model.signIn(with: .google)
        #expect(model.message == nil)
        service.failure = AccountError.failed
        await model.signIn(with: .google)
        #expect(model.message == AccountError.failed.errorDescription)
        #expect(!model.isBusy)
    }

    @Test("Deleting is refused while subscribed, says where to cancel, and stays signed in")
    func deletion() async {
        let model = model
        await model.signIn(with: .apple)
        service.failure = AccountDeletionError.activeSubscription
        await model.deleteAccount()
        #expect(model.state.account != nil)
        #expect(model.message?.contains("on your Mac") == true)
        service.failure = nil
        await model.deleteAccount()
        #expect(model.state == .signedOut)
        #expect(model.message == "Your account was deleted.")
    }

    @Test("The sign-in is kept in the iPhone's Keychain until sign-out")
    func persists() async throws {
        let name = "tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func service() -> SupabaseAccountService {
            SupabaseAccountService(
                browser: FakeBrowser(), storage: KeychainLocalStorage(service: name),
                fetch: { try Self.answer($0) }, defaults: defaults)
        }
        let first = service()
        await first.restore()
        #expect(first.state == .signedOut)
        try await first.signIn(with: .google)
        let id = try #require(first.state.account?.id)
        #expect(id == "6f1c2a8e-4b7d-4e0a-9c3b-2d5e8f901234")

        let relaunched = service()
        await relaunched.restore()
        #expect(relaunched.state.account?.id == id)
        #expect(relaunched.state.account?.method == .google)
        await relaunched.signOut()
        let last = service()
        await last.restore()
        #expect(last.state == .signedOut)
    }

    /// Supabase's server, as far as signing in and out goes.
    nonisolated private static func answer(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let session = """
            {"access_token":"access","token_type":"bearer","expires_in":3600,
             "expires_at":\(Int(Date().timeIntervalSince1970) + 3600),"refresh_token":"refresh",
             "user":{"id":"6F1C2A8E-4B7D-4E0A-9C3B-2D5E8F901234","aud":"authenticated",
               "email":"person@example.com","app_metadata":{"provider":"google"},"user_metadata":{},
               "created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}}
            """
        let isLogout = url.path.hasSuffix("/logout")
        let response = try #require(HTTPURLResponse(
            url: url, statusCode: isLogout ? 204 : 200, httpVersion: nil, headerFields: nil))
        return (Data((isLogout ? "" : session).utf8), response)
    }
}
