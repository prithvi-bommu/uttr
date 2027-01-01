import Foundation
import Testing
@testable import Uttr

@MainActor
private final class Harness {
    let account: FakeAccountService
    let billing = FakeBillingClient()
    private(set) var opened: [URL] = []
    private(set) var pauses: [Duration] = []
    let defaults: UserDefaults

    init(account: FakeAccountService = FakeAccountService()) {
        self.account = account
        defaults = MemoryDefaults()
    }

    lazy var gateway = EntitlementKitPaymentGateway(
        pricingConfig: PricingConfig(
            webPurchaseLink: "https://pay.rev.cat/sandbox/token/",
            callbackScheme: "rc-test",
            packageIDsByPlanID: ["annual": "$rc_annual", "monthly": "$rc_monthly"],
            displayPrices: ["annual": "$39", "monthly": "$6"]),
        account: account,
        billingClient: billing,
        defaults: defaults,
        openURL: { [unowned self] in opened.append($0) },
        pause: { [unowned self] in pauses.append($0) })

    func signedIn(_ method: SignInMethod = .apple) async throws {
        try await account.signIn(with: method)
        await gateway.syncAccount()
    }

    var monthly: SubscriptionProduct {
        SubscriptionProduct(
            id: "monthly", plan: .monthly, localizedPrice: "$6", localizedPeriod: "month",
            hasFreeTrial: true, trialDuration: "3 days")
    }

    func until(_ condition: () -> Bool) async {
        while !condition() { await Task.yield() }
    }
}

private let monthlyCheckout = "https://pay.rev.cat/sandbox/token/account-1?package_id=$rc_monthly"

private func checkoutReturn() throws -> URL {
    try #require(URL(string: "uttr://purchase-complete"))
}

@Suite("Paywall sign-in", .timeLimit(.minutes(1)))
@MainActor
struct PaywallSignInTests {
    @Test("choosing a plan signed out asks for sign-in, then checks out that plan",
          arguments: SignInMethod.allCases)
    func resumes(method: SignInMethod) async {
        let harness = Harness()
        let model = PaywallModel(paymentGateway: harness.gateway)

        await model.choose(harness.monthly)
        #expect(model.planAwaitingSignIn?.plan == .monthly)
        #expect(harness.opened.isEmpty)

        await model.signIn(with: method)

        #expect(harness.account.signInMethods == [method])
        #expect(harness.opened.map(\.absoluteString) == [monthlyCheckout])
        #expect(model.checkoutStarted)
        #expect(model.planAwaitingSignIn == nil)
        #expect(harness.billing.appUserID == "account-1")
    }

    @Test("a cancelled sign-in stays quiet and opens nothing", arguments: SignInMethod.allCases)
    func cancelled(method: SignInMethod) async {
        let harness = Harness()
        harness.account.signInError = .cancelled
        let model = PaywallModel(paymentGateway: harness.gateway)

        await model.choose(harness.monthly)
        await model.signIn(with: method)

        #expect(model.errorMessage == nil)
        #expect(model.planAwaitingSignIn != nil)
        #expect(harness.opened.isEmpty)
    }

    @Test("a failed sign-in says so and opens nothing", arguments: SignInMethod.allCases)
    func failed(method: SignInMethod) async {
        let harness = Harness()
        harness.account.signInError = .failed
        let model = PaywallModel(paymentGateway: harness.gateway)

        await model.choose(harness.monthly)
        await model.signIn(with: method)

        #expect(model.errorMessage != nil)
        #expect(harness.opened.isEmpty)
    }

    @Test("an account that already subscribes is not sent to checkout again")
    func alreadySubscribed() async {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        let model = PaywallModel(paymentGateway: harness.gateway)

        await model.choose(harness.monthly)
        await model.signIn(with: .google)

        #expect(harness.opened.isEmpty)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    // The purchase link itself lets a customer buy again, so only the app
    // stands between a subscriber and a second subscription.
    @Test("a signed-in subscriber's purchase opens no checkout")
    func subscriberPurchase() async throws {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try await harness.account.signIn(with: .apple)

        #expect(try await harness.gateway.purchase(harness.monthly) == .success)
        #expect(harness.opened.isEmpty)
    }

    @Test("checkout cannot start signed out")
    func blockedSignedOut() async {
        let harness = Harness()

        await #expect(throws: PaymentError.signInRequired) {
            _ = try await harness.gateway.purchase(harness.monthly)
        }
        #expect(harness.opened.isEmpty)
    }
}

@Suite("Checkout checks before charging", .timeLimit(.minutes(1)))
@MainActor
struct CheckoutGuardTests {
    @Test("a subscription just bought on another Mac is found, not bought again")
    func boughtElsewhere() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro

        let result = try await harness.gateway.purchase(harness.monthly)

        guard case .success = result else { return #expect(Bool(false), "opened checkout") }
        #expect(harness.opened.isEmpty)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    @Test("a billing switch that failed stops checkout")
    func switchFailed() async throws {
        let harness = Harness()
        harness.billing.isOffline = true
        try await harness.account.signIn(with: .apple)

        await #expect(throws: PaymentError.networkError) {
            _ = try await harness.gateway.purchase(harness.monthly)
        }
        #expect(harness.opened.isEmpty)
    }

    @Test("a refresh that failed stops checkout")
    func refreshFailed() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.refreshFails = true
        let model = PaywallModel(paymentGateway: harness.gateway)

        await model.choose(harness.monthly)

        #expect(model.errorMessage == PaymentError.networkError.errorDescription)
        #expect(!model.checkoutStarted)
        #expect(harness.opened.isEmpty)
    }

    @Test("signing out while the subscription is being checked stops checkout")
    func signedOutWhileWaiting() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.duringRefresh = { await harness.account.signOut() }

        await #expect(throws: PaymentError.accountChanged) {
            _ = try await harness.gateway.purchase(harness.monthly)
        }
        #expect(harness.opened.isEmpty)
    }
}

@Suite("Billing follows the account", .timeLimit(.minutes(1)))
@MainActor
struct AccountBillingTests {
    @Test("signing in unlocks what the account owns, and signing out returns to Free",
          arguments: SignInMethod.allCases)
    func signInAndOut(method: SignInMethod) async throws {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        let model = AccountSectionModel(paymentGateway: harness.gateway)

        await model.signIn(with: method)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
        #expect(model.message == "Uttr Pro is active.")

        await model.signOut()
        #expect(harness.gateway.subscriptionStatus == .free)
        #expect(harness.billing.logOutCount == 1)
    }

    @Test("never having signed in leaves billing alone")
    func signedOutLaunch() async {
        let harness = Harness()
        harness.billing.seed(appUserID: "install", status: FakeBillingClient.pro)

        await harness.gateway.configure()

        #expect(harness.billing.logOutCount == 0)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    @Test("an expired session returns the Mac to Free")
    func expiredSession() async throws {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try await harness.signedIn()

        harness.account.expireSession()
        await harness.until { harness.gateway.subscriptionStatus == .free }

        #expect(harness.billing.logOutCount >= 1)
    }

    @Test("a session rejected while Uttr was closed is noticed at launch")
    func rejectedBetweenLaunches() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.account.storedAccount = nil
        harness.billing.seed(appUserID: "account-1", status: FakeBillingClient.pro)

        await harness.gateway.configure()

        #expect(harness.gateway.subscriptionStatus == .free)
    }

    @Test("an offline launch keeps the saved subscription")
    func offlineLaunch() async {
        let stored = UttrAccount(id: "account-1", email: nil, method: .apple)
        let harness = Harness(account: FakeAccountService(state: .signedIn(stored)))
        harness.billing.seed(appUserID: "account-1", status: FakeBillingClient.pro)
        harness.billing.isOffline = true

        await harness.gateway.configure()

        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
        #expect(harness.billing.logOutCount == 0)
    }

    @Test("another account never sees the previous account's subscription", arguments: [false, true])
    func switching(offline: Bool) async throws {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try await harness.signedIn()

        harness.billing.isOffline = offline
        harness.account.accountID = "account-2"
        try await harness.signedIn(.google)

        #expect(harness.gateway.subscriptionStatus == .free)
        #expect(harness.billing.appUserID != "account-1")
    }

    @Test("restore waits for a switch already under way instead of replacing it")
    func concurrentSwitch() async throws {
        let harness = Harness()
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        harness.billing.holdsAdopt = true
        try await harness.account.signIn(with: .apple)
        let first = Task { await harness.gateway.syncAccount() }
        await harness.until { harness.billing.adoptCount == 1 }

        let restore = Task { try await harness.gateway.restorePurchases() }
        for _ in 0..<50 { await Task.yield() }
        harness.billing.release()

        #expect(try await restore.value == .restored)
        await first.value
        #expect(harness.billing.adoptCount == 1)
    }

    @Test("restore with nothing to find names the account and how it signed in")
    func nothingFound() async {
        let harness = Harness()
        let model = AccountSectionModel(paymentGateway: harness.gateway)

        await model.signIn(with: .google)

        #expect(model.message?.contains("person@example.com") == true)
        #expect(model.message?.contains("Google") == true)
    }

    @Test("restore offline reports the connection, not a missing subscription")
    func restoreOffline() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.isOffline = true

        await #expect(throws: PaymentError.networkError) {
            _ = try await harness.gateway.restorePurchases()
        }
    }
}

@Suite("Return from checkout", .timeLimit(.minutes(1)))
@MainActor
struct CheckoutReturnTests {
    @Test("a purchase that shows up late is waited for")
    func late() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.refreshesUntilPurchaseAppears = 3

        #expect(await harness.gateway.handleCallbackURL(try checkoutReturn()) == .granted)
        #expect(harness.pauses.count == 3)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    @Test("a purchase that never shows is reported as pending")
    func never() async throws {
        let harness = Harness()
        try await harness.signedIn()

        #expect(await harness.gateway.handleCallbackURL(try checkoutReturn()) == .subscriptionPending)
        #expect(harness.pauses.count == 6)
    }

    @Test("a redemption link for the account's purchase that fails still finds it")
    func failedRedemption() async throws {
        let harness = Harness()
        try await harness.signedIn()
        harness.billing.redemption = .failed(.purchaseBelongsToOtherUser)
        harness.billing.refreshesUntilPurchaseAppears = 1
        let url = try #require(URL(
            string: "uttr://purchase-complete?redeem_url=rc-test://redeem_web_purchase?t=1"))

        #expect(await harness.gateway.handleCallbackURL(url) == .granted)
    }

    @Test("redemption links still work signed out")
    func redemption() async throws {
        let harness = Harness()
        harness.billing.redemption = .redeemed(FakeBillingClient.pro)
        let url = try #require(URL(string: "rc-test://redeem_web_purchase?t=1"))

        #expect(await harness.gateway.handleCallbackURL(url) == .granted)
    }
}

@Suite("Account management", .timeLimit(.minutes(1)))
@MainActor
struct AccountManagementTests {
    private func subscribed(_ harness: Harness) async throws -> AccountSectionModel {
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try await harness.signedIn()
        return AccountSectionModel(paymentGateway: harness.gateway)
    }

    @Test("connecting keeps the account ID and leaves billing alone", arguments: SignInMethod.allCases)
    func connect(method: SignInMethod) async throws {
        let harness = Harness()
        let first: SignInMethod = method == .apple ? .google : .apple
        harness.billing.entitlements["account-1"] = FakeBillingClient.pro
        try await harness.signedIn(first)
        let model = AccountSectionModel(paymentGateway: harness.gateway)

        await model.connect(method)
        await harness.gateway.syncAccount()

        #expect(harness.account.state.account?.id == "account-1")
        #expect(harness.account.state.account?.method == first)
        #expect(harness.account.state.account?.connected == [.apple, .google])
        #expect(harness.billing.adoptCount == 1)
        #expect(harness.billing.logOutCount == 0)
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
    }

    @Test("a failed connection says why, and a cancel says nothing", arguments: [
        AccountLinkError.cancelled, .alreadyUsed(.google), .disabled, .offline,
    ])
    func connectFails(error: AccountLinkError) async throws {
        let harness = Harness()
        let model = try await subscribed(harness)
        harness.account.connectError = error

        await model.connect(.google)

        #expect(model.message == (error == .cancelled ? nil : error.errorDescription))
        #expect(harness.account.state.account?.connected == [.apple])
    }

    @Test("deleting signs out and returns the Mac to Free")
    func delete() async throws {
        let harness = Harness()
        let model = try await subscribed(harness)

        await model.deleteAccount()

        #expect(harness.account.state == .signedOut)
        #expect(harness.gateway.subscriptionStatus == .free)
        #expect(model.message == "Your account was deleted.")
    }

    @Test("a deletion that did not happen keeps the account and Pro", arguments: [
        AccountDeletionError.activeSubscription, .checkFailed, .offline,
    ])
    func deleteFails(error: AccountDeletionError) async throws {
        let harness = Harness()
        let model = try await subscribed(harness)
        harness.billing.managementLink = URL(string: "https://billing.example/manage")
        harness.account.deletionError = error

        await model.deleteAccount()

        #expect(harness.account.state.account?.id == "account-1")
        #expect(harness.gateway.subscriptionStatus.hasPremiumAccess)
        #expect(model.message == error.errorDescription)
        #expect(model.mustCancelFirst == (error == .activeSubscription))
        if error == .activeSubscription {
            #expect(harness.gateway.subscriptionManagementURL == harness.billing.managementLink)
        }
    }

    @Test("signing out while deleting leaves the Mac signed out and Free")
    func signedOutWhileDeleting() async throws {
        let harness = Harness()
        let model = try await subscribed(harness)
        harness.account.duringDeletion = { await harness.account.signOut() }

        await model.deleteAccount()

        #expect(harness.account.state == .signedOut)
        #expect(harness.gateway.subscriptionStatus == .free)
    }

    @Test("the confirmation says when a cancelled plan's time is given up")
    func warning() async throws {
        let harness = Harness()
        let model = try await subscribed(harness)
        #expect(model.deletionWarning.contains("RevenueCat and Stripe keep records"))

        harness.billing.entitlements["account-1"] = .subscribed(
            planID: "annual", expiresAt: Date(timeIntervalSince1970: 4_000_000_000), willRenew: false)
        _ = try await harness.gateway.restorePurchases()

        #expect(model.deletionWarning.contains("although your plan runs until"))
    }

    @Test("the confirmation does not mention a plan to someone who has none")
    func warningWithoutPlan() {
        let harness = Harness()
        let model = AccountSectionModel(paymentGateway: harness.gateway)
        #expect(!harness.gateway.subscriptionStatus.hasPremiumAccess)
        #expect(model.deletionWarning.contains("RevenueCat and Stripe keep records"))
        #expect(!model.deletionWarning.contains("Uttr Pro ends now"))
    }
}

@Suite("Manage Subscription link")
@MainActor
struct ManagementLinkTests {
    private func gateway(portal: String, billing: FakeBillingClient) -> EntitlementKitPaymentGateway {
        EntitlementKitPaymentGateway(
            pricingConfig: PricingConfig(customerPortalLink: portal),
            account: FakeAccountService(), billingClient: billing, defaults: MemoryDefaults())
    }

    @Test("the provider's link comes first, then the build's, then none")
    func preference() async {
        let billing = FakeBillingClient()
        let configured = gateway(portal: "https://portal.example/login", billing: billing)
        await configured.refreshManagementURL()
        #expect(configured.subscriptionManagementURL?.host == "portal.example")

        billing.managementLink = URL(string: "https://provider.example/manage")
        await configured.refreshManagementURL()
        #expect(configured.subscriptionManagementURL?.host == "provider.example")

        let none = gateway(portal: "", billing: FakeBillingClient())
        await none.refreshManagementURL()
        #expect(none.subscriptionManagementURL == nil)
    }
}
