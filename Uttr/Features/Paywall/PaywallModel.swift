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

    private let paymentGateway: any PaymentGateway

    init(paymentGateway: any PaymentGateway) {
        self.paymentGateway = paymentGateway
    }

    var account: any AccountService { paymentGateway.account }

    func load() async {
        products = await paymentGateway.availableProducts()
        isLoading = false
    }

    func choose(_ product: SubscriptionProduct) async {
        errorMessage = nil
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
            errorMessage = error.localizedDescription
            return
        }
        // Nil if the customer backed out while the browser was open.
        guard let product = planAwaitingSignIn, account.state.account != nil else { return }
        planAwaitingSignIn = nil
        await checkout(product)
    }

    func abandonSignIn() {
        planAwaitingSignIn = nil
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
