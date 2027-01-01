import Observation

/// The account actions Subscription settings offers.
@MainActor @Observable
final class AccountSectionModel {
    private(set) var message: String?
    private(set) var isRestoring = false
    /// Connecting or deleting.
    private(set) var isBusy = false
    /// Deleting was refused until the subscription is cancelled.
    private(set) var mustCancelFirst = false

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

    func connect(_ method: SignInMethod) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        do {
            try await account.connect(method)
            message = "\(method.displayName) is connected. Either sign-in now opens this account."
        } catch AccountLinkError.cancelled {
            return
        } catch {
            message = error.localizedDescription
        }
    }

    /// What the confirmation says before deleting.
    var deletionWarning: String {
        var warning = "Your account, email address and connected sign-ins are deleted. This "
            + "can\u{2019}t be undone. RevenueCat and Stripe keep records of your purchases."
        if case .subscribed(_, let expires, false) = paymentGateway.subscriptionStatus {
            warning += "\n\nUttr Pro ends now, although your plan runs until "
                + "\(expires.formatted(date: .abbreviated, time: .omitted))."
        } else if paymentGateway.subscriptionStatus.hasPremiumAccess {
            warning += "\n\nAny time left on a cancelled plan is lost: Uttr Pro ends now."
        }
        if let minutes = paymentGateway.minutes.deletionWarning {
            warning += "\n\n" + minutes
        }
        return warning
    }

    func deleteAccount() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        message = nil
        mustCancelFirst = false
        do {
            try await account.deleteAccount()
            await paymentGateway.syncAccount()
            message = "Your account was deleted."
        } catch AccountDeletionError.activeSubscription {
            await paymentGateway.refreshManagementURL()
            mustCancelFirst = true
            message = AccountDeletionError.activeSubscription.errorDescription
        } catch {
            message = error.localizedDescription
        }
    }

    func signOut() async {
        message = nil
        mustCancelFirst = false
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
        } catch {
            message = error.localizedDescription
        }
    }
}
