import Foundation

/// How a customer signs in. Both go through the browser: Apple does not support
/// native Sign in with Apple in Developer ID apps.
enum SignInMethod: String, CaseIterable, Sendable {
    case apple
    case google

    var displayName: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        }
    }
}

struct UttrAccount: Equatable, Sendable {
    /// A random UUID, lowercased. The only thing billing ever sees: never the
    /// email address or Apple's or Google's ID.
    let id: String
    let email: String?
    let method: SignInMethod
}

enum AccountState: Equatable, Sendable {
    /// The stored session has not been read yet. Nothing should act on this.
    case restoring
    case signedOut
    case signingIn(SignInMethod)
    case signedIn(UttrAccount)

    var account: UttrAccount? {
        if case .signedIn(let account) = self { account } else { nil }
    }
}

enum AccountError: LocalizedError, Equatable {
    case cancelled
    case failed

    var errorDescription: String? {
        switch self {
        case .cancelled: "Sign-in was cancelled."
        case .failed: "Couldn\u{2019}t sign in. Check your connection and try again."
        }
    }
}

/// The customer's account. Needed only to buy or restore Uttr Pro; dictation
/// never asks. Implementations must be `@Observable` so views follow `state`.
@MainActor
protocol AccountService: AnyObject {
    var state: AccountState { get }

    /// Called whenever the account is read or changes, possibly with no change.
    var onAccountChange: (@MainActor () -> Void)? { get set }

    /// Reads the stored session without waiting on the network.
    func restore() async
    /// Throws `AccountError`.
    func signIn(with method: SignInMethod) async throws
    func signOut() async
}
