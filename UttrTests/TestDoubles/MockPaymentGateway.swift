import Foundation
@testable import Uttr

@MainActor
final class MockPaymentGateway: PaymentGateway {
    var subscriptionStatus: SubscriptionStatus = .free
    var subscriptionManagementURL: URL?
    let account: any AccountService = FakeAccountService()
    private(set) lazy var minutes = MinutesModel.offline(account: account)
    var purchasedPacks: [MinutePack] = []
    var restoreResult: RestoreResult = .restored
    var syncCount = 0

    func refreshManagementURL() async {}
    var productsToReturn: [SubscriptionProduct] = []
    var purchaseResult: PurchaseResult = .success
    var purchaseError: PaymentError?
    var restoreError: PaymentError?
    var configureCalled = false
    var purchasedProducts: [SubscriptionProduct] = []
    var restoreCalled = false
    var handledCallbackURLs: [URL] = []
    var callbackOutcome: RedemptionOutcome = .notForThisApp

    func configure() async {
        configureCalled = true
    }

    func purchase(_ product: SubscriptionProduct) async throws -> PurchaseResult {
        purchasedProducts.append(product)
        if let error = purchaseError {
            throw error
        }
        return purchaseResult
    }

    func purchasePack(_ pack: MinutePack) async throws -> PurchaseResult {
        purchasedPacks.append(pack)
        if let purchaseError { throw purchaseError }
        return purchaseResult
    }

    func restorePurchases() async throws -> RestoreResult {
        restoreCalled = true
        if let error = restoreError {
            throw error
        }
        return restoreResult
    }

    func syncAccount() async {
        syncCount += 1
    }

    func availableProducts() async -> [SubscriptionProduct] {
        productsToReturn
    }

    func handleCallbackURL(_ url: URL) async -> RedemptionOutcome {
        handledCallbackURLs.append(url)
        return callbackOutcome
    }
}
