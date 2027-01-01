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
    /// The method used to sign in on this Mac.
    let method: SignInMethod
    /// Every method that reaches this account, including `method`.
    var connected: Set<SignInMethod> = []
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

/// Why another sign-in was not connected. Nothing changed in any of these.
enum AccountLinkError: LocalizedError, Equatable {
    case cancelled
    /// That sign-in already belongs to a different account. They are never merged.
    case alreadyUsed(SignInMethod)
    /// Manual linking is off in Supabase.
    case disabled
    case offline
    case accountChanged
    case failed

    var errorDescription: String? {
        switch self {
        case .cancelled: "Connecting was cancelled."
        case .alreadyUsed(let method):
            "That \(method.displayName) sign-in already belongs to another Uttr account. Nothing was changed."
        case .disabled: "Connecting another sign-in isn\u{2019}t available yet."
        case .offline: "Couldn\u{2019}t connect. Check your connection and try again."
        case .accountChanged: "Your account changed. Try again."
        case .failed: "Couldn\u{2019}t connect that sign-in. Please try again."
        }
    }
}

enum AccountDeletionError: LocalizedError, Equatable {
    case activeSubscription
    case checkFailed
    /// The answer never arrived, so the account may or may not be gone.
    case offline
    case sessionEnded
    case failed

    var errorDescription: String? {
        switch self {
        case .activeSubscription: "Cancel your subscription first, then delete your account."
        case .checkFailed:
            "Couldn\u{2019}t check your subscription, so nothing was deleted. Try again in a few minutes."
        case .offline:
            "Couldn\u{2019}t reach the server. Your account may not have been deleted. "
                + "Check your connection and try again."
        case .sessionEnded: "Your sign-in has expired. Sign in again, then delete your account."
        case .failed: "Couldn\u{2019}t delete your account. Try again in a few minutes."
        }
    }
}

enum AccessTokenError: Error, Equatable {
    case accountNotSignedIn
}

/// A fresh access token for our own servers. Use it for the one request and
/// keep it nowhere else.
@MainActor
protocol AccessTokenProviding: AnyObject, Sendable {
    /// Throws unless `accountID` is the account signed in.
    func accessToken(for accountID: String) async throws -> String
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
    /// Adds another way to sign in to this account, whose ID does not change.
    /// Throws `AccountLinkError`.
    func connect(_ method: SignInMethod) async throws
    /// Deletes the account on the server and signs out here. Throws
    /// `AccountDeletionError`, staying signed in.
    func deleteAccount() async throws
}
