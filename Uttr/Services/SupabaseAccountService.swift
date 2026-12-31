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
}

/// `AccountService` on Supabase Auth, using PKCE in the system browser sheet.
/// The session lives in the Keychain. No logger is given to the SDK, which
/// would otherwise log tokens and callback URLs.
@MainActor @Observable
final class SupabaseAccountService: AccountService {
    private(set) var state: AccountState = .restoring
    @ObservationIgnored var onAccountChange: (@MainActor () -> Void)?

    @ObservationIgnored private let client: AuthClient
    @ObservationIgnored private let browser: any WebAuthenticating
    @ObservationIgnored private let defaults: UserDefaults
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

    private static func check(_ callback: URL) throws {
        guard callback.scheme?.lowercased() == SupabaseProject.redirectURL.scheme,
              callback.host?.lowercased() == SupabaseProject.redirectURL.host
        else { throw AccountError.failed }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems
        if items?.contains(where: { $0.name == "error" && $0.value == "access_denied" }) == true {
            throw AccountError.cancelled
        }
    }

    private func apply(_ session: Session?) {
        if let user = session?.user {
            let stored = defaults.string(forKey: Self.methodKey)
                ?? user.appMetadata["provider"]?.stringValue
            state = .signedIn(UttrAccount(
                id: user.id.uuidString.lowercased(),
                email: user.email,
                method: stored.flatMap(SignInMethod.init(rawValue:)) ?? .apple
            ))
        } else {
            state = .signedOut
        }
        onAccountChange?()
    }
}
