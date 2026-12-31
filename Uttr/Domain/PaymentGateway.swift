import Foundation

@MainActor
protocol PaymentGateway: AnyObject {
    var subscriptionStatus: SubscriptionStatus { get }

    /// The account that purchases belong to.
    var account: any AccountService { get }

    /// Where the customer manages an existing subscription. `nil` when the
    /// build has no portal configured.
    var subscriptionManagementURL: URL? { get }

    func configure() async
    /// Throws `PaymentError.signInRequired` when signed out.
    func purchase(_ product: SubscriptionProduct) async throws -> PurchaseResult
    /// Asks the provider what the signed-in account owns. Throws
    /// `PaymentError.signInRequired` when signed out.
    func restorePurchases() async throws -> RestoreResult
    /// Makes billing follow the account, such as after signing out.
    func syncAccount() async
    func availableProducts() async -> [SubscriptionProduct]

    /// Handles a custom-scheme URL routed from the app delegate. Checkout runs
    /// in the browser, so entitlements arrive through a redemption callback
    /// rather than a purchase return value.
    ///
    /// Returns the outcome so callers — and tests — can tell a URL that was
    /// never ours from one that was routed and then failed.
    func handleCallbackURL(_ url: URL) async -> RedemptionOutcome
}
