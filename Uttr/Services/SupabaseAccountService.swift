import Auth
import Foundation
import Observation

/// Public values: the publishable key identifies the project and grants nothing
/// that row-level security does not. Secret and service keys never belong here.
enum SupabaseProject {
    static let authURL = URL(string: "https://pnwgvugtffgluvkhgcaz.supabase.co/auth/v1")!
    static let publishableKey = "sb_publishable_h9L9jL-F_BzjeO_hoidpyg_Nb_iy-mM"
    static let callbackScheme = "uttr"
    static let redirectURL = URL(string: "uttr://auth-callback")!
    static let minutesURL = URL(
        string: "https://pnwgvugtffgluvkhgcaz.supabase.co/functions/v1/minutes")!
    static let deleteAccountURL = URL(
        string: "https://pnwgvugtffgluvkhgcaz.supabase.co/functions/v1/delete-account")!
}

/// `AccountService` on Supabase Auth, using PKCE in the system browser sheet.
/// The session lives in the Keychain. No logger is given to the SDK, which
/// would otherwise log tokens and callback URLs.
@MainActor @Observable
final class SupabaseAccountService: AccountService, AccessTokenProviding {
    private(set) var state: AccountState = .restoring
    @ObservationIgnored var onAccountChange: (@MainActor () -> Void)?

    @ObservationIgnored private let client: AuthClient
    @ObservationIgnored private let browser: any WebAuthenticating
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let fetch: AuthClient.FetchHandler
    @ObservationIgnored private var events: Task<Void, Never>?

    /// Supabase's user only records the first method an account used.
    private static let methodKey = "com.uttr.signInMethod"

    init(
        browser: any WebAuthenticating = SystemWebAuthenticator(),
        storage: any AuthLocalStorage = KeychainLocalStorage(service: "com.uttr.app.auth"),
        fetch: @escaping AuthClient.FetchHandler = { try await URLSession.shared.data(for: $0) },
        defaults: UserDefaults = .standard
    ) {
        self.browser = browser
        self.defaults = defaults
        self.fetch = fetch
        self.client = AuthClient(
            url: SupabaseProject.authURL,
            headers: ["apikey": SupabaseProject.publishableKey],
            flowType: .pkce,
            redirectToURL: SupabaseProject.redirectURL,
            localStorage: storage,
            fetch: fetch,
            emitLocalSessionAsInitialSession: true
        )
    }

    /// Shares nothing with the customer's real sign-in.
    static func isolated() -> SupabaseAccountService {
        SupabaseAccountService(
            storage: KeychainLocalStorage(service: "com.uttr.app.auth.tests"),
            defaults: UserDefaults(suiteName: "com.uttr.app.tests") ?? .standard)
    }

    deinit {
        events?.cancel()
    }

    func restore() async {
        guard events == nil else { return }
        apply(client.currentSession)

        let changes = client.authStateChanges
        events = Task { [weak self] in
            for await _ in changes {
                guard let self else { return }
                // A sign-in in progress sets its own result.
                if case .signingIn = state { continue }
                // Storage, not the event's payload, which may be out of date.
                apply(client.currentSession)
            }
        }

        // Renews an expired session. Offline this fails and the customer stays
        // signed in; a rejected session is removed, which signs them out.
        Task { [client] in _ = try? await client.session }
    }

    func signIn(with method: SignInMethod) async throws {
        if case .signingIn = state { return }
        state = .signingIn(method)
        do {
            let session = try await client.signInWithOAuth(
                provider: method == .apple ? .apple : .google,
                redirectTo: SupabaseProject.redirectURL,
                // Without this Google silently reuses the last account.
                queryParams: method == .google ? [(name: "prompt", value: "select_account")] : []
            ) { [browser] url in
                let callback = try await browser.authenticate(
                    url: url, callbackScheme: SupabaseProject.callbackScheme)
                try Self.check(callback)
                return callback
            }
            defaults.set(method.rawValue, forKey: Self.methodKey)
            apply(session)
        } catch {
            apply(client.currentSession)
            throw (error as? AccountError) ?? .failed
        }
    }

    func signOut() async {
        // `.local` keeps the customer's other Macs signed in. The stored session
        // is removed before the server is told, so this works offline too.
        try? await client.signOut(scope: .local)
        apply(client.currentSession)
    }

    // MARK: - Access token

    func accessToken(for accountID: String) async throws -> String {
        guard state.account?.id == accountID else { throw AccessTokenError.accountNotSignedIn }
        // Renews an expired session.
        let session: Session
        do {
            session = try await client.session
        } catch let error as AuthError where Self.isSessionOver(error) {
            throw AccessTokenError.accountNotSignedIn
        }
        guard session.user.id.uuidString.lowercased() == accountID, state.account?.id == accountID else {
            throw AccessTokenError.accountNotSignedIn
        }
        return session.accessToken
    }

    /// Missing or ended, as opposed to a renewal that may work next time.
    private static func isSessionOver(_ error: AuthError) -> Bool {
        if error == .sessionMissing || error == .refreshDiscarded { return true }
        return [.sessionNotFound, .sessionExpired, .refreshTokenNotFound, .refreshTokenAlreadyUsed, .userNotFound]
            .contains(error.errorCode)
    }

    // MARK: - Connecting another sign-in

    func connect(_ method: SignInMethod) async throws {
        guard let account = state.account else { throw AccountLinkError.accountChanged }
        do {
            let link = try await client.getLinkIdentityURL(
                provider: method == .apple ? .apple : .google,
                redirectTo: SupabaseProject.redirectURL,
                queryParams: method == .google ? [(name: "prompt", value: "select_account")] : [])
            let callback = try await browser.authenticate(
                url: link.url, callbackScheme: SupabaseProject.callbackScheme)
            try Self.checkLink(callback, method: method)
            // Exchanging the code would sign back in someone who signed out
            // while the browser was open.
            guard state.account?.id == account.id else { throw AccountLinkError.accountChanged }
            _ = try await client.session(from: callback)
            apply(client.currentSession)
        } catch {
            let failure = Self.linkError(error, method: method)
            if failure == .alreadyUsed(method) {
                // It may be this account's already, connected on another Mac.
                _ = try? await client.refreshSession()
                apply(client.currentSession)
                if state.account?.id == account.id, state.account?.connected.contains(method) == true {
                    return
                }
            }
            throw failure
        }
    }

    private static func checkLink(_ callback: URL, method: SignInMethod) throws {
        guard isAuthCallback(callback) else { throw AccountLinkError.failed }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        switch value("error_code") {
        case ErrorCode.identityAlreadyExists.rawValue: throw AccountLinkError.alreadyUsed(method)
        case ErrorCode.manualLinkingDisabled.rawValue: throw AccountLinkError.disabled
        default: break
        }
        if value("error") == "access_denied" { throw AccountLinkError.cancelled }
        if value("error") != nil || value("code") == nil { throw AccountLinkError.failed }
    }

    private static func linkError(_ error: any Error, method: SignInMethod) -> AccountLinkError {
        switch error {
        case let error as AccountLinkError: error
        case AccountError.cancelled: .cancelled
        case let error as AuthError where error.errorCode == .identityAlreadyExists: .alreadyUsed(method)
        case let error as AuthError where error.errorCode == .manualLinkingDisabled: .disabled
        case is URLError: .offline
        default: .failed
        }
    }

    // MARK: - Deleting the account

    func deleteAccount() async throws {
        guard let account = state.account else { throw AccountDeletionError.sessionEnded }
        let accessToken: String
        do {
            accessToken = try await client.session.accessToken
        } catch is URLError {
            throw AccountDeletionError.offline
        } catch {
            apply(client.currentSession)
            throw AccountDeletionError.sessionEnded
        }
        guard storedAccountID == account.id else { throw AccountDeletionError.sessionEnded }

        // No body: the function only believes the token.
        var request = URLRequest(url: SupabaseProject.deleteAccountURL, timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseProject.publishableKey, forHTTPHeaderField: "apikey")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw AccountDeletionError.offline
        }
        try Self.checkDeletion(data, response)

        // Not someone who signed in while this was in flight.
        guard storedAccountID == account.id else { return }
        defaults.removeObject(forKey: Self.methodKey)
        await signOut()
    }

    private var storedAccountID: String? {
        client.currentSession?.user.id.uuidString.lowercased()
    }

    private static func checkDeletion(_ data: Data, _ response: URLResponse) throws {
        let body = try? JSONDecoder().decode([String: String].self, from: data)
        switch ((response as? HTTPURLResponse)?.statusCode, body?["status"] ?? body?["error"]) {
        case (200, "deleted"): return
        case (409, "active_subscription"): throw AccountDeletionError.activeSubscription
        case (503, "check_failed"): throw AccountDeletionError.checkFailed
        case (401, _): throw AccountDeletionError.sessionEnded
        default: throw AccountDeletionError.failed
        }
    }

    private static func isAuthCallback(_ url: URL) -> Bool {
        url.scheme?.lowercased() == SupabaseProject.redirectURL.scheme
            && url.host?.lowercased() == SupabaseProject.redirectURL.host
    }

    private static func check(_ callback: URL) throws {
        guard isAuthCallback(callback) else { throw AccountError.failed }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        if items?.contains(where: { $0.name == "error" && $0.value == "access_denied" }) == true {
            throw AccountError.cancelled
        }
    }

    private func apply(_ session: Session?) {
        if let user = session?.user {
            let stored = defaults.string(forKey: Self.methodKey)
                ?? user.appMetadata["provider"]?.stringValue
            let method = stored.flatMap(SignInMethod.init(rawValue:)) ?? .apple
            let providers = (user.identities?.map(\.provider) ?? [])
                + (user.appMetadata["providers"]?.arrayValue?.compactMap(\.stringValue) ?? [])
            state = .signedIn(UttrAccount(
                id: user.id.uuidString.lowercased(),
                email: user.email,
                method: method,
                connected: Set(providers.compactMap(SignInMethod.init(rawValue:))).union([method])
            ))
        } else {
            state = .signedOut
        }
        onAccountChange?()
    }
}
