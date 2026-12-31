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
        storedAccount = UttrAccount(id: accountID, email: "person@example.com", method: method)
        await restore()
    }

    func signOut() async {
        storedAccount = nil
        set(.signedOut)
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
