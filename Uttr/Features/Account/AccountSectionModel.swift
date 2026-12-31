import Observation

/// Sign-in, sign-out and restore, as Subscription settings offers them.
@MainActor @Observable
final class AccountSectionModel {
    private(set) var message: String?
    private(set) var isRestoring = false

    private let paymentGateway: any PaymentGateway

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
    }

    var account: any AccountService { paymentGateway.account }

    /// Signing in here is how a customer restores, so it restores too.
    func signIn(with method: SignInMethod) async {
        message = nil
        do {
            try await account.signIn(with: method)
        } catch AccountError.cancelled {
            return
        } catch {
            message = error.localizedDescription
            return
        }
        await restore()
    }

    func signOut() async {
        message = nil
        await account.signOut()
        await paymentGateway.syncAccount()
    }

    func restore() async {
        guard !isRestoring else { return }
        isRestoring = true
        defer { isRestoring = false }
        message = nil
        do {
            switch try await paymentGateway.restorePurchases() {
            case .restored:
                message = "Uttr Pro is active."
            case .nothingFound(let account):
                message = "No subscription for \(account.email ?? "this account"), signed in with "
                    + "\(account.method.displayName). Did you sign in another way when you bought it?"
            }
        } catch PaymentError.networkError {
            message = "Couldn\u{2019}t check your subscription. Check your connection and try again."
        } catch {
            message = error.localizedDescription
        }
    }
}
