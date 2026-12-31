import Foundation
import Observation
@testable import Uttr

@MainActor @Observable
final class FakeAccountService: AccountService {
    var state: AccountState
    @ObservationIgnored var onAccountChange: (@MainActor () -> Void)?

    /// What the next sign-in does.
    var signInError: AccountError?
    var accountID = "account-1"
    /// What `restore()` finds in storage.
    var storedAccount: UttrAccount?
    private(set) var signInMethods: [SignInMethod] = []
    var connectError: AccountLinkError?
    var deletionError: AccountDeletionError?
    /// Runs while a deletion is waiting for the server.
    var duringDeletion: (@MainActor () async -> Void)?

    init(state: AccountState = .signedOut) {
        self.state = state
        storedAccount = state.account
    }

    func restore() async {
        set(storedAccount.map(AccountState.signedIn) ?? .signedOut)
    }

    func signIn(with method: SignInMethod) async throws {
        signInMethods.append(method)
        set(.signingIn(method))
        if let signInError {
            set(.signedOut)
            throw signInError
        }
        storedAccount = UttrAccount(
            id: accountID, email: "person@example.com", method: method, connected: [method])
        await restore()
    }

    func signOut() async {
        storedAccount = nil
        set(.signedOut)
    }

    func connect(_ method: SignInMethod) async throws {
        if let connectError { throw connectError }
        storedAccount?.connected.insert(method)
        await restore()
    }

    func deleteAccount() async throws {
        let deleting = state.account?.id
        await duringDeletion?()
        if let deletionError { throw deletionError }
        guard storedAccount?.id == deleting else { return }
        await signOut()
    }

    /// The server rejected the stored session.
    func expireSession() {
        storedAccount = nil
        set(.signedOut)
    }

    private func set(_ newState: AccountState) {
        state = newState
        onAccountChange?()
    }
}
