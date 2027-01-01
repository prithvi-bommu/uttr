import Observation

/// The plan picker's flow. Choosing a plan while signed out asks for sign-in
/// first, then carries on to checkout for that plan.
@MainActor @Observable
final class PaywallModel {
    private(set) var products: [SubscriptionProduct] = []
    private(set) var isLoading = true
    private(set) var planAwaitingSignIn: SubscriptionProduct?
    private(set) var checkoutStarted = false
    private(set) var errorMessage: String?
    private(set) var packAwaitingSignIn: MinutePack?
    private(set) var packCheckoutStarted = false
    private(set) var packErrorMessage: String?

    private let paymentGateway: any PaymentGateway

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
    }

    var account: any AccountService { paymentGateway.account }

    var minutes: MinutesModel { paymentGateway.minutes }
    var minutesErrorMessage: String? { packErrorMessage ?? minutes.errorMessage }

    func load() async {
        products = await paymentGateway.availableProducts()
        isLoading = false
        await minutes.refresh()
    }

    func choose(_ pack: MinutePack) async {
        packErrorMessage = nil
        planAwaitingSignIn = nil
        guard account.state.account != nil else {
            packAwaitingSignIn = pack
            return
        }
        await checkout(pack)
    }

    /// The balance went up, so checkout is over.
    func packArrived() {
        packCheckoutStarted = false
    }

    func choose(_ product: SubscriptionProduct) async {
        errorMessage = nil
        packAwaitingSignIn = nil
        guard account.state.account != nil else {
            planAwaitingSignIn = product
            return
        }
        await checkout(product)
    }

    func signIn(with method: SignInMethod) async {
        errorMessage = nil
        do {
            try await account.signIn(with: method)
        } catch AccountError.cancelled {
            return
        } catch {
            if packAwaitingSignIn != nil {
                packErrorMessage = error.localizedDescription
            } else {
                errorMessage = error.localizedDescription
            }
            return
        }
        if let pack = packAwaitingSignIn, account.state.account != nil {
            packAwaitingSignIn = nil
            await checkout(pack)
        }
        // Nil if the customer backed out while the browser was open.
        guard let product = planAwaitingSignIn, account.state.account != nil else { return }
        planAwaitingSignIn = nil
        await checkout(product)
    }

    func abandonSignIn() {
        planAwaitingSignIn = nil
        packAwaitingSignIn = nil
    }

    private func checkout(_ pack: MinutePack) async {
        do {
            if case .pending = try await paymentGateway.purchasePack(pack) {
                packCheckoutStarted = true
            }
        } catch {
            packErrorMessage = error.localizedDescription
        }
    }

    private func checkout(_ product: SubscriptionProduct) async {
        do {
            if case .pending = try await paymentGateway.purchase(product) {
                checkoutStarted = true
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
