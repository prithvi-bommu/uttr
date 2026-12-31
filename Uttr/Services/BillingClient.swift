import Combine
import EntitlementKitCore
import EntitlementKitRevenueCat
import Foundation
import RevenueCat

/// The billing provider calls the payment gateway makes, so it can be tested
/// without configuring the RevenueCat SDK.
@MainActor
protocol BillingClient: AnyObject {
    var status: EntitlementStatus { get }
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> { get }
    /// The customer this Mac is billed as: an account ID, or an anonymous one.
    var appUserID: String { get }
    func configure() async
    /// Returns `false`, changing nothing, when the switch failed.
    @discardableResult func adopt(appUserID: String) async -> Bool
    func logOut() async
    @discardableResult func refresh() async -> Bool
    func redeem(url: URL) async -> RedemptionResult
    /// Where RevenueCat says this customer manages their subscription. It has
    /// none for some Stripe subscriptions.
    func managementURL() async -> URL?
}

extension RevenueCatEntitlementGateway: BillingClient {
    var statusUpdates: AnyPublisher<EntitlementStatus, Never> {
        $status.eraseToAnyPublisher()
    }

    func adopt(appUserID: String) async -> Bool {
        if case .loggedIn = await logIn(appUserID: appUserID) { true } else { false }
    }

    func managementURL() async -> URL? {
        guard Purchases.isConfigured else { return nil }
        return try? await Purchases.shared.customerInfo().managementURL
    }
}
